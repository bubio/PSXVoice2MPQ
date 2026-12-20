import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'flashsr_dsp.dart';

/// The four FlashSR stage models (the C ABI of the MLX library uses the same
/// numbering). Tensors are float32 with fixed shapes:
///   encoder: wav [1,245760] (normalized)       -> z   [1,16,64,32]
///   unet:    z, noise [1,16,64,32]             -> x0  [1,16,64,32]
///   decoder: x0 [1,16,64,32]                   -> mel [1,256,512]
///   vocoder: mel [1,256,512], wav [1,245760]   -> wav [1,245760]
enum FlashSrStage { encoder, unet, decoder, vocoder }

/// One loaded stage model (MLX on macOS, ONNX Runtime elsewhere).
abstract interface class FlashSrStageModel {
  Float32List run(List<Float32List> inputs);

  void dispose();
}

typedef FlashSrModelLoader = FlashSrStageModel Function(FlashSrStage stage);

/// A file to enhance. [id] names its work directory (e.g. the cache key), so a
/// cancelled run resumes where it stopped.
final class FlashSrInput {
  final String id;

  /// Reads the mono 11025 Hz samples (-1..1). Called once per stage that
  /// needs them, so the whole batch is never in memory at once.
  final Float32List Function() read;

  const FlashSrInput(this.id, this.read);
}

final class FlashSrCancelled implements Exception {
  const FlashSrCancelled();
}

/// FlashSR super-resolution, 11025 Hz -> 44100 Hz. Port of
/// tools/flashsr_onnx/pipeline.py (the specification); see
/// docs/super-resolution.md.
///
/// Files are processed stage by stage, so only one model is in memory at a
/// time. Per-window intermediates go to `<workDir>/<id>/` and are deleted as
/// soon as the next stage has consumed them.
final class FlashSr {
  static const inputSampleRate = 11025;
  static const outputSampleRate = 44100;
  static const _modelRate = 48000;
  static const _seg = 245760, _hop = 480, _frames = 512, _latent = 64;
  static const _keep = 384, _vocKeep = 480;
  static const _melBins = 256;
  static const _seed = 0;
  static const _limit = 0.97;
  static const _taps = 1023;

  final FlashSrModelLoader load;
  final String workDir;

  /// Checked between model runs; when it returns true the run stops with
  /// [FlashSrCancelled] (the loaded model is released first).
  final bool Function() isCancelled;

  /// Keeps the intermediates and writes the 48 kHz output before
  /// post-processing (`y48.f32`), for comparing with the Python reference.
  final bool keepWork;

  FlashSr(
    this.load, {
    required this.workDir,
    bool Function()? isCancelled,
    this.keepWork = false,
  }) : isCancelled = isCancelled ?? (() => false);

  /// Enhances every input; [onDone] receives each finished file (44100 Hz,
  /// exactly 4x the input length,
  /// peak <= 0.97) as soon as its last stage has run. [onProgress] reports the
  /// windows done in the current stage.
  void restoreAll(
    List<FlashSrInput> inputs,
    void Function(int index, Float32List wav44k) onDone, {
    void Function(FlashSrStage stage, int done, int total)? onProgress,
  }) {
    final files = [
      for (final (i, input) in inputs.indexed) _File(i, input, workDir),
    ];
    for (final f in files) {
      f.dir.createSync(recursive: true);
    }

    // encoder: z for windows that have neither x0 nor the spliced mel.
    _stage(
      FlashSrStage.encoder,
      files,
      onProgress,
      (f) {
        if (f.mel.existsSync()) return const [];
        return [
          for (var w = 0; w < f.windows.length; w++)
            if (!f.x0(w).existsSync() && !f.z(w).existsSync()) w,
        ];
      },
      (model, f, ws) {
        final norm = f.normalized();
        for (final w in ws) {
          _window(() {
            final z = model.run([
              _take(norm.wav, f.windows[w].start * _hop, _seg),
            ]);
            _write(f.z(w), z);
          });
        }
      },
    );

    _stage(
      FlashSrStage.unet,
      files,
      onProgress,
      (f) {
        if (f.mel.existsSync()) return const [];
        return [
          for (var w = 0; w < f.windows.length; w++)
            if (!f.x0(w).existsSync()) w,
        ];
      },
      (model, f, ws) {
        for (final w in ws) {
          _window(() {
            final noise = flashSrNoise(_seed, f.windows[w].start ~/ 8, _latent);
            _write(f.x0(w), model.run([_read(f.z(w)), noise]));
            if (!keepWork) f.z(w).deleteSync();
          });
        }
      },
    );

    _stage(
      FlashSrStage.decoder,
      files,
      onProgress,
      (f) {
        return f.mel.existsSync()
            ? const []
            : [for (var w = 0; w < f.windows.length; w++) w];
      },
      (model, f, ws) {
        final mel = Float32List(_melBins * f.nFrames);
        for (final w in ws) {
          _window(() {
            final win = f.windows[w];
            final m = model.run([_read(f.x0(w))]); // [256, 512]
            for (var b = 0; b < _melBins; b++) {
              mel.setRange(
                b * f.nFrames + win.start + win.lo,
                b * f.nFrames + win.start + win.hi,
                m,
                b * _frames + win.lo,
              );
            }
          });
        }
        _write(f.mel, mel);
        if (!keepWork) {
          for (final w in ws) {
            f.x0(w).deleteSync();
          }
        }
      },
    );

    _stage(
      FlashSrStage.vocoder,
      files,
      onProgress,
      (f) {
        return [for (var w = 0; w < f.vocWindows.length; w++) w];
      },
      (model, f, ws) {
        final norm = f.normalized();
        final mel = _read(f.mel);
        final out = Float32List(f.nFrames * _hop);
        for (final w in ws) {
          _window(() {
            final win = f.vocWindows[w];
            final melWin = Float32List(_melBins * _frames);
            for (var b = 0; b < _melBins; b++) {
              final lo = math.max(0, -win.start);
              final hi = math.min(_frames, f.nFrames - win.start);
              if (hi > lo) {
                melWin.setRange(
                  b * _frames + lo,
                  b * _frames + hi,
                  mel,
                  b * f.nFrames + win.start + lo,
                );
              }
            }
            final o = model.run([
              melWin,
              _take(norm.wav, win.start * _hop, _seg),
            ]);
            out.setRange(
              (win.start + win.lo) * _hop,
              (win.start + win.hi) * _hop,
              o,
              win.lo * _hop,
            );
          });
        }
        final y48 = Float64List(f.n);
        final scale = 2.0 * (norm.peak + 1e-8);
        for (var i = 0; i < f.n; i++) {
          y48[i] = out[i] * scale + norm.mean;
        }
        if (keepWork) {
          _write(
            File(p.join(f.dir.path, 'y48.f32')),
            Float32List.fromList(y48),
          );
        }
        onDone(f.index, _postprocess(f.input.read(), y48));
        if (!keepWork) f.dir.deleteSync(recursive: true);
      },
    );
  }

  /// Runs [stage] over every file that has work for it, loading the model only
  /// if there is any.
  void _stage(
    FlashSrStage stage,
    List<_File> files,
    void Function(FlashSrStage, int, int)? onProgress,
    List<int> Function(_File) todo,
    void Function(FlashSrStageModel, _File, List<int>) body,
  ) {
    final work = [for (final f in files) (f, todo(f))];
    final total = work.fold(0, (a, w) => a + w.$2.length);
    if (total == 0) return;
    _checkCancelled();
    final model = load(stage);
    var done = 0;
    try {
      onProgress?.call(stage, 0, total);
      for (final (f, ws) in work) {
        if (ws.isEmpty) continue;
        _progress = () => onProgress?.call(stage, ++done, total);
        body(model, f, ws);
      }
    } finally {
      _progress = null;
      model.dispose();
    }
  }

  void Function()? _progress;

  /// Runs one window's work between cancellation checks.
  void _window(void Function() run) {
    _checkCancelled();
    run();
    _progress?.call();
  }

  void _checkCancelled() {
    if (isCancelled()) throw const FlashSrCancelled();
  }

  /// Low band splice, 48 -> 44.1 kHz, per-file shelf, peak limit.
  static Float32List _postprocess(Float32List wav11k, Float64List y48) {
    final orig48 = KaiserResampler(inputSampleRate, _modelRate)(wav11k);
    final diff = Float64List(y48.length);
    for (var i = 0; i < diff.length; i++) {
      diff[i] = y48[i] - orig48[i];
    }
    final lowDiff = firZeroPhase(
      diff,
      firwinLowpass(_taps, 4800, _modelRate.toDouble()),
    );
    final spliced = Float32List(y48.length);
    for (var i = 0; i < spliced.length; i++) {
      spliced[i] = y48[i] - lowDiff[i];
    }
    var y = KaiserResampler(_modelRate, outputSampleRate)(spliced).toList();
    final cut = flashSrShelfCutDb(flashSrFloorDb(wav11k));
    if (cut < 0) {
      final g = math.pow(10, cut / 20).toDouble();
      y = firZeroPhase(
        y,
        firwin2(
          _taps,
          [0, 6000, 8000, outputSampleRate / 2],
          [1, 1, g, g],
          outputSampleRate.toDouble(),
        ),
      );
    }
    // Exactly 4x the input, as VoiceFixer (the two resamplings round).
    final n44 = 4 * wav11k.length;
    y = [for (var i = 0; i < n44; i++) i < y.length ? y[i] : 0.0];
    final peak = y.fold(0.0, (m, v) => math.max(m, v.abs()));
    final scale = peak > _limit ? _limit / peak : 1.0;
    return Float32List.fromList([for (final v in y) v * scale]);
  }

  /// x[start, start + length) with zeros outside.
  static Float32List _take(Float32List x, int start, int length) {
    final out = Float32List(length);
    final a = math.max(start, 0), b = math.min(start + length, x.length);
    if (b > a) out.setRange(a - start, b - start, x, a);
    return out;
  }

  static void _write(File file, Float32List data) {
    final part = File('${file.path}.part');
    part.writeAsBytesSync(data.buffer.asUint8List(), flush: true);
    part.renameSync(file.path);
  }

  static Float32List _read(File file) =>
      file.readAsBytesSync().buffer.asFloat32List();
}

/// Window: start frame (may be negative) and the kept [lo, hi) inside it.
typedef _Window = ({int start, int lo, int hi});

List<_Window> _windows(int nFrames, int keep) {
  final ctx = (FlashSr._frames - keep) ~/ 2;
  return [
    for (var pos = 0; pos < nFrames; pos += keep)
      (start: pos - ctx, lo: ctx, hi: ctx + math.min(keep, nFrames - pos)),
  ];
}

final class _File {
  final int index;
  final FlashSrInput input;
  final Directory dir;

  /// Samples at 48 kHz, mel frames, and the windows of both passes.
  late final int n, nFrames;
  late final List<_Window> windows, vocWindows;

  _File(this.index, this.input, String workDir)
    : dir = Directory(p.join(workDir, input.id)) {
    // round(len * 48000 / 11025), as the resampler.
    final len = input.read().length;
    n = (len * 640 + 147 ~/ 2) ~/ 147;
    nFrames = (n + FlashSr._hop - 1) ~/ FlashSr._hop;
    windows = _windows(nFrames, FlashSr._keep);
    vocWindows = _windows(nFrames, FlashSr._vocKeep);
    assert(windows.every((w) => w.start % 8 == 0));
  }

  File z(int w) => File(p.join(dir.path, 'z_$w.f32'));
  File x0(int w) => File(p.join(dir.path, 'x0_$w.f32'));
  File get mel => File(p.join(dir.path, 'mel.f32'));

  /// 48 kHz, normalized with the file-wide mean and peak (x0.5).
  ({Float32List wav, double mean, double peak}) normalized() {
    final y = KaiserResampler(FlashSr.inputSampleRate, FlashSr._modelRate)(
      input.read(),
    );
    var sum = 0.0;
    for (final v in y) {
      sum += v;
    }
    final mean = (Float32List(1)..[0] = sum / y.length)[0];
    var peak = 0.0;
    for (final v in y) {
      peak = math.max(peak, ((Float32List(1)..[0] = v - mean)[0]).abs());
    }
    // float32 arithmetic step by step, as numpy does on float32 arrays.
    final denom = (Float32List(1)..[0] = peak + 1e-8)[0];
    final wav = Float32List(y.length);
    for (var i = 0; i < y.length; i++) {
      wav[i] = y[i] - mean;
      wav[i] = wav[i] / denom;
      wav[i] *= 0.5;
    }
    return (wav: wav, mean: mean, peak: peak);
  }
}

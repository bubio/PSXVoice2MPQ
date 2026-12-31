import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:psxvoice2mpq/services/super_resolution/flash_sr.dart';
import 'package:psxvoice2mpq/services/super_resolution/flashsr_dsp.dart';

/// Stand-in for the models: the vocoder returns its normalized input wave, so
/// the pipeline's output is the input upsampled (checks the windowing,
/// splicing and denormalization end to end).
final class _FakeModel implements FlashSrStageModel {
  final FlashSrStage stage;
  final _Loader loader;

  _FakeModel(this.stage, this.loader);

  @override
  Float32List run(List<Float32List> inputs) {
    loader.runs[stage] = (loader.runs[stage] ?? 0) + 1;
    return switch (stage) {
      FlashSrStage.encoder || FlashSrStage.unet => Float32List(16 * 64 * 32),
      FlashSrStage.decoder => Float32List(256 * 512),
      FlashSrStage.vocoder => Float32List.fromList(inputs[1]),
    };
  }

  @override
  void dispose() => loader.live--;
}

final class _Loader {
  var live = 0, maxLive = 0;
  final runs = <FlashSrStage, int>{};

  FlashSrStageModel call(FlashSrStage stage) {
    maxLive = math.max(maxLive, ++live);
    return _FakeModel(stage, this);
  }
}

Float32List _speechLike(int n, int seed) {
  final r = math.Random(seed);
  return Float32List.fromList([
    for (var i = 0; i < n; i++)
      0.5 * math.sin(2 * math.pi * 220 * i / 11025) * math.sin(i / 3000) +
          0.01 * (r.nextDouble() - 0.5),
  ]);
}

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('flashsr'));
  tearDown(() => work.deleteSync(recursive: true));

  // 1.8 s (one window) and 12 s (several windows in both passes).
  final inputs = [_speechLike(19796, 1), _speechLike(132300, 2)];

  test('returns the input at 44.1 kHz through the window splicing', () {
    final loader = _Loader();
    final out = <int, Float32List>{};
    FlashSr(loader.call, workDir: work.path).restoreAll([
      for (final (i, x) in inputs.indexed) FlashSrInput('f$i', () => x),
    ], (i, wav) => out[i] = wav);

    expect(loader.maxLive, 1);
    expect(loader.live, 0);
    expect(work.listSync(), isEmpty);
    for (final (i, x) in inputs.indexed) {
      final y = out[i]!;
      expect(y.length, 4 * x.length);
      // Reference: the same resampling chain without the model.
      final ref = KaiserResampler(48000, 44100)(
        KaiserResampler(11025, 48000)(x),
      );
      var err = 0.0, sig = 0.0;
      for (var j = 0; j < y.length; j++) {
        err += (y[j] - ref[j]) * (y[j] - ref[j]);
        sig += ref[j] * ref[j];
      }
      expect(10 * math.log(sig / err) / math.ln10, greaterThan(60));
    }
  });

  test('cancel releases the model and a rerun resumes', () {
    final loader = _Loader();
    var calls = 0;
    expect(
      () =>
          FlashSr(
            loader.call,
            workDir: work.path,
            // stop in the middle of the unet stage
            isCancelled: () => ++calls > 8,
          ).restoreAll([
            for (final (i, x) in inputs.indexed) FlashSrInput('f$i', () => x),
          ], (_, _) {}),
      throwsA(isA<FlashSrCancelled>()),
    );
    expect(loader.live, 0);
    final encoderRuns = loader.runs[FlashSrStage.encoder]!;

    final again = _Loader();
    var done = 0;
    FlashSr(again.call, workDir: work.path).restoreAll([
      for (final (i, x) in inputs.indexed) FlashSrInput('f$i', () => x),
    ], (_, _) => done++);
    expect(done, 2);
    expect(again.runs[FlashSrStage.encoder], isNull); // all z were kept
    expect(
      again.runs[FlashSrStage.unet]! + loader.runs[FlashSrStage.unet]!,
      encoderRuns,
    );
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../../core/constants/path_constants.dart';
import '../onnx/onnx_runtime.dart';
import '../onnx/voice_fixer.dart';
import '../mlx/flashsr_mlx.dart';
import 'flash_sr.dart';
import 'sr_engine.dart';
import 'wav_io.dart';

/// An event of [SuperResolutionService.enhance].
sealed class SuperResolutionEvent {
  const SuperResolutionEvent();
}

/// FlashSR progress: [done] of [total] windows of [stage] (FlashSR runs every
/// file through one stage before the next, so files finish only in the last
/// stage).
final class SuperResolutionStageProgress extends SuperResolutionEvent {
  final FlashSrStage stage;
  final int done;
  final int total;

  const SuperResolutionStageProgress(this.stage, this.done, this.total);

  /// Fraction (0..1) of the whole run.
  double get fraction =>
      (stage.index + (total == 0 ? 1 : done / total)) /
      FlashSrStage.values.length;
}

/// Result or progress of one WAV file.
sealed class SuperResolutionFileEvent extends SuperResolutionEvent {
  /// Index of the file in the list passed to [SuperResolutionService.enhance].
  final int index;

  const SuperResolutionFileEvent(this.index);
}

/// Progress (0..1) within the file being processed (VoiceFixer).
final class SuperResolutionProgress extends SuperResolutionFileEvent {
  final double fraction;

  const SuperResolutionProgress(super.index, this.fraction);
}

/// The file was replaced with its enhanced version.
final class SuperResolutionDone extends SuperResolutionFileEvent {
  /// True if the result came from the cache without running the model.
  final bool cached;

  const SuperResolutionDone(super.index, {required this.cached});
}

/// The file was left unchanged.
final class SuperResolutionSkipped extends SuperResolutionFileEvent {
  final String reason;

  const SuperResolutionSkipped(super.index, this.reason);
}

/// The file was left unchanged because `cacheOnly` was set and the cache
/// has no result for it.
final class SuperResolutionNotCached extends SuperResolutionFileEvent {
  const SuperResolutionNotCached(super.index);
}

/// Enhances 11025Hz voice WAV files to 44100Hz with the selected [engine].
///
/// Results are cached by the SHA-256 of the input file, per engine, so files
/// shared between streams and files finished before a cancelled build are
/// reused. Inference runs in a background isolate.
class SuperResolutionService {
  /// Work files of FlashSR runs not touched for this long are deleted.
  static const _staleWork = Duration(days: 7);

  final String? _modelDir;
  final String? _cacheDir;

  /// Opens the FlashSR stage models in the worker isolate; defaults to MLX.
  /// Must be sendable to an isolate (a top-level function, for tests).
  final FlashSrModelLoader Function(String modelDir)? _flashSrLoader;

  /// The engine used by [enhance] and the directories below.
  SrEngine engine;

  /// [modelDir] and [cacheDir] override the per-engine directories under the
  /// app data and cache directories (for tests).
  SuperResolutionService({
    this._modelDir,
    this._cacheDir,
    this.engine = SrEngine.voiceFixer,
    @visibleForTesting this._flashSrLoader,
  });

  String get modelsDir => p.join(PathConstants.getAppDataDir(), 'models');

  String get modelDir => _modelDir ?? p.join(modelsDir, engine.modelId);

  // Only manage app-owned downloads, never an externally supplied modelDir.
  Directory _downloadDir(SrEngine model) =>
      Directory(p.join(modelsDir, model.modelId));

  bool hasModelFiles(SrEngine model) {
    // Clearing partial downloads can leave empty directories behind.
    try {
      return _downloadDir(model)
          .listSync(recursive: true, followLinks: false)
          .any((entry) => entry is File && !entry.path.endsWith('.part'));
    } on FileSystemException {
      return false;
    }
  }

  Future<void> deleteModel(SrEngine model) async {
    final dir = _downloadDir(model);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  String get cacheRoot => p.join(PathConstants.getCacheDir(), 'sr');

  String get cacheDir => _cacheDir ?? p.join(cacheRoot, engine.modelId);

  /// FlashSR intermediates; a cancelled run resumes from them.
  String get _workDir => p.join(cacheDir, 'work');

  Isolate? _isolate;
  int? _terminateHandle;
  Pointer<Int32>? _cancelFlag;
  bool _cancelled = false;

  /// Whether [engine] can run here and its files are downloaded.
  bool get isModelInstalled =>
      engine.runsLocally &&
      engine.files.every((f) => File(f.localPath(modelDir)).existsSync());

  /// Replaces each file in [wavPaths] with its enhanced 44100Hz version.
  ///
  /// With [cacheOnly] (results imported from Colab), files missing from the
  /// cache are left as they are instead of running the model.
  Stream<SuperResolutionEvent> enhance(
    List<String> wavPaths, {
    bool cacheOnly = false,
  }) async* {
    _cancelled = false;
    final engine = this.engine;
    final modelDir = this.modelDir;
    final cacheDir = this.cacheDir;
    await Directory(cacheDir).create(recursive: true);

    // Serve what the cache already has; collect the rest for the model.
    final jobs = <_Job>[];
    for (var i = 0; i < wavPaths.length && !_cancelled; i++) {
      final path = wavPaths[i];
      final bytes = await File(path).readAsBytes();
      final audio = decodePcm16Mono(bytes);
      if (audio == null || audio.sampleRate != VoiceFixer.inputSampleRate) {
        yield SuperResolutionSkipped(i, 'not a 16-bit mono 11025Hz WAV');
        continue;
      }
      final cached = p.join(cacheDir, '${sha256.convert(bytes)}.wav');
      if (await File(cached).exists()) {
        await File(cached).copy(path);
        yield SuperResolutionDone(i, cached: true);
      } else if (cacheOnly) {
        yield SuperResolutionNotCached(i);
      } else {
        jobs.add(_Job(i, path, cached));
      }
    }
    if (jobs.isEmpty || _cancelled) return;

    final flashSr = engine == SrEngine.flashSr;
    if (flashSr) await _deleteStaleWork(jobs);
    final port = ReceivePort();
    final errors = ReceivePort();
    final exitPort = ReceivePort();
    final exited = Completer<void>();
    exitPort.listen((_) {
      if (!exited.isCompleted) exited.complete();
      port.sendPort.send(null);
    });
    final cancelFlag = _cancelFlag = flashSr ? calloc<Int32>() : null;
    try {
      _isolate = await Isolate.spawn(
        flashSr ? _flashSrWorker : _voiceFixerWorker,
        _WorkerArgs(
          port.sendPort,
          modelDir,
          _workDir,
          cancelFlag?.address ?? 0,
          jobs,
          _flashSrLoader,
        ),
        onError: errors.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      errors.listen((e) => port.sendPort.send(_WorkerFailed('$e')));
      if (_cancelled) cancel();

      await for (final message in port) {
        switch (message) {
          case int handle:
            _terminateHandle = handle;
            if (_cancelled) OnnxRuntime.requestTerminate(handle);
          case (int i, double fraction):
            yield SuperResolutionProgress(i, fraction);
          case (int stage, int done, int total):
            yield SuperResolutionStageProgress(
              FlashSrStage.values[stage],
              done,
              total,
            );
          case (int i, String cached):
            await File(cached).copy(wavPaths[i]);
            yield SuperResolutionDone(i, cached: false);
          case _WorkerFailed(:final message):
            if (!_cancelled) {
              throw Exception('Super-resolution failed: $message');
            }
          case null:
            // onExit
            return;
        }
      }
    } finally {
      port.close();
      errors.close();
      if (cancelFlag != null) {
        // Killing the isolate inside an MLX call would leave the GPU state
        // behind: ask the worker to stop and wait until it has released it.
        cancelFlag.value = 1;
        if (_isolate != null) await exited.future;
        calloc.free(cancelFlag);
        _cancelFlag = null;
      } else {
        _isolate?.kill(priority: Isolate.immediate);
      }
      exitPort.close();
      _isolate = null;
      _terminateHandle = null;
    }
  }

  /// Stops [enhance]. Files already finished stay in the cache; FlashSR
  /// resumes the unfinished ones from its work files.
  void cancel() {
    _cancelled = true;
    _cancelFlag?.value = 1;
    final handle = _terminateHandle;
    if (handle != null) OnnxRuntime.requestTerminate(handle);
  }

  /// Deletes FlashSR work directories of other inputs that were left by a
  /// run long ago (cancelled and never resumed).
  Future<void> _deleteStaleWork(List<_Job> jobs) async {
    final dir = Directory(_workDir);
    if (!await dir.exists()) return;
    final keep = {for (final j in jobs) j.id};
    final cutoff = DateTime.now().subtract(_staleWork);
    await for (final entry in dir.list()) {
      if (entry is! Directory || keep.contains(p.basename(entry.path))) {
        continue;
      }
      if ((await entry.stat()).modified.isBefore(cutoff)) {
        await entry.delete(recursive: true);
      }
    }
  }
}

final class _Job {
  final int index;
  final String input;
  final String cached;

  const _Job(this.index, this.input, this.cached);

  /// The cache key (SHA-256 of the input).
  String get id => p.basenameWithoutExtension(cached);
}

final class _WorkerArgs {
  final SendPort port;
  final String modelDir;
  final String workDir;

  /// Address of the FlashSR cancel flag (an Int32 owned by the service).
  final int cancelFlag;
  final List<_Job> jobs;
  final FlashSrModelLoader Function(String modelDir)? flashSrLoader;

  const _WorkerArgs(
    this.port,
    this.modelDir,
    this.workDir,
    this.cancelFlag,
    this.jobs,
    this.flashSrLoader,
  );
}

final class _WorkerFailed {
  final String message;

  const _WorkerFailed(this.message);
}

/// Writes [samples] to the cache path of [job] via a temporary file, so a
/// cancelled run leaves no partial entry, and reports it.
void _finish(SendPort port, _Job job, Float32List samples, int sampleRate) {
  final partial = File('${job.cached}.part');
  partial.writeAsBytesSync(encodePcm16Mono(samples, sampleRate), flush: true);
  partial.renameSync(job.cached);
  port.send((job.index, job.cached));
}

/// Background isolate: runs VoiceFixer on each job.
void _voiceFixerWorker(_WorkerArgs args) {
  final _WorkerArgs(:port, :modelDir, :jobs) = args;
  final runtime = OnnxRuntime.open();
  try {
    port.send(runtime.terminateHandle);
    final fixer = VoiceFixer.load(runtime, modelDir);
    for (final job in jobs) {
      final audio = decodePcm16Mono(File(job.input).readAsBytesSync())!;
      final out = fixer.restore(
        audio.samples,
        onProgress: (v) => port.send((job.index, v)),
      );
      _finish(port, job, out, VoiceFixer.outputSampleRate);
    }
  } on OrtException catch (e) {
    port.send(_WorkerFailed(e.message));
  } finally {
    runtime.dispose();
  }
}

/// Background isolate: runs FlashSR (MLX) stage by stage over all jobs.
/// Stops at the next window once the cancel flag is set.
void _flashSrWorker(_WorkerArgs args) {
  final _WorkerArgs(:port, :modelDir, :workDir, :jobs, :flashSrLoader) = args;
  final cancel = Pointer<Int32>.fromAddress(args.cancelFlag);
  try {
    final FlashSrModelLoader load;
    if (flashSrLoader != null) {
      load = flashSrLoader(modelDir);
    } else {
      final mlx = FlashSrMlx.open(p.join(modelDir, flashSrMlxLibDir));
      load = (stage) => mlx.createStage(stage, modelDir);
    }
    FlashSr(
      load,
      workDir: workDir,
      isCancelled: () => cancel.value != 0,
    ).restoreAll(
      [
        for (final job in jobs)
          FlashSrInput(
            job.id,
            () => decodePcm16Mono(File(job.input).readAsBytesSync())!.samples,
          ),
      ],
      (i, wav) => _finish(port, jobs[i], wav, FlashSr.outputSampleRate),
      onProgress: (stage, done, total) => port.send((stage.index, done, total)),
    );
  } on FlashSrCancelled {
    // Work files stay for the next run.
  } on FlashSrMlxException catch (e) {
    port.send(_WorkerFailed(e.message));
  }
}

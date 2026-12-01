import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/services/super_resolution/flash_sr.dart';
import 'package:psxvoice2mpq/services/super_resolution/sr_engine.dart';
import 'package:psxvoice2mpq/services/super_resolution/super_resolution_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/wav_io.dart';

/// Runs in the worker isolate: the vocoder returns its input wave. Loads and
/// disposals are appended to `<modelDir>/log`, and each run takes a little
/// time so a cancel lands mid-stage.
FlashSrModelLoader _fakeLoader(String modelDir) {
  final log = File(p.join(modelDir, 'log'));
  return (stage) {
    log.writeAsStringSync('load ${stage.name}\n', mode: FileMode.append);
    return _FakeModel(stage, log);
  };
}

final class _FakeModel implements FlashSrStageModel {
  final FlashSrStage stage;
  final File log;

  _FakeModel(this.stage, this.log);

  @override
  Float32List run(List<Float32List> inputs) {
    sleep(const Duration(milliseconds: 20));
    return switch (stage) {
      FlashSrStage.encoder || FlashSrStage.unet => Float32List(16 * 64 * 32),
      FlashSrStage.decoder => Float32List(256 * 512),
      FlashSrStage.vocoder => Float32List.fromList(inputs[1]),
    };
  }

  @override
  void dispose() =>
      log.writeAsStringSync('dispose ${stage.name}\n', mode: FileMode.append);
}

void main() {
  late Directory dir;
  late String modelDir, cacheDir;
  late List<String> wavs;
  // 12 s (several windows) and 1.8 s (one window).
  final lengths = [132300, 19796];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sr_flashsr');
    modelDir = p.join(dir.path, 'model');
    cacheDir = p.join(dir.path, 'cache');
    Directory(modelDir).createSync();
    wavs = [
      for (var i = 0; i < lengths.length; i++) p.join(dir.path, 'v$i.wav'),
    ];
    _writeInputs(wavs, lengths);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  SuperResolutionService service() => SuperResolutionService(
    modelDir: modelDir,
    cacheDir: cacheDir,
    engine: SrEngine.flashSr,
    flashSrLoader: _fakeLoader,
  );

  List<String> log() => File(p.join(modelDir, 'log')).readAsLinesSync();

  test('enhances every file stage by stage and caches the results', () async {
    final events = await service().enhance(wavs).toList();

    final stages = events
        .whereType<SuperResolutionStageProgress>()
        .where((e) => e.done == 0)
        .map((e) => e.stage);
    expect(stages, FlashSrStage.values);
    expect(events.whereType<SuperResolutionDone>().map((e) => e.index), [0, 1]);
    for (final (i, path) in wavs.indexed) {
      final out = decodePcm16Mono(File(path).readAsBytesSync())!;
      expect(out.sampleRate, 44100);
      expect(out.samples.length, 4 * lengths[i]);
    }
    expect(_cacheEntries(cacheDir), hasLength(2));
    expect(Directory(p.join(cacheDir, 'work')).listSync(), isEmpty);
    expect(log(), [
      for (final s in FlashSrStage.values) ...[
        'load ${s.name}',
        'dispose ${s.name}',
      ],
    ]);
  });

  test(
    'cancel lets the stage finish its window, and a rerun resumes',
    () async {
      final sr = service();
      final events = <SuperResolutionEvent>[];
      await for (final e in sr.enhance(wavs)) {
        events.add(e);
        if (e is SuperResolutionStageProgress &&
            e.stage == FlashSrStage.unet &&
            e.done == 1) {
          sr.cancel();
        }
      }

      expect(events.whereType<SuperResolutionDone>(), isEmpty);
      // The worker released the model itself (it was not killed mid-run).
      expect(log().last, 'dispose unet');
      expect(Directory(p.join(cacheDir, 'work')).listSync(), hasLength(2));

      File(p.join(modelDir, 'log')).deleteSync();
      _writeInputs(wavs, lengths);
      final rerun = await service().enhance(wavs).toList();

      expect(rerun.whereType<SuperResolutionDone>(), hasLength(2));
      // The encoder results were kept, so the encoder is not loaded again.
      expect(log().first, 'load unet');
      expect(_cacheEntries(cacheDir), hasLength(2));
      expect(Directory(p.join(cacheDir, 'work')).listSync(), isEmpty);
    },
  );
}

void _writeInputs(List<String> paths, List<int> lengths) {
  for (final (i, path) in paths.indexed) {
    final x = Float32List.fromList([
      for (var j = 0; j < lengths[i]; j++)
        0.5 * math.sin(2 * math.pi * 220 * j / 11025) * math.sin(j / 3000),
    ]);
    File(path).writeAsBytesSync(encodePcm16Mono(x, 11025));
  }
}

List<FileSystemEntity> _cacheEntries(String cacheDir) =>
    Directory(cacheDir)
        .listSync()
        .where((e) => e.path.endsWith('.wav'))
        .toList();

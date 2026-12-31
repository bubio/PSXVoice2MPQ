import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/models/build_progress.dart';
import 'package:psxvoice2mpq/services/mpq_builder_service.dart';
import 'package:psxvoice2mpq/services/process_runner.dart';
import 'package:psxvoice2mpq/services/stormlib_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/colab_exchange.dart';
import 'package:psxvoice2mpq/services/super_resolution/flash_sr.dart';
import 'package:psxvoice2mpq/services/super_resolution/sr_engine.dart';
import 'package:psxvoice2mpq/services/super_resolution/super_resolution_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/wav_io.dart';

import '../../tool/sample_stream.dart' show sampleStream;
import '../support/local_test_data.dart';
import '../support/synthetic_stream.dart';

/// Reports no external tools, so the build takes the WAV-only path
/// regardless of what is installed on the machine running the test.
class _NoToolsProcessRunner extends ProcessRunner {
  @override
  Future<String?> findSmpq() async => null;
  @override
  Future<String?> findLame() async => null;
  @override
  Future<String?> findFfmpeg() async => null;
}

/// Captures the files handed to StormLib instead of loading the native
/// library, which `flutter test` cannot find outside an app bundle.
class _RecordingStormLibService extends StormLibService {
  final archives = <String, Map<String, Uint8List>>{};

  @override
  bool initialize() => true;

  @override
  String? get libraryPath => 'fake';

  @override
  MpqCreateResult createArchive(
    String mpqPath,
    List<MpqFileEntry> files, {
    int compression = 0,
  }) {
    // Read now: the build deletes its work directory once it finishes.
    archives[mpqPath] = {
      for (final f in files)
        p.posix.joinAll(p.split(f.archivePath)): File(f.sourcePath)
            .readAsBytesSync(),
    };
    return MpqCreateResult.success(mpqPath);
  }
}

// Redirect the root only, preserving the production model-specific paths.
class _LocalCache extends SuperResolutionService {
  @override
  final String cacheRoot;

  _LocalCache(this.cacheRoot) : super(modelDir: p.join(cacheRoot, 'no-model'));
}

class _ProgressSuperResolution extends SuperResolutionService {
  _ProgressSuperResolution(SrEngine engine) : super(engine: engine);

  @override
  Stream<SuperResolutionEvent> enhance(
    List<String> wavPaths, {
    bool cacheOnly = false,
  }) async* {
    if (engine == SrEngine.flashSr) {
      for (final stage in FlashSrStage.values) {
        yield SuperResolutionStageProgress(stage, 0, 2);
        yield SuperResolutionStageProgress(stage, 1, 2);
        yield SuperResolutionStageProgress(stage, 2, 2);
      }
    }
    for (var i = 0; i < wavPaths.length; i++) {
      if (engine == SrEngine.voiceFixer) {
        yield SuperResolutionProgress(i, 0.5);
      }
      yield SuperResolutionDone(i, cached: false);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MpqBuilderService with synthetic stream data', () {
    late Directory inputDir;
    late Directory outputDir;
    late _RecordingStormLibService stormLib;
    late Directory cacheDir;
    late MpqBuilderService service;

    setUp(() async {
      inputDir = await Directory.systemTemp.createTemp('psx_in_');
      outputDir = await Directory.systemTemp.createTemp('psx_out_');
      cacheDir = await Directory.systemTemp.createTemp('psx_sr_');
      await writeSyntheticStream(inputDir);
      stormLib = _RecordingStormLibService();
      service = MpqBuilderService(
        processRunner: _NoToolsProcessRunner(),
        stormLibService: stormLib,
        superResolutionService: SuperResolutionService(
          modelDir: p.join(cacheDir.path, 'no-model'),
          cacheDir: cacheDir.path,
        ),
      );
    });

    tearDown(() async {
      await inputDir.delete(recursive: true);
      await outputDir.delete(recursive: true);
      await cacheDir.delete(recursive: true);
    });

    test('builds en.mpq containing only the mapped WAV files', () async {
      final progress = await service.build(inputDir.path, outputDir.path).last;

      expect(progress.error, isNull);
      expect(progress.errorKey, isNull);
      expect(progress.stepKey, BuildStepKey.complete);

      final mpqPath = p.join(outputDir.path, 'en.mpq');
      expect(stormLib.archives.keys, [mpqPath]);

      final files = stormLib.archives[mpqPath]!;
      expect(files.keys, unorderedEquals(syntheticMappedEntries.values));

      for (final wav in files.values) {
        expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
        // Header plus decoded PCM, so the tone actually came through
        expect(wav.length, greaterThan(44 + 1000));
      }
    });

    test('sample input limits the MPQ to the requested voices', () async {
      final sample = Directory(p.join(inputDir.path, 'sample'));
      await sampleStream(File(p.join(inputDir.path, 'STREAM1.DIR')), sample, 2);
      final progress = await service.build(sample.path, outputDir.path).last;
      expect(progress.stepKey, BuildStepKey.complete);
      expect(
        stormLib.archives.values.single.keys,
        unorderedEquals(syntheticMappedEntries.values.take(2)),
      );
    });

    test(
      'Japanese sample builds three WAVs from the original STREAM5',
      () async {
        final sample = Directory(p.join(inputDir.path, 'sample'));
        await sampleStream(File('assets/test/STREAM5.DIR'), sample, 3);
        final progress = await service.build(sample.path, outputDir.path).last;
        expect(progress.stepKey, BuildStepKey.complete);
        final files = stormLib.archives[p.join(outputDir.path, 'ja.mpq')]!;
        expect(files.keys, unorderedEquals(syntheticMappedEntries.values));
        expect(files.values.every((wav) => wav.length > 44), isTrue);
      },
      skip: skipWithoutLocalTestData,
    );

    for (final engine in SrEngine.values) {
      test(
        '${engine.displayName} advances the overall bar during inference',
        () async {
          final updates =
              await MpqBuilderService(
                    processRunner: _NoToolsProcessRunner(),
                    stormLibService: stormLib,
                    superResolutionService: _ProgressSuperResolution(engine),
                  )
                  .build(
                    inputDir.path,
                    outputDir.path,
                    superResolution: SuperResolutionMode.local,
                  )
                  .toList();

          final enhancing = updates
              .where((p) => p.stepKey == BuildStepKey.enhancingAudio)
              .toList();
          expect(enhancing.first.percentage, lessThan(0.1));
          expect(enhancing.last.percentage, greaterThan(0.9));
          expect(
            enhancing.any(
              (p) =>
                  p.percentage > enhancing.first.percentage &&
                  p.processedFiles == 0,
            ),
            isTrue,
          );
          for (var i = 1; i < updates.length; i++) {
            expect(
              updates[i].percentage + 1e-12,
              greaterThanOrEqualTo(updates[i - 1].percentage),
            );
          }
          expect(updates.last.percentage, 1.0);
          expect(
            updates.last.logs.join('\n'),
            contains(
              '[${engine.modelId}]: 3 converted, 0 from cache, 0 unchanged',
            ),
          );
        },
      );
    }

    test('local VoiceFixer → FlashSR → VoiceFixer reuses the right audio at the same output path', () async {
      final sr = _LocalCache(cacheDir.path);
      final builder = MpqBuilderService(
        processRunner: _NoToolsProcessRunner(),
        stormLibService: stormLib,
        superResolutionService: sr,
      );
      final archive = p.join(outputDir.path, 'en.mpq');
      await builder.build(inputDir.path, outputDir.path).last;
      final original = stormLib.archives[archive]!.values.first;
      final hash = sha256.convert(original);
      final length = decodePcm16Mono(original)!.samples.length * 4;
      final expected = <SrEngine, Uint8List>{};
      for (final engine in SrEngine.values) {
        final samples = Float32List(length)
          ..first = engine == SrEngine.voiceFixer ? 0.5 : -0.5;
        final audio = expected[engine] = encodePcm16Mono(samples, 44100);
        final file = File(p.join(cacheDir.path, engine.modelId, '$hash.wav'));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(audio);
      }

      for (final engine in [
        SrEngine.voiceFixer,
        SrEngine.flashSr,
        SrEngine.voiceFixer,
      ]) {
        sr.engine = engine;
        final previous = stormLib.archives[archive];
        final progress = await builder
            .build(
              inputDir.path,
              outputDir.path,
              superResolution: SuperResolutionMode.local,
            )
            .last;
        expect(progress.stepKey, BuildStepKey.complete);
        expect(
          progress.logs.join('\n'),
          contains(
            '[${engine.modelId}]: 0 converted, 3 from cache, 0 unchanged',
          ),
        );
        final files = stormLib.archives[archive]!;
        expect(identical(files, previous), isFalse);
        expect(files.keys, unorderedEquals(syntheticMappedEntries.values));
        for (final audio in files.values) {
          expect(audio, orderedEquals(expected[engine]!));
        }
      }
    });

    test('Colab round trip: export, import the result, build', () async {
      final exported = await service
          .exportForColab(inputDir.path, outputDir.path, appVersion: '9.9.9')
          .last;
      expect(exported.error, isNull);
      expect(stormLib.archives, isEmpty);

      // Stand in for the notebook: answer every exported voice with 44.1kHz.
      final input = ZipDecoder().decodeBytes(
        File(p.join(outputDir.path, ColabExchange.inputZipName))
            .readAsBytesSync(),
      );
      final manifest = jsonDecode(
        utf8.decode(input.findFile('manifest.json')!.content),
      );
      // The synthetic voices share one payload, so one file goes out.
      expect(manifest['files'], hasLength(1));
      final result = Archive()
        ..add(ArchiveFile.string('manifest.json', jsonEncode(manifest)));
      for (final f in input.files.where((f) => f.name.startsWith('wav/'))) {
        final samples = decodePcm16Mono(f.content)!.samples;
        result.add(
          ArchiveFile.bytes(
            f.name,
            encodePcm16Mono(Float32List(samples.length * 4), 44100),
          ),
        );
      }
      final resultPath = p.join(outputDir.path, 'sr_output.zip');
      File(resultPath).writeAsBytesSync(ZipEncoder().encodeBytes(result));
      final imported = await ColabExchange(
        cacheDir: cacheDir.path,
        modelId: SrEngine.voiceFixer.modelId,
      ).importResult(resultPath);
      expect(imported, 1);

      final progress = await service
          .build(
            inputDir.path,
            outputDir.path,
            superResolution: SuperResolutionMode.colab,
          )
          .last;
      expect(progress.error, isNull);
      final files = stormLib.archives[p.join(outputDir.path, 'en.mpq')]!;
      expect(files, hasLength(syntheticMappedEntries.length));
      for (final wav in files.values) {
        expect(decodePcm16Mono(wav)!.sampleRate, 44100);
      }
    });

    test('Colab mode keeps voices without a result at 11kHz', () async {
      final progress = await service
          .build(
            inputDir.path,
            outputDir.path,
            superResolution: SuperResolutionMode.colab,
          )
          .last;

      expect(progress.error, isNull);
      expect(progress.logs.join('\n'), contains('no Colab result'));
      final files = stormLib.archives[p.join(outputDir.path, 'en.mpq')]!;
      for (final wav in files.values) {
        expect(decodePcm16Mono(wav)!.sampleRate, 11025);
      }
    });

    test('reports noStreamFiles for a folder without STREAM files', () async {
      final emptyDir = await Directory.systemTemp.createTemp('psx_empty_');
      addTearDown(() => emptyDir.delete(recursive: true));

      final progress = await service.build(emptyDir.path, outputDir.path).last;

      expect(progress.errorKey, BuildErrorKey.noStreamFiles);
      expect(stormLib.archives, isEmpty);
    });
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:psxvoice2mpq/models/build_progress.dart';
import 'package:psxvoice2mpq/services/mpq_builder_service.dart';
import 'package:psxvoice2mpq/services/process_runner.dart';
import 'package:psxvoice2mpq/services/settings_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/colab_exchange.dart';
import 'package:psxvoice2mpq/services/super_resolution/wav_io.dart';
import 'package:psxvoice2mpq/services/super_resolution/model_downloader.dart';
import 'package:psxvoice2mpq/services/super_resolution/sr_engine.dart';
import 'package:psxvoice2mpq/services/super_resolution/super_resolution_service.dart';
import 'package:psxvoice2mpq/viewmodels/home_viewmodel.dart';

class _TestModels extends SuperResolutionService {
  @override
  final String modelsDir;

  _TestModels(Directory dir)
    : modelsDir = p.join(dir.path, 'models'),
      super(cacheDir: p.join(dir.path, 'cache'));
}

/// Local super-resolution with VoiceFixer turned on, without touching the
/// real settings file.
class _Settings extends SettingsService {
  @override
  Future<({bool enabled, SrEngine engine})> getSuperResolution() async =>
      (enabled: true, engine: SrEngine.voiceFixer);

  @override
  Future<bool> getSuperResolutionOnColab() async => false;

  @override
  Future<void> setSuperResolution({
    required bool enabled,
    required SrEngine engine,
  }) async {}
}

/// Records the mode of each build and finishes at once.
class _Builder extends MpqBuilderService {
  final modes = <SuperResolutionMode>[];

  /// Runs as the Colab export, before it finishes.
  Future<void> Function(String outputPath)? onExport;

  @override
  Stream<BuildProgress> exportForColab(
    String ps1AssetsPath,
    String outputPath, {
    required String appVersion,
  }) async* {
    await onExport?.call(outputPath);
    yield BuildProgress(currentStep: '', isComplete: true, logs: ['export']);
  }

  _Builder() : super(processRunner: ProcessRunner());

  @override
  Stream<BuildProgress> build(
    String ps1AssetsPath,
    String outputPath, {
    SuperResolutionMode superResolution = SuperResolutionMode.off,
  }) async* {
    modes.add(superResolution);
    yield BuildProgress(
      currentStep: '',
      isComplete: true,
      percentage: 1,
      logs: ['build ${modes.length}'],
    );
  }
}

void main() {
  late Directory dir;
  late HttpServer server;
  late Completer<void> release;
  late bool stall;
  late _Builder builder;
  late SuperResolutionService sr;
  late ProviderContainer container;

  // Real file names, so the service sees the model as installed afterwards.
  final data = Uint8List.fromList(List.generate(4000, (i) => i % 251));
  final names = SrEngine.voiceFixer.files.map((f) => f.name).toList();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vm_download_');
    release = Completer();
    stall = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final name = p.basename(request.uri.path);
      if (name == 'missing') {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        // With [stall], the response stops half-way until [release].
        request.response
          ..bufferOutput = false
          ..contentLength = data.length
          ..add(data.sublist(0, data.length ~/ 2));
        await request.response.flush();
        if (stall) await release.future;
        request.response.add(data.sublist(data.length ~/ 2));
      }
      await request.response.close();
    });

    builder = _Builder();
    sr = _TestModels(dir);
    container = ProviderContainer(
      overrides: [
        homeViewModelProvider.overrideWith(
          () => HomeViewModel(
            builder,
            _Settings(),
            sr,
            newDownloader: (engine, modelDir) => ModelDownloader(
              modelDir,
              baseUrl: 'http://${server.address.host}:${server.port}',
              files: [
                for (final name in names)
                  ModelFile(name, data.length, sha256.convert(data).toString()),
              ],
            ),
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    if (!release.isCompleted) release.complete();
    container.dispose();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  HomeViewModel vm() => container.read(homeViewModelProvider.notifier);
  HomeState state() => container.read(homeViewModelProvider);

  Future<void> ready() async {
    container.listen(homeViewModelProvider, (_, _) {});
    // Let the settings load.
    await pumpEventQueue();
    vm()
      ..setAssetsPath(dir.path)
      ..setOutputPath(dir.path);
    expect(state().superResolutionActive, isTrue);
    expect(sr.isModelInstalled, isFalse);
  }

  /// With [receiving], also waits for the first data.
  Future<void> untilDownloading({bool receiving = false}) async {
    while (!state().isDownloadingModel ||
        (receiving && state().progress!.percentage == 0)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> untilStopped() async {
    while (state().isBuilding) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test(
    'a missing model is downloaded as the first step of the build',
    () async {
      await ready();
      await vm().startBuild();
      await untilStopped();
      expect(sr.isModelInstalled, isTrue);
      expect(state().superResolutionAvailable, isTrue);
      expect(builder.modes, [SuperResolutionMode.local]);
      expect(state().status, BuildStatus.completed);
      expect(state().progress!.logs.first, startsWith('Downloading the'));
    },
  );

  test(
    'deleting one model keeps cache and other models, then downloads again',
    () async {
      await ready();
      await vm().startBuild();
      await untilStopped();
      final other = File(
        p.join(sr.modelsDir, SrEngine.flashSr.modelId, 'mlx', 'lib.dylib'),
      );
      final cached = File(p.join(sr.cacheDir, 'voice.wav'));
      await other.create(recursive: true);
      await cached.create(recursive: true);
      await vm().deleteModel(SrEngine.voiceFixer);
      expect(state().superResolutionAvailable, isFalse);
      expect(state().superResolutionActive, isTrue);
      expect(vm().hasModelFiles(SrEngine.voiceFixer), isFalse);
      expect(await other.exists(), isTrue);
      expect(await cached.exists(), isTrue);
      await vm().startBuild();
      await untilStopped();
      expect(state().superResolutionAvailable, isTrue);
      await vm().deleteModel(SrEngine.flashSr);
      expect(await other.exists(), isFalse);
      expect(state().superResolutionAvailable, isTrue);
    },
  );

  test('building without super-resolution stops the download', () async {
    await ready();
    stall = true;
    final build = vm().startBuild();
    await expectLater(vm().deleteModel(SrEngine.voiceFixer), throwsStateError);
    // Before any data arrives: the request itself must stop.
    await untilDownloading();
    vm().buildWithoutSuperResolution();
    await build;
    await untilStopped();
    expect(builder.modes, [SuperResolutionMode.off]);
    expect(sr.isModelInstalled, isFalse);
    expect(state().status, BuildStatus.completed);
    // The setting itself stays on.
    expect(state().useSuperResolution, isTrue);
  });

  test('cancelling during the download stops the build', () async {
    await ready();
    stall = true;
    final build = vm().startBuild();
    await untilDownloading(receiving: true);
    vm().cancelBuild();
    await build;
    expect(builder.modes, isEmpty);
    expect(state().status, BuildStatus.idle);
    expect(state().progress!.stepKey, BuildStepKey.cancelled);
    // The partial file is kept for the next build.
    expect(
      File(p.join(sr.modelDir, '${names.first}.part')).existsSync(),
      isTrue,
    );
  });

  test('a failed download fails the build with the cause', () async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        homeViewModelProvider.overrideWith(
          () => HomeViewModel(
            builder,
            _Settings(),
            sr,
            newDownloader: (engine, modelDir) => ModelDownloader(
              modelDir,
              baseUrl: 'http://${server.address.host}:${server.port}',
              files: const [ModelFile('missing', 1, '00')],
            ),
          ),
        ),
      ],
    );
    await ready();
    await vm().startBuild();
    expect(builder.modes, isEmpty);
    expect(state().status, BuildStatus.error);
    expect(state().progress!.errorKey, BuildErrorKey.modelDownloadFailed);
    expect(state().progress!.error, contains('404'));
  });

  test('a build does not carry the logs of the previous build', () async {
    await ready();
    await vm().startBuild();
    await untilStopped();
    await vm().startBuild();
    await untilStopped();
    expect(state().progress!.logs, ['build 2']);
  });

  test('a cancelled build does not mark the next run cancelled', () async {
    await ready();
    stall = true;
    final build = vm().startBuild();
    await untilDownloading();
    vm().cancelBuild();
    await build;
    expect(state().progress!.stepKey, BuildStepKey.cancelled);

    vm().setUseSuperResolution(false);
    await vm().startBuild();
    await untilStopped();
    expect(state().status, BuildStatus.completed);
  });

  test('the Colab export reports how many voices it wrote', () async {
    PackageInfo.setMockInitialValues(
      appName: '',
      packageName: '',
      version: '1.0.0',
      buildNumber: '',
      buildSignature: '',
    );
    await ready();
    expect(await vm().exportForColab(), 0);

    builder.onExport = (out) async {
      final wav = File(p.join(dir.path, 'A.WAV'))
        ..writeAsBytesSync(
          encodePcm16Mono(Float32List.fromList([0.1, -0.1]), 11025),
        );
      await ColabExchange(
        cacheDir: sr.cacheDir,
        modelId: sr.engine.modelId,
      ).writeInput([wav.path], p.join(out, 'sr_input.zip'), appVersion: '1');
    };
    expect(await vm().exportForColab(), 1);
    expect(state().colabInput!.total, 1);
  });

  test(
    'resumes a Colab ZIP with its imported progress and starts the final build',
    () async {
      await ready();
      await vm().setSuperResolutionOnColab(true);
      final exchange = ColabExchange(
        cacheDir: sr.cacheDir,
        modelId: sr.engine.modelId,
      );
      final voices = [
        encodePcm16Mono(Float32List.fromList([0.1, -0.1]), 11025),
        encodePcm16Mono(Float32List.fromList([0.2, -0.2]), 11025),
      ];
      final zip = p.join(dir.path, ColabExchange.inputZipName);
      await exchange.writeInput(
        [
          for (final (i, bytes) in voices.indexed)
            (File(p.join(dir.path, '$i.WAV'))..writeAsBytesSync(bytes)).path,
        ],
        zip,
        appVersion: '1',
        assetsPath: dir.path,
      );
      File(p.join(sr.cacheDir, '${sha256.convert(voices.first)}.wav'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(encodePcm16Mono(Float32List(8), 44100));

      vm().setAssetsPath(p.join(dir.path, 'other'));
      expect(await vm().resumeColab(), isFalse);
      vm().setAssetsPath(dir.path);
      expect(await vm().resumeColab(), isTrue);
      expect(state().progress!.stepKey, BuildStepKey.waitingForColab);
      expect(state().progress!.percentage, closeTo(0.5, 1e-9));
      expect(state().progress!.processedFiles, 1);

      final build = vm().startBuild();
      expect(state().progress!.percentage, 0.95);
      await build;
      await untilStopped();
      expect(builder.modes, [SuperResolutionMode.colab]);
      expect(state().progress!.percentage, 1);
    },
  );
}

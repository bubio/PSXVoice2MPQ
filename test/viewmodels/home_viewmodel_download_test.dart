import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/models/build_progress.dart';
import 'package:psxvoice2mpq/services/mpq_builder_service.dart';
import 'package:psxvoice2mpq/services/process_runner.dart';
import 'package:psxvoice2mpq/services/settings_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/model_downloader.dart';
import 'package:psxvoice2mpq/services/super_resolution/sr_engine.dart';
import 'package:psxvoice2mpq/services/super_resolution/super_resolution_service.dart';
import 'package:psxvoice2mpq/viewmodels/home_viewmodel.dart';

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
    sr = SuperResolutionService(
      modelDir: p.join(dir.path, 'models'),
      cacheDir: p.join(dir.path, 'cache'),
    );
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

  test('building without super-resolution stops the download', () async {
    await ready();
    stall = true;
    final build = vm().startBuild();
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
}

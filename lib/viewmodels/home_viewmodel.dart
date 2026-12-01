import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../core/constants/path_constants.dart';
import '../core/di/service_locator.dart';
import '../models/build_progress.dart';
import '../services/mpq_builder_service.dart';
import '../services/settings_service.dart';
import '../services/super_resolution/colab_exchange.dart';
import '../services/super_resolution/model_downloader.dart';
import '../services/super_resolution/sr_engine.dart';
import '../services/super_resolution/super_resolution_service.dart';

/// Build status enum
enum BuildStatus { idle, building, completed, error }

/// Home screen state
class HomeState {
  final String assetsPath;
  final String outputPath;
  final BuildStatus status;
  final BuildProgress? progress;
  final Locale? locale;

  /// Whether the user turned super-resolution on.
  final bool useSuperResolution;

  /// The selected super-resolution engine.
  final SrEngine superResolutionEngine;

  /// Whether the model of [superResolutionEngine] is installed. A missing
  /// model is downloaded at the start of the build.
  final bool superResolutionAvailable;

  /// Whether super-resolution runs on Google Colab (results are imported
  /// into the cache) instead of in the app.
  final bool superResolutionOnColab;

  /// The `sr_input.zip` in the output folder, if one was exported.
  final ColabInputStatus? colabInput;

  /// A notebook result (`sr_output*.zip`) newer than [colabInput] that has
  /// not been imported yet.
  final String? colabResultPath;

  const HomeState({
    required this.assetsPath,
    required this.outputPath,
    required this.status,
    this.progress,
    this.locale,
    this.useSuperResolution = false,
    this.superResolutionEngine = SrEngine.voiceFixer,
    this.superResolutionAvailable = false,
    this.superResolutionOnColab = false,
    this.colabInput,
    this.colabResultPath,
  });

  factory HomeState.initial() {
    return HomeState(
      assetsPath: '',
      outputPath: PathConstants.getDefaultOutputPath() ?? '',
      status: BuildStatus.idle,
    );
  }

  bool get canBuild =>
      assetsPath.isNotEmpty &&
      outputPath.isNotEmpty &&
      status != BuildStatus.building;

  bool get isBuilding => status == BuildStatus.building;

  /// Whether the next build runs super-resolution (downloading the model
  /// first if it is missing).
  bool get superResolutionActive =>
      useSuperResolution &&
      (superResolutionOnColab || superResolutionEngine.runsLocally);

  /// Whether the build is downloading the model.
  bool get isDownloadingModel =>
      isBuilding && progress?.stepKey == BuildStepKey.downloadingModel;

  SuperResolutionMode get superResolutionMode => !superResolutionActive
      ? SuperResolutionMode.off
      : superResolutionOnColab
      ? SuperResolutionMode.colab
      : SuperResolutionMode.local;

  HomeState copyWith({
    String? assetsPath,
    String? outputPath,
    BuildStatus? status,
    BuildProgress? progress,
    Locale? locale,
    bool? useSuperResolution,
    SrEngine? superResolutionEngine,
    bool? superResolutionAvailable,
    bool? superResolutionOnColab,
    bool clearProgress = false,
    (ColabInputStatus?, String?)? colab,
  }) {
    return HomeState(
      assetsPath: assetsPath ?? this.assetsPath,
      outputPath: outputPath ?? this.outputPath,
      status: status ?? this.status,
      progress: clearProgress ? null : (progress ?? this.progress),
      locale: locale ?? this.locale,
      useSuperResolution: useSuperResolution ?? this.useSuperResolution,
      superResolutionEngine:
          superResolutionEngine ?? this.superResolutionEngine,
      superResolutionAvailable:
          superResolutionAvailable ?? this.superResolutionAvailable,
      superResolutionOnColab:
          superResolutionOnColab ?? this.superResolutionOnColab,
      colabInput: colab == null ? colabInput : colab.$1,
      colabResultPath: colab == null ? colabResultPath : colab.$2,
    );
  }
}

/// HomeViewModel using Riverpod Notifier
class HomeViewModel extends Notifier<HomeState> {
  final MpqBuilderService _builderService;
  final SettingsService _settingsService;
  final SuperResolutionService _superResolution;
  StreamSubscription<BuildProgress>? _buildSubscription;

  /// The model download that runs at the start of a build.
  ModelDownloader? _modelDownloader;

  /// What [cancelBuild] or [buildWithoutSuperResolution] asked for.
  _Stop? _stop;

  /// Result zips already imported, so they are not offered again.
  final _importedResults = <String>{};

  /// Creates the downloader for an engine's model (replaced in tests).
  final ModelDownloader Function(SrEngine engine, String modelDir)
  _newDownloader;

  HomeViewModel(
    this._builderService,
    this._settingsService,
    this._superResolution, {
    @visibleForTesting
    ModelDownloader Function(SrEngine engine, String modelDir)? newDownloader,
  }) : _newDownloader = newDownloader ?? _releaseDownloader;

  static ModelDownloader _releaseDownloader(SrEngine engine, String modelDir) =>
      ModelDownloader(
        modelDir,
        baseUrl: engine.releaseUrl,
        files: engine.files,
      );

  @override
  HomeState build() {
    ref.onDispose(_dispose);
    _initSuperResolution();
    return HomeState.initial();
  }

  Future<void> _initSuperResolution() async {
    final (:enabled, :engine) = await _settingsService.getSuperResolution();
    final onColab = await _settingsService.getSuperResolutionOnColab();
    _superResolution.engine = engine;
    state = state.copyWith(
      useSuperResolution: enabled,
      superResolutionEngine: engine,
      superResolutionOnColab: onColab,
      superResolutionAvailable: _superResolution.isModelInstalled,
    );
    await refreshColabStatus();
  }

  /// Re-reads the exported `sr_input.zip` and looks for a notebook result in
  /// the Downloads and output folders.
  Future<void> refreshColabStatus() async {
    final output = state.outputPath;
    final exchange = _colabExchange();
    final input = output.isEmpty
        ? null
        : await exchange.inspectInput(
            p.join(output, ColabExchange.inputZipName),
          );
    String? result;
    if (input != null && !input.complete) {
      result = ColabExchange.findOutput([
        ?ColabExchange.downloadsDir(),
        output,
      ], after: input.modified);
      if (_importedResults.contains(result)) result = null;
    }
    if (output == state.outputPath) {
      state = state.copyWith(colab: (input, result));
    }
  }

  Future<void> setUseSuperResolution(bool value) async {
    state = state.copyWith(useSuperResolution: value);
    await _saveSuperResolution();
  }

  /// Selects the engine; its model and cache are separate from the others.
  Future<void> setSuperResolutionEngine(SrEngine engine) async {
    if (state.isBuilding) return;
    _superResolution.engine = engine;
    state = state.copyWith(
      superResolutionEngine: engine,
      superResolutionAvailable: _superResolution.isModelInstalled,
    );
    await _saveSuperResolution();
    // FlashSR without a supported GPU can only run on Colab.
    if (!engine.runsLocally && !state.superResolutionOnColab) {
      await setSuperResolutionOnColab(true);
    }
    await refreshColabStatus();
  }

  Future<void> _saveSuperResolution() => _settingsService.setSuperResolution(
    enabled: state.useSuperResolution,
    engine: state.superResolutionEngine,
  );

  ColabExchange _colabExchange() => ColabExchange(
    cacheDir: _superResolution.cacheDir,
    modelId: _superResolution.engine.modelId,
  );

  Future<void> setSuperResolutionOnColab(bool value) async {
    state = state.copyWith(superResolutionOnColab: value);
    await _settingsService.setSuperResolutionOnColab(value);
  }

  /// Writes the voices that still need super-resolution to `sr_input.zip`
  /// in the output folder, for the Colab notebook.
  Future<void> exportForColab() async {
    if (!state.canBuild) return;
    final info = await PackageInfo.fromPlatform();
    _listenToBuild(
      _builderService.exportForColab(
        state.assetsPath,
        state.outputPath,
        appVersion: info.version,
      ),
    );
  }

  /// Copies the results in the notebook's `sr_output.zip` into the cache and
  /// starts a build that uses them. Returns the number of files imported.
  Future<int> importColabResultAndBuild(String zipPath) async {
    final count = await _colabExchange().importResult(zipPath);
    _importedResults.add(zipPath);
    await refreshColabStatus();
    await startBuild();
    return count;
  }

  void setAssetsPath(String path) {
    state = state.copyWith(assetsPath: path);
  }

  void setOutputPath(String path) {
    state = state.copyWith(outputPath: path);
    refreshColabStatus();
  }

  void setLocale(Locale? locale) {
    state = state.copyWith(locale: locale);
  }

  /// Builds the MPQs. When the model of the local engine is missing, it is
  /// downloaded first, as the first step of the build.
  Future<void> startBuild() async {
    if (!state.canBuild) return;
    _stop = null;
    var mode = state.superResolutionMode;
    var downloadLogs = const <String>[];
    if (mode == SuperResolutionMode.local &&
        !_superResolution.isModelInstalled) {
      final downloaded = await _downloadModel();
      if (downloaded == null) return;
      if (!downloaded) mode = SuperResolutionMode.off;
      downloadLogs = state.progress!.logs;
    }
    _listenToBuild(
      _builderService.build(
        state.assetsPath,
        state.outputPath,
        superResolution: mode,
      ),
      logs: downloadLogs,
    );
  }

  /// Downloads the model of the selected engine. Returns true when it is
  /// installed, false when the user chose to build without it, or null when
  /// the build stopped (cancelled, or the download failed).
  Future<bool?> _downloadModel() async {
    final engine = _superResolution.engine;
    final downloader = _modelDownloader = _newDownloader(
      engine,
      _superResolution.modelDir,
    );
    final total = downloader.totalBytes;
    var progress =
        BuildProgress(
          currentStep: '',
          stepKey: BuildStepKey.downloadingModel,
          streamName: engine.displayName,
          currentFile: _downloadSize(0, total),
        ).addLog(
          'Downloading the ${engine.displayName} model from ${engine.releaseUrl}',
        );
    state = state.copyWith(status: BuildStatus.building, progress: progress);
    try {
      await downloader.download(
        onProgress: (v) => state = state.copyWith(
          progress: progress = progress.copyWith(
            percentage: v,
            currentFile: _downloadSize((v * total).round(), total),
          ),
        ),
      );
      state = state.copyWith(
        superResolutionAvailable: _superResolution.isModelInstalled,
        progress: progress = progress.addLog('Model installed.'),
      );
      return true;
    } on ModelDownloadCancelled {
      if (!ref.mounted) return null;
      if (_stop == _Stop.skipSuperResolution) {
        state = state.copyWith(
          progress: progress.addLog(
            'Model download stopped. Building without super-resolution.',
          ),
        );
        return false;
      }
      _finishCancelled(progress);
      return null;
    } catch (e) {
      if (!ref.mounted) return null;
      state = state.copyWith(
        status: BuildStatus.error,
        progress: progress
            .addLog('Model download failed: $e')
            .copyWith(
              errorKey: BuildErrorKey.modelDownloadFailed,
              error: e.toString(),
              isComplete: true,
            ),
      );
      return null;
    } finally {
      _modelDownloader = null;
    }
  }

  static String _downloadSize(int done, int total) =>
      '${(done / 1e9).toStringAsFixed(2)} / ${(total / 1e9).toStringAsFixed(2)} GB';

  /// Stops the build. A partial model download is kept and resumed by the
  /// next build.
  void cancelBuild() {
    if (!state.isBuilding) return;
    _stop = _Stop.cancel;
    _modelDownloader?.cancel();
    _builderService.cancel();
  }

  /// Stops the model download and builds without super-resolution. Does
  /// nothing once the download has finished.
  void buildWithoutSuperResolution() {
    final downloader = _modelDownloader;
    if (downloader == null) return;
    _stop = _Stop.skipSuperResolution;
    downloader.cancel();
  }

  void _finishCancelled(BuildProgress progress) {
    state = state.copyWith(
      status: BuildStatus.idle,
      progress: progress
          .addLog('Build cancelled.')
          .copyWith(stepKey: BuildStepKey.cancelled, isComplete: true),
    );
  }

  void _listenToBuild(
    Stream<BuildProgress> stream, {
    List<String> logs = const [],
  }) {
    _stop = null;
    state = state.copyWith(
      status: BuildStatus.building,
      progress: BuildProgress(
        currentStep: '',
        stepKey: BuildStepKey.initializing,
        logs: logs,
      ),
    );

    _buildSubscription?.cancel();
    _buildSubscription = stream.listen(
      (progress) {
        state = state.copyWith(
          progress: logs.isEmpty
              ? progress
              : progress.copyWith(logs: [...logs, ...progress.logs]),
        );
      },
      onDone: () {
        final currentProgress = state.progress;
        if (_stop == _Stop.cancel && currentProgress != null) {
          state = state.copyWith(
            status: BuildStatus.idle,
            progress: currentProgress.copyWith(
              stepKey: BuildStepKey.cancelled,
              isComplete: true,
            ),
          );
          return;
        }
        final hasError =
            currentProgress?.error != null || currentProgress?.errorKey != null;
        state = state.copyWith(
          status: hasError ? BuildStatus.error : BuildStatus.completed,
        );
        refreshColabStatus();
      },
      onError: (error) {
        state = state.copyWith(
          status: BuildStatus.error,
          progress: state.progress?.copyWith(
            error: error.toString(),
            isComplete: true,
          ),
        );
      },
    );
  }

  void reset() {
    _buildSubscription?.cancel();
    _builderService.cancel();
    _modelDownloader?.cancel();
    state = state.copyWith(status: BuildStatus.idle, clearProgress: true);
  }

  void _dispose() {
    _buildSubscription?.cancel();
    _builderService.cancel();
    _modelDownloader?.cancel();
  }
}

enum _Stop { cancel, skipSuperResolution }

/// Provider for HomeViewModel
final homeViewModelProvider = NotifierProvider<HomeViewModel, HomeState>(
  () => HomeViewModel(
    getIt<MpqBuilderService>(),
    getIt<SettingsService>(),
    getIt<SuperResolutionService>(),
  ),
);

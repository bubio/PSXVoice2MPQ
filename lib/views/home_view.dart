import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../models/build_state.dart';
import '../services/super_resolution/colab_exchange.dart';
import '../viewmodels/home_viewmodel.dart';
import '../widgets/colab_wizard_dialog.dart';
import '../widgets/diablo_button.dart';
import '../widgets/error_dialog.dart';
import '../widgets/folder_selector.dart';
import '../widgets/progress_indicator.dart';
import '../widgets/settings_dialog.dart';

class HomeView extends ConsumerStatefulWidget {
  final Locale? currentLocale;
  final ValueChanged<Locale?> onLocaleChanged;

  const HomeView({
    super.key,
    required this.currentLocale,
    required this.onLocaleChanged,
  });

  @override
  ConsumerState<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<HomeView> {
  late final TextEditingController _assetsPathController;
  late final TextEditingController _outputPathController;
  late final AppLifecycleListener _lifecycle;
  bool _startingColab = false;

  @override
  void initState() {
    super.initState();
    final state = ref.read(homeViewModelProvider);
    _assetsPathController = TextEditingController(text: state.assetsPath);
    _outputPathController = TextEditingController(text: state.outputPath);

    // Sync text controllers with ViewModel
    _assetsPathController.addListener(_onAssetsPathChanged);
    _outputPathController.addListener(_onOutputPathChanged);

    // Coming back from the browser: look for the downloaded Colab result.
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          ref.read(homeViewModelProvider.notifier).refreshColabStatus(),
    );
  }

  String _getLocalizedError(AppLocalizations l10n, BuildErrorKey errorKey) {
    switch (errorKey) {
      case BuildErrorKey.smpqNotFound:
        return l10n.errorSmpqNotFound;
      case BuildErrorKey.noStreamFiles:
        return l10n.errorNoStreamFiles;
      case BuildErrorKey.outputDirectoryNotFound:
        return l10n.errorOutputDirectoryNotFound;
      case BuildErrorKey.modelDownloadFailed:
        return l10n.modelDownloadFailed;
      case BuildErrorKey.unknown:
        return l10n.buildFailed;
    }
  }

  void _showErrorDialog(String title, String errorMessage) {
    showErrorDialog(context, title, errorMessage);
  }

  void _onAssetsPathChanged() {
    ref
        .read(homeViewModelProvider.notifier)
        .setAssetsPath(_assetsPathController.text);
  }

  void _onOutputPathChanged() {
    ref
        .read(homeViewModelProvider.notifier)
        .setOutputPath(_outputPathController.text);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _assetsPathController.removeListener(_onAssetsPathChanged);
    _outputPathController.removeListener(_onOutputPathChanged);
    _assetsPathController.dispose();
    _outputPathController.dispose();
    super.dispose();
  }

  /// Opens the native folder picker; shows an error dialog if it fails
  Future<String?> _pickDirectory(String dialogTitle) async {
    try {
      return await FilePicker.getDirectoryPath(dialogTitle: dialogTitle);
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        _showErrorDialog(l10n.errorFilePicker, e.toString());
      }
      return null;
    }
  }

  Future<void> _selectAssetsFolder() async {
    final l10n = AppLocalizations.of(context)!;
    final result = await _pickDirectory(l10n.selectInputFolder);
    if (result != null) {
      _assetsPathController.text = result;
    }
  }

  Future<void> _selectOutputFolder() async {
    final l10n = AppLocalizations.of(context)!;
    final result = await _pickDirectory(l10n.selectOutputFolder);
    if (result != null) {
      _outputPathController.text = result;
    }
  }

  Future<String?> _pickColabResult() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final result = await FilePicker.pickFiles(
        dialogTitle: l10n.colabStep3Title,
        initialDirectory: ColabExchange.downloadsDir(),
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      return result.isEmpty ? null : result.single.path;
    } catch (e) {
      _showErrorDialog(l10n.errorFilePicker, e.toString());
      return null;
    }
  }

  /// Resumes an existing export or prepares a new one. Only a new export
  /// opens the notebook automatically.
  Future<void> _startColab() async {
    if (_startingColab) return;
    _startingColab = true;
    final notifier = ref.read(homeViewModelProvider.notifier);
    try {
      final resume = await notifier.resumeColab();
      if (!mounted) return;
      if (!resume) {
        final count = await notifier.exportForColab();
        if (count == null || !mounted) return;
        if (count == 0) {
          await notifier.startBuild();
          return;
        }
        unawaited(_openColabNotebook());
      }
      await _openColabWizard();
    } finally {
      _startingColab = false;
    }
  }

  Future<void> _openColabWizard() async {
    final l10n = AppLocalizations.of(context)!;
    final count = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ColabWizardDialog(
        onOpenColab: _openColabNotebook,
        onOpenFolder: (dir) => launchUrl(Uri.directory(dir)),
        pickResultZip: _pickColabResult,
      ),
    );
    if (count != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.colabImportDone(count))));
    }
  }

  Future<void> _openColabNotebook() async {
    const url = ColabExchange.notebookUrl;
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (error) {
      debugPrint('Colab launch failed: $error');
    }
    if (mounted) {
      _showErrorDialog(AppLocalizations.of(context)!.openColab, url);
    }
  }

  void _openSettings() {
    final currentKey = SettingsDialog.getLocaleKey(widget.currentLocale);
    showDialog(
      context: context,
      builder: (context) => SettingsDialog(
        currentLocaleKey: currentKey,
        onLocaleChanged: (key) {
          widget.onLocaleChanged(SettingsDialog.parseLocaleKey(key));
        },
      ),
    );
  }

  void _startBuild() {
    ref.read(homeViewModelProvider.notifier).startBuild();
  }

  /// Cancels the build. During the model download, asks first whether to
  /// build without super-resolution instead.
  Future<void> _cancelBuild() async {
    final notifier = ref.read(homeViewModelProvider.notifier);
    if (!ref.read(homeViewModelProvider).isDownloadingModel) {
      notifier.cancelBuild();
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final choice = await showDialog<_DownloadCancel>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.modelDownloadCancelTitle),
        content: Text(l10n.modelDownloadCancelMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.continueModelDownload),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_DownloadCancel.stop),
            child: Text(l10n.stopBuild),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(_DownloadCancel.withoutModel),
            child: Text(l10n.buildWithoutSuperResolution),
          ),
        ],
      ),
    );
    switch (choice) {
      case _DownloadCancel.stop:
        notifier.cancelBuild();
      case _DownloadCancel.withoutModel:
        notifier.buildWithoutSuperResolution();
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(homeViewModelProvider);

    // Listen for error state changes and show alert
    ref.listen<HomeState>(homeViewModelProvider, (previous, next) {
      if (next.status == BuildStatus.error &&
          previous?.status != BuildStatus.error) {
        final progress = next.progress;
        if (progress != null) {
          String errorMessage;
          if (progress.errorKey != null) {
            errorMessage = _getLocalizedError(l10n, progress.errorKey!);
            if (progress.error case final cause?) {
              errorMessage += '\n\n$cause';
            }
          } else {
            errorMessage = progress.error ?? l10n.buildFailed;
          }
          _showErrorDialog(l10n.buildFailed, errorMessage);
        }
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/images/appbar_background.png'),
              fit: BoxFit.cover,
            ),
          ),
        ),
        actions: [
          if (state.useSuperResolution && state.superResolutionOnColab)
            IconButton(
              key: const Key('openColabShortcut'),
              icon: const Icon(Icons.open_in_new),
              tooltip: l10n.openColab,
              onPressed: _openColabNotebook,
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: l10n.settings,
            onPressed: _openSettings,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FolderSelector(
              label: l10n.inputFolder,
              hint: l10n.inputFolderHint,
              controller: _assetsPathController,
              onBrowse: state.isBuilding ? null : _selectAssetsFolder,
              enabled: !state.isBuilding,
            ),
            const SizedBox(height: 12),
            FolderSelector(
              label: l10n.outputFolder,
              hint: l10n.outputFolderHint,
              controller: _outputPathController,
              onBrowse: state.isBuilding ? null : _selectOutputFolder,
              enabled: !state.isBuilding,
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: Listenable.merge([
                _assetsPathController,
                _outputPathController,
              ]),
              builder: (context, _) {
                final canBuild =
                    _assetsPathController.text.trim().isNotEmpty &&
                    _outputPathController.text.trim().isNotEmpty &&
                    !state.isBuilding;
                final colab =
                    state.useSuperResolution && state.superResolutionOnColab;
                // While building, the same button cancels the build.
                return DiabloButton(
                  key: Key(
                    state.isBuilding
                        ? 'cancelBuildButton'
                        : colab
                        ? 'colabStartButton'
                        : 'buildButton',
                  ),
                  onPressed: state.isBuilding
                      ? _cancelBuild
                      : !canBuild
                      ? null
                      : colab
                      ? _startColab
                      : _startBuild,
                  height: 40,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        state.isBuilding ? Icons.close : Icons.build,
                        size: 18,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        state.isBuilding
                            ? MaterialLocalizations.of(context)
                                  .cancelButtonLabel
                            : colab
                            ? l10n.colabStart
                            : l10n.buildMpq,
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            if (state.progress != null) ...[
              BuildProgressIndicator(progress: state.progress!),
              const SizedBox(height: 12),
              Expanded(
                child: LogViewer(
                  key: ValueKey(state.progress!.logs.length),
                  logs: state.progress!.logs,
                ),
              ),
            ] else if (state.useSuperResolution && state.superResolutionOnColab)
              const Spacer()
            else
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.archive_outlined,
                        size: 48,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l10n.clickBuildToStart,
                        style: TextStyle(color: theme.colorScheme.outline),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _DownloadCancel { stop, withoutModel }

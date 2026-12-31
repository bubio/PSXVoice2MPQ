import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/constants/stream_constants.dart';
import '../l10n/app_localizations.dart';
import '../services/super_resolution/sr_engine.dart';
import '../viewmodels/home_viewmodel.dart';

class SettingsDialog extends ConsumerStatefulWidget {
  final String currentLocaleKey;
  final ValueChanged<String> onLocaleChanged;

  const SettingsDialog({
    super.key,
    required this.currentLocaleKey,
    required this.onLocaleChanged,
  });

  static String getLocaleKey(Locale? locale) {
    if (locale == null) return 'system';
    if (locale.countryCode != null) {
      return '${locale.languageCode}_${locale.countryCode}';
    }
    return locale.languageCode;
  }

  static Locale? parseLocaleKey(String key) {
    if (key == 'system') return null;
    final parts = key.split('_');
    if (parts.length == 2) {
      return Locale(parts[0], parts[1]);
    }
    return Locale(parts[0]);
  }

  @override
  ConsumerState<SettingsDialog> createState() => _SettingsDialogState();
}

enum _CacheClearStatus { idle, clearing, cleared, failed }

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  late String _selectedLocaleKey;
  PackageInfo? _packageInfo;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _cacheMessageKey = GlobalKey();
  SrEngine? _deleting;
  SrEngine? _lastDeletion;
  bool _deleteFailed = false;
  _CacheClearStatus _cacheClearStatus = _CacheClearStatus.idle;

  @override
  void initState() {
    super.initState();
    _selectedLocaleKey = widget.currentLocaleKey;
    _loadPackageInfo();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPackageInfo() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _packageInfo = info;
      });
    }
  }

  Future<void> _deleteModel(SrEngine model) async {
    final l10n = AppLocalizations.of(context)!;
    final material = MaterialLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(l10n.deleteModel(model.displayName)),
        content: Text(l10n.deleteModelDescription),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(material.cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(material.deleteButtonTooltip),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _deleting = model;
      _lastDeletion = null;
    });
    var failed = false;
    try {
      await ref.read(homeViewModelProvider.notifier).deleteModel(model);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _deleting = null;
      _lastDeletion = model;
      _deleteFailed = failed;
    });
  }

  Future<void> _clearCache() async {
    if (_cacheClearStatus == _CacheClearStatus.clearing) return;
    setState(() => _cacheClearStatus = _CacheClearStatus.clearing);
    var result = _CacheClearStatus.cleared;
    try {
      await ref.read(homeViewModelProvider.notifier).clearWorkFiles();
    } catch (_) {
      result = _CacheClearStatus.failed;
    }
    if (!mounted) return;
    setState(() => _cacheClearStatus = result);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final messageContext = _cacheMessageKey.currentContext;
      if (messageContext != null) {
        Scrollable.ensureVisible(
          messageContext,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = ref.watch(homeViewModelProvider);
    final version = _packageInfo == null
        ? null
        : '${_packageInfo!.version} (${_packageInfo!.buildNumber})';

    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: colors.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.settings,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                thickness: 4,
                radius: const Radius.circular(4),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _audioSettings(l10n, state),
                      const Divider(height: 28),
                      _appSettings(l10n, state),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (version != null)
                          Text(
                            '${l10n.version} $version',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => showLicensePage(
                            context: context,
                            applicationName: l10n.appTitle,
                            applicationVersion: version,
                          ),
                          icon: const Icon(Icons.description_outlined),
                          label: Text(l10n.licenses),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      MaterialLocalizations.of(context).closeButtonLabel,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _audioSettings(AppLocalizations l10n, HomeState state) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final notifier = ref.read(homeViewModelProvider.notifier);
    final engine = state.superResolutionEngine;
    final canEdit = state.useSuperResolution && !state.isBuilding;
    final localDescription = engine == SrEngine.flashSr
        ? l10n.settingsBackendMlx
        : l10n.settingsBackendCpu;
    final backendHint = !engine.runsLocally
        ? l10n.flashSrLocalUnsupported
        : state.superResolutionOnColab
        ? l10n.superResolutionColabNote
        : !state.superResolutionAvailable
        ? l10n.settingsFirstBuildDownload
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: Text(
            l10n.superResolutionSection,
            style: theme.textTheme.titleMedium,
          ),
          subtitle: const Text('11 kHz → 44.1 kHz'),
          value: state.useSuperResolution,
          contentPadding: EdgeInsets.zero,
          onChanged: state.isBuilding ? null : notifier.setUseSuperResolution,
        ),
        const SizedBox(height: 8),
        Text(l10n.superResolutionEngine, style: theme.textTheme.labelLarge),
        const SizedBox(height: 7),
        RadioGroup<SrEngine>(
          groupValue: engine,
          onChanged: (value) {
            if (value != null) notifier.setSuperResolutionEngine(value);
          },
          child: _OptionLayout(
            children: [
              for (final option in SrEngine.values)
                _EngineOption(
                  engine: option,
                  selected: state.useSuperResolution && engine == option,
                  enabled: canEdit,
                ),
            ],
          ),
        ),
        if (state.useSuperResolution) ...[
          const SizedBox(height: 10),
          Text(l10n.superResolutionBackend, style: theme.textTheme.labelLarge),
          const SizedBox(height: 7),
          RadioGroup<bool>(
            groupValue: state.superResolutionOnColab,
            onChanged: (value) {
              if (value != null) notifier.setSuperResolutionOnColab(value);
            },
            child: _OptionLayout(
              children: [
                _SettingsOption<bool>(
                  value: false,
                  enabled: canEdit && engine.runsLocally,
                  selected: !state.superResolutionOnColab && engine.runsLocally,
                  title: l10n.backendLocal,
                  description:
                      '$localDescription\n${l10n.settingsBackendGpuRequired}',
                ),
                _SettingsOption<bool>(
                  value: true,
                  enabled: canEdit,
                  selected: state.superResolutionOnColab,
                  title: 'Google Colab',
                  description:
                      '${l10n.settingsBackendColab}\n'
                      '${l10n.settingsBackendAccountRequired}',
                ),
              ],
            ),
          ),
          if (backendHint != null) ...[
            const SizedBox(height: 8),
            Text(
              backendHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: !engine.runsLocally
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _appSettings(AppLocalizations l10n, HomeState state) {
    final notifier = ref.read(homeViewModelProvider.notifier);
    final models = SrEngine.values.where(notifier.hasModelFiles).toList();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clearing = _cacheClearStatus == _CacheClearStatus.clearing;
    final busy = clearing || state.isBuilding || _deleting != null;
    final message = switch (_cacheClearStatus) {
      _CacheClearStatus.cleared => l10n.cacheCleared,
      _CacheClearStatus.failed => l10n.cacheClearFailed,
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.settingsStorage, style: theme.textTheme.titleMedium),
        const SizedBox(height: 3),
        Text(
          l10n.settingsCacheDescription,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: busy ? null : _clearCache,
            icon: clearing
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline),
            label: Text(l10n.clearCache),
          ),
        ),
        if (message != null) ...[
          const SizedBox(height: 4),
          Semantics(
            key: _cacheMessageKey,
            liveRegion: true,
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: _cacheClearStatus == _CacheClearStatus.failed
                    ? colors.error
                    : colors.onSurface,
              ),
            ),
          ),
        ],
        const Divider(height: 28),
        Text(l10n.downloadedModels, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (models.isNotEmpty)
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final model in models)
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _deleteModel(model),
                  icon: _deleting == model
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline),
                  label: Text(l10n.deleteModel(model.displayName)),
                ),
            ],
          )
        else if (_lastDeletion == null)
          Text(l10n.noDownloadedModels, style: theme.textTheme.bodySmall),
        if (_lastDeletion case final model?)
          Semantics(
            liveRegion: true,
            child: Text(
              _deleteFailed
                  ? l10n.modelDeleteFailed(model.displayName)
                  : l10n.modelDeleted(model.displayName),
              style: theme.textTheme.bodySmall?.copyWith(
                color: _deleteFailed ? colors.error : colors.onSurface,
              ),
            ),
          ),
        const Divider(height: 28),
        Text(l10n.settingsApp, style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _selectedLocaleKey,
          isExpanded: true,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: l10n.language,
            isDense: true,
          ),
          onChanged: (key) {
            if (key == null) return;
            setState(() => _selectedLocaleKey = key);
            widget.onLocaleChanged(key);
          },
          items: [
            for (final entry in StreamConstants.languageDisplayNames.entries)
              DropdownMenuItem<String>(
                value: entry.key,
                child: Text(entry.value),
              ),
          ],
        ),
      ],
    );
  }
}

class _EngineOption extends StatelessWidget {
  const _EngineOption({
    required this.engine,
    required this.selected,
    required this.enabled,
  });

  final SrEngine engine;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final flashSr = engine == SrEngine.flashSr;

    return _SettingsOption<SrEngine>(
      value: engine,
      enabled: enabled,
      selected: selected,
      title: engine.displayName,
      description: flashSr
          ? l10n.settingsQualityPriority
          : l10n.settingsSpeedPriority,
      details: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 12,
        children: [
          Expanded(
            flex: 5,
            child: _metric(
              theme,
              label: l10n.settingsProcessingLoad,
              value: flashSr
                  ? l10n.settingsFlashSrLoad
                  : l10n.settingsVoiceFixerLoad,
            ),
          ),
          Expanded(
            flex: 6,
            child: _metric(
              theme,
              label: l10n.settingsLocalModel,
              value: _formatSize(engine.downloadSize),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(
    ThemeData theme, {
    required String label,
    required String value,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _OptionLayout extends StatelessWidget {
  const _OptionLayout({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (constraints.maxWidth < 470 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: children,
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [for (final child in children) Expanded(child: child)],
          ),
        );
      },
    );
  }
}

class _SettingsOption<T> extends StatelessWidget {
  const _SettingsOption({
    required this.value,
    required this.enabled,
    required this.selected,
    required this.title,
    required this.description,
    this.details,
  });

  final T value;
  final bool enabled;
  final bool selected;
  final String title;
  final String description;
  final Widget? details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: selected ? colors.primary : colors.outlineVariant,
      ),
    );

    return Material(
      color: selected
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLow,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: RadioListTile<T>(
        value: value,
        enabled: enabled,
        selected: selected,
        shape: shape,
        titleAlignment: ListTileTitleAlignment.top,
        controlAffinity: ListTileControlAffinity.trailing,
        minVerticalPadding: details == null ? 6 : null,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 5, 4),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (details case final layout?) ...[
                const SizedBox(height: 9),
                layout,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _formatSize(int bytes) => bytes >= 1e9
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).round()} MB';

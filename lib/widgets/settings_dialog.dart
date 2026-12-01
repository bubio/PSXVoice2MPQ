import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/constants/path_constants.dart';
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

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  late String _selectedLocaleKey;
  PackageInfo? _packageInfo;
  final ScrollController _scrollController = ScrollController();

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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = ref.watch(homeViewModelProvider);
    final engine = state.superResolutionEngine;
    final local = !state.superResolutionOnColab;
    final unsupported = local && !engine.runsLocally;
    final modelMissing =
        local && engine.runsLocally && !state.superResolutionAvailable;

    return AlertDialog(
      title: Text(l10n.settings),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Scrollable content
            Flexible(
              child: Material(
                type: MaterialType.transparency,
                clipBehavior: Clip.hardEdge,
                child: Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.superResolutionSection,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.enableSuperResolution),
                          subtitle: Text(
                            unsupported
                                ? l10n.flashSrLocalUnsupported
                                : modelMissing
                                ? l10n.superResolutionModelDownloadNote(
                                    engine.displayName,
                                    _formatSize(engine.downloadSize),
                                  )
                                : !local
                                ? l10n.superResolutionColabNote
                                : engine == SrEngine.flashSr
                                ? l10n.flashSrNote
                                : l10n.superResolutionNote,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: unsupported
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.outline,
                            ),
                          ),
                          value: state.useSuperResolution,
                          onChanged: state.isBuilding
                              ? null
                              : (value) {
                                  ref
                                      .read(homeViewModelProvider.notifier)
                                      .setUseSuperResolution(value ?? false);
                                },
                        ),
                        if (state.useSuperResolution)
                          RadioGroup<SrEngine>(
                            groupValue: engine,
                            onChanged: (value) {
                              if (value == null) return;
                              ref
                                  .read(homeViewModelProvider.notifier)
                                  .setSuperResolutionEngine(value);
                            },
                            child: Row(
                              children: [
                                Text(
                                  l10n.superResolutionEngine,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                for (final e in SrEngine.values) ...[
                                  const SizedBox(width: 8),
                                  Radio<SrEngine>(
                                    value: e,
                                    enabled: !state.isBuilding,
                                  ),
                                  Text(e.displayName),
                                ],
                              ],
                            ),
                          ),
                        if (state.useSuperResolution)
                          RadioGroup<bool>(
                            groupValue: state.superResolutionOnColab,
                            onChanged: (value) {
                              ref
                                  .read(homeViewModelProvider.notifier)
                                  .setSuperResolutionOnColab(value ?? false);
                            },
                            child: Row(
                              children: [
                                Text(
                                  l10n.superResolutionBackend,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                const SizedBox(width: 8),
                                Radio<bool>(
                                  value: false,
                                  enabled:
                                      engine.runsLocally && !state.isBuilding,
                                ),
                                Text(l10n.backendLocal),
                                const SizedBox(width: 8),
                                Radio<bool>(
                                  value: true,
                                  enabled: !state.isBuilding,
                                ),
                                const Text('Google Colab'),
                              ],
                            ),
                          ),
                        // Cache section
                        TextButton.icon(
                          onPressed: () async {
                            final cacheDir = Directory(
                              PathConstants.getCacheDir(),
                            );
                            if (await cacheDir.exists()) {
                              await cacheDir.delete(recursive: true);
                            }
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(l10n.cacheCleared)),
                              );
                            }
                          },
                          icon: const Icon(Icons.delete_outline),
                          label: Text(l10n.clearCache),
                        ),
                        // Language section
                        const Divider(height: 24),
                        Text(l10n.language, style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        DropdownButton<String>(
                          value: _selectedLocaleKey,
                          isExpanded: true,
                          onChanged: (key) {
                            if (key != null) {
                              setState(() {
                                _selectedLocaleKey = key;
                              });
                              widget.onLocaleChanged(key);
                            }
                          },
                          items: StreamConstants.languageDisplayNames.entries
                              .map((entry) {
                                return DropdownMenuItem<String>(
                                  value: entry.key,
                                  child: Text(entry.value),
                                );
                              })
                              .toList(),
                        ),
                        const Divider(height: 24),
                        Text(
                          l10n.licensesSection,
                          style: theme.textTheme.titleSmall,
                        ),
                        TextButton(
                          onPressed: () {
                            showLicensePage(
                              context: context,
                              applicationName: l10n.appTitle,
                              applicationVersion: _packageInfo != null
                                  ? '${_packageInfo!.version} (${_packageInfo!.buildNumber})'
                                  : null,
                            );
                          },
                          child: Text(l10n.licenses),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Fixed footer section
            const Divider(height: 24),
            Center(
              child: Column(
                children: [
                  const SizedBox(height: 4),
                  if (_packageInfo != null)
                    Text(
                      '${l10n.version} ${_packageInfo!.version} (${_packageInfo!.buildNumber})',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}

String _formatSize(int bytes) => bytes >= 1e9
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).round()} MB';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:psxvoice2mpq/l10n/app_localizations.dart';
import 'package:psxvoice2mpq/services/mpq_builder_service.dart';
import 'package:psxvoice2mpq/services/process_runner.dart';
import 'package:psxvoice2mpq/services/settings_service.dart';
import 'package:psxvoice2mpq/services/super_resolution/sr_engine.dart';
import 'package:psxvoice2mpq/services/super_resolution/super_resolution_service.dart';
import 'package:psxvoice2mpq/viewmodels/home_viewmodel.dart';
import 'package:psxvoice2mpq/widgets/settings_dialog.dart';

class _CacheViewModel extends HomeViewModel {
  final bool enableSuperResolution;
  final models = SrEngine.values.toSet();

  @override
  bool hasModelFiles(SrEngine model) => models.contains(model);

  @override
  Future<void> deleteModel(SrEngine model) async {
    models.remove(model);
  }

  int calls = 0;
  Completer<void> deletion = Completer<void>();

  _CacheViewModel({this.enableSuperResolution = false})
    : super(
        MpqBuilderService(processRunner: ProcessRunner()),
        SettingsService(),
        SuperResolutionService(),
      );

  @override
  HomeState build() => HomeState(
    assetsPath: '',
    outputPath: '',
    status: BuildStatus.idle,
    useSuperResolution: enableSuperResolution,
  );

  @override
  Future<void> clearWorkFiles() {
    calls++;
    return deletion.future;
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'model comparison fits a compact window in ${brightness.name} mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(480, 480);
        tester.platformDispatcher.textScaleFactorTestValue = 1.35;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final colors = ColorScheme.fromSeed(
          seedColor: const Color(0xFF7D724C),
          brightness: brightness,
        );
        for (final surface in [
          colors.surfaceContainer,
          colors.surfaceContainerHigh,
          colors.surfaceContainerLow,
        ]) {
          final foreground = colors.onSurfaceVariant.computeLuminance();
          final background = surface.computeLuminance();
          final contrast = foreground > background
              ? (foreground + 0.05) / (background + 0.05)
              : (background + 0.05) / (foreground + 0.05);
          expect(contrast, greaterThanOrEqualTo(4.5));
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              homeViewModelProvider.overrideWith(
                () => _CacheViewModel(enableSuperResolution: true),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData(colorScheme: colors),
              locale: const Locale('fr'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SettingsDialog(
                  currentLocaleKey: 'system',
                  onLocaleChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Plus légère'), findsOneWidget);
        expect(find.text('Plus élevée'), findsOneWidget);
        expect(find.text('432 MB'), findsOneWidget);
        expect(find.text('2.6 GB'), findsOneWidget);
        expect(find.textContaining('M4'), findsNothing);
        final dialog = find.byType(SettingsDialog);
        final l10n = AppLocalizations.of(tester.element(dialog))!;
        expect(
          find.textContaining(l10n.settingsBackendGpuRequired),
          findsOneWidget,
        );
        expect(
          find.textContaining(l10n.settingsBackendAccountRequired),
          findsOneWidget,
        );
        final licenses = find.text(l10n.licenses);
        expect(licenses.hitTestable(), findsOneWidget);
        expect(
          find.ancestor(
            of: licenses,
            matching: find.byType(SingleChildScrollView),
          ),
          findsNothing,
        );
        final voiceFixer = tester.getTopLeft(find.text('VoiceFixer V2'));
        final flashSr = tester.getTopLeft(find.text('FlashSR'));
        expect(flashSr.dx, voiceFixer.dx);
        expect(flashSr.dy, greaterThan(voiceFixer.dy));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'deleting a model requires confirmation and keeps the other model',
    (tester) async {
      final vm = _CacheViewModel();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeViewModelProvider.overrideWith(() => vm)],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SettingsDialog(
                currentLocaleKey: 'system',
                onLocaleChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.text('Delete FlashSR');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('Cached audio will be kept'), findsOneWidget);
      final material = MaterialLocalizations.of(
        tester.element(find.byType(AlertDialog)),
      );
      await tester.tap(find.text(material.cancelButtonLabel));
      await tester.pumpAndSettle();
      expect(vm.models, contains(SrEngine.flashSr));
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text(material.deleteButtonTooltip));
      await tester.pumpAndSettle();
      expect(vm.models, {SrEngine.voiceFixer});
      expect(find.text('Deleted FlashSR'), findsOneWidget);
      expect(button, findsNothing);
      expect(find.text('Delete VoiceFixer V2'), findsOneWidget);
      expect(vm.calls, 0);
    },
  );

  testWidgets(
    'cache deletion shows one result inside settings and blocks repeated taps',
    (tester) async {
      PackageInfo.setMockInitialValues(
        appName: '',
        packageName: '',
        version: '1.0.3',
        buildNumber: '4',
        buildSignature: '',
      );
      final viewModel = _CacheViewModel();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeViewModelProvider.overrideWith(() => viewModel)],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => SettingsDialog(
                      currentLocaleKey: 'system',
                      onLocaleChanged: (_) {},
                    ),
                  ),
                  child: const Text('Open settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      final dialog = find.byType(SettingsDialog);
      final clear = find.text('Clear Cache');
      final cleared = find.descendant(
        of: dialog,
        matching: find.text('Cache cleared'),
      );
      final failed = find.descendant(
        of: dialog,
        matching: find.text('Could not clear the cache'),
      );

      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.tap(clear);
      await tester.pump();
      await tester.tap(clear);
      expect(viewModel.calls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(cleared, findsNothing);

      viewModel.deletion.completeError(StateError('test deletion failed'));
      await tester.pumpAndSettle();
      expect(failed, findsOneWidget);
      expect(cleared, findsNothing);

      for (var i = 0; i < 2; i++) {
        viewModel.deletion = Completer<void>();
        await tester.tap(clear);
        await tester.pump();
        expect(failed, findsNothing);
        expect(cleared, findsNothing);
        viewModel.deletion.complete();
        await tester.pumpAndSettle();
        expect(cleared, findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
      }
      expect(viewModel.calls, 3);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );
}

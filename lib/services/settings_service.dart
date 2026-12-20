import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/constants/path_constants.dart';
import 'super_resolution/sr_engine.dart';

class SettingsService {
  static const String _settingsFileName = 'settings.json';

  String get _settingsFilePath =>
      p.join(PathConstants.getAppDataDir(), _settingsFileName);

  Future<Map<String, dynamic>> _readSettings() async {
    try {
      final file = File(_settingsFilePath);
      if (await file.exists()) {
        final content = await file.readAsString();
        return json.decode(content) as Map<String, dynamic>;
      }
    } catch (e) {
      // Ignore corrupt settings file
    }
    return {};
  }

  Future<void> _writeSettings(Map<String, dynamic> settings) async {
    _legacyAudioSrKeys.forEach(settings.remove);
    final file = File(_settingsFilePath);
    await Directory(p.dirname(file.path)).create(recursive: true);
    await file.writeAsString(json.encode(settings));
  }

  /// Settings keys left over from the removed AudioSR feature.
  static const _legacyAudioSrKeys = [
    'audioSrPath',
    'audioSrUseCpu',
    'audioSrChunkSeconds',
  ];

  /// Whether super-resolution is on (default: off) and the selected engine
  /// (kept while it is off; default: VoiceFixer).
  Future<({bool enabled, SrEngine engine})> getSuperResolution() async {
    final settings = await _readSettings();
    final active = SrEngine.fromKey(settings['sr.engine'] as String?);
    return (
      enabled: active != null,
      engine:
          active ??
          SrEngine.fromKey(settings['sr.lastEngine'] as String?) ??
          SrEngine.voiceFixer,
    );
  }

  /// Saves the super-resolution setting. `sr.engine` is `none` when off.
  Future<void> setSuperResolution({
    required bool enabled,
    required SrEngine engine,
  }) async {
    final settings = await _readSettings();
    settings['sr.engine'] = enabled ? engine.key : 'none';
    settings['sr.lastEngine'] = engine.key;
    await _writeSettings(settings);
  }

  /// Whether super-resolution runs on Google Colab instead of in the app
  /// (default: false).
  Future<bool> getSuperResolutionOnColab() async {
    final settings = await _readSettings();
    return settings['sr.backend'] == 'colab';
  }

  /// Saves where super-resolution runs.
  Future<void> setSuperResolutionOnColab(bool value) async {
    final settings = await _readSettings();
    settings['sr.backend'] = value ? 'colab' : 'local';
    await _writeSettings(settings);
  }

  /// Get the saved locale key (e.g. 'ja', 'system'), or null if not set.
  Future<String?> getLocale() async {
    final settings = await _readSettings();
    return settings['locale'] as String?;
  }

  /// Save the locale key. Pass null to clear (use system default).
  Future<void> setLocale(String? key) async {
    final settings = await _readSettings();
    if (key != null) {
      settings['locale'] = key;
    } else {
      settings.remove('locale');
    }
    await _writeSettings(settings);
  }
}

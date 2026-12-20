import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

import '../mlx/flashsr_mlx.dart';
import '../../src/flashsr_mlx.g.dart' show FSR_ABI_VERSION;
import 'model_downloader.dart';

/// A super-resolution model. [modelId] names its model and cache directories
/// and the Colab manifest, so results of different models never mix.
enum SrEngine {
  voiceFixer('voicefixer', 'voicefixer-v1'),
  flashSr('flashsr', 'flashsr-v1');

  /// Value of the `sr.engine` setting.
  final String key;
  final String modelId;

  const SrEngine(this.key, this.modelId);

  /// Name shown in the UI and the build log.
  String get displayName => switch (this) {
    voiceFixer => 'VoiceFixer V2',
    flashSr => 'FlashSR',
  };

  /// Size of the local download on a supported computer.
  int get downloadSize => switch (this) {
    voiceFixer => _voiceFixerFiles,
    flashSr => _flashSrMlxFiles,
  }.fold(0, (n, f) => n + f.size);

  static SrEngine? fromKey(String? key) {
    for (final e in values) {
      if (e.key == key) return e;
    }
    return null;
  }

  /// Whether the engine can run in the app on this computer. FlashSR needs
  /// the GPU: MLX on Apple Silicon (DirectML/CUDA are not wired yet).
  /// Known after [detectLocalSupport].
  bool get runsLocally => switch (this) {
    voiceFixer => true,
    flashSr => _flashSrMlx,
  };

  static bool _flashSrMlx = false;

  /// Checks which engines run here. Call once at startup, before the UI reads
  /// [runsLocally] (device_info_plus is a plugin: main isolate only).
  static Future<void> detectLocalSupport() async {
    if (!Platform.isMacOS) return;
    try {
      final info = await DeviceInfoPlugin().macOsInfo;
      _flashSrMlx = flashSrMlxSupported(macOSMajorVersion: info.majorVersion);
    } catch (_) {
      _flashSrMlx = false; // Unknown: offer Colab only.
    }
  }

  String get releaseUrl =>
      'https://github.com/bubio/PSXVoice2MPQ/releases/download/'
      '${switch (this) {
        voiceFixer => 'model-data-voicefixer-1',
        flashSr => 'model-data-flashsr-1',
      }}';

  /// Files to download for this computer (empty when ![runsLocally]).
  List<ModelFile> get files => switch (this) {
    voiceFixer => _voiceFixerFiles,
    flashSr => runsLocally ? _flashSrMlxFiles : const [],
  };
}

/// Directory (inside the FlashSR model directory) of the MLX library. It is
/// versioned by the C ABI, so an app update with a new ABI downloads it again.
const flashSrMlxLibDir = 'mlx-abi$FSR_ABI_VERSION';

const _voiceFixerFiles = [
  ModelFile(
    'vf_front.onnx',
    38262671,
    'f805f0c1b4735fd9020c4329a5c83620c23c76f34ba0ff3e9cc2320ab5ab38d3',
  ),
  ModelFile(
    'vf_back.onnx',
    393534441,
    '30789b80cc549d4d62539d745056c7046ec1c72832edccac310d67410a60e98b',
  ),
  ModelFile(
    'vf_post.onnx',
    4468,
    'baf3a84f00751121c1ad3c2eeb7be9437ca85602763a5b0165295cc9927720e6',
  ),
];

/// Weights converted by tools/flashsr_mlx/convert.py, and the library built by
/// .github/workflows/FlashSR_MLX.yml.
const _flashSrMlxFiles = [
  ModelFile(
    'vae.safetensors',
    894168564,
    'f67a9260e35c9df96f076a5e0252f4649e0727fda4e61005c2d2ab9be9c2a2fa',
  ),
  ModelFile(
    'ldm.safetensors',
    1032925184,
    '83a2c107f6581db47aa161bea966bdc40ce68241a7d75e454be79a32834541fc',
  ),
  ModelFile(
    'voc.safetensors',
    627554900,
    'cd04a311c099d261bc9d241c11c24f069e3c9b90755a2f015543570e7024bc66',
  ),
  // Built by native/flashsr_mlx/build.sh. While FlashSR is in development, a
  // fixed build replaces these assets in the release and the hashes here.
  ModelFile(
    flashSrMlxLibrary,
    13141312,
    'e91f35f51f0c1bbe10ec3719203c9d530924bbae84a8b84474f3c989a0b8c6bd',
    dir: flashSrMlxLibDir,
  ),
  ModelFile(
    flashSrMlxMetallib,
    3836652,
    '46e7a9b39d8404957b176f443149b449f2eadc2a37147f62c576c6a543d2a9df',
    dir: flashSrMlxLibDir,
  ),
];

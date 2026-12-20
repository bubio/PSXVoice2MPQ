import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:psxvoice2mpq/services/mlx/flashsr_mlx.dart';
import 'package:psxvoice2mpq/services/super_resolution/flash_sr.dart';

/// native/flashsr_mlx/dist/flashsr-mlx (built by native/flashsr_mlx/build.sh).
final _libDir = Platform.environment['FLASHSR_MLX_DIR'];

/// vae/ldm/voc.safetensors (tools/flashsr_mlx/convert.py).
final _weightsDir = Platform.environment['FLASHSR_MLX_WEIGHTS'];

void main() {
  test('flashSrMlxSupported needs Apple Silicon and macOS 14', () {
    bool ok(Abi abi, int major) =>
        flashSrMlxSupported(abi: abi, macOSMajorVersion: major);
    expect(ok(Abi.macosArm64, 14), isTrue);
    expect(ok(Abi.macosArm64, 27), isTrue);
    expect(ok(Abi.macosArm64, 13), isFalse);
    // Intel, or an x64 process under Rosetta.
    expect(ok(Abi.macosX64, 14), isFalse);
    expect(ok(Abi.windowsX64, 14), isFalse);
  });

  test('open fails without the library', () {
    if (Abi.current() != Abi.macosArm64) {
      markTestSkipped('not Apple Silicon');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('fsr');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(
      () => FlashSrMlx.open(dir.path),
      throwsA(isA<FlashSrMlxException>()),
    );
  });

  test(
    'runs the four stages on the GPU',
    () {
      final mlx = FlashSrMlx.open(_libDir!);
      // Deterministic input; the stages must give finite outputs of the
      // documented sizes. Numerical agreement with PyTorch is checked by
      // tools/flashsr_mlx (SNR > 87 dB per stage).
      final wav = Float32List(245760);
      for (var i = 0; i < wav.length; i++) {
        wav[i] = 0.3 * (((i * 7919) % 1000) / 1000 - 0.5);
      }
      Float32List runStage(FlashSrStage s, List<Float32List> inputs) {
        final stage = mlx.createStage(s, _weightsDir!);
        try {
          return stage.run(inputs);
        } finally {
          stage.dispose();
        }
      }

      final z = runStage(FlashSrStage.encoder, [wav]);
      final noise = Float32List(z.length)..fillRange(0, z.length, 0.1);
      final x0 = runStage(FlashSrStage.unet, [z, noise]);
      final mel = runStage(FlashSrStage.decoder, [x0]);
      final out = runStage(FlashSrStage.vocoder, [mel, wav]);
      expect(
        [z.length, x0.length, mel.length, out.length],
        [16 * 64 * 32, 16 * 64 * 32, 256 * 512, 245760],
      );
      expect(out.every((v) => v.isFinite), isTrue);
      expect(mlx.peakMemory, greaterThan(0));
      expect(
        () => mlx.createStage(FlashSrStage.unet, '/nonexistent'),
        throwsA(isA<FlashSrMlxException>()),
      );
    },
    skip: _libDir == null || _weightsDir == null
        ? 'set FLASHSR_MLX_DIR and FLASHSR_MLX_WEIGHTS'
        : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

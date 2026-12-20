import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../src/flashsr_mlx.g.dart';
import '../super_resolution/flash_sr.dart';

/// File name of the FlashSR MLX library. It is downloaded with the model, and
/// `mlx.metallib` must sit in the same directory (MLX looks for it there).
const flashSrMlxLibrary = 'libFlashSRC.dylib';
const flashSrMlxMetallib = 'mlx.metallib';

/// MLX's buffer cache limit. Without it the decoder stage exceeds 8 GB.
const _cacheLimitBytes = 256 << 20;
const _errLen = 1024;

/// Whether the MLX backend can run: macOS 14 or later on Apple Silicon.
/// An x64 process under Rosetta reports [Abi.macosX64] and is excluded.
/// [macOSMajorVersion] comes from device_info_plus (`SrEngine.detectLocalSupport`),
/// as [Platform.operatingSystemVersion] is localized text.
bool flashSrMlxSupported({required int macOSMajorVersion, Abi? abi}) =>
    (abi ?? Abi.current()) == Abi.macosArm64 && macOSMajorVersion >= 14;

/// An error reported by the FlashSR MLX library (or a missing/incompatible one).
final class FlashSrMlxException implements Exception {
  final String message;

  const FlashSrMlxException(this.message);

  @override
  String toString() => 'FlashSrMlxException: $message';
}

/// The opened library. One stage model is loaded at a time ([createStage]).
final class FlashSrMlx {
  final FlashSrMlxBindings _b;

  FlashSrMlx._(this._b);

  /// Opens [directory]/libFlashSRC.dylib and initializes Metal.
  ///
  /// Throws [FlashSrMlxException] when the platform is unsupported, a file is
  /// missing, the library's ABI version differs from the bindings, or Metal
  /// cannot be initialized.
  factory FlashSrMlx.open(String directory) {
    // The OS version is checked by the caller; on macOS 13 the library
    // (built for macOS 14) fails to load below.
    if (Abi.current() != Abi.macosArm64) {
      throw const FlashSrMlxException(
        'FlashSR on the GPU needs macOS 14 or later on Apple Silicon',
      );
    }
    for (final name in [flashSrMlxLibrary, flashSrMlxMetallib]) {
      if (!File('$directory/$name').existsSync()) {
        throw FlashSrMlxException('$name not found in $directory');
      }
    }
    final FlashSrMlxBindings b;
    try {
      b = FlashSrMlxBindings(
        DynamicLibrary.open('$directory/$flashSrMlxLibrary'),
      );
    } on ArgumentError catch (e) {
      throw FlashSrMlxException('Cannot load $flashSrMlxLibrary: $e');
    }
    final abi = b.fsr_abi_version();
    if (abi != FSR_ABI_VERSION) {
      throw FlashSrMlxException(
        '$flashSrMlxLibrary has ABI version $abi, expected $FSR_ABI_VERSION',
      );
    }
    _call((err) => b.fsr_set_cache_limit(_cacheLimitBytes, err, _errLen));
    return FlashSrMlx._(b);
  }

  /// Loads the weights of [stage] from [weightsDir] (vae/ldm/voc.safetensors).
  FlashSrMlxStage createStage(FlashSrStage stage, String weightsDir) {
    final handle = using((arena) {
      final err = arena<Char>(_errLen);
      final h = _b.fsr_create(
        stage.index,
        weightsDir.toNativeUtf8(allocator: arena).cast(),
        err,
        _errLen,
      );
      if (h == nullptr) {
        throw FlashSrMlxException(err.cast<Utf8>().toDartString());
      }
      return h;
    });
    return FlashSrMlxStage._(_b, stage, handle);
  }

  /// Peak GPU memory in bytes, or -1.
  int get peakMemory => _b.fsr_peak_memory();
}

/// One loaded stage. Call [dispose] when done; it frees the model.
final class FlashSrMlxStage implements FlashSrStageModel {
  final FlashSrMlxBindings _b;
  final FlashSrStage stage;
  Pointer<FsrStage> _handle;

  FlashSrMlxStage._(this._b, this.stage, this._handle);

  /// Number of float32 elements of input [index], or of the output when
  /// [index] is negative.
  int tensorSize(int index) => _b.fsr_tensor_size(stage.index, index);

  /// Runs the stage. Each input must have [tensorSize] elements.
  @override
  Float32List run(List<Float32List> inputs) {
    if (_handle == nullptr) throw StateError('$stage was disposed');
    return using((arena) {
      final ptrs = arena<Pointer<Float>>(inputs.length);
      for (final (i, input) in inputs.indexed) {
        final n = tensorSize(i);
        if (input.length != n) {
          throw ArgumentError(
            '$stage input $i needs $n values, got ${input.length}',
          );
        }
        ptrs[i] = arena<Float>(n)..asTypedList(n).setAll(0, input);
      }
      final outLen = tensorSize(-1);
      final out = arena<Float>(outLen);
      _call(
        (err) =>
            _b.fsr_run(_handle, ptrs.cast(), inputs.length, out, err, _errLen),
      );
      return Float32List.fromList(out.asTypedList(outLen));
    });
  }

  @override
  void dispose() {
    if (_handle == nullptr) return;
    _b.fsr_destroy(_handle);
    _handle = nullptr;
  }
}

/// Calls [f] with an error buffer and throws its message when [f] returns -1.
void _call(int Function(Pointer<Char> err) f) {
  using((arena) {
    final err = arena<Char>(_errLen);
    if (f(err) != 0) {
      throw FlashSrMlxException(err.cast<Utf8>().toDartString());
    }
  });
}

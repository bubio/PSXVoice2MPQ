// Runs FlashSR on WAV files, for checking the Dart port against
// tools/flashsr_onnx/pipeline.py.
//
// fvm dart run tool/flashsr_cli.dart <onnx|mlx> <model dir> <work dir> <out dir> <in.wav>...
//
// onnx: <model dir> holds fsr_*.onnx (CPU execution provider).
// mlx:  <model dir> holds libFlashSRC.dylib, mlx.metallib and vae/ldm/voc.safetensors.
// Inputs must be 16-bit mono 11025Hz. Writes <out dir>/<name>.f32 (raw float32,
// 44100Hz) and keeps the intermediates in <work dir>/<name>/.
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/services/mlx/flashsr_mlx.dart';
import 'package:psxvoice2mpq/services/onnx/flash_sr_onnx.dart';
import 'package:psxvoice2mpq/services/onnx/onnx_runtime.dart';
import 'package:psxvoice2mpq/services/super_resolution/flash_sr.dart';
import 'package:psxvoice2mpq/services/super_resolution/wav_io.dart';

void main(List<String> args) {
  if (args.length < 5) {
    stderr.writeln(
      'usage: flashsr_cli <onnx|mlx> <model dir> <work dir> <out dir> <in.wav>...',
    );
    exit(64);
  }
  final [backend, modelDir, workDir, outDir, ...inputs] = args;
  OnnxRuntime? runtime;
  final FlashSrModelLoader loader;
  if (backend == 'onnx') {
    runtime = OnnxRuntime.open();
    loader = FlashSrOnnxModel.loader(runtime, modelDir);
  } else {
    final mlx = FlashSrMlx.open(modelDir);
    loader = (stage) => mlx.createStage(stage, modelDir);
  }
  Directory(outDir).createSync(recursive: true);
  final sw = Stopwatch()..start();
  var stageStart = 0;
  FlashSr(loader, workDir: workDir, keepWork: true).restoreAll(
    [
      for (final path in inputs)
        FlashSrInput(p.basenameWithoutExtension(path), () {
          final audio = decodePcm16Mono(File(path).readAsBytesSync());
          if (audio == null || audio.sampleRate != FlashSr.inputSampleRate) {
            throw FormatException('Expected 16-bit mono 11025Hz WAV: $path');
          }
          return audio.samples;
        }),
    ],
    (i, wav) {
      final name = p.basenameWithoutExtension(inputs[i]);
      File(p.join(outDir, '$name.f32'))
          .writeAsBytesSync(Float32List.fromList(wav).buffer.asUint8List());
      stdout.writeln('\n$name: ${wav.length} samples');
    },
    onProgress: (stage, done, total) {
      if (done == 0) stageStart = sw.elapsedMilliseconds;
      stdout.write('\r${stage.name} $done/$total');
      if (done == total) {
        stdout.writeln(' ${(sw.elapsedMilliseconds - stageStart) / 1000}s');
      }
    },
  );
  runtime?.dispose();
  stdout.writeln('total ${sw.elapsedMilliseconds / 1000}s');
}

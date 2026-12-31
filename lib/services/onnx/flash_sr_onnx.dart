import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../super_resolution/flash_sr.dart';
import 'onnx_runtime.dart';

/// FlashSR stage models on ONNX Runtime (`fsr_<stage>.onnx`).
final class FlashSrOnnxModel implements FlashSrStageModel {
  static const modelFiles = [
    'fsr_encoder.onnx',
    'fsr_unet.onnx',
    'fsr_decoder.onnx',
    'fsr_vocoder.onnx',
  ];

  static const _inputs = {
    FlashSrStage.encoder: (
      ['wav'],
      [
        [1, 245760],
      ],
      'z',
    ),
    FlashSrStage.unet: (
      ['z', 'noise'],
      [
        [1, 16, 64, 32],
        [1, 16, 64, 32],
      ],
      'x0',
    ),
    FlashSrStage.decoder: (
      ['x0'],
      [
        [1, 16, 64, 32],
      ],
      'mel',
    ),
    FlashSrStage.vocoder: (
      ['mel', 'wav'],
      [
        [1, 256, 512],
        [1, 245760],
      ],
      'out',
    ),
  };

  final FlashSrStage stage;
  final OrtModel _model;

  FlashSrOnnxModel._(this.stage, this._model);

  /// Loads [stage] from [modelDir] into [runtime] (one stage at a time).
  static FlashSrModelLoader loader(OnnxRuntime runtime, String modelDir) =>
      (stage) => FlashSrOnnxModel._(
        stage,
        runtime.loadModel(
          p.join(modelDir, modelFiles[stage.index]),
          cpuMemArena: false,
        ),
      );

  @override
  Float32List run(List<Float32List> inputs) {
    final (names, shapes, output) = _inputs[stage]!;
    final out = _model.run(
      {
        for (var i = 0; i < names.length; i++)
          names[i]: FloatTensor(inputs[i], shapes[i]),
      },
      [output],
    );
    return out[output]!.data;
  }

  @override
  void dispose() => _model.dispose();
}

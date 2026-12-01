import Foundation
import MLX
import MLXNN

/// The four FlashSR stages with the same tensor layouts as the ONNX graphs (NCHW / [B,C,T]),
/// so the caller (windowing, noise, splicing, post-processing) is backend independent.
/// Only the model of one stage is loaded at a time.
///   encoder: wav [1,245760] (normalized)       -> z    [1,16,64,32]  (posterior mean * 0.3342)
///   unet:    z [1,16,64,32], noise [1,16,64,32] -> x0   [1,16,64,32]
///   decoder: x0 [1,16,64,32]                    -> mel  [1,256,512]
///   vocoder: mel [1,256,512], wav [1,245760]    -> wav  [1,245760]   (normalized)
public enum FlashSRStage: String, CaseIterable, Sendable {
    case encoder, unet, decoder, vocoder

    var weightFile: String {
        switch self {
        case .encoder, .decoder: return "vae.safetensors"
        case .unet: return "ldm.safetensors"
        case .vocoder: return "voc.safetensors"
        }
    }
}

public final class FlashSRStageRunner {
    public static let scaleZ: Float = 0.3342
    public static let melConfig = try! JSONDecoder().decode(FlashSRMelConfig.self, from: """
        {"n_fft":2048,"hop":480,"sr":48000,"n_mels":256,"fmin":20,"fmax":24000}
        """.data(using: .utf8)!)
    public static let vaeConfig = try! JSONDecoder().decode(FlashSRVAEConfig.self, from: """
        {"in_channels":1,"out_ch":1,"ch":128,"ch_mult":[1,2,4,8],"num_res_blocks":2,"attn_resolutions":[],
         "double_z":true,"z_channels":16,"embed_dim":16,"dropout":0,"resolution":256,"mel_bins":256,
         "scale_factor_z":0.3342}
        """.data(using: .utf8)!)
    public static let unetConfig = try! JSONDecoder().decode(FlashSRUNetConfig.self, from: """
        {"in_channels":32,"model_channels":128,"out_channels":16,"num_res_blocks":2}
        """.data(using: .utf8)!)

    public let stage: FlashSRStage
    public let dtype: DType
    let module: Module
    var alpha: Float = 0, sigma: Float = 0

    /// `weightsDir` holds vae/ldm/voc.safetensors in MLX layout (convert.py).
    public init(stage: FlashSRStage, weightsDir: URL, dtype: DType = .float32) throws {
        self.stage = stage
        self.dtype = dtype
        var w = try MLX.loadArrays(url: weightsDir.appendingPathComponent(stage.weightFile))
        switch stage {
        case .encoder, .decoder:
            module = FlashSRAutoencoderKL(cfg: Self.vaeConfig)
            let keep = stage == .encoder ? ["encoder.", "quant_conv."] : ["decoder.", "post_quant_conv."]
            w = w.filter { k, _ in keep.contains { k.hasPrefix($0) } }
        case .unet:
            module = FlashSRAudioSRUnet(cfg: Self.unetConfig)
            guard let ac = w.removeValue(forKey: "__alphas_cumprod"), ac.size == 1000 else {  // checkpoint schedule
                throw NSError(domain: "FlashSR", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "__alphas_cumprod missing in ldm.safetensors"])
            }
            let a = Double(ac[999].item(Float.self))
            alpha = Float(a.squareRoot())
            sigma = Float((1 - a).squareRoot())
        case .vocoder:
            module = FlashSRSRVocoder()
        }
        if dtype != .float32 {
            w = w.mapValues { $0.dtype == .float32 ? $0.asType(dtype) : $0 }
        }
        try module.update(parameters: ModuleParameters.unflattened(w), verify: .none)
        eval(module.parameters())
    }

    /// NCHW -> NHWC and back.
    static func nhwc(_ x: MLXArray) -> MLXArray { x.transposed(0, 2, 3, 1) }
    static func nchw(_ x: MLXArray) -> MLXArray { x.transposed(0, 3, 1, 2) }

    public func run(_ inputs: [MLXArray]) -> MLXArray {
        let x = inputs.map { $0.asType(dtype) }
        var out: MLXArray
        switch stage {
        case .encoder:
            let mel = FlashSRMelPreprocessor.melSpec(audio: inputs[0], config: Self.melConfig)  // fp32, CPU
            let melNHWC = mel.transposed(0, 2, 1).expandedDimensions(axis: -1).asType(dtype)
            let post = (module as! FlashSRAutoencoderKL).encode(melNHWC)
            out = Self.nchw(post.mean * Self.scaleZ)
        case .unet:
            let z = Self.nhwc(x[0]), noise = Self.nhwc(x[1])
            let v = (module as! FlashSRAudioSRUnet)(noise, cond: z, timesteps: MLXArray([Int32(999)]))
            out = Self.nchw(noise.asType(.float32) * alpha - v.asType(.float32) * sigma)
        case .decoder:
            let m = (module as! FlashSRAutoencoderKL).decode(Self.nhwc(x[0]) / Self.scaleZ)   // [1,T,256,1]
            out = m.squeezed(axis: -1).transposed(0, 2, 1)
        case .vocoder:
            let mel = x[0].transposed(0, 2, 1)                                                  // [1,T,256]
            out = (module as! FlashSRSRVocoder)(mel, lrAudio: x[1])
        }
        out = out.asType(.float32)
        eval(out)
        return out
    }
}

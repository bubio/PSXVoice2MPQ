// fsr-tool: verification CLI for the FlashSR MLX stages.
//   fsr-tool dump <out.json>                                   parameter names and shapes
//   fsr-tool stage <stage> <weights_dir> <out.npy> <in.npy>... [--fp16|--bf16] [--runs N]
import Foundation
import FlashSRModels
import MLX
import MLXNN

func shapes(_ m: Module) -> [String: [Int]] {
    var out: [String: [Int]] = [:]
    for (k, v) in m.parameters().flattened() { out[k] = v.shape }
    return out
}

var args = Array(CommandLine.arguments.dropFirst())
var dtype = DType.float32
var runs = 1
Memory.cacheLimit = 256 << 20
if let v = ProcessInfo.processInfo.environment["MLX_MEM_GB"] { Memory.memoryLimit = Int(Double(v)! * 1e9) }
if let i = args.firstIndex(of: "--fp16") { dtype = .float16; args.remove(at: i) }
if let i = args.firstIndex(of: "--bf16") { dtype = .bfloat16; args.remove(at: i) }
if let i = args.firstIndex(of: "--runs") { runs = Int(args[i + 1])!; args.removeSubrange(i...(i + 1)) }

switch args.first ?? "" {
case "dump":
    let all: [String: [String: [Int]]] = [
        "vae": shapes(FlashSRAutoencoderKL(cfg: FlashSRStageRunner.vaeConfig)),
        "ldm": shapes(FlashSRAudioSRUnet(cfg: FlashSRStageRunner.unetConfig)),
        "voc": shapes(FlashSRSRVocoder()),
    ]
    let data = try JSONSerialization.data(withJSONObject: all, options: [.sortedKeys, .prettyPrinted])
    try data.write(to: URL(fileURLWithPath: args[1]))
    for (k, v) in all { print(k, v.count, "tensors") }
case "stage":
    let stage = FlashSRStage(rawValue: args[1])!
    var t = Date()
    let runner = try FlashSRStageRunner(stage: stage, weightsDir: URL(fileURLWithPath: args[2]), dtype: dtype)
    print(String(format: "load %.2fs", Date().timeIntervalSince(t)))
    let inputs = try args[4...].map { try MLX.loadArray(url: URL(fileURLWithPath: $0)).asType(.float32) }
    var out = MLXArray(0)
    for i in 0..<runs {
        t = Date()
        out = runner.run(inputs)
        print(String(format: "\(stage.rawValue) \(dtype) run \(i): %.2fs", Date().timeIntervalSince(t)))
    }
    try MLX.save(array: out, url: URL(fileURLWithPath: args[3]))
    print("out", out.shape, String(format: "peak GPU memory %.2f GB", Double(Memory.peakMemory) / 1e9))
default:
    print("usage: fsr-tool dump <out.json> | stage <stage> <weights_dir> <out.npy> <in.npy>...")
    exit(2)
}

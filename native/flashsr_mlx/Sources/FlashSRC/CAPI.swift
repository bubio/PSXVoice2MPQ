// C ABI for Dart FFI; declared in include/flashsr_mlx.h (keep both in sync).
// One stage per handle; all tensors are float32, C-contiguous,
// with the fixed shapes documented on FlashSRStage. Errors are returned as -1 / NULL
// with a message copied into `err` (NUL-terminated, truncated to errLen).
import Foundation
import FlashSRModels
import MLX

private func copyError(_ e: Error, _ err: UnsafeMutablePointer<CChar>?, _ errLen: Int32) {
    guard let err, errLen > 0 else { return }
    let bytes = Array(String(describing: e).utf8.prefix(Int(errLen) - 1))
    bytes.withUnsafeBufferPointer { b in
        b.baseAddress.map { UnsafeMutableRawPointer(err).copyMemory(from: $0, byteCount: b.count) }
    }
    err[bytes.count] = 0
}

private let shapes: [FlashSRStage: (inputs: [[Int]], output: [Int])] = [
    .encoder: ([[1, 245760]], [1, 16, 64, 32]),
    .unet: ([[1, 16, 64, 32], [1, 16, 64, 32]], [1, 16, 64, 32]),
    .decoder: ([[1, 16, 64, 32]], [1, 256, 512]),
    .vocoder: ([[1, 256, 512], [1, 245760]], [1, 245760]),
]

/// 0 encoder, 1 unet, 2 decoder, 3 vocoder.
private let stageOrder: [FlashSRStage] = [.encoder, .unet, .decoder, .vocoder]

/// Version of this C ABI. Keep in sync with FSR_ABI_VERSION in include/flashsr_mlx.h.
@_cdecl("fsr_abi_version")
public func fsr_abi_version() -> Int32 { 1 }

/// Caps MLX's buffer cache (bytes). Call once before fsr_create; it is also the first call
/// that initializes Metal, so a missing mlx.metallib or GPU shows up here.
@_cdecl("fsr_set_cache_limit")
public func fsr_set_cache_limit(_ bytes: Int64, _ err: UnsafeMutablePointer<CChar>?, _ errLen: Int32) -> Int32 {
    do {
        try withError { Memory.cacheLimit = Int(bytes) }
        return 0
    } catch {
        copyError(error, err, errLen)
        return -1
    }
}

/// Number of float32 elements of output / input `index` of `stage`, or -1.
@_cdecl("fsr_tensor_size")
public func fsr_tensor_size(_ stage: Int32, _ index: Int32) -> Int64 {
    guard stage >= 0, Int(stage) < stageOrder.count, let s = shapes[stageOrder[Int(stage)]] else { return -1 }
    if index < 0 { return Int64(s.output.reduce(1, *)) }
    guard Int(index) < s.inputs.count else { return -1 }
    return Int64(s.inputs[Int(index)].reduce(1, *))
}

@_cdecl("fsr_create")
public func fsr_create(_ stage: Int32, _ weightsDir: UnsafePointer<CChar>,
                       _ err: UnsafeMutablePointer<CChar>?, _ errLen: Int32) -> UnsafeMutableRawPointer? {
    do {
        guard stage >= 0, Int(stage) < stageOrder.count else { throw NSError(domain: "fsr", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "bad stage \(stage)"]) }
        let dir = URL(fileURLWithPath: String(cString: weightsDir))
        let runner = try withError { try FlashSRStageRunner(stage: stageOrder[Int(stage)], weightsDir: dir) }
        return Unmanaged.passRetained(runner).toOpaque()
    } catch {
        copyError(error, err, errLen)
        return nil
    }
}

/// inputs: array of `fsr_tensor_size(stage, i)`-element buffers; out: `fsr_tensor_size(stage, -1)` elements.
@_cdecl("fsr_run")
public func fsr_run(_ handle: UnsafeMutableRawPointer, _ inputs: UnsafePointer<UnsafePointer<Float>>,
                    _ nInputs: Int32, _ out: UnsafeMutablePointer<Float>,
                    _ err: UnsafeMutablePointer<CChar>?, _ errLen: Int32) -> Int32 {
    let runner = Unmanaged<FlashSRStageRunner>.fromOpaque(handle).takeUnretainedValue()
    let s = shapes[runner.stage]!
    do {
        guard Int(nInputs) == s.inputs.count else { throw NSError(domain: "fsr", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "expected \(s.inputs.count) inputs, got \(nInputs)"]) }
        let arrays = s.inputs.enumerated().map { i, shape in
            MLXArray(UnsafeBufferPointer(start: inputs[i], count: shape.reduce(1, *)), shape)
        }
        let result = try withError { runner.run(arrays) }
        guard result.shape == s.output else { throw NSError(domain: "fsr", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "unexpected output shape \(result.shape)"]) }
        result.asArray(Float.self).withUnsafeBufferPointer { b in
            out.update(from: b.baseAddress!, count: b.count)
        }
        return 0
    } catch {
        copyError(error, err, errLen)
        return -1
    }
}

@_cdecl("fsr_destroy")
public func fsr_destroy(_ handle: UnsafeMutableRawPointer) {
    Unmanaged<FlashSRStageRunner>.fromOpaque(handle).release()
    try? withError { Memory.clearCache() }
}

/// Peak GPU memory in bytes since the last reset.
@_cdecl("fsr_peak_memory")
public func fsr_peak_memory() -> Int64 { (try? withError { Int64(Memory.peakMemory) }) ?? -1 }

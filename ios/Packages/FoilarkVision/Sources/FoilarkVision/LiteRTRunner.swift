// SPDX-License-Identifier: GPL-3.0-or-later
import CLiteRT
import Foundation

/// A failed LiteRT C API call.
public struct LiteRTError: Error, CustomStringConvertible, Sendable {
    public let call: String
    public let detail: String

    init(_ call: String, status: LiteRtStatus) {
        self.call = call
        self.detail = "\(String(cString: LiteRtGetStatusString(status))) (\(status.rawValue))"
    }

    init(_ call: String, detail: String) {
        self.call = call
        self.detail = detail
    }

    public var description: String { "\(call): \(detail)" }
}

@inline(__always)
private func check(_ status: LiteRtStatus, _ call: @autoclosure () -> String) throws {
    guard status == kLiteRtStatusOk else { throw LiteRTError(call(), status: status) }
}

/// One compiled `.tflite` model with a single float32 input and output, run through the LiteRT CompiledModel C API
/// (`CLiteRT`). The CPU accelerator is XNNPACK, the same kernels as the Android CPU interpreter; the GPU accelerator
/// is the Metal plugin (`LiteRtMetalAccelerator`), loaded by LiteRT from `libraryDir`.
///
/// Not thread-safe: one inference at a time (the buffers are reused).
final class LiteRTRunner {
    enum Accelerator {
        case cpu(threads: Int)
        case gpu(libraryDir: String)
    }

    private var environment: LiteRtEnvironment?
    private var model: LiteRtModel?
    private var compiled: LiteRtCompiledModel?
    private var input: LiteRtTensorBuffer?
    private var output: LiteRtTensorBuffer?

    /// Element counts of the input and output tensors.
    private(set) var inputCount = 0
    private(set) var outputCount = 0
    /// LiteRT reports that every op runs on the requested accelerator(s).
    private(set) var fullyAccelerated = false

    init(modelPath: String, accelerator: Accelerator) throws {
        do {
            try setUp(modelPath: modelPath, accelerator: accelerator)
        } catch {
            destroy()
            throw error
        }
    }

    deinit { destroy() }

    private func setUp(modelPath: String, accelerator: Accelerator) throws {
        switch accelerator {
        case .cpu:
            try check(LiteRtCreateEnvironment(0, nil, &environment), "LiteRtCreateEnvironment")
        case .gpu(let libraryDir):
            // LiteRT copies the option strings, so the C string only has to live through the call.
            try libraryDir.withCString { dir in
                var value = LiteRtAny()
                value.type = kLiteRtAnyTypeString
                value.str_value = dir
                var option = LiteRtEnvOption(tag: kLiteRtEnvOptionTagRuntimeLibraryDir, value: value)
                try check(LiteRtCreateEnvironment(1, &option, &environment), "LiteRtCreateEnvironment(runtimeLibraryDir)")
            }
        }

        try check(LiteRtCreateModelFromFile(environment, modelPath, &model), "LiteRtCreateModelFromFile")

        var options: LiteRtOptions?
        try check(LiteRtCreateOptions(&options), "LiteRtCreateOptions")
        defer { LiteRtDestroyOptions(options) }
        switch accelerator {
        case .cpu(let threads):
            try check(
                LiteRtSetOptionsHardwareAccelerators(options, LiteRtHwAcceleratorSet(truncatingIfNeeded: kLiteRtHwAcceleratorCpu.rawValue)),
                "LiteRtSetOptionsHardwareAccelerators(cpu)"
            )
            try addCpuOptions(to: options, threads: threads)
        case .gpu:
            try check(
                LiteRtSetOptionsHardwareAccelerators(options, LiteRtHwAcceleratorSet(truncatingIfNeeded: kLiteRtHwAcceleratorGpu.rawValue)),
                "LiteRtSetOptionsHardwareAccelerators(gpu)"
            )
        }

        try check(LiteRtCreateCompiledModel(environment, model, options, &compiled), "LiteRtCreateCompiledModel")
        var full = false
        if LiteRtCompiledModelIsFullyAccelerated(compiled, &full) == kLiteRtStatusOk { fullyAccelerated = full }

        var signature: LiteRtSignature?
        try check(LiteRtGetModelSignature(model, 0, &signature), "LiteRtGetModelSignature")
        (input, inputCount) = try makeBuffer(signature: signature, isInput: true)
        (output, outputCount) = try makeBuffer(signature: signature, isInput: false)
    }

    private func addCpuOptions(to options: LiteRtOptions?, threads: Int) throws {
        var cpu: OpaquePointer?
        try check(LrtCreateCpuOptions(&cpu), "LrtCreateCpuOptions")
        defer { LrtDestroyCpuOptions(cpu) }
        try check(LrtSetCpuOptionsNumThread(cpu, Int32(threads)), "LrtSetCpuOptionsNumThread")
        var identifier: UnsafePointer<CChar>?
        var payload: UnsafeMutableRawPointer?
        var deleter: (@convention(c) (UnsafeMutableRawPointer?) -> Void)?
        try check(LrtGetOpaqueCpuOptionsData(cpu, &identifier, &payload, &deleter), "LrtGetOpaqueCpuOptionsData")
        guard let identifier, let payload, let deleter else {
            throw LiteRTError("LrtGetOpaqueCpuOptionsData", detail: "returned no payload")
        }
        var opaque: LiteRtOpaqueOptions?
        try check(LiteRtCreateOpaqueOptions(identifier, payload, deleter, &opaque), "LiteRtCreateOpaqueOptions")
        // On success the options list owns `opaque`.
        try check(LiteRtAddOpaqueOptions(options, opaque), "LiteRtAddOpaqueOptions")
    }

    private func makeBuffer(signature: LiteRtSignature?, isInput: Bool) throws -> (LiteRtTensorBuffer?, Int) {
        let what = isInput ? "input" : "output"
        var tensor: LiteRtTensor?
        if isInput {
            try check(LiteRtGetSignatureInputTensorByIndex(signature, 0, &tensor), "LiteRtGetSignatureInputTensorByIndex")
        } else {
            try check(LiteRtGetSignatureOutputTensorByIndex(signature, 0, &tensor), "LiteRtGetSignatureOutputTensorByIndex")
        }
        var type = LiteRtRankedTensorType()
        try check(LiteRtGetRankedTensorType(tensor, &type), "LiteRtGetRankedTensorType(\(what))")
        guard type.element_type == kLiteRtElementTypeFloat32 else {
            throw LiteRTError("LiteRtGetRankedTensorType(\(what))", detail: "element type \(type.element_type.rawValue), want float32")
        }
        var requirements: LiteRtTensorBufferRequirements?
        if isInput {
            try check(
                LiteRtGetCompiledModelInputBufferRequirements(compiled, 0, 0, &requirements),
                "LiteRtGetCompiledModelInputBufferRequirements"
            )
        } else {
            try check(
                LiteRtGetCompiledModelOutputBufferRequirements(compiled, 0, 0, &requirements),
                "LiteRtGetCompiledModelOutputBufferRequirements"
            )
        }
        var buffer: LiteRtTensorBuffer?
        try check(
            LiteRtCreateManagedTensorBufferFromRequirements(environment, &type, requirements, &buffer),
            "LiteRtCreateManagedTensorBufferFromRequirements(\(what))"
        )
        var bytes = 0
        let status = LiteRtGetTensorBufferPackedSize(buffer, &bytes)
        guard status == kLiteRtStatusOk, bytes > 0, bytes % MemoryLayout<Float>.size == 0 else {
            LiteRtDestroyTensorBuffer(buffer)
            throw LiteRTError("LiteRtGetTensorBufferPackedSize(\(what))", detail: "status \(status.rawValue), \(bytes) bytes")
        }
        return (buffer, bytes / MemoryLayout<Float>.size)
    }

    /// Runs the model on `values` (exactly `inputCount` floats) and returns the `outputCount` output floats.
    func run(_ values: UnsafeBufferPointer<Float>) throws -> [Float] {
        guard values.count == inputCount, let base = values.baseAddress else {
            throw LiteRTError("run", detail: "input has \(values.count) floats, model wants \(inputCount)")
        }
        var address: UnsafeMutableRawPointer?
        try check(LiteRtLockTensorBuffer(input, &address, kLiteRtTensorBufferLockModeWrite), "LiteRtLockTensorBuffer(input)")
        if let address { address.copyMemory(from: base, byteCount: inputCount * MemoryLayout<Float>.size) }
        try check(LiteRtUnlockTensorBuffer(input), "LiteRtUnlockTensorBuffer(input)")
        guard address != nil else { throw LiteRTError("LiteRtLockTensorBuffer(input)", detail: "no host address") }

        var inputs: [LiteRtTensorBuffer?] = [input]
        var outputs: [LiteRtTensorBuffer?] = [output]
        try check(LiteRtRunCompiledModel(compiled, 0, 1, &inputs, 1, &outputs), "LiteRtRunCompiledModel")

        var result = [Float](repeating: 0, count: outputCount)
        try check(LiteRtLockTensorBuffer(output, &address, kLiteRtTensorBufferLockModeRead), "LiteRtLockTensorBuffer(output)")
        if let address {
            result.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: address, count: $0.count)) }
        }
        try check(LiteRtUnlockTensorBuffer(output), "LiteRtUnlockTensorBuffer(output)")
        guard address != nil else { throw LiteRTError("LiteRtLockTensorBuffer(output)", detail: "no host address") }
        return result
    }

    private func destroy() {
        if let input { LiteRtDestroyTensorBuffer(input) }
        if let output { LiteRtDestroyTensorBuffer(output) }
        if let compiled { LiteRtDestroyCompiledModel(compiled) }
        if let model { LiteRtDestroyModel(model) }
        if let environment { LiteRtDestroyEnvironment(environment) }
        input = nil; output = nil; compiled = nil; model = nil; environment = nil
    }
}

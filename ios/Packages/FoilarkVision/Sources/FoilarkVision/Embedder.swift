// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCV
import Foundation
import os

/// Where the embedding model runs.
public enum EmbedderBackend: String, Sendable {
    case cpu = "CPU"
    case metal = "Metal"
}

public enum EmbedderError: Error, CustomStringConvertible, Sendable {
    case invalidInput(String)

    public var description: String {
        switch self {
        case .invalidInput(let message): "invalid embedder input: \(message)"
        }
    }
}

/// The card embedding model on LiteRT, the iOS port of Android's `recognition/Embedder.kt`.
///
/// Input: 1 × 224 × 224 × 3 float32 RGB in [0, 1], the rectified card squashed to a square; ImageNet normalisation is
/// inside the model. Output: the L2-normalised embedding (`dim` floats, 256 for the current packs).
///
/// The CPU path (LiteRT CompiledModel on XNNPACK) is the reference that the pack index and the Python/Android parity
/// checks use. Metal is used only when asked for, when the accelerator loads and runs every op, and when it reproduces
/// the CPU embedding of a probe image to cosine ≥ ``minMetalAgreement`` (same rule as Android's GPU path, #54);
/// otherwise the embedder falls back to the CPU and says why in ``metalUnavailableReason``.
///
/// Not thread-safe: one `embed` call at a time per instance.
public final class Embedder {
    public static let inputSize = 224
    /// The Metal embedding of the probe must match the CPU one at least this closely (cosine).
    public static let minMetalAgreement: Float = 0.995

    public let backend: EmbedderBackend
    /// Embedding size, from the model's output tensor.
    public let dim: Int
    /// CPU threads (also used for the CPU fallback of a Metal request).
    public let threads: Int
    /// Why Metal is not used although `preferMetal` was set; `nil` when Metal runs or was not requested.
    public let metalUnavailableReason: String?

    private let runner: LiteRTRunner
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Embedder")

    /// Loads the `.tflite` embedder from a file URL.
    ///
    /// - Parameters:
    ///   - threads: CPU threads for XNNPACK (Android uses 4).
    ///   - preferMetal: try the Metal accelerator first, keep it only if it agrees with the CPU.
    public init(modelURL: URL, threads: Int = 4, preferMetal: Bool = false) throws {
        let path = modelURL.path
        let cpu = try LiteRTRunner(modelPath: path, accelerator: .cpu(threads: threads))
        let inputCount = Self.inputSize * Self.inputSize * 3
        guard cpu.inputCount == inputCount else {
            throw EmbedderError.invalidInput("model input has \(cpu.inputCount) floats, expected 1×224×224×3 = \(inputCount)")
        }
        self.threads = threads
        self.dim = cpu.outputCount

        guard preferMetal else {
            runner = cpu
            backend = .cpu
            metalUnavailableReason = nil
            return
        }
        switch Self.metalRunner(modelPath: path, cpu: cpu) {
        case .success(let metal):
            runner = metal
            backend = .metal
            metalUnavailableReason = nil
        case .failure(let reason):
            Self.log.info("Metal embedder unavailable, using the CPU: \(reason.message, privacy: .public)")
            runner = cpu
            backend = .cpu
            metalUnavailableReason = reason.message
        }
    }

    /// Embeds an RGB image (row-major, 3 bytes per pixel, no row padding) of any size; it is resized to 224 × 224
    /// like Android does (OpenCV `INTER_AREA`).
    public func embed(rgbPixels: [UInt8], width: Int, height: Int) throws -> [Float] {
        guard width > 0, height > 0, rgbPixels.count == width * height * 3 else {
            throw EmbedderError.invalidInput("\(rgbPixels.count) bytes for \(width)×\(height) RGB")
        }
        return try embed(modelInput: Preprocess.modelInput(rgb: rgbPixels, width: width, height: height, size: Self.inputSize))
    }

    /// Embeds a BGRA card crop of any size, as Android's `Embedder.embed(bgrCrop)`: OpenCV `INTER_AREA` resize to
    /// 224 × 224 (squash, no crop), BGR → RGB, bytes / 255. This is the path the recognition engine uses; the resize
    /// runs in OpenCV, so it is bit-identical to Android and Python and much faster than ``embed(rgbPixels:width:height:)``.
    public func embed(image: BGRAImage) throws -> [Float] {
        try embed(modelInput: Self.modelInput(image))
    }

    /// The model input for a BGRA crop (see ``embed(image:)``).
    public static func modelInput(_ image: BGRAImage) throws -> [Float] {
        let n = inputSize
        guard let resized = FoilarkCV.resizeArea(
            image.data, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow,
            outWidth: n, outHeight: n
        ), let square = BGRAImage(data: resized, width: n, height: n) else {
            throw EmbedderError.invalidInput("OpenCV resize of a \(image.width)×\(image.height) crop failed")
        }
        return square.rgbFloats()
    }

    /// Embeds a prepared model input (224 × 224 × 3 RGB floats in [0, 1]) as is.
    public func embed(modelInput: [Float]) throws -> [Float] {
        try Self.normalized(modelInput.withUnsafeBufferPointer { try runner.run($0) })
    }

    // MARK: - Metal selection

    private struct Unavailable: Error {
        let message: String
    }

    private static func metalRunner(modelPath: String, cpu: LiteRTRunner) -> Result<LiteRTRunner, Unavailable> {
        guard let dir = metalAcceleratorDirectory() else {
            return .failure(Unavailable(message: "LiteRtMetalAccelerator.framework not found in the loaded bundles"))
        }
        let metal: LiteRTRunner
        do {
            metal = try LiteRTRunner(modelPath: modelPath, accelerator: .gpu(libraryDir: dir.path))
        } catch {
            return .failure(Unavailable(message: "Metal compile failed: \(error)"))
        }
        guard metal.fullyAccelerated else {
            return .failure(Unavailable(message: "Metal accelerator did not take every op (no GPU or unsupported ops)"))
        }
        guard metal.outputCount == cpu.outputCount, metal.inputCount == cpu.inputCount else {
            return .failure(Unavailable(message: "Metal tensors differ from the CPU (\(metal.outputCount) vs \(cpu.outputCount))"))
        }
        let probe = probeInput()
        do {
            let agreement = try probe.withUnsafeBufferPointer { p -> Float in
                let reference = try cpu.run(p)
                let candidate = try metal.run(p)
                return dot(normalized(reference), normalized(candidate))
            }
            guard agreement >= minMetalAgreement else {
                return .failure(Unavailable(message: "Metal embedding differs from the CPU (cosine \(agreement))"))
            }
            log.info("Metal embedder agrees with the CPU (cosine \(agreement, privacy: .public))")
            return .success(metal)
        } catch {
            return .failure(Unavailable(message: "Metal run failed: \(error)"))
        }
    }

    /// The directory LiteRT loads the Metal accelerator from: the `LiteRtMetalAccelerator.framework` bundle, whose
    /// executable is named after it. SwiftPM links the framework, so it is loaded with the app (or test bundle).
    public static func metalAcceleratorDirectory() -> URL? {
        let name = "LiteRtMetalAccelerator"
        var candidates: [URL] = [
            "com.google.odml.litert.LiteRtMetalAccelerator", "com.google.litert.metal_accelerator",
        ].compactMap { Bundle(identifier: $0)?.bundleURL }
        candidates += Bundle.allFrameworks.map(\.bundleURL).filter { $0.lastPathComponent == "\(name).framework" }
        for bundle in [Bundle.main, Bundle(for: Embedder.self)] {
            if let frameworks = bundle.privateFrameworksURL {
                candidates.append(frameworks.appendingPathComponent("\(name).framework"))
            }
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("\(name).framework"))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
    }

    // MARK: - Maths shared with Android

    /// Android's `Embedder.probeImage`: a deterministic, textured input (smooth gradients alone would hide precision
    /// problems); Kotlin `Int` xorshift with logical right shifts.
    static func probeInput() -> [Float] {
        let n = inputSize
        var out = [Float](repeating: 0, count: n * n * 3)
        var seed = UInt32(0x2545F491)
        for i in out.indices {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            let pixel = i / 3
            let gradient = Float((pixel % n) + (pixel / n)) / (2 * Float(n))
            out[i] = 0.6 * gradient + 0.4 * Float((seed >> 8) & 0xFF) / 255
        }
        return out
    }

    /// L2 normalisation in Float, as Android's `Embedder.normalized`.
    static func normalized(_ e: [Float]) -> [Float] {
        var n: Float = 0
        for v in e { n += v * v }
        let inv = 1 / n.squareRoot()
        return e.map { $0 * inv }
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        var s: Float = 0
        for i in a.indices { s += a[i] * b[i] }
        return s
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import CoreML
import Dispatch
import FoilarkCore
import Foundation
import Vision

/// ``NumberReader`` with Apple Vision text recognition, the iOS counterpart of Android's `MlKitNumberReader`.
///
/// `VNRecognizeTextRequest` with `.accurate`, language correction off (a collector number is not a word) and English
/// as the language. Vision has no character whitelist, so "digits and slash" is applied when choosing the text: of a
/// line's top candidates, the first that contains a `number/total` pattern wins, otherwise the top candidate. The
/// lines then go through the same ``parseCollectorNumber(_:)`` as Android's ML Kit lines.
public final class VisionNumberReader: NumberReader {
    /// Candidates looked at per text line.
    public static let candidatesPerLine = 3

    private let forceCPU: Bool
    private let queue = DispatchQueue(label: "de.fabianduerkop.foilark.vision-ocr", qos: .userInitiated)

    /// - Parameter forceCPU: run every Vision stage on the CPU. Needed on the simulator, whose Neural Engine/GPU
    ///   stand-ins fail to create Vision's inference context; on devices Vision picks the hardware.
    public init(forceCPU: Bool = VisionNumberReader.isSimulator) {
        self.forceCPU = forceCPU
    }

    public static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    public func read(_ strip: BGRAImage, onDone: @escaping @Sendable (Result<[String], any Error>) -> Void) throws {
        let forceCPU = self.forceCPU
        queue.async {
            onDone(Result { try VisionNumberReader.recognize(strip, forceCPU: forceCPU) })
        }
    }

    /// Synchronous recognition, for tests and tools.
    public func lines(in strip: BGRAImage) throws -> [String] {
        try Self.recognize(strip, forceCPU: forceCPU)
    }

    private static func recognize(_ strip: BGRAImage, forceCPU: Bool) throws -> [String] {
        guard let image = strip.cgImage() else {
            throw EmbedderError.invalidInput("number strip \(strip.width)×\(strip.height) is not a valid image")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        if forceCPU { try useCPU(request) }
        try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
        let observations = (request.results ?? []).sorted { a, b in
            // Top to bottom (Vision's y axis points up), then left to right, like ML Kit's block/line order.
            let ya = a.boundingBox.midY, yb = b.boundingBox.midY
            return abs(ya - yb) > 0.5 * min(a.boundingBox.height, b.boundingBox.height) ? ya > yb : a.boundingBox.minX < b.boundingBox.minX
        }
        return observations.compactMap { observation in
            let candidates = observation.topCandidates(candidatesPerLine).map(\.string)
            return candidates.first { parseCollectorNumber([$0]) != nil } ?? candidates.first
        }
    }

    private static func useCPU(_ request: VNRecognizeTextRequest) throws {
        for (stage, devices) in try request.supportedComputeStageDevices {
            if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }
}

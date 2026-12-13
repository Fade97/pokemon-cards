// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO

@testable import FoilarkVision

/// The iOS parity-fixture bundle (`ios/FoilarkTests/Fixtures/MANIFEST.md`), fetched by
/// `ios/scripts/ci/fetch-fixtures.sh` into `ios/FoilarkTests/Fixtures/bundle/` (git-ignored, never committed). The
/// simulator reads it straight from the host checkout. `FOILARK_FIXTURES_DIR` (on CI `TEST_RUNNER_FOILARK_FIXTURES_DIR`)
/// overrides the location.
struct FixtureBundle {
    let directory: URL
    let expected: Expected

    static func defaultDirectory(file: StaticString = #filePath) -> URL {
        if let dir = ProcessInfo.processInfo.environment["FOILARK_FIXTURES_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        // ios/Packages/FoilarkVision/Tests/FoilarkVisionTests/<file> → ios/FoilarkTests/Fixtures/bundle
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("FoilarkTests/Fixtures/bundle", isDirectory: true)
    }

    /// nil when the bundle is absent (fork PRs, local runs without the secrets).
    static func load() throws -> FixtureBundle? {
        let dir = defaultDirectory()
        let file = dir.appendingPathComponent("expected.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return FixtureBundle(directory: dir, expected: try JSONDecoder().decode(Expected.self, from: Data(contentsOf: file)))
    }

    func url(_ relative: String) -> URL { directory.appendingPathComponent(relative) }

    // MARK: - expected.json

    struct Expected: Decodable {
        struct Tolerances: Decodable {
            let quadMaxPx: Double
            let embeddingCosineMin: Float
        }

        struct FileRef: Decodable {
            let file: String
            let sha256: String
        }

        struct Pack: Decodable {
            let lang: String
            let version: Int
            let dim: Int
            let inputSize: Int
            let model: String
            let cards: Int
            let embedder: FileRef
            let corners: FileRef
            let indexFile: String
            let indexSha256: String
            let keysSha256: String
            let cardsFile: String
        }

        struct Fixture: Decodable {
            struct Detection: Decodable {
                let found: Bool
                let score: Double
                let flipped: Bool?
                let quad: [[Double]]
            }

            struct Crop: Decodable {
                let width: Int
                let height: Int
                let sha256: String
                let thumbnail16: [Int]
            }

            struct Ranked: Decodable {
                let id: String
                let score: Float
            }

            struct Number: Decodable {
                struct Printed: Decodable {
                    let text: String
                    let number: String
                    let total: String
                }

                struct OCR: Decodable {
                    let number: String
                    let total: String
                }

                let printed: Printed?
                let decides: Bool
                let ocrCheck: OCR?
                let rerankedTop5: [String]
            }

            let file: String
            let category: String
            let transform: String?
            let width: Int
            let height: Int
            let truth: String
            let truthQuad: [[Double]]
            let detection: Detection
            let learnedDetection: Detection
            let crop: Crop
            let embedding: [Float]
            let top5: [Ranked]
            let number: Number
        }

        let tolerances: Tolerances
        let pack: Pack
        let fixtures: [Fixture]
    }
}

enum TestImages {
    /// Decodes a PNG to BGRA with the stored pixel values (no colour management): the fixture photos are 8-bit RGB
    /// PNGs without colour chunks, and OpenCV's `imread` on the Python side reads the raw values too.
    static func decodeExact(_ url: URL) throws -> BGRAImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw EmbedderError.invalidInput("cannot decode \(url.lastPathComponent)")
        }
        if let raw = rawBGRA(image) { return raw }
        guard let drawn = BGRAImage(cgImage: image) else { throw EmbedderError.invalidInput("cannot draw \(url.lastPathComponent)") }
        return drawn
    }

    /// The decoder's own buffer, reordered to BGRA; nil for layouts other than 8-bit RGB(A/X).
    static func rawBGRA(_ image: CGImage) -> BGRAImage? {
        guard image.bitsPerComponent == 8, let data = image.dataProvider?.data as Data? else { return nil }
        let w = image.width, h = image.height, stride = image.bytesPerRow, bpp = image.bitsPerPixel / 8
        let alpha = image.alphaInfo
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        // Byte offsets of R, G, B inside one pixel.
        let rgb: (Int, Int, Int)
        switch (bpp, alpha, order) {
        case (3, .none, _):
            rgb = (0, 1, 2)
        case (4, .last, []), (4, .premultipliedLast, []), (4, .noneSkipLast, []),
             (4, .last, .byteOrder32Big), (4, .premultipliedLast, .byteOrder32Big), (4, .noneSkipLast, .byteOrder32Big):
            rgb = (0, 1, 2)
        case (4, .first, []), (4, .premultipliedFirst, []), (4, .noneSkipFirst, []),
             (4, .first, .byteOrder32Big), (4, .premultipliedFirst, .byteOrder32Big), (4, .noneSkipFirst, .byteOrder32Big):
            rgb = (1, 2, 3)
        case (4, .first, .byteOrder32Little), (4, .premultipliedFirst, .byteOrder32Little), (4, .noneSkipFirst, .byteOrder32Little):
            rgb = (2, 1, 0)
        case (4, .last, .byteOrder32Little), (4, .premultipliedLast, .byteOrder32Little), (4, .noneSkipLast, .byteOrder32Little):
            rgb = (3, 2, 1)
        default:
            return nil
        }
        guard data.count >= stride * h else { return nil }
        var out = Data(count: w * h * 4)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                var o = 0
                for y in 0..<h {
                    var p = y * stride
                    for _ in 0..<w {
                        dst[o] = src[p + rgb.2]
                        dst[o + 1] = src[p + rgb.1]
                        dst[o + 2] = src[p + rgb.0]
                        dst[o + 3] = 255
                        o += 4
                        p += bpp
                    }
                }
            }
        }
        return BGRAImage(data: out, width: w, height: h)
    }

    /// OpenCV `cvtColor(BGR2GRAY)` for 8-bit images (fixed point, 14 bits): Y = 0.299 R + 0.587 G + 0.114 B.
    static func gray(_ image: BGRAImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height)
        image.data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            var o = 0
            for y in 0..<image.height {
                var p = y * image.bytesPerRow
                for _ in 0..<image.width {
                    let b = Int(src[p]), g = Int(src[p + 1]), r = Int(src[p + 2])
                    out[o] = UInt8((b * 1868 + g * 9617 + r * 4899 + (1 << 13)) >> 14)
                    o += 1
                    p += 4
                }
            }
        }
        return out
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

// Ports of android `ui/share/ImageShare.kt` and the rendering half of `ShareImages.kt` (`shareLayer`): a share image is
// drawn at exactly 1080 × 1920 px, written as a PNG to the cache, and handed to the share sheet. Nothing is uploaded.

enum ShareImageError: Error {
    case notRendered
    case notEncoded
}

/// Draws a view to a PNG of exactly `ShareImageSize.pixelWidth` × `pixelHeight` pixels.
@MainActor
enum ShareImageRenderer {
    /// `view` is laid out at 360 × 640 pt and drawn at 3x (a `ShareCanvas` is that size). Like Android's `shareLayer`,
    /// a bitmap of any other size is scaled to the exact pixel size.
    static func png<Content: View>(of view: Content) throws -> Data {
        let renderer = ImageRenderer(content: view)
        renderer.scale = ShareImageSize.density
        renderer.isOpaque = true
        renderer.proposedSize = ProposedViewSize(width: ShareImageSize.width, height: ShareImageSize.height)
        guard let image = renderer.cgImage else { throw ShareImageError.notRendered }
        let exact = try sized(image)
        guard let data = UIImage(cgImage: exact, scale: 1, orientation: .up).pngData() else { throw ShareImageError.notEncoded }
        return data
    }

    /// `image` itself when it has the share size, else a copy drawn into it.
    private static func sized(_ image: CGImage) throws -> CGImage {
        if image.width == ShareImageSize.pixelWidth && image.height == ShareImageSize.pixelHeight { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: ShareImageSize.pixelWidth, height: ShareImageSize.pixelHeight)
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
        guard let result = scaled.cgImage else { throw ShareImageError.notRendered }
        return result
    }
}

/// The PNG on disk. It goes into `<temporary>/shares`; older ones are deleted first, so the folder holds at most the image
/// being shared (`ImageShare.write`).
enum ImageShare {
    static let directoryName = "shares"

    /// Writes `png` as `<name>.png`; call off the main thread when the data is large.
    static func write(_ png: Data, name: String, in base: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let directory = base.appendingPathComponent(directoryName, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        for old in (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            try? files.removeItem(at: old)
        }
        let file = directory.appendingPathComponent("\(name).png")
        try png.write(to: file, options: .atomic)
        return file
    }
}

/// What the share sheet is given: the PNG file, or the checklist text (`ImageShare.intent` / `textIntent`).
struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]

    static func image(_ file: URL) -> ShareItems { ShareItems(items: [file]) }
    static func text(_ text: String) -> ShareItems { ShareItems(items: [text]) }
}

/// The system share sheet (`UIActivityViewController`), which also offers "Save Image" and AirDrop.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

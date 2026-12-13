// SPDX-License-Identifier: GPL-3.0-or-later
import Accelerate
import CoreVideo
import Foundation

/// Retains a read-only capture buffer across the capture and analysis queues. Its base address is only
/// locked by the analysis queue. AVFoundation cannot recycle the buffer while this reference is retained.
struct ScanPixelBuffer: @unchecked Sendable {
    let value: CVPixelBuffer

    static func make(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  attributes, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    /// Rotate only admitted frames. Reconfiguring AVFoundation's buffer rotation during a live session
    /// rebuilds the capture pipeline, and rotating rejected frames would waste work.
    func upright(_ orientation: CameraOrientation) -> CVPixelBuffer? {
        let rotation: UInt8
        switch orientation {
        case .landscapeRight: return value
        case .portrait: rotation = UInt8(kRotate90DegreesClockwise)
        case .landscapeLeft: rotation = UInt8(kRotate180DegreesClockwise)
        case .portraitUpsideDown: rotation = UInt8(kRotate270DegreesClockwise)
        }
        let size = orientation.uprightSize(CGSize(width: CVPixelBufferGetWidth(value),
                                                height: CVPixelBufferGetHeight(value)))
        guard let upright = Self.make(width: Int(size.width), height: Int(size.height)),
              CVPixelBufferLockBaseAddress(value, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(value, .readOnly) }
        guard CVPixelBufferLockBaseAddress(upright, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(upright, []) }
        var source = Self.imageBuffer(for: value)
        var destination = Self.imageBuffer(for: upright)
        let background: [UInt8] = [0, 0, 0, 255]
        guard vImageRotate90_ARGB8888(&source, &destination, rotation, background,
                                      vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return upright
    }

    private static func imageBuffer(for buffer: CVPixelBuffer) -> vImage_Buffer {
        vImage_Buffer(data: CVPixelBufferGetBaseAddress(buffer),
                      height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
                      width: vImagePixelCount(CVPixelBufferGetWidth(buffer)),
                      rowBytes: CVPixelBufferGetBytesPerRow(buffer))
    }
}

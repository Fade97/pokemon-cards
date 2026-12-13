// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import Observation
import UIKit

enum CameraPermissionState: Equatable {
    case notDetermined, authorized, denied, restricted

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .restricted
        }
    }

    var message: LocalizedStringResource? {
        switch self {
        case .notDetermined:
            LocalizedStringResource("scan_camera_rationale_live", defaultValue: "Scanning needs the camera. Pictures stay on this device.")
        case .denied, .restricted:
            LocalizedStringResource("scan_camera_denied", defaultValue: "Camera access is off, so cards can't be scanned. Pictures would stay on this device.")
        case .authorized:
            nil
        }
    }

    var actionTitle: LocalizedStringResource? {
        switch self {
        case .notDetermined:
            LocalizedStringResource("scan_camera_allow", defaultValue: "Allow camera")
        case .denied, .restricted:
            LocalizedStringResource("scan_camera_settings", defaultValue: "Open app settings")
        case .authorized:
            nil
        }
    }

    @MainActor
    var settingsURL: URL? {
        switch self {
        case .denied, .restricted: URL(string: UIApplication.openSettingsURLString)
        case .notDetermined, .authorized: nil
        }
    }
}

@MainActor
@Observable
final class CameraPermission {
    private(set) var state = CameraPermissionState(AVCaptureDevice.authorizationStatus(for: .video))
    private(set) var isRequesting = false

    func refresh() {
        state = CameraPermissionState(AVCaptureDevice.authorizationStatus(for: .video))
    }

    func requestIfNeeded() async {
        refresh()
        guard state == .notDetermined, !isRequesting else { return }
        isRequesting = true
        _ = await AVCaptureDevice.requestAccess(for: .video)
        isRequesting = false
        refresh()
    }
}

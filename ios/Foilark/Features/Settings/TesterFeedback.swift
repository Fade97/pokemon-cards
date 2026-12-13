// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The tester feedback form (#88): a GitHub issue form, `.github/ISSUE_TEMPLATE/tester-feedback.yml`. Port of
/// `ui/settings/TesterFeedback.kt`. GitHub fills form fields from query parameters named like the field ids, so the
/// tester doesn't have to look up the app version or phone model. They see and can change every value before they
/// submit. Only the app version, the device model and the OS version are sent: no personal data.
///
/// The template's third field is called `android` ("Android version"); on iOS it carries the iOS version, since the
/// template belongs to the shared repository and is not part of the iOS app.
enum TesterFeedback {
    static let newIssueURL = "https://github.com/Fade97/pokemon-cards/issues/new"
    static let template = "tester-feedback.yml"
    /// For testers without a GitHub account, or who want to write privately: the contact in backend/src/privacy.ts.
    static let email = "fabian@karelo.de"

    /// The form's field id for the OS version (see the type's note).
    static let osField = "android"

    static func url(appVersion: String, device: String, os: String) -> String {
        let params = [
            ("template", template),
            ("app-version", appVersion),
            ("device", device),
            (osField, os),
        ]
        return newIssueURL + "?" + params.map { key, value in "\(key)=\(encode(value.trimmingCharacters(in: .whitespacesAndNewlines)))" }
            .joined(separator: "&")
    }

    /// A private email with the same details; the tester's mail app opens with them filled in.
    static func mailto(appName: String, appVersion: String, device: String, os: String) -> String {
        let body = "\n\n---\nApp version: \(trim(appVersion))\nPhone: \(trim(device))\niOS: \(trim(os))\n"
        return "mailto:\(email)?subject=\(encode("\(appName) feedback"))&body=\(encode(body))"
    }

    /// The maker and the model, without repeating the maker when the model already starts with it
    /// (`Build.MANUFACTURER` + `Build.MODEL`).
    static func device(manufacturer: String, model: String) -> String {
        if model.lowercased().hasPrefix(manufacturer.lowercased()) { return model }
        return "\(manufacturer) \(model)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Percent-encodes everything but the unreserved characters `A-Z a-z 0-9 - _ . *`, as `URLEncoder` does (with a
    /// space as `%20`, not `+`: the query of a GitHub URL would keep a plus literally).
    private static let unreserved = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.*"
    )

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

/// The app's own version, and the phone it runs on, for About and the feedback form.
struct AppInfo: Equatable, Sendable {
    var version: String
    var build: Int
    /// "Apple iPhone17,1".
    var device: String
    /// "26.1".
    var os: String

    /// "0.1.0 (12)".
    var versionAndBuild: String { "\(version) (\(build))" }

    /// This app on this phone (`BuildConfig.VERSION_NAME`, `Build.MODEL`, `Build.VERSION.RELEASE`).
    static var current: AppInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        let environment = ProcessInfo.processInfo.environment
        // On the simulator the machine is "arm64"; it names the simulated phone in this variable.
        let model = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)"
            : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return AppInfo(
            version: (info["CFBundleShortVersionString"] as? String) ?? "0.0.0",
            build: Int((info["CFBundleVersion"] as? String) ?? "") ?? 0,
            device: TesterFeedback.device(manufacturer: "Apple", model: model),
            os: os
        )
    }

    /// The hardware identifier (`uname -m`), e.g. "iPhone17,1".
    private static func machine() -> String {
        var system = utsname()
        uname(&system)
        let bytes = Mirror(reflecting: system.machine).children.compactMap { child -> UInt8? in
            if let value = child.value as? Int8 { return UInt8(bitPattern: value) }
            return child.value as? UInt8
        }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

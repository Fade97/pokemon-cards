// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A license of one or more libraries: the full text when the list has it, else only where to read it.
struct LicenseInfo: Equatable, Sendable {
    let name: String
    let url: String?
    let text: String?
}

/// One library the app ships, e.g. "GRDB.swift 7.12.1 · MIT License".
struct LibraryLicense: Equatable, Sendable {
    /// A stable id, e.g. `groue/GRDB.swift` (Android: Maven coordinates without version).
    let id: String
    let name: String
    let version: String?
    let website: String?
    let licenses: [LicenseInfo]
}

/// The open-source licenses screen's data (#136, android `data/licenses/OpenSourceLicenses.kt`). Android's AboutLibraries
/// plugin generates `res/raw/aboutlibraries.json` from the dependencies' POMs. iOS has no such plugin for the packages
/// (GRDB, LiteRT, OpenCV) and the font, so `OpenSourceLicenses.json` in the app bundle is kept by hand in the same
/// format, two flat lists (`libraries[]` and a `licenses` map); `OpenSourceLicensesTests` checks it against the
/// project's `LICENSE`, `APP-STORE-EXCEPTION.md` and the pinned package versions. Nothing is fetched at runtime.
enum OpenSourceLicenses {
    static let resourceName = "OpenSourceLicenses"

    private final class BundleToken {}

    /// The list in the app bundle; empty if the file is missing or broken (the screen then shows nothing, not a crash).
    static func load(bundle: Bundle = Bundle(for: BundleToken.self)) -> [LibraryLicense] {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json"), let data = try? Data(contentsOf: url) else {
            return []
        }
        return (try? parse(data)) ?? []
    }

    /// Sorted by name (case-insensitive, then id); a license without text keeps its link.
    static func parse(_ json: String) throws -> [LibraryLicense] {
        try parse(Data(json.utf8))
    }

    static func parse(_ data: Data) throws -> [LibraryLicense] {
        let root = try JSONDecoder().decode(Root.self, from: data)
        let licenses = root.licenses ?? [:]
        return (root.libraries ?? [])
            .map { library in
                LibraryLicense(
                    id: library.uniqueId,
                    name: library.name.text ?? library.uniqueId,
                    version: library.artifactVersion.text,
                    website: library.website.text,
                    licenses: (library.licenses ?? [])
                        .compactMap { key in
                            licenses[key].map { LicenseInfo(name: $0.name.text ?? key, url: $0.url.text, text: $0.content.text) }
                        }
                        .sorted { $0.name < $1.name }
                )
            }
            .sorted {
                let a = $0.name.lowercased(), b = $1.name.lowercased()
                return a == b ? $0.id < $1.id : a < b
            }
    }

    // MARK: JSON shape

    private struct Root: Decodable {
        var libraries: [Library]?
        var licenses: [String: License]?
    }

    private struct Library: Decodable {
        var uniqueId: String
        var name: String?
        var artifactVersion: String?
        var website: String?
        var licenses: [String]?
    }

    private struct License: Decodable {
        var name: String?
        var url: String?
        var content: String?
    }
}

private extension Optional where Wrapped == String {
    /// A non-blank string field, else nil (the Kotlin `text`: `isNull` or blank → null).
    var text: String? {
        guard let self, !self.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return self
    }
}

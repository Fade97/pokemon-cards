// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A license of one or more libraries: the full text when the list has it, else only where to read it
/// (Android `LicenseInfo`).
struct LicenseDocument: Equatable, Sendable {
    let name: String
    let url: String?
    let text: String?
}

/// One library or component the app ships, e.g. "GRDB.swift 7.12.1 · MIT License" (Android `LibraryLicense`).
struct OpenSourceLibrary: Equatable, Sendable, Identifiable {
    /// A stable id, e.g. `groue/GRDB.swift`.
    let id: String
    let name: String
    let version: String?
    let website: String?
    let licenses: [LicenseDocument]
}

/// Where the licenses screen reads its list from. The app reads the bundled `OpenSourceLicenses.json`
/// (`BundledLicenseSource`); previews and tests use `PreviewLicenseSource`.
protocol LicenseSource: Sendable {
    func load() async -> [OpenSourceLibrary]
}

/// The list in the app bundle: `OpenSourceLicenses.json` in the format Android's AboutLibraries plugin writes, two flat
/// lists (`libraries[]` and a `licenses` map). Nothing is fetched at runtime. Empty when the file is missing or broken:
/// the screen then shows only its introduction, not a crash.
struct BundledLicenseSource: LicenseSource {
    static let resourceName = "OpenSourceLicenses"

    var bundle: Bundle = .main

    func load() async -> [OpenSourceLibrary] {
        guard let url = bundle.url(forResource: Self.resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? LicenseListParser.parse(data)) ?? []
    }
}

/// `OpenSourceLicenses.parse` of Android: sorted by name; a license without text keeps its link.
enum LicenseListParser {
    static func parse(_ json: String) throws -> [OpenSourceLibrary] {
        try parse(Data(json.utf8))
    }

    static func parse(_ data: Data) throws -> [OpenSourceLibrary] {
        let root = try JSONDecoder().decode(Root.self, from: data)
        let licenses = root.licenses ?? [:]
        return (root.libraries ?? [])
            .map { library in
                OpenSourceLibrary(
                    id: library.uniqueId,
                    name: library.name.text ?? library.uniqueId,
                    version: library.artifactVersion.text,
                    website: library.website.text,
                    licenses: (library.licenses ?? [])
                        .compactMap { key in
                            licenses[key].map { LicenseDocument(name: $0.name.text ?? key, url: $0.url.text, text: $0.content.text) }
                        }
                        .sorted { $0.name < $1.name }
                )
            }
            .sorted {
                let a = $0.name.lowercased(), b = $1.name.lowercased()
                return a == b ? $0.id < $1.id : a < b
            }
    }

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
    /// A non-blank string field, else nil (Android's `text`).
    var text: String? {
        guard let self, !self.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return self
    }
}

/// A short list for previews, screenshots and tests: the app itself under the GPL with the App Store exception
/// (`APP-STORE-EXCEPTION.md`), and a few libraries, one of them with a link instead of a text.
struct PreviewLicenseSource: LicenseSource {
    var libraries: [OpenSourceLibrary] = PreviewLicenseSource.sample

    func load() async -> [OpenSourceLibrary] { libraries }

    static let appStoreException = """
        Additional permission under GNU GPL version 3 section 7, granted by the copyright holder of Foilark:

        If you modify this Program, or any covered work, and distribute it through Apple's App Store or a comparable app \
        distribution service whose terms of use add restrictions (such as usage rules, DRM or a limit on the number of \
        devices), you are granted permission to do so under that service's terms, even though those terms restrict the \
        recipients' rights beyond what the GNU GPL version 3 allows, provided that:

        1. the Corresponding Source of the work, as defined in the GNU GPL version 3, is made available to everyone free \
        of charge under the terms of the GNU GPL version 3, and
        2. this additional permission is kept with the source.

        You may remove this additional permission from your copy of the Program or from works based on it, as section 7 \
        of the GNU GPL version 3 allows. It covers the app (`android/`, `ios/` and the files they are built from). The \
        backend (`backend/`) stays under the GNU AGPL version 3 without this permission.
        """

    static let sample: [OpenSourceLibrary] = [
        OpenSourceLibrary(
            id: "de.fabianduerkop.foilark:foilark", name: "Foilark", version: nil,
            website: "https://github.com/Fade97/pokemon-cards",
            licenses: [
                LicenseDocument(
                    name: "GNU General Public License v3.0 or later",
                    url: "https://www.gnu.org/licenses/gpl-3.0.html",
                    text: "GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007\n\nCopyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>"
                ),
                LicenseDocument(
                    name: "Additional permission for app store distribution (GPL-3.0 section 7)",
                    url: "https://github.com/Fade97/pokemon-cards/blob/main/APP-STORE-EXCEPTION.md",
                    text: appStoreException
                ),
            ]
        ),
        OpenSourceLibrary(
            id: "groue/GRDB.swift", name: "GRDB.swift", version: "7.12.1", website: "https://github.com/groue/GRDB.swift",
            licenses: [LicenseDocument(name: "MIT License", url: "https://spdx.org/licenses/MIT.html", text: "MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software…")]
        ),
        OpenSourceLibrary(
            id: "google-ai-edge/LiteRT", name: "LiteRT", version: "2.4.1", website: "https://github.com/google-ai-edge/LiteRT",
            licenses: [LicenseDocument(name: "Apache License 2.0", url: "https://spdx.org/licenses/Apache-2.0.html", text: "Apache License\nVersion 2.0, January 2004\nhttp://www.apache.org/licenses/")]
        ),
        OpenSourceLibrary(
            id: "opencv/opencv", name: "OpenCV", version: "5.1.0", website: "https://opencv.org",
            licenses: [LicenseDocument(name: "Apache License 2.0", url: "https://spdx.org/licenses/Apache-2.0.html", text: nil)]
        ),
        OpenSourceLibrary(
            id: "schibsted/schibsted-grotesk", name: "Schibsted Grotesk", version: nil, website: nil, licenses: []
        ),
    ]
}

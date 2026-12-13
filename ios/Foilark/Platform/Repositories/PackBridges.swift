// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/*
 * Where the packs service meets the database: the pack manager writes each pack into the catalog through
 * `PackCatalogImporter`, and search reads the installed languages from the pack manager (Android
 * `PackCatalogImporter(database) { … }` in `AppContainer.packs`, `packs.installed.map { it.packs.keys }`).
 */

extension PackCatalogImporter: PackCatalogImporting {
    func importPack(lang: String, sets: [PackSet], cards: [PackCard]) async throws {
        try await `import`(lang: lang, sets: sets, cards: cards)
    }

    /// Set names in the phone's language when that pack is installed, else in English (Android
    /// `listOf(Locale.getDefault().language, "en")`).
    static func phoneLanguages() -> [String] {
        [Locale.current.language.languageCode?.identifier ?? "en", "en"]
    }
}

extension PackManager: InstalledLanguagesSource {
    /// Languages with an installed pack, now and after every install or removal.
    nonisolated func observeInstalledLanguages() -> AsyncStream<Set<String>> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                for await languages in MainActorObservation.values({ Set(self.installed.packs.keys) }) {
                    continuation.yield(languages)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

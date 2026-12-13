// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// What the search screen reads: the installed card languages and the live results over them. Android hands the
/// view model `CardSearch(catalogDao)` and `packs.installed.map { it.packs.keys }`; this is the same pair behind one
/// protocol, so the screen and its tests never see GRDB. The real source is `CollectionStoreSearchSource`.
protocol SearchSource: Sendable {
    /// Languages with an installed pack (`packs.installed.keys`). Emits the current set first and again after every
    /// change; an empty set means no pack is installed.
    func observeInstalledLanguages() -> AsyncStream<Set<String>>

    /// `CardSearch.observe`: the first page now and again whenever the catalog or the owned counts change. The stream
    /// throws when the local catalog cannot be read (`SearchResults.failed`).
    func observeSearch(
        _ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?
    ) -> AsyncThrowingStream<SearchPage, Error>
}

/// The packs side of `SearchSource`: which language packs are installed. The packs service of `AppContainer`
/// conforms to this once it exists (Android `PackRepository.installed`).
protocol InstalledLanguagesSource: Sendable {
    func observeInstalledLanguages() -> AsyncStream<Set<String>>
}

/// `SearchSource` over the FoilarkCore contracts: `CollectionStore.observeSearch` for the results and the packs
/// service for the languages.
struct CollectionStoreSearchSource: SearchSource {
    let store: any CollectionStore
    let packs: any InstalledLanguagesSource

    func observeInstalledLanguages() -> AsyncStream<Set<String>> {
        packs.observeInstalledLanguages()
    }

    func observeSearch(
        _ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?
    ) -> AsyncThrowingStream<SearchPage, Error> {
        let pages = store.observeSearch(terms, languages: languages, limit: limit, query: query)
        return AsyncThrowingStream { continuation in
            let task = Task {
                for await page in pages { continuation.yield(page) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension AsyncStream where Element == Set<String> {
    /// Emits `languages` and then stays open until the consumer stops, as a Room flow does. A stream that finished
    /// would end the view model's observation of the languages.
    static func staying(_ languages: Set<String>) -> AsyncStream<Set<String>> {
        let (stream, continuation) = AsyncStream<Set<String>>.makeStream()
        continuation.yield(languages)
        // The handler holds the continuation until the stream ends, so it is never released unfinished.
        continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        return stream
    }
}

/// The source of a screen whose services are not there (yet): no pack is installed, so the screen shows Android's
/// "No card languages are installed yet" notice.
struct NoSearchSource: SearchSource {
    func observeInstalledLanguages() -> AsyncStream<Set<String>> {
        .staying([])
    }

    func observeSearch(
        _ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?
    ) -> AsyncThrowingStream<SearchPage, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

// MARK: Resolving the source

private struct SearchSourceKey: EnvironmentKey {
    static let defaultValue: (any SearchSource)? = nil
}

extension EnvironmentValues {
    /// Overrides where the search screen reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var searchSource: (any SearchSource)? {
        get { self[SearchSourceKey.self] }
        set { self[SearchSourceKey.self] = newValue }
    }
}

extension AppContainer {
    /// The search source of the app: the collections service as a `CollectionStore` and the packs service as
    /// `InstalledLanguagesSource`. Nil until the platform layer provides both, which shows the no-packs state.
    var searchSource: (any SearchSource)? {
        guard let store = collections as? any CollectionStore,
              let packs = packs as? any InstalledLanguagesSource
        else { return nil }
        return CollectionStoreSearchSource(store: store, packs: packs)
    }
}

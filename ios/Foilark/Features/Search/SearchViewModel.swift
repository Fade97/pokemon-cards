// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// What the search list shows below the field (Android `SearchResults`).
enum SearchResults: Equatable, Sendable {
    /// Nothing typed yet.
    case idle
    /// The first search for this text is still running.
    case loading
    /// `hits` may be empty (no match); `more` when the list was cut at one page. `query` is the text they were found
    /// for: while the field already holds newer text, the list is stale and cannot be picked from (#221).
    case found(hits: [CardSearchHit], more: Bool, query: String)
    /// The local catalog could not be read.
    case failed
}

/// Android `SearchUiState`.
struct SearchUiState: Equatable, Sendable {
    /// Installed card languages, in a stable order; nil until the packs are known.
    var languages: [String]? = nil
    var results: SearchResults = .idle
}

/// The longest query the search reads; the field takes no more, so it never shows text the search ignores (#250).
let maxQueryLength = 60

/// Card search (#99) over the installed language packs. Port of `SearchViewModel.kt`. Android keeps the typed text in
/// `SavedStateHandle`; here the screen keeps the model in `@State`, so the text survives opening a card and coming
/// back. Results follow the database, so a copy added from a result's detail screen shows in the owned count.
///
/// `run()` observes the installed languages for as long as the screen is on; the screen starts it with `.task`. Every
/// change of an input (text, languages, page count, retry) cancels the running search and starts the next one, as
/// `collectLatest` does.
@MainActor
@Observable
final class SearchViewModel {
    /// The text in the field, at most `maxQueryLength` characters (`saved.getStateFlow("query")`).
    private(set) var query: String
    private(set) var state = SearchUiState()

    @ObservationIgnored private let source: any SearchSource
    @ObservationIgnored private let debounce: Duration
    /// Pages of `CardSearch.page` shown for the current query; "Show more" adds one, a new query starts at one (#218).
    @ObservationIgnored private var pages = 1
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// `debounce`: how long a new text waits for the next keystroke (Android `DEBOUNCE_MS` = 150).
    init(source: any SearchSource, query: String = "", debounce: Duration = .milliseconds(150)) {
        self.source = source
        self.query = String(query.prefix(maxQueryLength))
        self.debounce = debounce
    }

    /// Observes the installed languages and keeps the results current until the calling task is cancelled.
    func run() async {
        defer {
            searchTask?.cancel()
            searchTask = nil
        }
        var previous: Set<String>?
        for await installed in source.observeInstalledLanguages() {
            if Task.isCancelled { return }
            // `distinctUntilChanged`
            if installed == previous { continue }
            previous = installed
            languages = installed.sorted()
            restartSearch()
        }
    }

    /// The field's text as a binding target: reads the query, writes through `setQuery`.
    var fieldText: String {
        get { query }
        set { setQuery(newValue) }
    }

    func setQuery(_ text: String) {
        let next = String(text.prefix(maxQueryLength))
        guard next != query else { return }
        pages = 1
        query = next
        restartSearch()
    }

    /// The next `CardSearch.page` results of the same query, so no match is out of reach (#218).
    func showMore() {
        pages += 1
        restartSearch()
    }

    func retry() {
        restartSearch()
    }

    // MARK: Search

    /// Installed languages, sorted; nil until the first emission.
    @ObservationIgnored private var languages: [String]?

    /// The body of Android's `combine(...).collectLatest`.
    private func restartSearch() {
        searchTask?.cancel()
        searchTask = nil
        guard let languages else { return }
        state.languages = languages
        let q = query
        guard let terms = SearchTerms.parse(q), !languages.isEmpty else {
            state.results = .idle
            return
        }
        // Keep the previous list while typing; a first search, or one after idle or failed, shows loading.
        if case .found = state.results {} else { state.results = .loading }
        let limit = CardSearch.page * pages
        searchTask = Task { [weak self] in
            await self?.search(terms, query: q, languages: languages, limit: limit)
        }
    }

    private func search(_ terms: SearchTerms, query q: String, languages: [String], limit: Int) async {
        do {
            try await Task.sleep(for: debounce)
            let stream = source.observeSearch(terms, languages: Set(languages), limit: limit, query: q)
            for try await page in stream {
                try Task.checkCancellation()
                // The raw field text: the screen compares it with the field to tell stale results apart, so it must
                // never be trimmed or normalised here (#250).
                state.results = .found(hits: page.hits, more: page.more, query: q)
            }
        } catch is CancellationError {
            // A newer search took over.
        } catch {
            if !Task.isCancelled { state.results = .failed }
        }
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// A search source the test drives: the languages it emits, what each search returns, and what was asked.
final class StubSearchSource: SearchSource, @unchecked Sendable {
    struct Call: Equatable, Sendable {
        let terms: SearchTerms
        let languages: Set<String>
        let limit: Int
        let query: String?
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private var terminated = 0
    private let languageStream: AsyncStream<Set<String>>
    private let languageFeed: AsyncStream<Set<String>>.Continuation
    private var handler: @Sendable (Call) -> AsyncThrowingStream<SearchPage, Error>

    /// `languages`: emitted first; more through `emit(languages:)`. The default handler is the real `CardSearch` over
    /// the sample catalog.
    init(
        languages: Set<String>? = ["de", "en", "ja"],
        handler: (@Sendable (Call) -> AsyncThrowingStream<SearchPage, Error>)? = nil
    ) {
        let (stream, feed) = AsyncStream<Set<String>>.makeStream()
        if let languages { feed.yield(languages) }
        languageStream = stream
        languageFeed = feed
        self.handler = handler ?? { call in
            PreviewSearchSource().observeSearch(call.terms, languages: call.languages, limit: call.limit, query: call.query)
        }
    }

    func emit(languages: Set<String>) {
        languageFeed.yield(languages)
    }

    func setHandler(_ handler: @escaping @Sendable (Call) -> AsyncThrowingStream<SearchPage, Error>) {
        lock.withLock { self.handler = handler }
    }

    var calls: [Call] { lock.withLock { recorded } }
    var terminatedSearches: Int { lock.withLock { terminated } }

    func observeInstalledLanguages() -> AsyncStream<Set<String>> { languageStream }

    func observeSearch(
        _ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?
    ) -> AsyncThrowingStream<SearchPage, Error> {
        let call = Call(terms: terms, languages: languages, limit: limit, query: query)
        let handler = lock.withLock { () -> @Sendable (Call) -> AsyncThrowingStream<SearchPage, Error> in
            recorded.append(call)
            return self.handler
        }
        // Counts the searches that ended (finished, failed or cancelled), to see that a newer one cancels the older.
        return AsyncThrowingStream { continuation in
            let inner = handler(call)
            let task = Task {
                do {
                    for try await page in inner { continuation.yield(page) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                guard let self else { return }
                lock.withLock { terminated += 1 }
            }
        }
    }
}

/// A page of the sample catalog for `text`, for handlers that need to add a flag or change the hits.
private func samplePage(_ text: String, limit: Int = CardSearch.page) throws -> SearchPage {
    let terms = try XCTUnwrap(SearchTerms.parse(text))
    return CardSearch.search(terms, in: .preview, languages: ["de", "en", "ja"], limit: limit, query: text)
}

/// Port of the behaviour of android `SearchViewModel` (it has no test of its own on Android; `CardSearchTest` covers the
/// search and is ported in FoilarkCore).
@MainActor
final class SearchViewModelTests: XCTestCase {
    private var running: [Task<Void, Never>] = []

    override func tearDown() async throws {
        running.forEach { $0.cancel() }
        running = []
    }

    private func makeModel(
        _ source: StubSearchSource = StubSearchSource(), query: String = "", debounce: Duration = .milliseconds(1)
    ) -> SearchViewModel {
        let model = SearchViewModel(source: source, query: query, debounce: debounce)
        running.append(Task { await model.run() })
        return model
    }

    /// Polls until `condition` holds; the view model works on the main actor between the polls.
    private func waitUntil(
        _ message: String, timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("Timed out waiting for: \(message)", file: file, line: line)
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func found(_ model: SearchViewModel) -> (hits: [CardSearchHit], more: Bool, query: String)? {
        if case let .found(hits, more, query) = model.state.results { return (hits, more, query) }
        return nil
    }

    // MARK: Idle

    func testStartsIdleWithoutKnownLanguages() {
        let model = SearchViewModel(source: StubSearchSource(languages: nil))
        XCTAssertNil(model.state.languages)
        XCTAssertEqual(model.state.results, .idle)
    }

    func testReportsInstalledLanguagesSorted() async {
        let model = makeModel(StubSearchSource(languages: ["ja", "en", "de"]))
        await waitUntil("languages") { model.state.languages != nil }
        XCTAssertEqual(model.state.languages, ["de", "en", "ja"])
        XCTAssertEqual(model.state.results, .idle, "nothing typed yet")
    }

    func testBlankTextStaysIdle() async {
        let source = StubSearchSource()
        let model = makeModel(source)
        await waitUntil("languages") { model.state.languages != nil }
        model.setQuery("   ")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.state.results, .idle)
        XCTAssertTrue(source.calls.isEmpty, "a blank field searches nothing")
    }

    func testNoInstalledLanguageIsIdleAndSearchesNothing() async {
        let source = StubSearchSource(languages: [])
        let model = makeModel(source, query: "pikachu")
        await waitUntil("languages") { model.state.languages != nil }
        XCTAssertEqual(model.state.languages, [])
        XCTAssertEqual(model.state.results, .idle)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(source.calls.isEmpty)
    }

    // MARK: Results

    func testTypedTextShowsLoadingThenHits() async {
        let model = makeModel()
        await waitUntil("languages") { model.state.languages != nil }
        model.setQuery("pika")
        XCTAssertEqual(model.state.results, .loading, "the first search for a text shows loading")
        await waitUntil("hits") { self.found(model) != nil }
        let result = found(model)
        XCTAssertEqual(result?.query, "pika")
        XCTAssertEqual(result?.more, false)
        XCTAssertFalse(result?.hits.isEmpty ?? true)
        XCTAssertTrue(result?.hits.allSatisfy { $0.card.name.lowercased().contains("pika") } ?? false)
    }

    func testInitialQuerySearchesOnceTheLanguagesAreKnown() async {
        let model = makeModel(query: "charizard")
        await waitUntil("hits") { self.found(model) != nil }
        XCTAssertEqual(found(model)?.query, "charizard")
        XCTAssertTrue(found(model)?.hits.allSatisfy { $0.card.name.lowercased().contains("charizard") } ?? false)
    }

    func testHitsCarryOwnedCountsAndSetNames() async {
        let model = makeModel(query: "pikachu 25")
        await waitUntil("hits") { self.found(model) != nil }
        let owned = found(model)?.hits.first { $0.card.id == "sv03.5-025" && $0.card.language == "en" }
        XCTAssertEqual(owned?.owned, 1)
        XCTAssertEqual(owned?.setName, "151")
        XCTAssertEqual(owned?.printedTotal, 165)
    }

    func testNoMatchIsAnEmptyFoundResult() async {
        let model = makeModel(query: "zzzzzz")
        await waitUntil("result") { self.found(model) != nil }
        XCTAssertEqual(found(model)?.hits.count, 0)
        XCTAssertEqual(found(model)?.query, "zzzzzz")
    }

    /// The screen compares this text with the field to tell stale results apart, so it is never trimmed (#250).
    func testFoundQueryIsTheRawFieldText() async {
        let model = makeModel()
        await waitUntil("languages") { model.state.languages != nil }
        model.setQuery("  Pika ")
        await waitUntil("hits") { self.found(model) != nil }
        XCTAssertEqual(found(model)?.query, "  Pika ")
    }

    func testPreviousHitsStayWhileTheNextSearchRuns() async {
        let source = StubSearchSource()
        let model = makeModel(source, debounce: .milliseconds(200))
        await waitUntil("languages") { model.state.languages != nil }
        model.setQuery("pika")
        await waitUntil("first hits") { self.found(model) != nil }
        model.setQuery("pikac")
        XCTAssertEqual(found(model)?.query, "pika", "the list is kept, stale, while the next search runs (#221)")
        await waitUntil("second hits") { self.found(model)?.query == "pikac" }
    }

    // MARK: Query

    func testQueryIsCutAtItsMaximumLength() {
        let model = SearchViewModel(source: StubSearchSource())
        model.setQuery(String(repeating: "a", count: 90))
        XCTAssertEqual(model.query.count, maxQueryLength)
        XCTAssertEqual(maxQueryLength, 60)
        XCTAssertEqual(SearchViewModel(source: StubSearchSource(), query: String(repeating: "b", count: 90)).query.count, 60)
    }

    func testFieldTextWritesThroughSetQuery() {
        let model = SearchViewModel(source: StubSearchSource())
        model.fieldText = "Mew"
        XCTAssertEqual(model.query, "Mew")
        XCTAssertEqual(model.fieldText, "Mew")
    }

    func testTheSameTextDoesNotSearchAgain() async {
        let source = StubSearchSource()
        let model = makeModel(source)
        await waitUntil("languages") { model.state.languages != nil }
        model.setQuery("mew")
        await waitUntil("hits") { self.found(model) != nil }
        let before = source.calls.count
        model.setQuery("mew")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(source.calls.count, before)
    }

    func testDebounceCollapsesKeystrokesIntoOneSearch() async {
        let source = StubSearchSource()
        let model = makeModel(source, debounce: .milliseconds(150))
        await waitUntil("languages") { model.state.languages != nil }
        for text in ["p", "pi", "pik", "pika"] { model.setQuery(text) }
        await waitUntil("hits") { self.found(model) != nil }
        XCTAssertEqual(source.calls.map(\.query), ["pika"])
    }

    func testQueryAndLanguagesReachTheSearch() async {
        let source = StubSearchSource(languages: ["ja", "en"])
        let model = makeModel(source, query: "Pikachu 025/165")
        await waitUntil("hits") { self.found(model) != nil }
        let call = source.calls.last
        XCTAssertEqual(call?.query, "Pikachu 025/165", "the raw text, for the set-name rule (#220)")
        XCTAssertEqual(call?.languages, ["en", "ja"])
        XCTAssertEqual(call?.limit, CardSearch.page)
        XCTAssertEqual(call?.terms, SearchTerms.parse("Pikachu 025/165"))
    }

    // MARK: Pages

    func testShowMoreAsksForTheNextPageAndANewQueryStartsOver() async {
        let source = StubSearchSource { _ in
            AsyncThrowingStream { $0.yield(SearchPage(hits: [], more: true)) }
        }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("first page") { source.calls.count == 1 }
        XCTAssertEqual(source.calls.last?.limit, CardSearch.page)

        model.showMore()
        await waitUntil("second page") { source.calls.count == 2 }
        XCTAssertEqual(source.calls.last?.limit, CardSearch.page * 2)

        model.showMore()
        await waitUntil("third page") { source.calls.count == 3 }
        XCTAssertEqual(source.calls.last?.limit, CardSearch.page * 3)

        model.setQuery("pikachu ex")
        await waitUntil("new query") { source.calls.count == 4 }
        XCTAssertEqual(source.calls.last?.limit, CardSearch.page, "a new query starts at one page (#218)")
    }

    func testMoreFlagIsCarriedToTheState() async throws {
        let page = try samplePage("pikachu")
        let source = StubSearchSource { _ in
            AsyncThrowingStream { $0.yield(SearchPage(hits: page.hits, more: true)) }
        }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("hits") { self.found(model) != nil }
        XCTAssertEqual(found(model)?.more, true)
        XCTAssertEqual(found(model)?.hits, page.hits)
    }

    // MARK: Live results and languages

    /// Results follow the database: a copy added on a result's detail screen shows in the owned count (#99).
    func testLaterPagesOfTheSameSearchReplaceTheHits() async throws {
        let first = try samplePage("pikachu")
        var changed = first
        changed.hits[0].owned += 3
        let feed = PageFeed()
        let source = StubSearchSource { _ in feed.stream() }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("stream") { feed.isOpen }
        feed.send(first)
        await waitUntil("first page") { self.found(model)?.hits == first.hits }
        feed.send(changed)
        await waitUntil("changed page") { self.found(model)?.hits == changed.hits }
        XCTAssertEqual(source.calls.count, 1, "one observation, not a new search")
    }

    func testAChangeOfLanguagesSearchesAgainInTheNewOnes() async {
        let source = StubSearchSource(languages: ["en", "de"])
        let model = makeModel(source, query: "glurak")
        await waitUntil("hits") { self.found(model)?.hits.isEmpty == false }
        XCTAssertEqual(Set(found(model)?.hits.map(\.card.language) ?? []), ["de"])

        source.emit(languages: ["en"])
        await waitUntil("narrowed") { source.calls.last?.languages == ["en"] }
        await waitUntil("no German hit") { self.found(model)?.hits.isEmpty == true }
        XCTAssertEqual(model.state.languages, ["en"])
    }

    func testRemovingEveryLanguageGoesBackToIdle() async {
        let source = StubSearchSource(languages: ["en"])
        let model = makeModel(source, query: "pikachu")
        await waitUntil("hits") { self.found(model) != nil }
        source.emit(languages: [])
        await waitUntil("idle") { model.state.results == .idle }
        XCTAssertEqual(model.state.languages, [])
    }

    func testTheSameLanguagesAgainDoNotRestartTheSearch() async {
        let source = StubSearchSource(languages: ["en"])
        let model = makeModel(source, query: "pikachu")
        await waitUntil("hits") { self.found(model) != nil }
        let before = source.calls.count
        source.emit(languages: ["en"])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(source.calls.count, before, "`distinctUntilChanged`")
    }

    func testANewerSearchEndsTheOlderOne() async {
        let source = StubSearchSource { _ in AsyncThrowingStream { _ in } }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("first search") { source.calls.count == 1 }
        model.setQuery("pikachu ex")
        await waitUntil("second search") { source.calls.count == 2 }
        await waitUntil("first search ended") { source.terminatedSearches >= 1 }
    }

    func testLeavingTheScreenEndsTheObservation() async {
        let source = StubSearchSource { _ in AsyncThrowingStream { _ in } }
        let model = SearchViewModel(source: source, query: "pikachu", debounce: .milliseconds(1))
        let task = Task { await model.run() }
        await waitUntil("search") { source.calls.count == 1 }
        task.cancel()
        await task.value
        await waitUntil("observation ended") { source.terminatedSearches >= 1 }
    }

    // MARK: Failure

    func testAnUnreadableCatalogFailsAndRetryTriesAgain() async {
        let source = StubSearchSource { _ in
            AsyncThrowingStream { $0.finish(throwing: PreviewSearchError.unreadable) }
        }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("failure") { model.state.results == .failed }

        source.setHandler { call in
            PreviewSearchSource().observeSearch(call.terms, languages: call.languages, limit: call.limit, query: call.query)
        }
        model.retry()
        XCTAssertEqual(model.state.results, .loading, "after a failure the next search shows loading")
        await waitUntil("hits") { self.found(model) != nil }
        XCTAssertEqual(source.calls.count, 2)
    }

    func testTypingAfterAFailureSearchesAgain() async {
        let source = StubSearchSource { _ in
            AsyncThrowingStream { $0.finish(throwing: PreviewSearchError.unreadable) }
        }
        let model = makeModel(source, query: "pikachu")
        await waitUntil("failure") { model.state.results == .failed }
        model.setQuery("pikachu ex")
        XCTAssertEqual(model.state.results, .loading)
        await waitUntil("failure again") { source.calls.count == 2 && model.state.results == .failed }
    }

    func testClearingTheFieldReturnsToIdle() async {
        let model = makeModel(query: "pikachu")
        await waitUntil("hits") { self.found(model) != nil }
        model.setQuery("")
        XCTAssertEqual(model.state.results, .idle)
    }

    // MARK: Sources

    func testWithoutServicesTheScreenHasNoLanguages() async {
        let model = makeModelWithoutServices()
        await waitUntil("languages") { model.state.languages != nil }
        XCTAssertEqual(model.state.languages, [], "Android's no-packs state")
        XCTAssertEqual(model.state.results, .idle)
    }

    private func makeModelWithoutServices() -> SearchViewModel {
        let model = SearchViewModel(source: NoSearchSource(), query: "pikachu", debounce: .milliseconds(1))
        running.append(Task { await model.run() })
        return model
    }

    func testTheContainerHasNoSearchSourceUntilItsServicesExist() {
        XCTAssertNil(AppContainer(defaults: UserDefaults(suiteName: "SearchViewModelTests.\(UUID())")!).searchSource)
    }
}

/// A search stream the test pushes pages into.
private final class PageFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<SearchPage, Error>.Continuation?

    var isOpen: Bool { lock.withLock { continuation != nil } }

    func stream() -> AsyncThrowingStream<SearchPage, Error> {
        AsyncThrowingStream { continuation in
            lock.withLock { self.continuation = continuation }
        }
    }

    func send(_ page: SearchPage) {
        _ = lock.withLock { continuation?.yield(page) }
    }
}

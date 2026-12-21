// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// A clock the test moves by hand (`ReviewViewModel`'s settle time).
final class TestUptime: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 1_000

    var now: Int64 { lock.withLock { value } }

    func advance(_ milliseconds: Int64) { lock.withLock { value += milliseconds } }
}

/// `ReviewContributions` that records what Review sends.
final class RecordingContributions: ReviewContributions, @unchecked Sendable {
    struct Contributed: Equatable {
        var cardId: String
        var language: String
        var predicted: CardKey?
    }

    private let lock = NSLock()
    private var _contributed: [Contributed] = []
    private var _withdrawn: [Int64] = []
    private var _notCards: [CardKey?] = []
    private var nextId: Int64 = 41
    let collectsNotCards: Bool

    init(collectsNotCards: Bool = false) { self.collectsNotCards = collectsNotCards }

    var contributed: [Contributed] { lock.withLock { _contributed } }
    var withdrawn: [Int64] { lock.withLock { _withdrawn } }
    var notCards: [CardKey?] { lock.withLock { _notCards } }

    func contribute(cardId: String, language: String, crop: Data, predicted: CardKey?) async throws -> Int64? {
        lock.withLock {
            _contributed.append(Contributed(cardId: cardId, language: language, predicted: predicted))
            nextId += 1
            return nextId
        }
    }

    func withdraw(id: Int64) async throws { lock.withLock { _withdrawn.append(id) } }

    func contributeNotCard(crop: Data, predicted: CardKey?) async throws -> Int64? {
        lock.withLock {
            _notCards.append(predicted)
            return 99
        }
    }
}

/// A view model running over the sample queue, with the observation started and a clock the test moves.
@MainActor
struct ReviewHarness {
    let model: ReviewViewModel
    let repository: PreviewReviewRepository
    let uptime: TestUptime
    let contributions: RecordingContributions
    let observation: Task<Void, Never>

    /// Starts the model over `repository` and returns once the queue has loaded.
    static func start(
        _ sample: PreviewReviewRepository.Sample = .three,
        target: CollectionEntity? = nil,
        contributions: RecordingContributions = RecordingContributions(),
        repository: PreviewReviewRepository? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> ReviewHarness {
        let repository = repository ?? PreviewReviewRepository(items: sample, target: target)
        let uptime = TestUptime()
        let model = ReviewViewModel(repository: repository, contributions: contributions, uptimeMs: { uptime.now })
        let observation = Task { await model.run() }
        let harness = ReviewHarness(
            model: model, repository: repository, uptime: uptime, contributions: contributions, observation: observation
        )
        await waitFor("the queue loads", file: file, line: line) { !model.state.loading }
        return harness
    }

    func stop() { observation.cancel() }

    /// Waits for the write an action started, then for the queue's next emission to show.
    func idle() async {
        await model.waitUntilIdle()
        await Task.yield()
    }
}

/// Polls `condition` on the main actor until it holds, or fails after `timeout`.
@MainActor
func waitFor(
    _ message: String,
    timeout: Duration = .seconds(10),
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline {
            XCTFail("timed out waiting until \(message)", file: file, line: line)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

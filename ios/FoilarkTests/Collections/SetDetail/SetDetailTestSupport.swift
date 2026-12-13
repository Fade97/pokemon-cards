// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// A view model over `MemorySetDetailSource` and `MemorySetDetailSettings`, running, with the pieces the tests poke.
@MainActor
struct SetDetailRig {
    let model: SetDetailViewModel
    let source: MemorySetDetailSource
    let settings: MemorySetDetailSettings
    let task: Task<Void, Never>
}

@MainActor
class SetDetailTestCase: XCTestCase {
    /// Records which sets a milestone was asked for, in the languages they were asked in.
    final class MilestoneLog: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []

        var asked: [String] { lock.withLock { entries } }

        func record(_ entry: String) { lock.withLock { entries.append(entry) } }
    }

    /// Makes the model and starts it. `celebrate` answers the milestone check; the task ends with the test.
    func makeRig(
        library: SetDetailLibrary = .preview151,
        languages: Set<String> = [],
        settings: MemorySetDetailSettings = MemorySetDetailSettings(),
        celebrate: @escaping @MainActor (String, String, [CopyWithCard]) async -> Milestone? = { _, _, _ in nil },
        now: @escaping @Sendable () -> Int64 = { 1_800_000_000_000 },
        run: Bool = true
    ) -> SetDetailRig {
        let source = MemorySetDetailSource(library)
        let model = SetDetailViewModel(
            setId: SetDetailLibrary.setId, languages: languages, source: source, settings: settings, celebrate: celebrate,
            now: now
        )
        let task = Task { @MainActor in
            if run { await model.run() }
        }
        addTeardownBlock { task.cancel() }
        return SetDetailRig(model: model, source: source, settings: settings, task: task)
    }

    /// Waits until `condition` holds; fails the test after ten seconds.
    func until(_ message: String, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("timed out: \(message)")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Waits for the set to be on screen.
    func loaded(_ rig: SetDetailRig) async throws {
        try await until("the set loads") { !rig.model.loading }
    }
}

/// A slot without a card, for the rules that only look at the number and whether it is owned.
func setDetailSlot(_ id: String, owned: Bool) -> SetSlot {
    SetSlot(localId: id, card: nil, owned: owned, copies: owned ? 1 : 0)
}

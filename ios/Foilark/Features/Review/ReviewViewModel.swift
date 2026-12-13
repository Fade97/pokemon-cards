// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation
import os

/// One pass through the queue: the item in front, the user's draft for it and the pass's progress.
struct ReviewUiState: Sendable {
    var loading = true
    var current: ReviewItem?
    var draft = ReviewDraft()
    /// 1-based position of `current` in this pass, and the pass's length.
    var position = 0
    var total = 0
    var confirmed = 0
    var skipped = 0
    /// Items waiting in the queue, skipped ones included: the Scan screen's badge shows the same number.
    var waiting = 0
    /// A confirm, discard or "not a card" of `current` is still being written (#248). The item stays on screen with its
    /// actions off until the write succeeds, so the queue never moves on before the outcome is known (#250).
    var saving = false
    /// Confirming `current` failed last time: the screen says so, and the item stays in the queue (#248).
    var saveFailed = false
}

/// The last confirmation, which Undo can take back: the card it added and the user's choices for it.
struct ReviewUndo: Sendable {
    var confirmed: ConfirmedReview
    var candidate: ReviewCandidate
    var draft: ReviewDraft
    /// The crop queued for the open dataset, withdrawn again on Undo.
    var contributionId: Int64?
}

/// The review screen (#9). Port of `ui/review/ReviewViewModel.kt`. Skipped items stay in the queue (moved to its back)
/// but leave this pass, so the pass ends; `reviewSkippedAgain()` starts a new pass over them. Drafts are kept per item
/// and stored on the item (#141), so neither Skip, leaving Review nor the app being killed loses the choices.
///
/// The last confirmation can be undone (#98): the copy it added is removed, the item returns to the queue where it was,
/// with the draft the user had chosen, and the pass's count goes back. Only the last confirmation is kept, and Undo
/// forgets it at once, so pressing twice can never remove a second copy.
///
/// `run()` observes the queue for as long as the screen is on; the screen starts it with `.task`.
@MainActor
@Observable
final class ReviewViewModel {
    /// How long a newly shown item ignores Confirm, Review later and Remove: longer than a double tap (#248).
    static let settleMs: Int64 = 700

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "ReviewViewModel")

    /// Where Confirm adds the card besides All Cards: the scan target chosen now (#139); nil is All Cards only.
    private(set) var target: CollectionEntity?
    private(set) var undo: ReviewUndo?

    private var items: [ReviewItem] = []
    private var loaded = false
    private var skippedInPass: Set<Int64> = []
    private var confirmedInPass = 0
    /// Drafts of this screen's life; each change is also stored on its item (`persist`) for the next one.
    private var drafts: [Int64: ReviewDraft] = [:]
    /// Ids of items being written; a double tap must not confirm the same item twice.
    private var busy: Set<Int64> = []
    /// Items written successfully (confirmed or removed): they leave the screen at once, before the queue's next
    /// emission drops them, so the finished item can never come back with its actions on (#250). Undo takes its item
    /// out again.
    private var written: Set<Int64> = []
    /// The item whose confirmation failed last (#248), until the next confirm.
    private var failed: Int64?
    /// The item on screen and since when (`uptimeMs`), set by the screen when it shows one.
    @ObservationIgnored private var shown: (id: Int64, since: Int64)?

    @ObservationIgnored private let repository: any ReviewRepository
    @ObservationIgnored private let contributions: any ReviewContributions
    @ObservationIgnored private let uptimeMs: @Sendable () -> Int64
    /// The last ordered write: draft writes and picks from search run one after the other, in call order.
    @ObservationIgnored private var orderedTail: Task<Void, Never>?
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    init(
        repository: any ReviewRepository,
        contributions: any ReviewContributions = NoReviewContributions(),
        uptimeMs: @escaping @Sendable () -> Int64 = { Int64(ProcessInfo.processInfo.systemUptime * 1000) }
    ) {
        self.repository = repository
        self.contributions = contributions
        self.uptimeMs = uptimeMs
    }

    // MARK: Observing

    /// Observes the queue and the scan target until the calling task is cancelled.
    func run() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [repository] in
                for await next in repository.observeItems() {
                    if Task.isCancelled { return }
                    await self.received(next)
                }
            }
            group.addTask { [repository] in
                for await next in repository.observeScanTarget() {
                    if Task.isCancelled { return }
                    await self.receivedTarget(next)
                }
            }
        }
    }

    private func received(_ next: [ReviewItem]) {
        items = next
        loaded = true
    }

    private func receivedTarget(_ next: CollectionEntity?) {
        target = next
    }

    /// The screen state: an item being written stays in view (its actions off) until it succeeds or fails (#250).
    var state: ReviewUiState {
        let open = items.filter { !skippedInPass.contains($0.id) && !written.contains($0.id) }
        let current = open.first
        let done = confirmedInPass + skippedInPass.count
        var out = ReviewUiState()
        out.loading = !loaded
        out.current = current
        if let current {
            out.draft = draft(for: current)
        }
        out.position = done + 1
        out.total = done + open.count
        out.confirmed = confirmedInPass
        out.skipped = skippedInPass.count
        out.waiting = items.count
        out.saving = !busy.isEmpty
        out.saveFailed = current != nil && current?.id == failed
        return out
    }

    private func draft(for item: ReviewItem) -> ReviewDraft {
        let draft = drafts[item.id] ?? defaultDraft(item)
        guard let card = item.candidates.first(where: { $0.rank == draft.rank })?.card else { return draft }
        return draft.forCard(card.printings, checkVariant: needsVariantCheck(setId: card.setId, printings: card.printings))
    }

    /// The draft when the screen comes back without its in-memory one (leaving Review, a restart): what the item stores
    /// (#141), and a card the user found in search stays chosen (#140).
    private func defaultDraft(_ item: ReviewItem) -> ReviewDraft {
        let picked = item.candidates.first(where: { $0.isPickedByHand })?.rank
        return ReviewDraft.restore(item.entity, ranks: item.candidates.map(\.rank), pickedRank: picked)
    }

    // MARK: Settling (#248)

    /// The screen shows item `itemId` now; its actions wait `settleMs` (#248).
    func onShown(_ itemId: Int64) {
        if shown?.id != itemId { shown = (itemId, uptimeMs()) }
    }

    /// Whether `itemId` has been on screen long enough to act on (#248). Saving is quick, so a double tap on Confirm
    /// otherwise confirmed the next card the moment it appeared under the finger, before anyone saw it.
    private func settled(_ itemId: Int64) -> Bool {
        guard let shown else { return true }
        return shown.id != itemId || uptimeMs() - shown.since >= Self.settleMs
    }

    // MARK: Draft

    private func editDraft(_ change: (ReviewDraft) -> ReviewDraft) {
        // The choices on screen are the ones being saved: none changes until the write is done (#250).
        guard busy.isEmpty else { return }
        let s = state
        guard let item = s.current else { return }
        let draft = change(s.draft)
        drafts[item.id] = draft
        persist(item.id, draft)
    }

    /// Writes `draft` to the item (#141), after earlier writes, so the last tap is the last write.
    private func persist(_ itemId: Int64, _ draft: ReviewDraft) {
        let stored = draft.stored()
        launchOrdered { [repository] in
            do {
                _ = try await repository.saveDraft(
                    itemId: itemId, rank: stored.rank, finish: stored.finish, edition: stored.edition,
                    condition: stored.condition, quantity: stored.quantity
                )
            } catch {
                Self.log.error("saving the draft of review item \(itemId) failed: \(String(describing: error))")
            }
        }
    }

    func selectCandidate(_ rank: Int) { editDraft { $0.withRank(rank) } }
    func setFinish(_ finish: Finish) { editDraft { $0.withFinish(finish) } }
    func setEdition(_ edition: Edition) { editDraft { $0.withEdition(edition) } }
    func setCondition(_ condition: Condition) { editDraft { $0.withCondition(condition) } }
    func changeQuantity(_ delta: Int) { editDraft { $0.withQuantity(delta) } }

    /// The card the user found in search for item `itemId` (#129): it becomes the item's chosen candidate, and the
    /// finish, edition and condition picked so far stay.
    func useCard(itemId: Int64, cardId: String, language: String) {
        if busy.contains(itemId) || written.contains(itemId) { return }
        // After the draft writes queued before, so none of them can put the old rank back.
        launchOrdered { [repository] in
            do {
                let picked = try await repository.pickCard(itemId: itemId, cardId: cardId, language: language)
                // Confirmed or removed meanwhile.
                guard let picked else { return }
                // pickCard stored the rank; without an in-memory draft the stored one (with that rank) applies.
                self.picked(itemId: itemId, rank: picked.rank)
            } catch {
                Self.log.error("picking \(cardId) for review item \(itemId) failed: \(String(describing: error))")
            }
        }
    }

    private func picked(itemId: Int64, rank: Int) {
        if let draft = drafts[itemId] { drafts[itemId] = draft.withRank(rank) }
    }

    // MARK: Actions

    func confirm() {
        // One write at a time (#248): while the last one runs, the item on screen is already the next one.
        guard busy.isEmpty else { return }
        let s = state
        guard let item = s.current, settled(item.id) else { return }
        let draft = s.draft
        guard draft.canConfirm, let finish = draft.finish, let edition = draft.edition else { return }
        let id = item.id
        busy.insert(id)
        failed = nil
        let candidate = item.candidates.first { $0.rank == draft.rank }
        // The scanner's top match, kept with the contribution when the user picked another card: a hard negative (#244).
        let predicted: CardKey? = item.candidates.first { $0.rank == 0 }.flatMap { top in
            guard let candidate, top.card.key != candidate.card.key else { return nil }
            return top.card.key
        }
        launch { [repository, contributions] in
            do {
                let targetUuid = await repository.scanTargetUuid()
                let confirmed = try await repository.confirm(
                    itemId: id, rank: draft.rank, finish: finish, edition: edition, condition: draft.condition,
                    quantity: draft.quantity, targetUuid: targetUuid
                )
                self.confirmedWritten(id)
                var contribution: Int64?
                if let candidate, let crop = confirmed.cropJpeg {
                    do {
                        contribution = try await contributions.contribute(
                            cardId: candidate.card.id, language: candidate.card.language, crop: crop, predicted: predicted
                        )
                    } catch {
                        Self.log.error("queueing the contribution failed: \(String(describing: error))")
                    }
                }
                self.setUndo(candidate.map {
                    ReviewUndo(confirmed: confirmed, candidate: $0, draft: draft, contributionId: contribution)
                })
            } catch {
                Self.log.error("confirming review item \(id) failed: \(String(describing: error))")
                // It comes back on screen with a note instead of vanishing without a word (#248).
                self.markFailed(id)
            }
            self.finishWrite(id)
        }
    }

    private func confirmedWritten(_ id: Int64) {
        written.insert(id)
        confirmedInPass += 1
        drafts[id] = nil
    }

    private func setUndo(_ value: ReviewUndo?) { undo = value }
    private func markFailed(_ id: Int64) { failed = id }
    private func finishWrite(_ id: Int64) { busy.remove(id) }

    /// Takes back the last confirmation; does nothing when there is none (or it was already taken back).
    func undoConfirm() {
        guard let undo else { return }
        self.undo = nil
        let id = undo.confirmed.item.id
        launch { [repository, contributions] in
            // An undone confirmation may have been the wrong card: its crop must not reach the dataset with that label.
            if let contributionId = undo.contributionId { try? await contributions.withdraw(id: contributionId) }
            do {
                if try await repository.undoConfirm(undo.confirmed) {
                    self.restored(undo)
                } else {
                    Self.log.warning("undo of review item \(id): its copy is already gone")
                }
            } catch {
                Self.log.error("undoing review item \(id) failed: \(String(describing: error))")
            }
        }
    }

    private func restored(_ undo: ReviewUndo) {
        let id = undo.confirmed.item.id
        written.remove(id)
        drafts[id] = undo.draft
        persist(id, undo.draft)
        skippedInPass.remove(id)
        confirmedInPass = max(0, confirmedInPass - 1)
    }

    func skip() {
        guard busy.isEmpty else { return }
        guard let item = state.current, settled(item.id) else { return }
        let id = item.id
        skippedInPass.insert(id)
        launch { [repository] in
            do { _ = try await repository.skip(itemId: id) } catch {
                Self.log.error("skipping \(id) failed: \(String(describing: error))")
            }
        }
    }

    /// Not a card, or a scan not worth keeping: removes the item and its crop.
    func discard() {
        guard busy.isEmpty else { return }
        guard let item = state.current, settled(item.id) else { return }
        let id = item.id
        busy.insert(id)
        launch { [repository] in
            do {
                _ = try await repository.discard(itemId: id)
                self.discardedWritten(id)
            } catch {
                Self.log.error("discarding \(id) failed: \(String(describing: error))")
            }
            self.dropDraft(id)
            self.finishWrite(id)
        }
    }

    private func discardedWritten(_ id: Int64) { written.insert(id) }
    private func dropDraft(_ id: Int64) { drafts[id] = nil }

    /// Whether this build offers `notACard()` (#244): debug builds only.
    var collectsNotCards: Bool { contributions.collectsNotCards }

    /// The scan shows no card at all (#244): removes it like `discard()` and, when the user contributes, sends the crop
    /// with the card it was taken for, as a negative for training. Debug builds only (`collectsNotCards`).
    func notACard() {
        guard busy.isEmpty else { return }
        guard let item = state.current, settled(item.id) else { return }
        let id = item.id
        let predicted = item.candidates.first { $0.rank == 0 }?.card.key
        busy.insert(id)
        launch { [repository, contributions] in
            do {
                // Read before the discard deletes the crop.
                let cropURL = item.cropURL
                let crop = await Task.detached { try? Data(contentsOf: cropURL) }.value
                let removed = try await repository.discard(itemId: id)
                self.discardedWritten(id)
                if removed, let crop { _ = try await contributions.contributeNotCard(crop: crop, predicted: predicted) }
            } catch {
                Self.log.error("reporting \(id) as not a card failed: \(String(describing: error))")
            }
            self.dropDraft(id)
            self.finishWrite(id)
        }
    }

    /// Starts a new pass over the items skipped in this one.
    func reviewSkippedAgain() {
        skippedInPass = []
        confirmedInPass = 0
    }

    /// Debug builds: fills the queue with sample scans, so the screen can be checked without a camera.
    func addSampleItems() {
        #if DEBUG
        launch { [repository] in
            do { try await repository.addSampleItems() } catch {
                Self.log.error("sample items failed: \(String(describing: error))")
            }
        }
        #endif
    }

    // MARK: Tasks

    /// Runs a write on the main actor, so the state changes it makes are ordered with the screen's.
    private func launch(_ body: @escaping @MainActor @Sendable () async -> Void) {
        let key = UUID()
        tasks[key] = Task { [weak self] in
            await body()
            self?.tasks[key] = nil
        }
    }

    /// Like `launch`, but starts only when the earlier ordered writes are done (Kotlin `Mutex`, which is fair).
    private func launchOrdered(_ body: @escaping @MainActor @Sendable () async -> Void) {
        let key = UUID()
        let previous = orderedTail
        let task = Task { [weak self] in
            await previous?.value
            await body()
            self?.tasks[key] = nil
        }
        orderedTail = task
        tasks[key] = task
    }

    /// Returns when every started write has finished (tests).
    func waitUntilIdle() async {
        while let task = tasks.values.first {
            await task.value
            // A finished task removes itself; guard against one that has not yet.
            await Task.yield()
        }
    }
}

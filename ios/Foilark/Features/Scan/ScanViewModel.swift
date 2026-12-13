// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation
import os

/// The result of loading recognition for the Scan screen (Android `loadEngine`).
enum ScanEngineLoad: Sendable {
    case loaded(any ScanEngine)
    /// No language is installed and usable; `broken` failed their checks.
    case noLanguages(broken: Set<String>)
    case failed(message: String)
}

/// The language packs as the Scan screen sees them: what is still on its way, and the engine over what is installed.
/// `PackManager` is the app's implementation.
@MainActor
protocol ScanPackSource: AnyObject {
    /// Chosen languages not installed yet (Android `packs.wanted - installed.packs.keys`).
    var pendingLanguages: Set<String> { get }
    var syncState: PackSyncState { get }
    /// Changes when a pack or the model is installed, replaced or removed (not when a pack is only marked broken).
    var installedKey: String { get }
    /// Checks and loads the installed packs and builds the engine over them; reports broken packs back.
    func loadScanEngine() async -> ScanEngineLoad
}

/**
 * Live scanning (#8), port of `ui/scan/ScanViewModel.kt`. Frames from a `FrameSource` go through the `ScanPipeline`
 * (detect → gate → embed → kNN, OCR for undecided cards, `LiveScanDecider`); confident cards go straight into All
 * Cards and the chosen scan target (undoable), unsure ones into the review queue. All writes go through `ScanServices`;
 * a missing service turns its part off.
 */
@MainActor
@Observable
final class ScanViewModel {
    private(set) var engineState: ScanEngineState = .loading
    private(set) var viewfinder = Viewfinder()
    private(set) var tray = ScanTray()
    private(set) var paused = false
    private(set) var reviewCount = 0
    /// The custom collection scans also go into (#139); nil is All Cards only.
    private(set) var target: CollectionEntity?
    /// Custom collections the user can scan into.
    private(set) var collections: [CollectionSummary] = []
    /// The first-run goal (#174); nil once it is behind the user.
    private(set) var firstGoal: FirstGoal.State?
    /// The latest set milestone a scan of this session reached (#169); nil before any.
    private(set) var milestone: Milestone?
    /// The session receipt (#163), while `observeReceipt` runs.
    private(set) var receipt: SessionReceipt?

    /// This visit of the Scan screen: its copies go into the session ledger under this id (#163).
    let sessionId: String

    @ObservationIgnored let services: ScanServices
    @ObservationIgnored let settings: AppSettingsStore
    @ObservationIgnored let packs: (any ScanPackSource)?
    @ObservationIgnored private let pipeline: ScanPipeline
    @ObservationIgnored private weak var frameSource: (any FrameSource)?
    @ObservationIgnored private var goalStart: Int?
    @ObservationIgnored private var goalReachedHere = false
    @ObservationIgnored private var targetTask: Task<Void, Never>?
    @ObservationIgnored private var engineTask: Task<Void, Never>?
    @ObservationIgnored private var engineGeneration = 0
    /// Background work started by decisions (saves, price fetches); tests wait for it with `settle()`.
    @ObservationIgnored private var pending: [Task<Void, Never>] = []

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Scan")

    init(
        services: ScanServices,
        settings: AppSettingsStore,
        packs: (any ScanPackSource)?,
        pipeline: ScanPipeline = ScanPipeline(),
        sessionId: String = UUID().uuidString
    ) {
        self.services = services
        self.settings = settings
        self.packs = packs
        self.pipeline = pipeline
        self.sessionId = sessionId
        if packs == nil { engineState = .noLanguages(broken: []) }
        if settings.firstGoalDone { firstGoal = nil }
    }

    // MARK: Derived state

    /// The user's main market, for the price of a hit and the session total (#162).
    var priceSource: PriceSource { ScanLabels.priceSource(settings.priceSource) }

    /// Whether the user has scanned before; until then the tray explains how scanning works (#162).
    var introSeen: Bool { settings.scanIntroSeen }

    /// Chosen languages still on their way while none is installed (first run), for the no-languages message.
    var packWait: PackWait? {
        guard let packs else { return nil }
        return PackWait.of(pending: packs.pendingLanguages, sync: packs.syncState, mobileData: settings.packsOnMobileData)
    }

    /// The hit on screen, once its copy is saved: its price and whether it was wanted (#162).
    var hit: LastScan.Added? { hitFor(tray.latest, decision: viewfinder.decision) }

    /// The camera is on and recognition can work: the dark camera ground runs up behind the status bar (#218).
    var isLive: Bool {
        switch engineState {
        case .failed, .noLanguages: false
        case .loading, .ready: true
        }
    }

    // MARK: Lifecycle

    /// Observes the review count, the collections, the scan target and the first-run goal while the screen is on.
    func run() async {
        if let milestones = services.milestones {
            // Milestones reached before #169 count as celebrated; do it before the first new card can reach one.
            try? await milestones.seed()
        }
        observeTarget()
        await withTaskGroup(of: Void.self) { group in
            if let queue = services.reviewQueue {
                group.addTask { @MainActor [weak self] in
                    for await count in queue.observeCount() { self?.reviewCount = count }
                }
            }
            if let store = services.collections {
                group.addTask { @MainActor [weak self] in
                    for await list in store.observeCustomCollections() {
                        self?.collections = list.filter { $0.kind == .custom }
                    }
                }
            }
            if let scans = services.scans, !settings.firstGoalDone {
                group.addTask { @MainActor [weak self] in
                    for await cards in scans.observeCardCount() {
                        guard let self, await self.updateFirstGoal(cards: cards) else { break }
                    }
                }
            }
        }
        targetTask?.cancel()
    }

    /// Loads recognition over the installed packs (again when they change). Without a GPU every frame costs several
    /// times more; fewer frames keep the phone cool and the preview smooth (`CPU_FRAME_INTERVAL_MS`).
    func loadEngine() async {
        engineGeneration += 1
        let generation = engineGeneration
        engineTask?.cancel()
        await pipeline.setEngine(nil)
        guard let packs else {
            engineState = .noLanguages(broken: [])
            return
        }
        engineState = .loading
        let load = await packs.loadScanEngine()
        guard generation == engineGeneration else { return }
        switch load {
        case let .noLanguages(broken):
            engineState = .noLanguages(broken: broken)
        case let .failed(message):
            Self.log.error("recognition engine failed to load: \(message, privacy: .public)")
            engineState = .failed(message: message)
        case let .loaded(engine):
            await pipeline.setEngine(engine)
            guard generation == engineGeneration else { return }
            engineState = .ready(cards: engine.cardCount, backend: .cpu)
            frameSource?.setAnalysisMode(.cpu)
            // Metal compiles in the background (Android tries the GPU delegate at load); the CPU runs meanwhile.
            engineTask = Task { [weak self] in
                await engine.startAcceleration()
                let backend = await engine.settledBackend()
                guard let self, !Task.isCancelled, generation == self.engineGeneration else { return }
                self.engineState = .ready(cards: engine.cardCount, backend: backend)
                self.frameSource?.setAnalysisMode(backend == .gpu ? .gpu : .cpu)
            }
        }
    }

    /// Starts delivering `source`'s frames to the pipeline.
    func attach(_ source: any FrameSource) {
        frameSource = source
        if case let .ready(_, backend) = engineState { source.setAnalysisMode(backend == .gpu ? .gpu : .cpu) }
        source.setPaused(paused)
        source.start(deliver: frameHandler())
    }

    func detach() {
        frameSource?.stop()
        frameSource = nil
    }

    /// The frame source's handler: the frame is copied by the engine (`ScanFrameMaker`) and analysed off the main actor.
    nonisolated func frameHandler(maker: @escaping @Sendable (ScanPixelBuffer) -> ScanFrame? = ScanFrameMaker.make) -> ScanFrameHandler {
        let pipeline = pipeline
        return { [weak self] buffer, area in
            guard let frame = maker(ScanPixelBuffer(value: buffer)) else { return }
            guard let output = await pipeline.analyze(frame, area: area) else { return }
            await self?.apply(output)
        }
    }

    /// Analyses one prepared frame (tests and the still-image source use this directly).
    func analyze(_ frame: ScanFrame, area: PixelRect? = nil) async {
        let area = area ?? ScanGuide.forFrame(width: frame.width, height: frame.height).searchArea
        guard let output = await pipeline.analyze(frame, area: area) else { return }
        apply(output)
    }

    func apply(_ output: ScanFrameOutput) {
        viewfinder = output.viewfinder
        if let decision = output.decision { onDecision(decision) }
    }

    func setPaused(_ value: Bool) {
        paused = value
        frameSource?.setPaused(value)
        // After a pause the card in view is a new situation; don't let an old track decide it.
        if !value { Task { await pipeline.reset() } }
    }

    // MARK: Decisions

    private func onDecision(_ decided: ScanDecisionEvent) {
        let card = decided.card
        let result = decided.event.payload
        if decided.goesToReview {
            let reason = decided.reviewReason
            let checkVariant = decided.checkVariant
            track { [self] in
                do {
                    guard let queue = services.reviewQueue else { throw ScanStoreMissing() }
                    let jpeg = result.cropJpeg() ?? Data()
                    let itemId = try await queue.enqueue(cropJpeg: jpeg, candidates: result.reranked,
                                                         numberRead: result.numberRead, reason: reason, checkVariant: checkVariant)
                    tray = tray.record(.queued(LastScan.Queued(card: card, reason: reason, itemId: itemId)))
                    markIntroSeen()
                } catch {
                    Self.log.error("queueing \(card.key, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                    await onSaveFailed(card)
                }
            }
            return
        }
        track { [self] in
            do {
                guard let scans = services.scans else { throw ScanStoreMissing() }
                let hit = try await scans.addHit(card: card, targetUuid: settings.scanTargetCollection, sessionId: sessionId)
                // An auto-added card counts as confirmed (issue #14); Undo withdraws it again.
                var contribution: Int64? = nil
                if let contributions = services.contributions, let jpeg = result.cropJpeg() {
                    contribution = try? await contributions.contribute(cardId: card.cardId, language: card.lang, jpeg: jpeg)
                }
                // The tray shows the finish the copy got: a single-printing card's own one (#143).
                let cached = (try? await services.prices?.cached(cardId: card.cardId)) ?? []
                tray = tray.record(.added(LastScan.Added(
                    card: card, copyId: hit.copyId, contributionId: contribution, variant: .scanDefault(for: card),
                    prices: cached, wishlistFound: hit.wishlistFound, decision: decided.decision
                )))
                markIntroSeen()
                // A set milestone this card reached (#169): once per set and language, Undo and redo included.
                if let reached = try? await services.milestones?.celebrate(setId: card.setId, language: card.lang) {
                    milestone = reached
                }
                // A card nobody owned before has no cached price yet: ask the price service once, then show it on the
                // hit and in the total. Offline it simply stays without a price.
                if cached.isEmpty { await fetchPrice(card, copyId: hit.copyId) }
            } catch {
                Self.log.error("adding \(card.key, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                await onSaveFailed(card)
            }
        }
    }

    /// The first decision ever ends the tray's first-run explanation (#162); later ones don't write again.
    private func markIntroSeen() {
        if !settings.scanIntroSeen { settings.scanIntroSeen = true }
    }

    private func fetchPrice(_ card: RefCard, copyId: Int64) async {
        guard let prices = services.prices else { return }
        _ = await prices.refresh(cardIds: [card.cardId], force: false)
        let fetched = (try? await prices.cached(cardId: card.cardId)) ?? []
        if !fetched.isEmpty { tray = tray.withPrices(copyId, fetched) }
    }

    /// Nothing was saved for `card` (#126): the tray says so instead of showing it as added or queued, and the decider
    /// forgets the card, so holding it in view again retries.
    private func onSaveFailed(_ card: RefCard) async {
        tray = tray.failed(card)
        await pipeline.forget(card.key)
    }

    /// Takes back the newest decision of this session: removes exactly the copy it added, or the review item it queued.
    /// The tray then shows the decision before it. Every press takes back one decision; with an empty history it does
    /// nothing.
    func undo() {
        guard let undone = tray.undo() else { return }
        let scan = undone.scan
        tray = undone.tray
        track { [services] in
            switch scan {
            case let .added(added):
                // An undone scan was a wrong match: it must not end up in the dataset with that label.
                if let id = added.contributionId { try? await services.contributions?.withdraw(id: id) }
                do { _ = try await services.scans?.undo(copyId: added.copyId) } catch {
                    Self.log.error("undoing copy \(added.copyId) failed: \(String(describing: error), privacy: .public)")
                }
            case let .queued(queued):
                // Already confirmed or discarded in Review: that was the user's decision, so it stays.
                do { try await services.reviewQueue?.discard(itemId: queued.itemId) } catch {
                    Self.log.error("undoing review item \(queued.itemId) failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    /// The user's finish, edition and condition for a copy this session added; saved to that copy only.
    func chooseVariant(copyId: Int64, _ variant: CopyVariant) {
        tray = tray.withVariant(copyId, variant)
        track { [services] in
            do {
                _ = try await services.scans?.setVariant(copyId: copyId, finish: variant.finish, edition: variant.edition,
                                                         condition: variant.condition)
            } catch {
                Self.log.error("saving the variant of copy \(copyId) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Scan target (#139)

    /// Later scans go into custom collection `collectionId` too; nil is All Cards only. Earlier scans stay where they are.
    func chooseTarget(_ collectionId: Int64?) {
        track { [self] in
            var uuid: String? = nil
            if let collectionId, let store = services.collections {
                let collection = await Self.first(store.observeCollection(id: collectionId))
                uuid = ScanTarget.settingFor(collection ?? nil)
            }
            settings.scanTargetCollection = uuid
            observeTarget()
        }
    }

    /// Follows the chosen collection; once it is deleted the setting goes back to All Cards, so the chip never names a
    /// collection that is gone.
    private func observeTarget() {
        targetTask?.cancel()
        guard let uuid = settings.scanTargetCollection else {
            target = nil
            return
        }
        guard let store = services.collections else {
            target = nil
            return
        }
        targetTask = Task { [weak self] in
            for await collection in store.observeCollection(uuid: uuid) {
                guard let self, !Task.isCancelled else { return }
                let resolved = collection?.kind == .custom ? collection : nil
                if ScanTarget.shouldClear(uuid: uuid, resolved: resolved) {
                    self.settings.clearScanTarget(uuid)
                    self.target = nil
                    return
                }
                self.target = resolved
            }
        }
    }

    // MARK: First-run goal (#174)

    /// Returns false once the goal no longer needs watching.
    private func updateFirstGoal(cards: Int) async -> Bool {
        let start = goalStart ?? cards
        goalStart = start
        let reached = start < FirstGoal.target && (goalReachedHere || cards >= FirstGoal.target)
        var value = CollectionValue.empty(priceSource)
        if reached, let scans = services.scans {
            let copies = (try? await scans.allCopies()) ?? []
            value = PriceSelection.total(copies, pricesByCard: await cachedPrices(), source: priceSource)
        }
        let state = FirstGoal.state(cardsAtStart: start, cardsNow: cards, reachedHere: goalReachedHere, value: value)
        if case .reached? = state { goalReachedHere = true }
        let inProgress: Bool
        if case .progress? = state { inProgress = true } else { inProgress = false }
        if !inProgress && !settings.firstGoalDone { settings.firstGoalDone = true }
        firstGoal = state
        // Already past the goal when the screen opened: stop watching the collection for it.
        return state != nil
    }

    // MARK: Session receipt (#163)

    /// The receipt of this session, from the ledger as the collection is now, priced in the main market. Runs while the
    /// receipt is on screen.
    func observeReceipt() async {
        guard let scans = services.scans else {
            receipt = SessionReceipt.build(session: [], before: [], pricesByCard: [:], source: priceSource)
            return
        }
        for await copies in scans.observeSession(sessionId) {
            let setIds = Array(Set(copies.map(\.card.setId))).sorted()
            let before = setIds.isEmpty ? [] : ((try? await scans.otherNumbersInSets(sessionId: sessionId, setIds: setIds)) ?? [])
            receipt = SessionReceipt.build(session: copies, before: before, pricesByCard: await cachedPrices(), source: priceSource)
        }
    }

    // MARK: Helpers

    private func track(_ work: @escaping @MainActor () async -> Void) {
        pending.removeAll { $0.isCancelled }
        pending.append(Task { @MainActor in await work() })
    }

    /// Waits until the work started by decisions and Undo has finished (tests).
    func settle() async {
        while !pending.isEmpty {
            let tasks = pending
            pending.removeAll()
            for task in tasks { await task.value }
        }
    }

    /// Every cached price, read once.
    private func cachedPrices() async -> [String: [CachedPriceEntity]] {
        guard let prices = services.prices else { return [:] }
        return await Self.first(prices.observeAll()) ?? [:]
    }

    private static func first<T: Sendable>(_ stream: AsyncStream<T>) async -> T? {
        for await value in stream { return value }
        return nil
    }
}

/// A decision could not be saved because its store is missing (no database in this build).
struct ScanStoreMissing: Error {}

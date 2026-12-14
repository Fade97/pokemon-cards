// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import UIKit
import XCTest

@testable import Foilark

/// A clock the test moves by hand, in monotonic milliseconds (Android `SystemClock` in the decider tests).
final class ScanTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Int64 = 0

    var now: Int64 { lock.withLock { current } }

    func advance(_ milliseconds: Int64) { lock.withLock { current += milliseconds } }
}

/// The live-scan flow of `ScanViewModel` against a scripted engine and in-memory stores: decisions, the tray and Undo,
/// the scan target, the reveal, the first goal and the pack wait (Android `ScanViewModel`, `LiveScanDeciderTest`,
/// `ScanRepositoriesTest` behaviour as the screen sees it).
@MainActor
final class ScanViewModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var settings: AppSettingsStore!
    private var store: PreviewScanStore!
    private var prices: PreviewScanPrices!
    private var engine: PreviewScanEngine!
    private var clock: ScanTestClock!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "ScanViewModelTests.\(UUID())")!
        settings = AppSettingsStore(defaults: defaults)
        settings.priceSource = .cardmarket
        store = PreviewScanStore()
        prices = PreviewScanPrices()
        engine = PreviewScanEngine()
        clock = ScanTestClock()
    }

    private func makeModel(
        packs: (any ScanPackSource)? = nil, collections: (any CollectionStore)? = nil, reviewQueue: Bool = true
    ) async -> ScanViewModel {
        let clock = clock!
        let services = ScanServices(
            scans: store, reviewQueue: reviewQueue ? store : nil, collections: collections, prices: prices,
            milestones: store, contributions: store
        )
        let model = ScanViewModel(
            services: services, settings: settings, packs: packs ?? PreviewScanPacks(load: .loaded(engine)),
            pipeline: ScanPipeline(clock: { clock.now }), sessionId: "session-1"
        )
        await model.loadEngine()
        return model
    }

    /// One frame of the scripted engine, 100 ms after the last.
    private func frame(_ model: ScanViewModel, after milliseconds: Int64 = 100) async {
        clock.advance(milliseconds)
        await model.analyze(ScanFrame(width: ScanSamples.frameWidth, height: ScanSamples.frameHeight))
    }

    /// Holds a card in view until the decider adds it: moving, then two agreeing frames.
    private func scan(_ model: ScanViewModel, _ card: RefCard) async {
        engine.show(PreviewScanEngine.held(card))
        // A new card: the table is empty for a moment first (the decider's "left the view").
        engine.show(PreviewScanEngine.nothing)
        await frame(model, after: 1_000)
        engine.show(PreviewScanEngine.held(card))
        for _ in 0..<3 { await frame(model) }
        await model.settle()
    }

    private func waitUntil(_ what: String, timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("timed out waiting for \(what)")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Engine

    func testWithoutPacksThereIsNothingToRecognize() async {
        let model = ScanViewModel(services: .none, settings: settings, packs: nil)
        XCTAssertEqual(.noLanguages(broken: []), model.engineState)
        await model.loadEngine()
        XCTAssertEqual(.noLanguages(broken: []), model.engineState)
        XCTAssertFalse(model.isLive)
    }

    func testEngineStatesFollowTheLoad() async throws {
        let failed = await makeModel(packs: PreviewScanPacks(load: .failed(message: "model damaged")))
        XCTAssertEqual(.failed(message: "model damaged"), failed.engineState)

        let broken = await makeModel(packs: PreviewScanPacks(load: .noLanguages(broken: ["de"])))
        XCTAssertEqual(.noLanguages(broken: ["de"]), broken.engineState)

        engine.backend = .gpu
        let ready = await makeModel()
        // The CPU engine runs at once; the GPU upgrade lands in the background.
        try await waitUntil("the GPU upgrade") { ready.engineState == .ready(cards: 2_000, backend: .gpu) }
        XCTAssertTrue(ready.isLive)
    }

    // MARK: Pack wait (#137)

    func testNoLanguagesWhileTheFirstPacksDownloadShowsTheDownload() async {
        let packs = PreviewScanPacks(
            load: .noLanguages(broken: []), pending: ["en", "de"],
            sync: PackSyncState(running: true, progress: ["en": .downloading(done: 5, total: 10), "de": .downloading(done: 1, total: 10)])
        )
        let model = await makeModel(packs: packs)
        XCTAssertEqual(.noLanguages(broken: []), model.engineState)
        XCTAssertEqual(.downloading(done: 6, total: 20), model.packWait)

        packs.syncState = PackSyncState()
        XCTAssertEqual(.waiting(wifiOnly: true), model.packWait)
        settings.packsOnMobileData = true
        XCTAssertEqual(.waiting(wifiOnly: false), model.packWait)
        packs.pendingLanguages = []
        XCTAssertNil(model.packWait)
    }

    // MARK: Decisions

    func testAConfidentCardIsAddedWithItsOnlyFinishAndTheHitBelongsToTheViewfinder() async throws {
        let model = await makeModel()
        engine.show(PreviewScanEngine.held(ScanSamples.charizard))
        await frame(model)
        XCTAssertEqual(.holdStill, model.viewfinder.hint)
        XCTAssertNotNil(model.viewfinder.outline)
        await frame(model)
        XCTAssertEqual(.reading, model.viewfinder.hint)
        XCTAssertEqual(ScanSamples.charizard, model.viewfinder.card)
        await frame(model)
        XCTAssertEqual(.done, model.viewfinder.hint)
        XCTAssertEqual(1, model.viewfinder.decision)
        await model.settle()

        let added = try XCTUnwrap(model.tray.latest?.asAdded)
        XCTAssertEqual(ScanSamples.charizard, added.card)
        // A holo-only card is added as holo (#143), still as a default the user can change.
        XCTAssertEqual(.holo, added.variant.finish)
        XCTAssertFalse(added.variant.chosen)
        XCTAssertEqual(.holo, store.copies[added.copyId]?.variant.finish)
        XCTAssertEqual("session-1", store.copies[added.copyId]?.sessionId)
        XCTAssertNil(store.copies[added.copyId]?.targetUuid)
        XCTAssertEqual(1, model.tray.added)
        // The first decision ever ends the tray's long explanation (#162).
        XCTAssertTrue(settings.scanIntroSeen)
        // The crop went to the dataset queue: an auto-added card counts as confirmed (#14).
        let contribution = try XCTUnwrap(added.contributionId)
        XCTAssertEqual([contribution], store.contributed)
        XCTAssertEqual(added, model.hit)

        // The same card stays in view: no second copy, and the OCR is skipped for a decided card.
        let ocr = engine.calls.ocr
        await frame(model)
        await model.settle()
        XCTAssertEqual(.done, model.viewfinder.hint)
        XCTAssertEqual(ocr, engine.calls.ocr)
        XCTAssertEqual(1, store.copies.count)
    }

    func testTheValuableRevealFollowsTheMainMarket() async throws {
        let model = await makeModel()
        await scan(model, ScanSamples.charizard)
        let hit = try XCTUnwrap(model.hit)
        // €48.20 on Cardmarket: worth €20 or more, with the halo while the camera still means this copy.
        XCTAssertTrue(hit.isValuable(.cardmarket))
        XCTAssertTrue(HitFeel.showsValueHalo(model.hit, hint: model.viewfinder.hint, primary: model.priceSource, reducedMotion: false))
        XCTAssertFalse(HitFeel.showsValueHalo(model.hit, hint: model.viewfinder.hint, primary: model.priceSource, reducedMotion: true))
        XCTAssertEqual(.valuable, HitFeel.between(ScanTray(), model.tray, primary: model.priceSource, hitOnScreen: true))

        // A Pikachu at €1.20 is a plain hit.
        await scan(model, ScanSamples.pikachu)
        XCTAssertFalse(try XCTUnwrap(model.hit).isValuable(.cardmarket))
        XCTAssertFalse(HitFeel.showsValueHalo(model.hit, hint: model.viewfinder.hint, primary: model.priceSource, reducedMotion: false))

        // The card leaves the frame: the hit is no longer on screen.
        engine.show(PreviewScanEngine.nothing)
        await frame(model, after: 1_000)
        XCTAssertNil(model.hit)
    }

    func testACardWithoutACachedPriceIsPricedOnceAfterItWasAdded() async throws {
        prices = PreviewScanPrices(cached: [:], remote: ScanSamples.prices)
        let model = await makeModel()
        await scan(model, ScanSamples.charizard)
        XCTAssertEqual([[ScanSamples.charizard.cardId]], prices.refreshes)
        XCTAssertFalse(try XCTUnwrap(model.tray.latest?.asAdded).prices.isEmpty)
        XCTAssertEqual(4820, model.tray.value(.cardmarket).amountMinor)
    }

    func testAWantedCardSaysSo() async throws {
        store.wishlist = [ScanSamples.pikachu.key]
        let model = await makeModel()
        await scan(model, ScanSamples.pikachu)
        XCTAssertTrue(try XCTUnwrap(model.hit).wishlistFound)
        XCTAssertEqual(.wishlist, HitFeel.of(try XCTUnwrap(model.tray.latest), primary: .cardmarket))
    }

    func testAnUnreadNumberGoesToReviewAfterTheReviewDelay() async throws {
        let model = await makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }
        engine.show(PreviewScanEngine.Shot(detection: Detection(quad: ScanSamples.heldQuad, score: 0.9),
                                           card: ScanSamples.pikachu, reading: nil))
        await frame(model) // moving
        for _ in 0..<3 {
            await frame(model, after: 1_000)
            XCTAssertNotEqual(.done, model.viewfinder.hint)
        }
        XCTAssertEqual(.queued, model.viewfinder.hint)
        await model.settle()

        let queued = try XCTUnwrap(model.tray.latest?.asQueued)
        XCTAssertEqual(.numberNotRead, queued.reason)
        XCTAssertEqual(ScanSamples.pikachu, store.reviewItems[queued.itemId]?.card)
        XCTAssertNil(store.reviewItems[queued.itemId]?.numberRead)
        XCTAssertTrue(store.copies.isEmpty)
        XCTAssertEqual(1, model.tray.queued)
        try await waitUntil("the review count") { model.reviewCount == 1 }
        XCTAssertNil(model.hit)
    }

    func testACardOfASetWithFirstEditionsAlwaysGoesToReview() async throws {
        let model = await makeModel()
        await scan(model, ScanSamples.baseCharizard)
        let queued = try XCTUnwrap(model.tray.latest?.asQueued)
        XCTAssertEqual(.checkVariant, queued.reason)
        XCTAssertEqual(true, store.reviewItems[queued.itemId]?.checkVariant)
        XCTAssertEqual("4/102", store.reviewItems[queued.itemId]?.numberRead)
        XCTAssertEqual(.queued, model.viewfinder.hint)
        XCTAssertTrue(store.copies.isEmpty)
    }

    func testAFailedSaveIsShownAndHoldingTheCardAgainRetries() async throws {
        store.failing = true
        let model = await makeModel()
        await scan(model, ScanSamples.pikachu)
        XCTAssertEqual(ScanSamples.pikachu, model.tray.failed)
        XCTAssertNil(model.tray.latest)

        store.failing = false
        // The decider forgot the card: the next agreeing frames add it.
        for _ in 0..<2 { await frame(model) }
        await model.settle()
        XCTAssertEqual(ScanSamples.pikachu, model.tray.latest?.card)
        XCTAssertNil(model.tray.failed)
    }

    func testWithoutAReviewQueueAnUnsureCardIsNotLostSilently() async throws {
        let model = await makeModel(reviewQueue: false)
        await scan(model, ScanSamples.baseCharizard)
        XCTAssertEqual(ScanSamples.baseCharizard, model.tray.failed)
    }

    // MARK: Undo and the variant

    func testUndoTakesBackExactlyTheNewestDecision() async throws {
        let model = await makeModel()
        await scan(model, ScanSamples.charizard)
        await scan(model, ScanSamples.baseCharizard)
        await scan(model, ScanSamples.pikachu)
        XCTAssertEqual(2, store.copies.count)
        XCTAssertEqual(1, store.reviewItems.count)
        let pikachu = try XCTUnwrap(model.tray.latest?.asAdded)

        model.undo()
        await model.settle()
        XCTAssertNil(store.copies[pikachu.copyId])
        // An undone scan was a wrong match: its crop leaves the dataset queue.
        let contribution = try XCTUnwrap(pikachu.contributionId)
        XCTAssertFalse(store.contributed.contains(contribution))
        XCTAssertEqual(ScanSamples.pikachu, model.tray.removed)
        XCTAssertEqual(ScanSamples.baseCharizard, model.tray.latest?.card)

        model.undo()
        await model.settle()
        XCTAssertTrue(store.reviewItems.isEmpty)
        XCTAssertEqual(1, store.copies.count)
        XCTAssertEqual(ScanSamples.charizard, model.tray.latest?.card)

        model.undo()
        await model.settle()
        XCTAssertTrue(store.copies.isEmpty)
        XCTAssertFalse(model.tray.canUndo)
        // Nothing left: a further press does nothing.
        model.undo()
        await model.settle()
        XCTAssertEqual(0, model.tray.scanned)
    }

    func testAChosenVariantIsSavedOnThatCopyOnly() async throws {
        let model = await makeModel()
        await scan(model, ScanSamples.pikachu)
        let first = try XCTUnwrap(model.tray.latest?.asAdded)
        await scan(model, ScanSamples.charizard)
        let second = try XCTUnwrap(model.tray.latest?.asAdded)

        model.chooseVariant(copyId: first.copyId, CopyVariant().withFinish(.reverseHolo).withCondition(.lightlyPlayed))
        await model.settle()
        XCTAssertEqual(.reverseHolo, store.copies[first.copyId]?.variant.finish)
        XCTAssertEqual(.lightlyPlayed, store.copies[first.copyId]?.variant.condition)
        XCTAssertEqual(.holo, store.copies[second.copyId]?.variant.finish)
        XCTAssertTrue(try XCTUnwrap(model.tray.history.first?.asAdded).variant.finishChosen)
    }

    // MARK: Scanning into (#139)

    func testScansGoIntoTheChosenCollectionUntilItIsDeletedThenAllCards() async throws {
        let database = try inMemoryDatabase()
        let collections = GRDBCollectionStore(database: database)
        let binderId = try await collections.createCollection(name: "Binder", description: nil)
        let model = await makeModel(collections: collections)
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil("the collections") { model.collections.map(\.name) == ["Binder"] }

        model.chooseTarget(binderId)
        await model.settle()
        try await waitUntil("the target") { model.target?.name == "Binder" }
        let uuid = try XCTUnwrap(settings.scanTargetCollection)
        XCTAssertEqual(uuid, model.target?.uuid)

        await scan(model, ScanSamples.pikachu)
        let copy = try XCTUnwrap(model.tray.latest?.asAdded)
        XCTAssertEqual(uuid, store.copies[copy.copyId]?.targetUuid)

        // Deleted: the chip goes back to All Cards and the setting with it.
        try await collections.deleteCollection(id: binderId)
        try await waitUntil("the fallback to All Cards") { model.target == nil && self.settings.scanTargetCollection == nil }
        await scan(model, ScanSamples.charizard)
        let next = try XCTUnwrap(model.tray.latest?.asAdded)
        XCTAssertNil(store.copies[next.copyId]?.targetUuid)
    }

    func testAStoredTargetThatIsGoneIsAllCardsFromTheStart() async throws {
        let collections = GRDBCollectionStore(database: try inMemoryDatabase())
        settings.scanTargetCollection = "gone"
        let model = await makeModel(collections: collections)
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil("the fallback") { self.settings.scanTargetCollection == nil }
        XCTAssertNil(model.target)
    }

    func testChoosingAllCardsClearsTheTarget() async throws {
        let collections = GRDBCollectionStore(database: try inMemoryDatabase())
        let id = try await collections.createCollection(name: "Trades", description: nil)
        let model = await makeModel(collections: collections)
        model.chooseTarget(id)
        await model.settle()
        XCTAssertNotNil(settings.scanTargetCollection)
        model.chooseTarget(nil)
        await model.settle()
        XCTAssertNil(settings.scanTargetCollection)
        XCTAssertNil(model.target)
    }

    // MARK: First goal (#174) and receipt (#163)

    func testTheFirstGoalCountsUpAndShowsTheValueWhenReached() async throws {
        store = PreviewScanStore(ownedBefore: 8)
        let model = await makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil("the goal") { model.firstGoal == .progress(cards: 8) }
        await scan(model, ScanSamples.pikachu)
        try await waitUntil("progress") { model.firstGoal == .progress(cards: 9) }
        await scan(model, ScanSamples.charizard)
        try await waitUntil("the reward") {
            if case .reached? = model.firstGoal { return true }
            return false
        }
        guard case let .reached(value)? = model.firstGoal else { return }
        XCTAssertEqual(120 + 4820, value.amountMinor)
        XCTAssertTrue(settings.firstGoalDone)
    }

    func testAUserPastTheGoalNeverSeesIt() async throws {
        store = PreviewScanStore(ownedBefore: 25)
        let model = await makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil("the goal check") { self.settings.firstGoalDone }
        XCTAssertNil(model.firstGoal)
    }

    func testTheReceiptListsWhatTheSessionStillHas() async throws {
        let model = await makeModel()
        await scan(model, ScanSamples.charizard)
        await scan(model, ScanSamples.pikachu)
        model.undo()
        await model.settle()
        let task = Task { await model.observeReceipt() }
        defer { task.cancel() }
        try await waitUntil("the receipt") { model.receipt?.cards == 1 }
        let receipt = try XCTUnwrap(model.receipt)
        XCTAssertEqual(4820, receipt.value.amountMinor)
        XCTAssertEqual("006", receipt.bestFind?.card.localId)
    }

    // MARK: Pause

    func testResumingStartsANewTrackSoAnOldCardDoesNotDecide() async throws {
        let model = await makeModel()
        engine.show(PreviewScanEngine.held(ScanSamples.pikachu))
        await frame(model)
        await frame(model)
        XCTAssertEqual(.reading, model.viewfinder.hint)
        model.setPaused(true)
        XCTAssertTrue(model.paused)
        model.setPaused(false)
        // The reset runs on the pipeline; the next frame is "moving" again, not the confirming one.
        try await Task.sleep(for: .milliseconds(50))
        await frame(model)
        XCTAssertEqual(.holdStill, model.viewfinder.hint)
        XCTAssertNil(model.tray.latest)
    }

    // MARK: Stale frames (review d5b)

    /// Holds Charizard until the next frame decides, then lets one frame in through the real frame handler and does
    /// `leave` while that frame is still being prepared. The frame's result comes back after `leave`.
    private func admitTheDecidingFrame(_ model: ScanViewModel, then leave: () -> Void) async throws {
        engine.show(PreviewScanEngine.held(ScanSamples.charizard))
        await frame(model)
        await frame(model)
        XCTAssertEqual(.reading, model.viewfinder.hint)
        let admitted = expectation(description: "the frame is admitted")
        let release = DispatchSemaphore(value: 0)
        let width = ScanSamples.frameWidth
        let height = ScanSamples.frameHeight
        let handler = model.frameHandler(maker: { _ -> ScanFrame? in
            admitted.fulfill()
            release.wait()
            return ScanFrame(width: width, height: height)
        })
        let buffer = ScanPixelBuffer(value: try XCTUnwrap(ScanPixelBuffer.make(width: 4, height: 4)))
        let area = ScanGuide.forFrame(width: ScanSamples.frameWidth, height: ScanSamples.frameHeight).searchArea
        clock.advance(100)
        let inFlight = Task.detached { await handler(buffer.value, area) }
        await fulfillment(of: [admitted], timeout: 60)
        leave()
        release.signal()
        await inFlight.value
        await model.settle()
    }

    func testPausingDropsTheResultOfAFrameAdmittedBefore() async throws {
        let model = await makeModel()
        try await admitTheDecidingFrame(model) { model.setPaused(true) }
        XCTAssertTrue(store.copies.isEmpty, "a card was saved after the pause")
        XCTAssertNil(model.tray.latest)

        // After resuming, holding the card again decides it once.
        model.setPaused(false)
        await scan(model, ScanSamples.charizard)
        XCTAssertEqual(1, store.copies.count)
    }

    func testLeavingTheScreenDropsTheResultOfAFrameAdmittedBefore() async throws {
        let model = await makeModel()
        try await admitTheDecidingFrame(model) { model.detach() }
        XCTAssertTrue(store.copies.isEmpty, "a card was saved after the screen was left")
        XCTAssertNil(model.tray.latest)
    }

    func testAnInactiveSceneDropsTheResultOfAFrameAdmittedBefore() async throws {
        let model = await makeModel()
        try await admitTheDecidingFrame(model) { model.invalidateFrames() }
        XCTAssertTrue(store.copies.isEmpty, "a card was saved after the app went to the background")
    }

    func testAFrameAdmittedNowStillDecides() async throws {
        let model = await makeModel()
        try await admitTheDecidingFrame(model) {}
        XCTAssertEqual(1, store.copies.count)
    }

    // MARK: Receipt inputs (review d5b)

    func testTheReceiptPicksUpAPriceThatArrivesLaterAndTheMainMarket() async throws {
        prices = PreviewScanPrices(cached: [:])
        let model = await makeModel()
        await scan(model, ScanSamples.charizard)
        let task = Task { await model.observeReceipt() }
        defer { task.cancel() }
        try await waitUntil("the receipt") { model.receipt?.cards == 1 }
        XCTAssertNotEqual(4820, model.receipt?.value.amountMinor)

        prices.store(ScanSamples.prices[ScanSamples.charizard.cardId]!, for: ScanSamples.charizard.cardId)
        try await waitUntil("the late price") { model.receipt?.value.amountMinor == 4820 }

        settings.priceSource = .tcgplayer
        try await waitUntil("the main market") { model.receipt?.value.amountMinor == 5200 }
    }

    // MARK: Coming back to the screen

    func testComingBackWithTheSamePacksKeepsTheEngine() async throws {
        let packs = PreviewScanPacks(load: .loaded(engine))
        let model = await makeModel(packs: packs)
        XCTAssertEqual(1, packs.loads)
        await model.loadEngineIfNeeded()
        XCTAssertEqual(1, packs.loads)
        guard case .ready = model.engineState else { return XCTFail("engine dropped") }
        packs.installedKey = "changed"
        await model.loadEngineIfNeeded()
        XCTAssertEqual(2, packs.loads)
    }

    // MARK: Frame source

    /// The simulator's path: a still image through `StillImageFrameSource`, copied by `ScanFrameMaker`, into the
    /// pipeline with the scripted engine. The test ticks the source itself, so the frames don't depend on a timer
    /// keeping time on a busy CI simulator.
    func testStillImageFramesReachThePipeline() async throws {
        let model = await makeModel()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scan-still-\(UUID()).png")
        let size = CGSize(width: 96, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.orange.setFill()
            context.fill(CGRect(x: 16, y: 16, width: 64, height: 90))
        }
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let source = StillImageFrameSource(imageURLs: [url], ticking: .manual)
        model.attach(source)
        defer { model.detach() }
        for count in 1...3 {
            try await source.tickUntilOffered()
            // The engine sees the frame once the handler ran; the handler holds the source's slot until then.
            try await waitUntil("frame \(count)", timeout: .seconds(60)) { self.engine.calls.detect >= count }
        }
        try await waitUntil("the viewfinder", timeout: .seconds(60)) { model.viewfinder.frameWidth == 96 }
        XCTAssertEqual(128, model.viewfinder.frameHeight)
    }
}

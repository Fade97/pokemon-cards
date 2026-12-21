// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of the queue tests in android `ContributionsTest` (Room replaced by `InMemoryContributionStore`).
final class ContributionRepositoryTests: XCTestCase {
    private struct Rig {
        let repo: ContributionRepository
        let store: InMemoryContributionStore
        let api: FakeUploader
        let consent: LockedBox<String?>
        let runs: LockedBox<Int>
        let slept: LockedBox<[Int64]>
        let directory: URL
    }

    private let now = Instant(epochSeconds: 1_794_996_000) // 2026-11-17T10:00:00Z

    private func makeRig(
        collectsNotCards: Bool = false,
        sanitize: @escaping @Sendable (Data) throws -> Data = { try JpegMetadata.strip($0) },
        store: InMemoryContributionStore = InMemoryContributionStore(),
        directory: URL? = nil
    ) -> Rig {
        let directory = directory ?? makeCacheTestDirectory()
        let api = FakeUploader()
        let consent = LockedBox<String?>(ContributionConsent.version)
        let runs = LockedBox(0)
        let slept = LockedBox<[Int64]>([])
        let instant = now
        let repo = ContributionRepository(
            store: store, filesDir: directory, api: api,
            acceptedConsent: { consent.value },
            requestRun: { runs.update { $0 += 1 } },
            collectsNotCards: collectsNotCards,
            clock: { instant },
            sleep: { milliseconds in slept.update { $0.append(milliseconds) } },
            sanitize: sanitize
        )
        return Rig(repo: repo, store: store, api: api, consent: consent, runs: runs, slept: slept, directory: directory)
    }

    private func cropFiles(_ rig: Rig) -> [String] {
        let folder = rig.directory.appendingPathComponent(ContributionRepository.directory)
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    private func items(_ rig: Rig) async -> [ContributionQueueItem] {
        for await value in rig.repo.observe() { return value }
        return []
    }

    func testNothingIsQueuedWithoutConsent() async throws {
        let rig = makeRig()
        rig.consent.value = nil
        let id = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        XCTAssertNil(id)
        let queued = await items(rig)
        XCTAssertTrue(queued.isEmpty)
        XCTAssertEqual(rig.runs.value, 0)
        XCTAssertTrue(cropFiles(rig).isEmpty, "no crop is written either")

        rig.consent.value = ""
        let emptyConsent = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        XCTAssertNil(emptyConsent, "an empty consent version is no consent")
    }

    // Review d5a: the background request follows the queue, made while work waits and dropped once it drained.
    func testTheBackgroundRequestFollowsTheQueue() async throws {
        let rig = makeRig()
        let requests = LockedBox(0)
        let drops = LockedBox(0)
        func reconcile() async {
            await ContributionBackground.reconcile(
                rig.repo, request: { requests.update { $0 += 1 } }, drop: { drops.update { $0 += 1 } }
            )
        }

        await reconcile()
        XCTAssertEqual([requests.value, drops.value], [0, 1], "an empty queue needs no background run")

        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        let waiting = try await rig.repo.hasPendingWork()
        XCTAssertTrue(waiting)
        await reconcile()
        XCTAssertEqual([requests.value, drops.value], [1, 1])

        _ = try await rig.repo.processQueue()
        let left = try await rig.repo.hasPendingWork()
        XCTAssertFalse(left)
        await reconcile()
        XCTAssertEqual([requests.value, drops.value], [1, 2])
    }

    func testTheForegroundRunnerReconcilesOnceTheQueueDrains() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        let idle = AsyncStream<Bool>.makeStream()
        let runner = ContributionQueueRunner(sleep: { _ in }, onIdle: { repo in
            idle.continuation.yield((try? await repo.hasPendingWork()) ?? true)
        })
        runner.attach(rig.repo)

        var iterator = idle.stream.makeAsyncIterator()
        let pendingWhenIdle = await iterator.next()
        XCTAssertEqual(pendingWhenIdle, false, "onIdle runs after the queue drained")
        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
    }

    func testQueuedScanIsUploadedWithoutMetadataAndItsTokenKept() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        XCTAssertEqual(rig.runs.value, 1)
        let queued = try await XCTUnwrapAsync(await rig.store.byId(id))
        let file = rig.directory.appendingPathComponent(try XCTUnwrap(queued.cropPath))
        XCTAssertFalse(try JpegMetadata.hasMetadata(Data(contentsOf: file)), "not even the queue holds metadata")
        XCTAssertEqual(queued.cropPath?.hasPrefix("contributions/"), true, "relative: the container path changes")

        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await rig.api.uploads
        let upload = try XCTUnwrap(uploads.first)
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual([upload.cardId, upload.lang, upload.consent], ["sv03.5-006", "de", ContributionConsent.version])
        XCTAssertFalse(try JpegMetadata.hasMetadata(upload.jpeg))
        XCTAssertFalse(String(decoding: upload.jpeg, as: UTF8.self).contains("GPS"))
        let stored = try await XCTUnwrapAsync(await rig.store.byId(id))
        // Id and token were chosen when the scan was queued and sent as they are.
        XCTAssertEqual(queued.remoteId, stored.remoteId)
        XCTAssertEqual(queued.withdrawToken, stored.withdrawToken)
        XCTAssertEqual(stored.remoteId, upload.id)
        XCTAssertEqual(stored.withdrawToken, upload.token)
        XCTAssertNotNil(stored.remoteId?.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", options: .regularExpression),
                        "a lower-case UUID v4: the backend's pattern accepts nothing else")
        XCTAssertNotNil(stored.withdrawToken?.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression))
        XCTAssertEqual(stored.uploadedAt, now)
        XCTAssertNil(stored.cropPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse("\(stored)".contains(try XCTUnwrap(stored.withdrawToken)), "the token must not show up in logs")
    }

    func testEveryScanGetsItsOwnIdAndToken() async throws {
        let rig = makeRig()
        let first = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "a-1", lang: "en", jpeg: jpegWithMetadataFixture))
        let second = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "a-2", lang: "en", jpeg: jpegWithMetadataFixture))
        let a = try await XCTUnwrapAsync(await rig.store.byId(first))
        let b = try await XCTUnwrapAsync(await rig.store.byId(second))
        XCTAssertNotEqual(a.remoteId, b.remoteId)
        XCTAssertNotEqual(a.withdrawToken, b.withdrawToken)
        XCTAssertNotEqual(a.cropPath, b.cropPath)
    }

    func testAnInvalidJpegIsNotQueued() async {
        let rig = makeRig()
        do {
            _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: Data([0x89, 0x50, 0x4E, 0x47]))
            XCTFail("a PNG is not a JPEG crop")
        } catch {
            XCTAssertEqual(error as? JpegMetadata.Failure, .notAJpeg)
        }
        let queued = await items(rig)
        XCTAssertTrue(queued.isEmpty)
        XCTAssertEqual(rig.runs.value, 0)
    }

    func testAFailedInsertLeavesNoCropBehind() async {
        let rig = makeRig()
        await rig.store.setFailInserts(true)
        do {
            _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
            XCTFail("the insert fails")
        } catch {}
        XCTAssertTrue(cropFiles(rig).isEmpty)
        XCTAssertEqual(rig.runs.value, 0)
    }

    func testACorrectedScanCarriesTheWrongTopMatch() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture, predicted: CardKey(id: "xy9-110", language: "it"))
        _ = try await rig.repo.processQueue()
        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.first?.kind, .card)
        XCTAssertEqual(uploads.first?.predicted, CardKey(id: "xy9-110", language: "it"))
    }

    func testNotCardScansOnlyInBuildsThatCollectThemAndOnlyWithConsent() async throws {
        // A release build: nothing queued.
        let release = makeRig()
        let none = try await release.repo.contributeNotCard(jpeg: jpegWithMetadataFixture, predicted: CardKey(id: "xy9-110", language: "de"))
        XCTAssertNil(none)

        let debug = makeRig(collectsNotCards: true)
        debug.consent.value = nil
        let withoutConsent = try await debug.repo.contributeNotCard(jpeg: jpegWithMetadataFixture, predicted: CardKey(id: "xy9-110", language: "de"))
        XCTAssertNil(withoutConsent)
        debug.consent.value = ContributionConsent.version
        _ = try await XCTUnwrapAsync(try await debug.repo.contributeNotCard(jpeg: jpegWithMetadataFixture, predicted: CardKey(id: "xy9-110", language: "de")))
        let outcome = try await debug.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await debug.api.uploads
        let upload = try XCTUnwrap(uploads.first)
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(upload.kind, .notCard)
        XCTAssertEqual([upload.cardId, upload.lang, upload.consent], ["", "", ContributionConsent.notCardVersion])
        XCTAssertEqual(upload.predicted, CardKey(id: "xy9-110", language: "de"))
        XCTAssertFalse(try JpegMetadata.hasMetadata(upload.jpeg))
    }

    func testAQueuedNotCardScanIsNeverSentByABuildThatDoesNotCollectThem() async throws {
        let debug = makeRig(collectsNotCards: true)
        _ = try await XCTUnwrapAsync(try await debug.repo.contributeNotCard(jpeg: jpegWithMetadataFixture, predicted: nil))
        // The same store read by a build without the feature.
        let release = makeRig(store: debug.store, directory: debug.directory)
        let outcome = try await release.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let uploads = await release.api.uploads
        XCTAssertTrue(uploads.isEmpty)
        let queued = await items(release)
        XCTAssertTrue(queued.isEmpty)
    }

    func testOfflineKeepsTheQueueAndRateLimitIsWaitedOut() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        await rig.api.failNext(URLError(.notConnectedToInternet))
        let offline = try await rig.repo.processQueue()
        XCTAssertEqual(offline, .retry)
        let pending = await rig.store.pendingUploads()
        XCTAssertEqual(pending.count, 1)
        XCTAssertNil(pending.first?.uploadedAt)

        await rig.api.failNext(ContributionError.rateLimited(retryAfterSeconds: 60))
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(rig.slept.value, [60_000])
        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
    }

    func testAServerErrorEndsTheRunForALaterRetry() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        await rig.api.failNext(ContributionClientError.http(503)) // the daily quota
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .retry)
        let pending = await rig.store.pendingUploads()
        XCTAssertEqual(pending.count, 1, "nothing is lost")
        XCTAssertTrue(rig.slept.value.isEmpty, "a 503 is not waited out inside the run")
    }

    func testEndlessRateLimitEndsTheRunForALaterRetry() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        for _ in 0..<10 { await rig.api.failNext(ContributionError.rateLimited(retryAfterSeconds: 60)) }
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .retry)
        XCTAssertEqual(rig.slept.value.count, 3)
        let pending = await rig.store.pendingUploads()
        XCTAssertEqual(pending.count, 1)
    }

    func testLostAnswerThenRetryLeavesOneServerCopyThatTheStoredTokenWithdraws() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let queued = try await XCTUnwrapAsync(await rig.store.byId(id))
        await rig.api.loseNextAnswer() // the server stores it, the answer never arrives
        let lost = try await rig.repo.processQueue()
        XCTAssertEqual(lost, .retry)
        var uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        let stillQueued = try await XCTUnwrapAsync(await rig.store.byId(id))
        XCTAssertNil(stillQueued.uploadedAt)

        let retried = try await rig.repo.processQueue()
        XCTAssertEqual(retried, .done)
        let requests = await rig.api.requests
        XCTAssertEqual(requests, 2)
        uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1, "still one copy on the server")
        let stored = try await XCTUnwrapAsync(await rig.store.byId(id))
        XCTAssertEqual(stored.remoteId, queued.remoteId)
        XCTAssertEqual(stored.withdrawToken, queued.withdrawToken)
        XCTAssertEqual(uploads.first?.id, stored.remoteId)
        XCTAssertEqual(uploads.first?.token, stored.withdrawToken)

        try await rig.repo.withdraw(id: id)
        let after = try await rig.repo.processQueue()
        XCTAssertEqual(after, .done)
        let withdrawals = await rig.api.withdrawals
        XCTAssertEqual(withdrawals, [[try XCTUnwrap(stored.remoteId), try XCTUnwrap(stored.withdrawToken)]])
        let withdrawn = await rig.api.withdrawn(try XCTUnwrap(stored.remoteId))
        XCTAssertTrue(withdrawn)
    }

    func testRefusedUploadIsDroppedAndTheQueueMovesOn() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "bad", lang: "de", jpeg: jpegWithMetadataFixture)
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        await rig.api.failNext(ContributionError.rejected(code: 400))
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let queued = await items(rig)
        XCTAssertEqual(queued.map(\.contribution.cardId), ["sv03.5-006"])
        XCTAssertEqual(cropFiles(rig).count, 0, "the refused crop is deleted, the sent one too")
    }

    func testQueuedScansGoWhenContributingIsTurnedOff() async throws {
        let rig = makeRig()
        _ = try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture)
        rig.consent.value = nil
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let uploads = await rig.api.uploads
        XCTAssertTrue(uploads.isEmpty)
        let queued = await items(rig)
        XCTAssertTrue(queued.isEmpty)
        XCTAssertTrue(cropFiles(rig).isEmpty)
    }

    func testLostAnswerThenContributingTurnedOffRemovesTheServerCopy() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let queued = try await XCTUnwrapAsync(await rig.store.byId(id))
        await rig.api.loseNextAnswer()
        let lost = try await rig.repo.processQueue() // stored on the server, answer lost
        XCTAssertEqual(lost, .retry)

        try await rig.repo.dropQueued() // the user turns contributing off
        rig.consent.value = nil
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        let withdrawn = await rig.api.withdrawn(try XCTUnwrap(queued.remoteId))
        XCTAssertTrue(withdrawn)
        let queuedNow = await items(rig)
        XCTAssertTrue(queuedNow.isEmpty)
        XCTAssertTrue(cropFiles(rig).isEmpty)
    }

    func testLostAnswerThenCropMissingWithdrawsInsteadOfForgettingTheToken() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let queued = try await XCTUnwrapAsync(await rig.store.byId(id))
        await rig.api.loseNextAnswer()
        let lost = try await rig.repo.processQueue() // stored on the server, answer lost
        XCTAssertEqual(lost, .retry)
        try FileManager.default.removeItem(at: rig.directory.appendingPathComponent(try XCTUnwrap(queued.cropPath))) // e.g. restored without the crops

        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        let withdrawn = await rig.api.withdrawn(try XCTUnwrap(queued.remoteId))
        XCTAssertTrue(withdrawn)
        let queuedNow = await items(rig)
        XCTAssertTrue(queuedNow.isEmpty)
    }

    func testWithdrawOfAQueuedOneNeverSendsItAndTheServerIsAskedToForgetBoth() async throws {
        let rig = makeRig()
        let uploaded = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        _ = try await rig.repo.processQueue()
        let queued = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-025", lang: "de", jpeg: jpegWithMetadataFixture))
        let queuedRow = try await XCTUnwrapAsync(await rig.store.byId(queued))

        try await rig.repo.withdraw(id: queued)
        // The crop is gone at once and the scan is never uploaded.
        let afterWithdraw = try await XCTUnwrapAsync(await rig.store.byId(queued))
        XCTAssertNil(afterWithdraw.cropPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.directory.appendingPathComponent(try XCTUnwrap(queuedRow.cropPath)).path))

        try await rig.repo.withdraw(id: uploaded)
        let row = try await XCTUnwrapAsync(await rig.store.byId(uploaded))
        XCTAssertTrue(row.withdrawRequested)
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        // The queued one is withdrawn too, in case an earlier attempt reached the server; 404 counts as done.
        let withdrawals = await rig.api.withdrawals
        XCTAssertEqual(
            Set(withdrawals),
            Set([[try XCTUnwrap(row.remoteId), try XCTUnwrap(row.withdrawToken)], [try XCTUnwrap(queuedRow.remoteId), try XCTUnwrap(queuedRow.withdrawToken)]])
        )
        let queuedNow = await items(rig)
        XCTAssertTrue(queuedNow.isEmpty)
    }

    func testLostAnswerThenWithdrawRemovesTheServerCopy() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let queued = try await XCTUnwrapAsync(await rig.store.byId(id))
        await rig.api.loseNextAnswer()
        let lost = try await rig.repo.processQueue() // stored on the server, answer lost
        XCTAssertEqual(lost, .retry)

        try await rig.repo.withdraw(id: id) // the user takes it back before any retry
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        let withdrawn = await rig.api.withdrawn(try XCTUnwrap(queued.remoteId))
        XCTAssertTrue(withdrawn)
        let gone = await rig.store.byId(id)
        XCTAssertNil(gone)
    }

    func testWithdrawDuringTheUploadWaitsForItAndThenWithdrawsOnTheServer() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let row = try await XCTUnwrapAsync(await rig.store.byId(id))
        let gate = TestGate()
        await rig.api.holdUploads { await gate.wait() }

        let repo = rig.repo
        let queue = Task { try await repo.processQueue() }
        try await eventually("the upload is in flight") { await rig.api.requests == 1 }
        let undoDone = LockedBox(false)
        let undo = Task {
            try await repo.withdraw(id: id)
            undoDone.value = true
        }
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(undoDone.value, "the withdrawal must wait for the upload")

        await gate.open()
        _ = try await queue.value
        try await undo.value
        // The running queue usually sends the DELETE itself right after the upload; a later run covers the rest.
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 1)
        let withdrawals = await rig.api.withdrawals
        XCTAssertEqual(withdrawals, [[try XCTUnwrap(row.remoteId), try XCTUnwrap(row.withdrawToken)]])
        let gone = await rig.store.byId(id)
        XCTAssertNil(gone)
        let queuedNow = await items(rig)
        XCTAssertTrue(queuedNow.isEmpty)
    }

    func testWithdrawAllCoversQueuedAndUploaded() async throws {
        let rig = makeRig()
        let first = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        let second = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-025", lang: "de", jpeg: jpegWithMetadataFixture))
        _ = try await rig.repo.processQueue()
        _ = try await rig.repo.contribute(cardId: "sv03.5-001", lang: "en", jpeg: jpegWithMetadataFixture)
        let pending = await rig.store.pendingUploads()
        let third = try XCTUnwrap(pending.first)
        let sent = [try await XCTUnwrapAsync(await rig.store.byId(first)).remoteId, try await XCTUnwrapAsync(await rig.store.byId(second)).remoteId]

        try await rig.repo.withdrawAll()
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)

        // The queued third one is never uploaded, but the server is asked to forget it as well.
        let withdrawals = await rig.api.withdrawals
        XCTAssertEqual(Set(withdrawals.map { $0[0] }), Set((sent + [third.remoteId]).compactMap { $0 }))
        let uploads = await rig.api.uploads
        XCTAssertEqual(uploads.count, 2)
        let queuedNow = await items(rig)
        XCTAssertTrue(queuedNow.isEmpty)
    }

    func testARefusedWithdrawalIsNotRetriedForever() async throws {
        let rig = makeRig()
        let id = try await XCTUnwrapAsync(try await rig.repo.contribute(cardId: "sv03.5-006", lang: "de", jpeg: jpegWithMetadataFixture))
        _ = try await rig.repo.processQueue()
        try await rig.repo.withdraw(id: id)
        await rig.api.failNext(ContributionError.rejected(code: 401))
        let outcome = try await rig.repo.processQueue()
        XCTAssertEqual(outcome, .done)
        let gone = await rig.store.byId(id)
        XCTAssertNil(gone)
    }

    func testNewWithdrawTokensAreRandom43CharacterBase64Url() {
        let tokens = (0..<50).map { _ in ContributionRepository.newWithdrawToken() }
        XCTAssertEqual(Set(tokens).count, 50)
        for token in tokens {
            XCTAssertNotNil(token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression), token)
        }
    }

    func testBackoffStartsAtAMinuteDoublesAndStopsAtFiveHours() {
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 0), 0)
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 1), 60)
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 2), 120)
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 3), 240)
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 10), 5 * 3600)
        XCTAssertEqual(ContributionBackoff.delay(afterAttempts: 1000), 5 * 3600)
    }

    func testTheRecordsDescriptionNeverHoldsTheToken() {
        let record = ContributionRecord(
            id: 1, cardId: "sv03.5-006", language: "de", cropPath: nil, consentVersion: "train-1", createdAt: now,
            remoteId: "0b6f5c1e-8a4d-4f2b-9c3e-1d2a3b4c5d6e", withdrawToken: String(repeating: "S", count: 43)
        )
        XCTAssertFalse(record.description.contains("SSSS"))
        XCTAssertTrue(record.description.contains("sv03.5-006"))
    }
}

/// `XCTUnwrap` for an async expression.
func XCTUnwrapAsync<T>(_ expression: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let value = try await expression()
    return try XCTUnwrap(value, file: file, line: line)
}

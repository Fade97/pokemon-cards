// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Serializes queue steps and withdrawals. Without it, a withdrawal during an upload would delete the record while the
/// request is in flight: the server keeps the scan and the token in the answer has nowhere to go. With it, the
/// withdrawal waits for the upload, then finds the server id and queues the DELETE. (Kotlin `Mutex`; an actor alone
/// would not do, its methods interleave at every `await`.)
///
/// Waiting is cancellation-aware: a cancelled waiter leaves the queue with `CancellationError` instead of blocking until
/// the holder finishes, and a task cancelled while it waited never runs its body (review d5a).
final class AsyncLock: @unchecked Sendable {
    private let lock = NSLock()
    private var held = false
    private var nextTicket: UInt64 = 0
    private var waiters: [(ticket: UInt64, continuation: CheckedContinuation<Void, Error>)] = []

    func withLock<T>(_ body: () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        // Granted after the caller was cancelled: give the lock back without doing the work.
        try Task.checkCancellation()
        return try await body()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        let ticket: UInt64 = lock.withLock {
            nextTicket &+= 1
            return nextTicket
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if !held {
                    held = true
                    lock.unlock()
                    continuation.resume()
                } else if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append((ticket, continuation))
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            guard let index = waiters.firstIndex(where: { $0.ticket == ticket }) else {
                lock.unlock()
                return // not queued yet (the body sees the cancellation) or already granted
            }
            let waiter = waiters.remove(at: index)
            lock.unlock()
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    private func release() {
        lock.lock()
        if waiters.isEmpty {
            held = false
            lock.unlock()
        } else {
            let next = waiters.removeFirst() // the lock passes straight to the next waiter, in order
            lock.unlock()
            next.continuation.resume()
        }
    }
}

/// When to try again after `QueueOutcome.retry`: WorkManager's `BackoffPolicy.EXPONENTIAL` from 60 s (the backend's
/// `Retry-After` for its upload limit), capped at its 5 hours. The scheduler (BGTaskScheduler) asks for the delay.
enum ContributionBackoff {
    static let initial: TimeInterval = 60
    static let maximum: TimeInterval = 5 * 60 * 60

    /// The wait after `attempts` failed runs in a row (1 → 60 s, 2 → 120 s, …).
    static func delay(afterAttempts attempts: Int) -> TimeInterval {
        guard attempts > 0 else { return 0 }
        return min(initial * pow(2, Double(min(attempts - 1, 20))), maximum)
    }
}

/// Scan contributions (issue #14, ADR 0008): the rectified crop of a scan the user confirmed, uploaded only after the
/// opt-in and the consent (training only, ADR 0016). Uploads and withdrawals queue in the `ContributionStore` and are
/// sent by `processQueue` when the phone is online. The withdraw token is stored only in the app's database and never
/// logged. Port of android `ContributionRepository`; the schedule (`ContributionWorker`) is `requestRun`'s business.
final class ContributionRepository: Sendable {
    /// The folder below `filesDir` that holds queued crops.
    static let directory = "contributions"
    /// A `429` is waited out as `Retry-After` says, this many times per run.
    static let maxRateLimitWaits = 3

    private let store: any ContributionStore
    private let filesDir: URL
    private let api: any ContributionUploader
    private let acceptedConsent: @Sendable () -> String?
    private let requestRun: @Sendable () -> Void
    private let clock: @Sendable () -> Instant
    private let sleep: @Sendable (_ milliseconds: Int64) async -> Void
    private let sanitize: @Sendable (Data) throws -> Data
    private let log: @Sendable (String) -> Void
    private let lock = AsyncLock()
    /// Whether not-a-card scans are collected (#244): debug builds only, see `ContributionConsent.notCardVersion`.
    let collectsNotCards: Bool

    /// - Parameters:
    ///   - filesDir: the app's files directory; queued crops are stored below it, `Application Support` on iOS.
    ///   - acceptedConsent: the consent version the user accepted while the toggle is on; nil when contributing is off.
    ///   - requestRun: schedules `processQueue` (BGTaskScheduler in the app).
    ///   - sanitize: what every crop goes through before it is stored; the default strips and reads back with ImageIO.
    init(
        store: any ContributionStore,
        filesDir: URL,
        api: any ContributionUploader,
        acceptedConsent: @escaping @Sendable () -> String?,
        requestRun: @escaping @Sendable () -> Void = {},
        collectsNotCards: Bool = false,
        clock: @escaping @Sendable () -> Instant = { Instant.now() },
        sleep: @escaping @Sendable (_ milliseconds: Int64) async -> Void = { milliseconds in
            _ = try? await Task.sleep(nanoseconds: UInt64(max(milliseconds, 0)) * 1_000_000)
        },
        sanitize: @escaping @Sendable (Data) throws -> Data = ContributionJPEG.sanitized,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.store = store
        self.filesDir = filesDir
        self.api = api
        self.acceptedConsent = acceptedConsent
        self.requestRun = requestRun
        self.collectsNotCards = collectsNotCards
        self.clock = clock
        self.sleep = sleep
        self.sanitize = sanitize
        self.log = log
    }

    func observe() -> AsyncStream<[ContributionQueueItem]> { store.observeAll() }

    /// Whether an upload or a withdrawal still waits: the background request is kept exactly while this holds.
    func hasPendingWork() async throws -> Bool {
        if try await !store.pendingWithdrawals().isEmpty { return true }
        return try await !store.pendingUploads().isEmpty
    }

    /// Queues the crop of a confirmed scan when the user contributes; returns the queue id (to take it back with
    /// `withdraw` if the scan is undone), or nil when contributing is off. Metadata is stripped before the file is
    /// stored, so not even the queue holds any. `predicted` is the scanner's top match when the user picked another
    /// card (#244).
    func contribute(cardId: String, lang: String, jpeg: Data, predicted: CardKey? = nil) async throws -> Int64? {
        guard let consent = acceptedConsent(), !consent.isEmpty else { return nil }
        return try await enqueue(kind: .card, cardId: cardId, lang: lang, consent: consent, jpeg: jpeg, predicted: predicted)
    }

    /// Queues the crop of a scan the user marked as not a card (#244), with the card it was taken for; nil when
    /// contributing is off or this build doesn't collect them (`collectsNotCards`).
    func contributeNotCard(jpeg: Data, predicted: CardKey?) async throws -> Int64? {
        guard collectsNotCards, let consent = acceptedConsent(), !consent.isEmpty else { return nil }
        return try await enqueue(kind: .notCard, cardId: "", lang: "", consent: ContributionConsent.notCardVersion, jpeg: jpeg, predicted: predicted)
    }

    private func enqueue(
        kind: ContributionKind, cardId: String, lang: String, consent: String, jpeg: Data, predicted: CardKey?
    ) async throws -> Int64 {
        let clean = try sanitize(jpeg)
        let relative = "\(Self.directory)/\(UUID().uuidString.lowercased()).jpg"
        let file = filesDir.appendingPathComponent(relative)
        try Self.prepareDirectory(file.deletingLastPathComponent())
        try clean.write(to: file, options: .atomic)
        let id: Int64
        do {
            // Id and token are chosen here, before the first attempt, so every retry sends the same ones. The id is
            // lower case: the backend's `ID` pattern accepts no upper-case hex.
            id = try await store.insert(ContributionRecord(
                cardId: cardId, language: lang, cropPath: relative, consentVersion: consent, createdAt: clock(),
                remoteId: UUID().uuidString.lowercased(), withdrawToken: Self.newWithdrawToken(), kind: kind.rawValue,
                predictedCardId: predicted?.id, predictedLanguage: predicted?.language
            ))
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        requestRun()
        return id
    }

    /// Takes one contribution back: a queued one is dropped here, an uploaded one is withdrawn on the server.
    func withdraw(id: Int64) async throws {
        try await lock.withLock {
            guard let item = try await store.byId(id) else { return }
            // Uploaded or queued: both may be on the server (see `retract`); the crop goes right away.
            if try await retract(item) { requestRun() }
        }
    }

    func withdrawAll() async throws {
        try await lock.withLock {
            for item in try await store.pendingUploads() { _ = try await retract(item) }
            if try await store.requestWithdrawalOfAll() > 0 { requestRun() }
        }
    }

    /// Contributing was turned off: scans not sent yet are no longer covered by the consent, so they go.
    func dropQueued() async throws {
        try await lock.withLock {
            var marked = false
            for item in try await store.pendingUploads() {
                let queued = try await retract(item)
                marked = marked || queued
            }
            if marked { requestRun() }
        }
    }

    /// Takes back a scan that was never confirmed as uploaded. One with a server id may still be on the server (an
    /// earlier attempt stored it, the answer got lost), so it is withdrawn there too; a 404 counts as done.
    /// Returns true when a DELETE was queued.
    private func retract(_ item: ContributionRecord) async throws -> Bool {
        if item.remoteId == nil {
            try await drop(item)
            return false
        }
        removeCrop(item.cropPath)
        try await store.requestWithdrawal(id: item.id)
        return true
    }

    /// Sends queued withdrawals first (a user who takes something back is waiting for that), then uploads. A `429` is
    /// waited out as `Retry-After` says, a few times per run; anything else that can pass returns `.retry`. Throws
    /// only `CancellationError`.
    func processQueue() async throws -> QueueOutcome {
        var waits = 0
        while true {
            do {
                let more = try await step()
                if !more { return .done }
            } catch is CancellationError {
                throw CancellationError()
            } catch ContributionError.rateLimited(let retryAfterSeconds) {
                waits += 1
                if waits > Self.maxRateLimitWaits { return .retry }
                await sleep(retryAfterSeconds * 1000)
                try Task.checkCancellation()
            } catch {
                try Task.checkCancellation() // URLSession reports a cancelled task as URLError.cancelled
                log("contribution queue paused: \(error)")
                return .retry
            }
        }
    }

    /// One request; false when nothing is left. An upload whose answer is lost (timeout after the server stored it)
    /// is sent again on the next run with the same id and token, and the server answers with the copy it has.
    private func step() async throws -> Bool {
        try await lock.withLock { try await stepLocked() }
    }

    private func stepLocked() async throws -> Bool {
        if let item = try await store.pendingWithdrawals().first {
            guard let remoteId = item.remoteId, let token = item.withdrawToken else {
                try await store.delete(id: item.id) // nothing a request could name
                return true
            }
            do {
                try await api.withdraw(id: remoteId, withdrawToken: token)
            } catch ContributionError.rejected(let code) {
                // 401 can't happen with a stored token; nothing the app could send would do better.
                log("withdrawal refused: HTTP \(code)")
            }
            try await store.delete(id: item.id)
            return true
        }
        guard let item = try await store.pendingUploads().first else { return false }
        let kind = ContributionKind(rawValue: item.kind) ?? .card
        guard acceptedConsent() != nil, !(kind == .notCard && !collectsNotCards) else {
            // Turned off while queued (or a not-a-card scan in a build that doesn't send them): never send it, and
            // withdraw any copy an earlier attempt left on the server.
            _ = try await retract(item)
            return true
        }
        guard let path = item.cropPath, let jpeg = try? Data(contentsOf: filesDir.appendingPathComponent(path)),
              let remoteId = item.remoteId, let token = item.withdrawToken else {
            // Nothing left to send (e.g. a restored database without the crops), but an earlier attempt may have
            // stored it: withdraw rather than forget the token.
            _ = try await retract(item)
            return true
        }
        do {
            let predicted = item.predictedCardId.flatMap { id in item.predictedLanguage.map { CardKey(id: id, language: $0) } }
            let uploaded = try await api.upload(
                cardId: item.cardId, lang: item.language, consent: item.consentVersion, id: remoteId, withdrawToken: token,
                jpeg: jpeg, kind: kind, predicted: predicted
            )
            // The answer repeats the stored id and token; a backend without client ids would send its own, which are
            // then the ones that withdraw it.
            try await store.markUploaded(id: item.id, remoteId: uploaded.id, withdrawToken: uploaded.withdrawToken, at: clock())
            removeCrop(path)
        } catch ContributionError.rejected(let code) {
            // The server refuses this one for good (bad card id, broken image …): drop it, keep the queue moving.
            log("contribution of \(item.cardId) refused: HTTP \(code)")
            try await drop(item)
        }
        return true
    }

    private func drop(_ item: ContributionRecord) async throws {
        try await store.delete(id: item.id)
        removeCrop(item.cropPath)
    }

    private func removeCrop(_ path: String?) {
        guard let path else { return }
        try? FileManager.default.removeItem(at: filesDir.appendingPathComponent(path))
    }

    /// The crops are short-lived and not the user's data: they stay out of the device backup.
    private static func prepareDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }

    /// 32 random bytes, base64url without padding: the 43 characters the backend expects. `SystemRandomNumberGenerator`
    /// is cryptographically secure (arc4random / getrandom).
    static func newWithdrawToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

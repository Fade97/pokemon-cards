// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

/// A value several tasks read and write; the tests' stand-in for the Kotlin tests' plain `var`s.
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            stored = newValue
        }
    }

    func update(_ change: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        change(&stored)
    }
}

/// Stays shut until `open()`: holds an upload "in flight".
actor TestGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

/// Room's `contributions` table in memory: the same queries the queue needs (`ContributionDao`).
actor InMemoryContributionStore: ContributionStore {
    private(set) var records: [ContributionRecord] = []
    private var nextId: Int64 = 1
    private var observers: [UUID: AsyncStream<[ContributionQueueItem]>.Continuation] = [:]
    var failInserts = false

    struct InsertFailed: Error {}

    func setFailInserts(_ fail: Bool) { failInserts = fail }

    func insert(_ record: ContributionRecord) throws -> Int64 {
        if failInserts { throw InsertFailed() }
        var row = record
        row.id = nextId
        nextId += 1
        records.append(row)
        publish()
        return row.id
    }

    func byId(_ id: Int64) -> ContributionRecord? { records.first { $0.id == id } }

    nonisolated func observeAll() -> AsyncStream<[ContributionQueueItem]> {
        AsyncStream { continuation in
            let id = UUID()
            Task { await self.subscribe(id, continuation) }
            continuation.onTermination = { _ in Task { await self.unsubscribe(id) } }
        }
    }

    func pendingUploads() -> [ContributionRecord] {
        records.filter { $0.uploadedAt == nil && !$0.withdrawRequested }.sorted { $0.id < $1.id }
    }

    func pendingWithdrawals() -> [ContributionRecord] {
        records.filter { $0.remoteId != nil && $0.withdrawRequested }.sorted { $0.id < $1.id }
    }

    func markUploaded(id: Int64, remoteId: String, withdrawToken: String, at: Instant) {
        update(id) {
            $0.remoteId = remoteId
            $0.withdrawToken = withdrawToken
            $0.uploadedAt = at
            $0.cropPath = nil
        }
    }

    func requestWithdrawal(id: Int64) {
        update(id) {
            $0.withdrawRequested = true
            $0.cropPath = nil
        }
    }

    func requestWithdrawalOfAll() -> Int {
        var count = 0
        for index in records.indices where records[index].remoteId != nil {
            records[index].withdrawRequested = true
            records[index].cropPath = nil
            count += 1
        }
        publish()
        return count
    }

    func delete(id: Int64) {
        records.removeAll { $0.id == id }
        publish()
    }

    /// `observeAll`'s first value: newest first.
    func items() -> [ContributionQueueItem] {
        records.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }.map { ContributionQueueItem(contribution: $0, cardName: nil, localId: nil) }
    }

    private func update(_ id: Int64, _ change: (inout ContributionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        publish()
    }

    private func subscribe(_ id: UUID, _ continuation: AsyncStream<[ContributionQueueItem]>.Continuation) {
        observers[id] = continuation
        continuation.yield(items())
    }

    private func unsubscribe(_ id: UUID) { observers[id] = nil }

    private func publish() {
        let current = items()
        for continuation in observers.values { continuation.yield(current) }
    }
}

/// The backend's contract in memory: one stored contribution per id; the same id and token again get it back.
actor FakeUploader: ContributionUploader {
    struct Upload: Sendable {
        let cardId: String
        let lang: String
        let consent: String
        let id: String
        let token: String
        let jpeg: Data
        let kind: ContributionKind
        let predicted: CardKey?
    }

    /// Contributions stored on the server.
    private(set) var uploads: [Upload] = []
    private(set) var requests = 0
    private(set) var withdrawals: [[String]] = [] // [id, token]
    private var failures: [any Error] = []
    private var loseAnswer = false
    private var beforeUploadReturns: (@Sendable () async -> Void)?

    func failNext(_ error: any Error) { failures.append(error) }
    /// The next upload is stored, but its answer is lost on the way back.
    func loseNextAnswer() { loseAnswer = true }
    func holdUploads(_ hold: (@Sendable () async -> Void)?) { beforeUploadReturns = hold }

    func upload(
        cardId: String, lang: String, consent: String, id: String, withdrawToken: String, jpeg: Data,
        kind: ContributionKind, predicted: CardKey?
    ) async throws -> UploadedContribution {
        requests += 1
        if !failures.isEmpty { throw failures.removeFirst() }
        if let hold = beforeUploadReturns { await hold() }
        if let existing = uploads.first(where: { $0.id == id }) {
            if existing.token != withdrawToken { throw ContributionError.rejected(code: 409) }
        } else {
            uploads.append(Upload(cardId: cardId, lang: lang, consent: consent, id: id, token: withdrawToken, jpeg: jpeg, kind: kind, predicted: predicted))
        }
        if loseAnswer {
            loseAnswer = false
            throw URLError(.timedOut)
        }
        return UploadedContribution(id: id, withdrawToken: withdrawToken)
    }

    func withdraw(id: String, withdrawToken: String) async throws {
        if !failures.isEmpty { throw failures.removeFirst() }
        withdrawals.append([id, withdrawToken])
    }

    func withdrawn(_ id: String) -> Bool {
        uploads.contains { $0.id == id && withdrawals.contains([$0.id, $0.token]) }
    }
}

/// Bytes: SOI, APP0 (JFIF), APP1 (EXIF with a fake GPS string), COM, DQT, SOS + data, EOI. Not a picture ImageIO can
/// decode, but a well-formed segment structure, which is all `JpegMetadata` reads.
let jpegWithMetadataFixture: Data = {
    func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    var bytes: [UInt8] = [0xFF, 0xD8]
    bytes += [0xFF, 0xE0, 0x00, 0x07] + ascii("JFIF") + [0x00]
    bytes += [0xFF, 0xE1, 0x00, 0x0A] + ascii("ExifGPS!")
    bytes += [0xFF, 0xFE, 0x00, 0x05] + ascii("hi!")
    bytes += [0xFF, 0xDB, 0x00, 0x04, 0x01, 0x02]
    bytes += [0xFF, 0xDA, 0x00, 0x03, 0x01, 0x11, 0x22, 0xFF, 0x00, 0x33]
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}()

/// The same without the APP1 and COM segments.
let jpegWithoutMetadataFixture: Data = {
    var bytes: [UInt8] = [0xFF, 0xD8]
    bytes += [0xFF, 0xE0, 0x00, 0x07] + Array("JFIF".utf8) + [0x00]
    bytes += [0xFF, 0xDB, 0x00, 0x04, 0x01, 0x02]
    bytes += [0xFF, 0xDA, 0x00, 0x03, 0x01, 0x11, 0x22, 0xFF, 0x00, 0x33]
    bytes += [0xFF, 0xD9]
    return Data(bytes)
}()

extension XCTestCase {
    /// Polls until `condition` holds, for work that runs on other tasks.
    func eventually(_ message: String = "", timeout: TimeInterval = 5, _ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !(await condition()) {
            if Date() > deadline { XCTFail("timed out waiting: \(message)"); return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

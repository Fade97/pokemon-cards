// SPDX-License-Identifier: GPL-3.0-or-later
import Dispatch
import Foundation
import os

/// The OCR behind the collector-number rerank (Android `NumberReader`, #19). ``RecognitionEngine`` cuts and upscales
/// the number strip; the reader only turns that image into text lines. ``VisionNumberReader`` is the one in the iOS
/// app (Android uses ML Kit).
public protocol NumberReader: Sendable {
    /// Starts reading the text lines of `strip` and returns without waiting. Calls `onDone` once, on any thread, with
    /// the lines top to bottom or the error. May throw instead when it cannot start.
    func read(_ strip: BGRAImage, onDone: @escaping @Sendable (Result<[String], any Error>) -> Void) throws
}

/// A new number read was skipped because the last one has not finished yet (it timed out and is still running).
public struct NumberReaderBusyError: Error, CustomStringConvertible, Sendable {
    public init() {}
    public var description: String { "the last number OCR is still running" }
}

/// A number read did not answer in time.
public struct NumberReaderTimeoutError: Error, CustomStringConvertible, Sendable {
    public let timeoutMs: Int
    public var description: String { "number OCR took over \(timeoutMs) ms" }
}

/// Waits for `reader` at most `timeoutMs` per read, and runs only one read at a time: after a timeout the reader may
/// still be working, so new reads fail at once with ``NumberReaderBusyError`` until it is done, instead of queueing
/// behind it (Android `TimedNumberReader`, #19). Thread-safe.
public final class TimedNumberReader: Sendable {
    private let reader: any NumberReader
    private let timeoutMs: Int
    private let running = OSAllocatedUnfairLock(initialState: false)

    public init(reader: any NumberReader, timeoutMs: Int) {
        self.reader = reader
        self.timeoutMs = timeoutMs
    }

    /// Whether a read (possibly one that timed out) has not finished yet.
    public var busy: Bool { running.withLock { $0 } }

    /// One read's answer: only the first callback counts.
    private final class Answer: Sendable {
        private let state = OSAllocatedUnfairLock<(answered: Bool, result: Result<[String], any Error>?)>(
            uncheckedState: (false, nil)
        )

        /// Stores `result` if this is the first answer; returns whether it was.
        func store(_ result: Result<[String], any Error>?) -> Bool {
            state.withLockUnchecked { s in
                guard !s.answered else { return false }
                s = (true, result)
                return true
            }
        }

        var result: Result<[String], any Error>? { state.withLockUnchecked { $0.result } }
    }

    /// The text lines of `strip`. Throws ``NumberReaderTimeoutError`` after `timeoutMs`, ``NumberReaderBusyError``
    /// while an earlier read still runs, or the reader's own error. Blocks the calling thread.
    public func read(_ strip: BGRAImage) throws -> [String] {
        let started = running.withLock { busy -> Bool in
            guard !busy else { return false }
            busy = true
            return true
        }
        guard started else { throw NumberReaderBusyError() }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        let running = self.running
        do {
            try reader.read(strip) { result in
                // Only the first answer counts; a reader that calls back twice must not free a later read's slot.
                if answer.store(result) {
                    running.withLock { $0 = false }
                    done.signal()
                }
            }
        } catch {
            if answer.store(nil) { running.withLock { $0 = false } }
            throw error
        }
        guard done.wait(timeout: .now() + .milliseconds(timeoutMs)) == .success else {
            throw NumberReaderTimeoutError(timeoutMs: timeoutMs)
        }
        guard let result = answer.result else { return [] }
        return try result.get()
    }
}

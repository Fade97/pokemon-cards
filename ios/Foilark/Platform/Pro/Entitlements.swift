// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// Whether the user has Pro (ADR 0007): price history, portfolio charts, price alerts and later sync. The backend
/// enforces it on every Pro request; the app only uses this to decide what to show and which token to send. Port of
/// android `data/pro/Entitlements.kt`.
///
/// Sign-in and StoreKit (#16) don't exist yet. Release builds are never Pro; debug builds have a switch in Settings
/// (`DebugEntitlements`, ADR 0012). #16 adds the real implementation behind this protocol.
protocol Entitlements: Sendable {
    /// Android `isPro: Flow<Boolean>`: the current value first, then every change.
    var isPro: AsyncStream<Bool> { get }

    /// The current value (Kotlin `isPro.first()`).
    func isProNow() async -> Bool

    /// The bearer token for Pro requests, or nil when there is none (the backend then answers 401).
    func token() -> String?
}

enum ProEntitlements {
    /// The app's entitlements: Pro only through the tester token of a debug build, nobody otherwise. Wired by the
    /// container: `ProEntitlements.makeDefault(settings:)`.
    @MainActor
    static func makeDefault(settings: AppSettingsStore) -> any Entitlements {
        #if DEBUG
        return DebugEntitlements.make(settings: settings, testToken: ProTestToken.load())
        #else
        return NoEntitlements()
        #endif
    }
}

/// Until #16: nobody has Pro (Kotlin `NoEntitlements`). What every release build gets.
struct NoEntitlements: Entitlements {
    var isPro: AsyncStream<Bool> { AsyncStream { continuation in continuation.yield(false); continuation.finish() } }
    func isProNow() async -> Bool { false }
    func token() -> String? { nil }
}

/// Debug builds only: Pro follows the "Pro (debug build)" switch in Settings (`debug_pro`), and requests carry the
/// tester token from `ProTestToken` (backend: its SHA-256 in `PRO_TEST_TOKENS`). Without a token the switch still
/// shows the Pro screens, but the backend refuses the history requests. Kotlin `DebugEntitlements`.
///
/// The class exists in every build so tests reach it; only `Entitlements.makeDefault` hands it out in DEBUG builds.
struct DebugEntitlements: Entitlements {
    private let current: @Sendable () async -> Bool
    private let changes: @Sendable () -> AsyncStream<Bool>
    private let testToken: String?

    /// - Parameters:
    ///   - current: the switch right now.
    ///   - changes: the switch now, then every change.
    init(current: @escaping @Sendable () async -> Bool, changes: @escaping @Sendable () -> AsyncStream<Bool>, testToken: String?) {
        self.current = current
        self.changes = changes
        self.testToken = testToken
    }

    /// On the settings store's `debugPro`.
    @MainActor
    static func make(settings: AppSettingsStore, testToken: String?) -> DebugEntitlements {
        DebugEntitlements(
            current: { await MainActor.run { settings.debugPro } },
            changes: { ObservedValue.stream { settings.debugPro } },
            testToken: testToken
        )
    }

    var isPro: AsyncStream<Bool> { changes() }
    func isProNow() async -> Bool { await current() }
    func token() -> String? { testToken.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
}

/// Where a debug build gets the tester token (android: the Gradle property `cardindex.proTestToken`): the
/// `FoilarkProTestToken` Info.plist key, which the debug configuration fills from the build setting
/// `FOILARK_PRO_TEST_TOKEN`, or the environment variable of the same name (Xcode scheme). Never written to a log.
enum ProTestToken {
    static let infoKey = "FoilarkProTestToken"
    static let environmentKey = "FOILARK_PRO_TEST_TOKEN"

    static func load(bundle: Bundle = .main, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let plist = (bundle.object(forInfoDictionaryKey: infoKey) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unexpanded `$(FOILARK_PRO_TEST_TOKEN)` means the build setting is not set.
        if let plist, !plist.isEmpty, !plist.hasPrefix("$(") { return plist }
        let env = environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return env.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// An `@Observable` property as a stream: the value now, then once per change. Used for the settings the Platform
/// layer needs outside the main actor.
enum ObservedValue {
    static func stream<T: Sendable & Equatable>(_ read: @escaping @MainActor @Sendable () -> T) -> AsyncStream<T> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                var last: T?
                while !Task.isCancelled {
                    let signal = ChangeSignal()
                    let value = withObservationTracking({ read() }, onChange: { signal.fire() })
                    if value != last {
                        last = value
                        continuation.yield(value)
                    }
                    await signal.wait()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Resumes a waiting task once, whichever of `fire` and cancellation comes first.
private final class ChangeSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var fired = false

    func fire() {
        lock.lock()
        fired = true
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume()
    }

    func wait() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if fired {
                    lock.unlock()
                    continuation.resume()
                } else {
                    self.continuation = continuation
                    lock.unlock()
                }
            }
        } onCancel: {
            fire()
        }
    }
}

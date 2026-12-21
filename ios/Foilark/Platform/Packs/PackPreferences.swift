// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// The user's language choice. Port of `data/packs/PackPreferences.kt` (Android `packs` SharedPreferences), same keys.
/// iOS keeps both Android preference files in one `UserDefaults` domain; their keys don't overlap. `PackManager` reads
/// and writes these; the first-run gate reads them too. (FoilarkCore has a plain value type of the same name for the
/// stored format; inside the app this class is the one the name means.)
@MainActor
@Observable
final class PackPreferences {
    enum Keys {
        static let wanted = "wanted"
        static let pickerDone = "picker_done"
        static let lastPoll = "last_poll"
    }

    private let defaults: UserDefaults

    /// Languages the user wants installed (TCGdex codes).
    var wanted: Set<String> {
        didSet { defaults.set(wanted.sorted(), forKey: Keys.wanted) }
    }

    /// The first-run language picker was answered (with a choice or "Not now").
    var pickerDone: Bool {
        didSet { defaults.set(pickerDone, forKey: Keys.pickerDone) }
    }

    /// Last catalog poll; nil before the first one (Android stores 0 for none).
    var lastPolledAt: Date? {
        didSet {
            let millis = lastPolledAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
            defaults.set(NSNumber(value: millis), forKey: Keys.lastPoll)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        wanted = Set(defaults.stringArray(forKey: Keys.wanted) ?? [])
        pickerDone = defaults.bool(forKey: Keys.pickerDone)
        let millis = (defaults.object(forKey: Keys.lastPoll) as? NSNumber)?.int64Value ?? 0
        lastPolledAt = millis > 0 ? Date(timeIntervalSince1970: Double(millis) / 1000) : nil
    }
}

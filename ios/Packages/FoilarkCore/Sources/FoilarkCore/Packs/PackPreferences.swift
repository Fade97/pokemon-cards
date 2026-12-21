// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct PackPreferences: Codable, Equatable, Sendable {
    public var wanted: Set<String>
    public var pickerDone: Bool
    public var lastPollMilliseconds: Int64

    public var lastPolledAt: Date? {
        lastPollMilliseconds > 0 ? Date(timeIntervalSince1970: Double(lastPollMilliseconds) / 1_000) : nil
    }

    private enum CodingKeys: String, CodingKey {
        case wanted
        case pickerDone = "picker_done"
        case lastPollMilliseconds = "last_poll"
    }

    public init(wanted: Set<String> = [], pickerDone: Bool = false, lastPollMilliseconds: Int64 = 0) {
        self.wanted = wanted
        self.pickerDone = pickerDone
        self.lastPollMilliseconds = lastPollMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        wanted = try fields.decodeIfPresent(Set<String>.self, forKey: .wanted) ?? []
        pickerDone = try fields.decodeIfPresent(Bool.self, forKey: .pickerDone) ?? false
        lastPollMilliseconds = try fields.decodeIfPresent(Int64.self, forKey: .lastPollMilliseconds) ?? 0
    }
}

public enum CatalogPolling {
    public static let interval: TimeInterval = 20 * 60 * 60

    public static func isDue(lastPolledAt: Date?, now: Date) -> Bool {
        guard let lastPolledAt else { return true }
        let elapsed = now.timeIntervalSince(lastPolledAt)
        return elapsed < 0 || elapsed >= interval
    }
}

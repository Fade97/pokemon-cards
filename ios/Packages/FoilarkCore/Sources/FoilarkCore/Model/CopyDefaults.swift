// SPDX-License-Identifier: GPL-3.0-or-later

/// Starting values for a new copy. See Android's `data/scan/ScanRepository.kt`.
public enum CopyDefaults {
    public static let finish: Finish = .normal
    public static let edition: Edition = .unlimited
    public static let condition: Condition = .nearMint

    public static func finishFor(printings: Printings?) -> Finish { printings?.onlyFinish ?? finish }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore

// The parsing half of Android's `recognition/CollectorNumberReading.kt` lives in FoilarkCore (`Numbers/`):
// `NumberReading`, `numberKey`, `parseCollectorNumber`. This file only bridges it to the recognition rerank.

extension NumberReading {
    /// The tuple FoilarkCore's recognition rerank and scan decisions take.
    public var scanNumber: ScanNumber { (number: number, total: total) }
}

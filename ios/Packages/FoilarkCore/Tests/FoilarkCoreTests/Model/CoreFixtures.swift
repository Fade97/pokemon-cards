// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
@testable import FoilarkCore

// Shared fixtures, ported from android `testing/TestCatalog.kt`.

func fxCard(_ id: String, _ setId: String, _ localId: String, _ language: String, _ type: EnergyType? = .fire) -> CardEntity {
    CardEntity(id: id, setId: setId, localId: localId, name: "Card \(localId)", language: language, energyType: type)
}

/// 151 (international, 165) with EN and DE prints, and SV2a (JP, 165): `seedCatalog()` in Kotlin.
let fxCatalogSets = [
    CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
    CardSetEntity(id: "SV2a", name: "ポケモンカード151", series: "SV", language: "ja", printedTotal: 165, region: .jp),
]

let fxCatalogCards = [
    fxCard("sv03.5-001", "sv03.5", "001", "en", .grass),
    fxCard("sv03.5-006", "sv03.5", "006", "en"),
    fxCard("sv03.5-006", "sv03.5", "006", "de"),
    fxCard("sv03.5-025", "sv03.5", "025", "de", .lightning),
    fxCard("sv03.5-180", "sv03.5", "180", "en"),
    fxCard("SV2a-006", "SV2a", "006", "ja"),
]

func fxInstant(_ text: String) -> Instant { Instant.parse(text)! }

func fxDay(_ text: String) -> LocalDate { LocalDate.parse(text)! }

func fxMonth(_ year: Int, _ month: Int) -> YearMonth { YearMonth(year: year, month: month)! }

/// The Kotlin `TestClock` start.
let fxClockStart = fxInstant("2026-11-17T10:00:00Z")

/// An `OwnedCopyEntity` with the Kotlin test defaults.
func fxCopy(
    _ cardId: String, _ language: String = "en", quantity: Int = 1, finish: Finish = .normal, edition: Edition = .unlimited,
    createdAt: Instant = .epoch
) -> OwnedCopyEntity {
    OwnedCopyEntity(cardId: cardId, cardLanguage: language, quantity: quantity, finish: finish, edition: edition, createdAt: createdAt)
}

/// A thread-safe box for test state touched from `@Sendable` closures.
final class FxLocked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()

    init(_ value: T) { self.value = value }

    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: T) { lock.lock(); value = newValue; lock.unlock() }
    func update(_ change: (inout T) -> Void) { lock.lock(); change(&value); lock.unlock() }
}

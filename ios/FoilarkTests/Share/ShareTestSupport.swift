// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

@testable import Foilark

/// Synthetic sets for the share tests: numbers and names only, no card art (ADR 0009).
enum ShareFixtures {
    static let set = CardSetEntity(id: "s", name: "151", series: "SV", language: "en", printedTotal: 5, region: .international)

    static func card(_ localId: String, language: String = "en", name: String? = nil) -> CardEntity {
        CardEntity(id: "s-\(localId)", setId: "s", localId: localId, name: name ?? "Card \(localId)", language: language)
    }

    static func copy(_ localId: String, language: String = "en", at created: Instant = .epoch) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(cardId: "s-\(localId)", cardLanguage: language, createdAt: created),
            card: card(localId, language: language),
            set: set
        )
    }

    /// The 5-card base set of `SetShareTest`: 001 and 003 owned; 002, 004, 005 missing; secret rare 006 missing.
    static let catalog = ["001", "002", "003", "004", "005", "006"].map { card($0) }
    static let copies = [copy("001"), copy("003")]

    static func detail(
        copies: [CopyWithCard] = ShareFixtures.copies, languages: Set<String>? = nil, setLanguages: [String] = ["en"]
    ) -> SetDetail {
        SetDetail(
            set: set,
            languages: setLanguages,
            slots: buildSetSlots(printedTotal: 5, catalogCards: catalog, copies: copies, languages: languages),
            copies: copies
        )
    }

    // MARK: Whole-set data for the images

    /// A set of `total` base numbers and `secret` secret rares, every `ownedEvery`th number owned.
    static func data(
        name: String = "Scarlet & Violet—151", total: Int = 165, secret: Int = 42, ownedEvery: Int = 3,
        languages: String? = "EN", languageCodes: [String] = ["en"], wantedEvery: Int = 0, secretOwned: Int = 0,
        completedOn: LocalDate? = nil, namedMissing: Bool = true
    ) -> SetShareData {
        var slots: [ShareSlot] = []
        var lines: [MissingLine] = []
        var base = 0
        var secretHave = 0
        for number in 1...(total + secret) {
            let isSecret = number > total
            let owned = isSecret ? (number - total) <= secretOwned : (ownedEvery > 0 && number % ownedEvery == 0)
            let wanted = !owned && wantedEvery > 0 && number % wantedEvery == 0
            let label = padCollectorNumber(String(number), total)
            slots.append(ShareSlot(label: label, owned: owned, secret: isSecret, wanted: wanted))
            if owned { if isSecret { secretHave += 1 } else { base += 1 } }
            if !owned {
                lines.append(MissingLine(
                    number: label + "/" + padCollectorNumber(String(total), total),
                    name: namedMissing ? names[number % names.count] : nil,
                    wanted: wanted
                ))
            }
        }
        return SetShareData(
            setName: name, languages: languages,
            progress: SetProgress(base: base, printedTotal: total, secret: secretHave),
            missing: SetMissing(base: total - base, secret: secret - secretHave),
            slots: slots, missingLines: lines, completedOn: completedOn, languageCodes: languageCodes
        )
    }

    private static let names = ["Bulbasaur", "Ivysaur", "Venusaur ex", "Charmander", "Charizard ex", "Squirtle", "Pikachu", "Mewtwo"]

    static let partial = data(wantedEvery: 7)
    static let multilingual = data(
        name: "Obsidian Flames", total: 12, secret: 0, ownedEvery: 2, languages: "DE, EN", languageCodes: ["de", "en"], wantedEvery: 5
    )
    static let certificate = data(total: 30, secret: 0, ownedEvery: 1, completedOn: LocalDate(year: 2026, month: 11, day: 7))
    static let mainComplete = data(
        total: 165, secret: 42, ownedEvery: 1, completedOn: LocalDate(year: 2026, month: 11, day: 7)
    )
    /// 18 missing: the most that is still listed with names.
    static let missingFew = data(total: 24, secret: 0, ownedEvery: 4, wantedEvery: 6)
    static let missingMany = data(total: 165, secret: 42, ownedEvery: 5, wantedEvery: 9, namedMissing: false)
    static let missingComplete = data(total: 30, secret: 0, ownedEvery: 1, completedOn: LocalDate(year: 2026, month: 11, day: 7))

    /// Every image of the share sheet.
    static let variants: [(name: String, data: SetShareData, tab: SetShareTab)] = [
        ("map-partial", partial, .map),
        ("map-multilingual", multilingual, .map),
        ("map-certificate", certificate, .map),
        ("map-main-complete", mainComplete, .map),
        ("missing-named", missingFew, .missing),
        ("missing-chips", missingMany, .missing),
        ("missing-complete", missingComplete, .missing),
    ]
}

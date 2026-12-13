// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Sample data for the set screen's previews, screenshot tests and view model tests: the "151" set of the Android
/// screenshots (`design/screenshots/pearl-101`), 165 numbers and 42 secret rares, in English and German, with seven
/// English copies worth $17.25 on TCGplayer.
extension SetDetailLibrary {
    static let setId = "sv03.5"

    /// The 151 Pokémon of the set in print order; the numbers after them are Trainers, Energy and secret rares.
    static let names = [
        "Bulbasaur", "Ivysaur", "Venusaur", "Charmander", "Charmeleon", "Charizard", "Squirtle", "Wartortle", "Blastoise",
        "Caterpie", "Metapod", "Butterfree", "Weedle", "Kakuna", "Beedrill", "Pidgey", "Pidgeotto", "Pidgeot", "Rattata",
        "Raticate", "Spearow", "Fearow", "Ekans", "Arbok", "Pikachu", "Raichu", "Sandshrew", "Sandslash", "Nidoran♀",
        "Nidorina", "Nidoqueen", "Nidoran♂", "Nidorino", "Nidoking", "Clefairy", "Clefable", "Vulpix", "Ninetales",
        "Jigglypuff", "Wigglytuff", "Zubat", "Golbat", "Oddish", "Gloom", "Vileplume", "Paras", "Parasect", "Venonat",
        "Venomoth", "Diglett", "Dugtrio", "Meowth", "Persian", "Psyduck", "Golduck", "Mankey", "Primeape", "Growlithe",
        "Arcanine", "Poliwag", "Poliwhirl", "Poliwrath", "Abra", "Kadabra", "Alakazam", "Machop", "Machoke", "Machamp",
        "Bellsprout", "Weepinbell", "Victreebel", "Tentacool", "Tentacruel", "Geodude", "Graveler", "Golem", "Ponyta",
        "Rapidash", "Slowpoke", "Slowbro", "Magnemite", "Magneton", "Farfetch'd", "Doduo", "Dodrio", "Seel", "Dewgong",
        "Grimer", "Muk", "Shellder", "Cloyster", "Gastly", "Haunter", "Gengar", "Onix", "Drowzee", "Hypno", "Krabby",
        "Kingler", "Voltorb", "Electrode", "Exeggcute", "Exeggutor", "Cubone", "Marowak", "Hitmonlee", "Hitmonchan",
        "Lickitung", "Koffing", "Weezing", "Rhyhorn", "Rhydon", "Chansey", "Tangela", "Kangaskhan", "Horsea", "Seadra",
        "Goldeen", "Seaking", "Staryu", "Starmie", "Mr. Mime", "Scyther", "Jynx", "Electabuzz", "Magmar", "Pinsir",
        "Tauros", "Magikarp", "Gyarados", "Lapras", "Ditto", "Eevee", "Vaporeon", "Jolteon", "Flareon", "Porygon",
        "Omanyte", "Omastar", "Kabuto", "Kabutops", "Aerodactyl", "Snorlax", "Articuno", "Zapdos", "Moltres", "Dratini",
        "Dragonair", "Dragonite", "Mewtwo", "Mew",
    ]

    static let set151 = CardSetEntity(
        id: setId, name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international, code: "MEW"
    )

    /// The number as printed, `007`.
    static func padded(_ number: Int) -> String { String(format: "%03ld", number) }

    /// The print of number `number` in `language`: a Pokémon, a Trainer or Energy up to the printed total, then secret
    /// rares up to 207.
    static func card(_ number: Int, language: String = "en") -> CardEntity {
        let name: String
        if number <= names.count {
            name = names[number - 1]
        } else if number <= 165 {
            name = "Trainer \(number)"
        } else {
            name = "Secret rare \(number)"
        }
        return CardEntity(id: "\(setId)-\(padded(number))", setId: setId, localId: padded(number), name: name, language: language)
    }

    /// A copy of `number` in `language`, bought at `createdAt`.
    static func copy(_ number: Int, language: String = "en", createdAt: Int64 = 1_700_000_000_000) -> CopyWithCard {
        let card = card(number, language: language)
        return CopyWithCard(
            copy: OwnedCopyEntity(
                id: Int64(number), uuid: "copy-\(language)-\(number)", cardId: card.id, cardLanguage: language,
                createdAt: Instant(epochMilliseconds: createdAt)
            ),
            card: card,
            set: set151
        )
    }

    /// A cached TCGplayer price of `number`, `cents` US cents.
    static func price(_ number: Int, cents: Int64, date: Instant? = nil) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: "\(setId)-\(padded(number))", source: .tcgplayer, variant: .normal, currency: "USD", trend: cents,
            low: nil, avg: nil, priceDate: date, fetchedAt: Instant(epochMilliseconds: 1_700_000_000_000)
        )
    }

    /// 7 of 165 owned (001, 003, 004, 006, 009, 025, 150) worth $17.25, the Android screenshots' "151".
    static let preview151: SetDetailLibrary = {
        let owned = [1, 3, 4, 6, 9, 25, 150]
        let cents: [Int64] = [150, 210, 75, 890, 60, 260, 80]
        var prices: [String: [CachedPriceEntity]] = [:]
        for (number, amount) in zip(owned, cents) {
            let entry = price(number, cents: amount)
            prices[entry.cardId] = [entry]
        }
        return SetDetailLibrary(
            sets: [set151],
            cards: (1...207).map { card($0) } + (1...165).map { card($0, language: "de") },
            copies: owned.map { copy($0) },
            wanted: [],
            prices: prices,
            photos: []
        )
    }()
}

/// A wishlist entry for `number`, still wanted.
func setDetailWanted(_ number: Int, language: String = "en") -> WantedWithCard {
    WantedWithCard(
        wanted: WantedCardEntity(
            cardId: "\(SetDetailLibrary.setId)-\(SetDetailLibrary.padded(number))", cardLanguage: language,
            createdAt: Instant(epochMilliseconds: 1_700_000_000_000)
        ),
        card: SetDetailLibrary.card(number, language: language),
        set: SetDetailLibrary.set151,
        owned: 0
    )
}

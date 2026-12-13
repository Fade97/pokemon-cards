// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/backup/Backup.kt`: the versioned JSON backup and the CSV export, byte-compatible with Android
// in both directions (format: android/README.md "Backup").

/// Everything a backup holds: the user's copies, custom collections, price alerts and wishlist, plus the catalog rows
/// those point to, so an import works on a phone whose language packs don't have the cards yet.
public struct BackupData: Sendable, Hashable {
    public var sets: [CardSetEntity]
    public var cards: [CardEntity]
    public var copies: [OwnedCopyEntity]
    public var collections: [CollectionEntity]
    /// Collection uuid → uuids of the copies in it.
    public var memberships: [String: [String]]
    /// Price alerts (#76), since format version 2. Only the JSON carries them; the CSV is one row per copy.
    public var alerts: [PriceAlertEntity]
    /// The wishlist (#134), since format version 3. JSON only, like alerts.
    public var wanted: [WantedCardEntity]

    public init(
        sets: [CardSetEntity], cards: [CardEntity], copies: [OwnedCopyEntity], collections: [CollectionEntity],
        memberships: [String: [String]], alerts: [PriceAlertEntity] = [], wanted: [WantedCardEntity] = []
    ) {
        self.sets = sets
        self.cards = cards
        self.copies = copies
        self.collections = collections
        self.memberships = memberships
        self.alerts = alerts
        self.wanted = wanted
    }
}

/// A file that is not a backup, from a newer app, or damaged. `message` is the Kotlin exception message.
public struct BackupFormatError: Error, Sendable, Hashable, CustomStringConvertible {
    public let message: String

    public init(_ message: String) { self.message = message }

    public var description: String { message }
}

/// A row or field the readers reject; turned into "Backup is damaged: …" / "Row N: …".
struct BackupFieldError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Upper bounds a real collection never reaches. Android stops only at 50 MB files; iOS also bounds the numbers,
/// because a set total becomes one grid slot per number and Swift traps where Kotlin wraps on overflow.
public enum BackupLimits {
    /// The biggest printed set total is a few hundred; 9 999 leaves room for any future set.
    public static let maxPrintedTotal = 9_999
    /// Far above the 999 the review sheet allows, so no Android export is refused.
    public static let maxQuantity = 99_999
    /// 1 000 000 000.00 in minor units: purchase prices and alert thresholds above that are not prices.
    public static let maxMinor: Int64 = 100_000_000_000
}

/// A copy is at least one card (#127) and at most `BackupLimits.maxQuantity`.
func validQuantity(_ quantity: Int) throws -> Int {
    guard (1...BackupLimits.maxQuantity).contains(quantity) else { throw BackupFieldError("quantity \(quantity)") }
    return quantity
}

/// A set total from a backup: 0 (unknown) up to `BackupLimits.maxPrintedTotal`.
func validPrintedTotal(_ total: Int64) throws -> Int {
    guard (0...Int64(BackupLimits.maxPrintedTotal)).contains(total) else { throw BackupFieldError("printedTotal \(total)") }
    return Int(total)
}

/// A purchase price or alert threshold in minor units, 0 up to `BackupLimits.maxMinor`.
func validMinor(_ minor: Int64, _ field: String) throws -> Int64 {
    guard (0...BackupLimits.maxMinor).contains(minor) else { throw BackupFieldError("\(field) \(minor)") }
    return minor
}

/// The versioned JSON backup. Enums are stored by name, dates as ISO-8601, money in minor units.
public enum BackupJSON {
    public static let format = "cardindex-backup"

    /// Bump when a reader of the old version would misread the new one or silently drop part of it. 2 added `alerts`
    /// (#94), 3 added `wanted` (#134).
    public static let version = 3

    public static func write(_ data: BackupData, exportedAt: Instant) -> String {
        var root = JSONObject()
        root.put("format", .string(format))
        root.put("version", .int(version))
        root.put("exportedAt", .string(exportedAt.description))
        root.put("sets", .array(data.sets.map { .object(setJSON($0)) }))
        root.put("cards", .array(data.cards.map { .object(cardJSON($0)) }))
        root.put("copies", .array(data.copies.map { .object(copyJSON($0)) }))
        root.put("collections", .array(data.collections.map { c in
            var o = JSONObject()
            o.put("uuid", .string(c.uuid))
            o.put("name", .string(c.name))
            o.putOpt("description", c.description)
            o.putOpt("coverCopyUuid", c.coverCopyUuid)
            o.put("updatedAt", .string(c.updatedAt.description))
            o.put("copies", .array((data.memberships[c.uuid] ?? []).map(JSONValue.string)))
            return .object(o)
        }))
        root.put("alerts", .array(data.alerts.map { .object(alertJSON($0)) }))
        root.put("wanted", .array(data.wanted.map { .object(wantedJSON($0)) }))
        return JSONValue.object(root).serialized(indent: 2)
    }

    public static func read(_ text: String) throws -> BackupData {
        guard let root = (try? JSONValue.parse(text))?.objectValue else { throw BackupFormatError("Not a JSON file") }
        if root["format"]?.stringValue != format { throw BackupFormatError("Not a Foilark backup") }
        let fileVersion = root["version"]?.int64Value ?? -1
        if fileVersion < 1 { throw BackupFormatError("Backup has no version") }
        if fileVersion > Int64(version) { throw BackupFormatError("Backup is from a newer app version (\(fileVersion))") }
        do {
            let collections = try objects(root, "collections")
            var memberships: [String: [String]] = [:]
            for c in collections { memberships[try string(c, "uuid")] = try strings(c, "copies") }
            return BackupData(
                sets: try objects(root, "sets").map(setFrom),
                cards: try objects(root, "cards").map(cardFrom),
                copies: try objects(root, "copies").map(copyFrom),
                collections: try collections.map { o in
                    CollectionEntity(
                        uuid: try string(o, "uuid"),
                        name: try string(o, "name"),
                        description: o.stringOrNil("description"),
                        kind: .custom,
                        updatedAt: try instant(o, "updatedAt"),
                        // Since #172, without a format bump: an older app only loses the picked cover.
                        coverCopyUuid: o.stringOrNil("coverCopyUuid")
                    )
                },
                memberships: memberships,
                // Missing in version 1 files: those restore without alerts.
                alerts: try objects(root, "alerts").map(alertFrom),
                // Missing before version 3: those restore without a wishlist.
                wanted: try objects(root, "wanted").map(wantedFrom)
            )
        } catch let error as BackupFieldError {
            throw BackupFormatError("Backup is damaged: \(error.message)")
        }
    }

    private static func setJSON(_ s: CardSetEntity) -> JSONObject {
        JSONObject([
            ("id", .string(s.id)), ("name", .string(s.name)), ("series", .string(s.series)), ("language", .string(s.language)),
            ("printedTotal", .int(s.printedTotal)), ("region", .string(s.region.rawValue)),
        ])
    }

    private static func setFrom(_ o: JSONObject) throws -> CardSetEntity {
        CardSetEntity(
            id: try string(o, "id"),
            name: try string(o, "name"),
            series: o["series"]?.stringValue ?? "",
            language: try string(o, "language"),
            printedTotal: try validPrintedTotal(o["printedTotal"]?.int64Value ?? 0),
            region: try enumValue(o["region"]?.stringValue ?? Region.international.rawValue)
        )
    }

    private static func cardJSON(_ c: CardEntity) -> JSONObject {
        var o = JSONObject([
            ("id", .string(c.id)), ("language", .string(c.language)), ("setId", .string(c.setId)),
            ("localId", .string(c.localId)), ("name", .string(c.name)),
        ])
        o.putOpt("rarity", c.rarity)
        o.putOpt("energyType", c.energyType?.rawValue)
        o.putOpt("imageUrl", c.imageUrl)
        return o
    }

    private static func cardFrom(_ o: JSONObject) throws -> CardEntity {
        CardEntity(
            id: try string(o, "id"),
            setId: try string(o, "setId"),
            localId: try string(o, "localId"),
            name: try string(o, "name"),
            language: try string(o, "language"),
            rarity: o.stringOrNil("rarity"),
            energyType: try o.stringOrNil("energyType").map(enumValue),
            imageUrl: o.stringOrNil("imageUrl")
        )
    }

    private static func copyJSON(_ c: OwnedCopyEntity) -> JSONObject {
        var o = JSONObject([
            ("uuid", .string(c.uuid)), ("cardId", .string(c.cardId)), ("cardLanguage", .string(c.cardLanguage)),
            ("quantity", .int(c.quantity)), ("finish", .string(c.finish.rawValue)), ("edition", .string(c.edition.rawValue)),
        ])
        o.putOpt("condition", c.condition?.rawValue)
        o.putOpt("grader", c.grader?.rawValue)
        o.putOpt("grade", c.grade)
        o.putOpt("purchasePriceMinor", c.purchasePriceCents)
        o.putOpt("purchaseCurrency", c.purchaseCurrency)
        o.putOpt("purchaseDate", c.purchaseDate?.description)
        o.put("createdAt", .string(c.createdAt.description))
        o.put("updatedAt", .string(c.updatedAt.description))
        return o
    }

    private static func copyFrom(_ o: JSONObject) throws -> OwnedCopyEntity {
        let createdAt = try instant(o, "createdAt")
        return OwnedCopyEntity(
            uuid: try uuid(o, "uuid"),
            cardId: try string(o, "cardId"),
            cardLanguage: try string(o, "cardLanguage"),
            quantity: try validQuantity(Int(clamping: o["quantity"]?.int64Value ?? 1)),
            finish: try enumValue(o["finish"]?.stringValue ?? Finish.normal.rawValue),
            edition: try enumValue(o["edition"]?.stringValue ?? Edition.unlimited.rawValue),
            condition: try o.stringOrNil("condition").map(enumValue),
            grader: try o.stringOrNil("grader").map(enumValue),
            grade: o.stringOrNil("grade"),
            purchasePriceCents: o.isNull("purchasePriceMinor") ? nil : try validMinor(try long(o, "purchasePriceMinor"), "purchasePriceMinor"),
            purchaseCurrency: o.stringOrNil("purchaseCurrency"),
            purchaseDate: try o.stringOrNil("purchaseDate").map(localDate),
            createdAt: createdAt,
            updatedAt: try o.stringOrNil("updatedAt").map(parseInstant) ?? createdAt
        )
    }

    private static func wantedJSON(_ w: WantedCardEntity) -> JSONObject {
        JSONObject([
            ("uuid", .string(w.uuid)), ("cardId", .string(w.cardId)), ("cardLanguage", .string(w.cardLanguage)),
            ("createdAt", .string(w.createdAt.description)), ("updatedAt", .string(w.updatedAt.description)),
        ])
    }

    private static func wantedFrom(_ o: JSONObject) throws -> WantedCardEntity {
        let createdAt = try instant(o, "createdAt")
        return WantedCardEntity(
            uuid: try uuid(o, "uuid"),
            cardId: try string(o, "cardId"),
            cardLanguage: try string(o, "cardLanguage"),
            createdAt: createdAt,
            updatedAt: try o.stringOrNil("updatedAt").map(parseInstant) ?? createdAt
        )
    }

    /// Same field names as `PriceAlertEntity`, which the server keeps when alerts move there with #16 (ADR 0013).
    private static func alertJSON(_ a: PriceAlertEntity) -> JSONObject {
        var o = JSONObject([
            ("uuid", .string(a.uuid)), ("cardId", .string(a.cardId)), ("cardLanguage", .string(a.cardLanguage)),
            ("source", .string(a.source.rawValue)), ("variant", .string(a.variant.rawValue)),
            ("direction", .string(a.direction.rawValue)), ("thresholdMinor", .int(a.thresholdMinor)),
            ("currency", .string(a.currency)), ("createdAt", .string(a.createdAt.description)),
        ])
        o.putOpt("triggeredAt", a.triggeredAt?.description)
        o.put("armed", .bool(a.armed))
        return o
    }

    private static func alertFrom(_ o: JSONObject) throws -> PriceAlertEntity {
        let threshold = try long(o, "thresholdMinor")
        guard threshold > 0, threshold <= BackupLimits.maxMinor else { throw BackupFieldError("thresholdMinor \(threshold)") }
        return PriceAlertEntity(
            uuid: try uuid(o, "uuid"),
            cardId: try string(o, "cardId"),
            cardLanguage: try string(o, "cardLanguage"),
            source: try enumValue(try string(o, "source")),
            variant: try enumValue(try string(o, "variant")),
            direction: try enumValue(try string(o, "direction")),
            thresholdMinor: threshold,
            currency: try string(o, "currency"),
            createdAt: try instant(o, "createdAt"),
            triggeredAt: try o.stringOrNil("triggeredAt").map(parseInstant),
            armed: o["armed"]?.boolValue ?? true
        )
    }

    // MARK: org.json-style accessors

    private static func objects(_ o: JSONObject, _ key: String) throws -> [JSONObject] {
        guard let value = o[key], value != .null else { return [] }
        guard let array = value.arrayValue else { throw BackupFieldError("\(key) is not an array") }
        return try array.enumerated().map { i, item in
            guard let object = item.objectValue else { throw BackupFieldError("\(key)[\(i)] is not an object") }
            return object
        }
    }

    private static func strings(_ o: JSONObject, _ key: String) throws -> [String] {
        guard let value = o[key], value != .null else { return [] }
        guard let array = value.arrayValue else { throw BackupFieldError("\(key) is not an array") }
        return try array.map { item in
            guard let s = item.stringValue else { throw BackupFieldError("\(key) holds a non-string") }
            return s
        }
    }

    private static func string(_ o: JSONObject, _ key: String) throws -> String {
        guard let value = o[key], let s = value.stringValue else { throw BackupFieldError("No value for \(key)") }
        return s
    }

    private static func long(_ o: JSONObject, _ key: String) throws -> Int64 {
        guard let value = o[key], let n = value.int64Value else { throw BackupFieldError("Value at \(key) is not a number") }
        return n
    }

    private static func uuid(_ o: JSONObject, _ key: String) throws -> String {
        let text = try string(o, key)
        guard let canonical = canonicalUUID(text) else { throw BackupFieldError("Invalid UUID string: \(text)") }
        return canonical
    }

    private static func instant(_ o: JSONObject, _ key: String) throws -> Instant { try parseInstant(try string(o, key)) }
}

func parseInstant(_ text: String) throws -> Instant {
    guard let value = Instant.parse(text) else { throw BackupFieldError("Text '\(text)' could not be parsed") }
    return value
}

func localDate(_ text: String) throws -> LocalDate {
    guard let value = LocalDate.parse(text) else { throw BackupFieldError("Text '\(text)' could not be parsed") }
    return value
}

/// Kotlin `Enum.valueOf(name)`.
func enumValue<E: RawRepresentable>(_ name: String) throws -> E where E.RawValue == String {
    guard let value = E(rawValue: name) else { throw BackupFieldError("No enum constant \(E.self).\(name)") }
    return value
}

/// The CSV export: one row per copy, readable in a spreadsheet. It carries the same copy data as the JSON plus the set
/// and card names; collections are listed by name. Importing it back works like the JSON import.
public enum BackupCSV {
    public static let columns = [
        "uuid", "card_id", "language", "set_id", "set_name", "set_total", "set_region", "number", "name",
        "quantity", "finish", "edition", "condition", "grader", "grade",
        "purchase_price", "purchase_currency", "purchase_date", "collections", "created_at", "updated_at",
    ]

    /// Separates collection names in the `collections` column.
    public static let collectionSeparator = " | "

    public static func write(_ data: BackupData) -> String {
        var sets: [String: CardSetEntity] = [:]
        for set in data.sets { sets[set.id] = set }
        var cards: [CardKey: CardEntity] = [:]
        for card in data.cards { cards[card.key] = card }
        var names: [String: String] = [:]
        for collection in data.collections { names[collection.uuid] = collection.name }
        var collectionsOf: [String: [String]] = [:]
        for (collectionUuid, copyUuids) in data.memberships {
            for copyUuid in copyUuids {
                if let name = names[collectionUuid] { collectionsOf[copyUuid, default: []].append(name) }
            }
        }

        // A byte order mark makes Excel read the file as UTF-8 (Japanese card names).
        var out = "\u{FEFF}" + Csv.line(columns) + "\r\n"
        for copy in data.copies {
            let card = cards[copy.cardKey]
            let set = card.flatMap { sets[$0.setId] }
            let row: [String?] = [
                copy.uuid, copy.cardId, copy.cardLanguage, card?.setId, set?.name, set.map { String($0.printedTotal) },
                set?.region.rawValue, card?.localId, card?.name, String(copy.quantity), copy.finish.rawValue,
                copy.edition.rawValue, copy.condition?.rawValue, copy.grader?.rawValue, copy.grade,
                copy.purchasePriceCents.map(Money.plainString), copy.purchaseCurrency, copy.purchaseDate?.description,
                (collectionsOf[copy.uuid] ?? []).sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
                    .joined(separator: collectionSeparator),
                copy.createdAt.description, copy.updatedAt.description,
            ]
            out += Csv.line(row.map(Csv.guardField)) + "\r\n"
        }
        return out
    }

    /// Reads a CSV in this format. Collections come back by name (`CsvBackup.collectionNames`); rows without a uuid
    /// (added by hand in a spreadsheet) get a new one, so importing such a file twice adds them twice.
    public static func read(_ text: String, now: Instant, newUUID makeUUID: () -> String = newUUID,
                            localCurrency: String = Money.localCurrency()) throws -> CsvBackup {
        let records = Csv.parse(text)
        guard let headerRow = records.first else { throw BackupFormatError("Empty file") }
        let header = headerRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var index: [String: Int] = [:]
        for column in columns { index[column] = header.firstIndex(of: column) ?? -1 }
        for required in ["card_id", "language", "set_id", "number", "name"] where index[required]! < 0 {
            throw BackupFormatError("Column \(required) is missing")
        }
        var sets: [CardSetEntity] = []
        var setIds = Set<String>()
        var cards: [CardEntity] = []
        var cardKeys = Set<CardKey>()
        var copies: [OwnedCopyEntity] = []
        var collectionNames: [String: [String]] = [:]
        for (row, values) in records.dropFirst().enumerated() {
            func col(_ name: String) -> String? {
                let i = index[name]!
                guard i >= 0, i < values.count else { return nil }
                return Csv.unguard(values[i]).trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            }
            func int(_ text: String) throws -> Int {
                guard let n = Int(text) else { throw BackupFieldError("For input string: \"\(text)\"") }
                return n
            }
            do {
                guard let cardId = col("card_id") else { throw BackupFieldError("card_id is empty") }
                guard let language = col("language") else { throw BackupFieldError("language is empty") }
                guard let setId = col("set_id") else { throw BackupFieldError("set_id is empty") }
                if !setIds.contains(setId) {
                    sets.append(CardSetEntity(
                        id: setId,
                        name: col("set_name") ?? setId,
                        series: "",
                        language: language,
                        printedTotal: try validPrintedTotal(Int64(try col("set_total").map(int) ?? 0)),
                        region: try col("set_region").map(enumValue) ?? .international
                    ))
                    setIds.insert(setId)
                }
                let key = CardKey(id: cardId, language: language)
                if !cardKeys.contains(key) {
                    cards.append(CardEntity(id: cardId, setId: setId, localId: col("number") ?? "", name: col("name") ?? cardId, language: language))
                    cardKeys.insert(key)
                }
                let createdAt = try col("created_at").map(parseInstant) ?? now
                let price = try col("purchase_price").map { text -> Int64 in
                    guard let minor = Money.parseMinor(text), minor <= BackupLimits.maxMinor else { throw BackupFieldError("purchase_price \(text)") }
                    return minor
                }
                let copy = OwnedCopyEntity(
                    uuid: try col("uuid").map { text in
                        guard let canonical = canonicalUUID(text) else { throw BackupFieldError("Invalid UUID string: \(text)") }
                        return canonical
                    } ?? makeUUID(),
                    cardId: cardId,
                    cardLanguage: language,
                    quantity: try validQuantity(try col("quantity").map(int) ?? 1),
                    finish: try col("finish").map(enumValue) ?? .normal,
                    edition: try col("edition").map(enumValue) ?? .unlimited,
                    condition: try col("condition").map(enumValue),
                    grader: try col("grader").map(enumValue),
                    grade: col("grade"),
                    purchasePriceCents: price,
                    purchaseCurrency: price != nil ? (col("purchase_currency") ?? localCurrency) : nil,
                    purchaseDate: try col("purchase_date").map(localDate),
                    createdAt: createdAt,
                    updatedAt: try col("updated_at").map(parseInstant) ?? now
                )
                copies.append(copy)
                let names = (col("collections") ?? "").split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !names.isEmpty { collectionNames[copy.uuid] = names }
            } catch let error as BackupFieldError {
                // Row numbers as a spreadsheet shows them: header is row 1.
                throw BackupFormatError("Row \(row + 2): \(error.message)")
            }
        }
        return CsvBackup(data: BackupData(sets: sets, cards: cards, copies: copies, collections: [], memberships: [:]),
                         collectionNames: collectionNames)
    }
}

/// A parsed CSV: the data plus, per copy uuid, the names of the collections it belongs to.
public struct CsvBackup: Sendable, Hashable {
    public var data: BackupData
    public var collectionNames: [String: [String]]

    public init(data: BackupData, collectionNames: [String: [String]]) {
        self.data = data
        self.collectionNames = collectionNames
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// The backend's price wire formats (backend/README.md "API" and "Price history"): port of `PriceJson` in android
// `data/prices/PriceApi.kt`, `PriceHistoryJson` in `PriceHistoryApi.kt` and `PriceBatches` in `PriceRepository.kt`.

/// One `POST /v1/prices` answer: cache rows per card, and the ids the backend doesn't know.
public struct PriceBatch: Sendable, Hashable {
    public var prices: [String: [CachedPriceEntity]]
    public var missing: [String]

    public init(prices: [String: [CachedPriceEntity]], missing: [String]) {
        self.prices = prices
        self.missing = missing
    }
}

/// One month of history per card, from one set's history file.
public struct HistoryMonth: Sendable, Hashable {
    public var cards: [String: [PriceHistoryEntity]]

    public init(cards: [String: [PriceHistoryEntity]]) { self.cards = cards }
}

/// Errors the price endpoints map to (Kotlin `RateLimitedException`, `ProRequiredException`, IOException).
public enum PriceAPIError: Error, Sendable, Hashable {
    /// HTTP 429. The backend sends `Retry-After: 60`.
    case rateLimited(retryAfterSeconds: Int64)
    /// HTTP 401/403 on a Pro route.
    case proRequired(status: Int)
    /// Any other non-success answer.
    case http(status: Int)
    /// The answer could not be parsed (cut off, not JSON).
    case malformed(String)
}

/// Maps the API's JSON onto cache rows; see the card price example in `backend/README.md`.
public enum PriceJSON {
    /// The backend's limit for one `POST /v1/prices` (D1 binds at most 100 parameters).
    public static let maxBatch = 100

    /// The request body: `{"ids":[…]}`.
    public static func requestBody(ids: [String]) -> String {
        JSONValue.object(JSONObject([("ids", .array(ids.map(JSONValue.string)))])).serialized()
    }

    public static func parseBatch(_ json: String, fetchedAt: Instant) throws -> PriceBatch {
        guard let root = try JSONValue.parse(json).objectValue else { throw PriceAPIError.malformed("not an object") }
        var result: [String: [CachedPriceEntity]] = [:]
        if let prices = root.object("prices") {
            for id in prices.keys {
                guard let card = prices.object(id) else { throw PriceAPIError.malformed("card \(id)") }
                result[id] = parseCard(id: id, card: card, fetchedAt: fetchedAt)
            }
        }
        let missing = root.array("missing")?.compactMap(\.stringValue) ?? []
        return PriceBatch(prices: result, missing: missing)
    }

    /// One card's prices as rows per printing. Cardmarket's normal fields price the card as printed and its holo
    /// fields the foil (reverse holo). A market with a product but no price still gets a row without amounts, so the
    /// card keeps its product id for the deep link.
    public static func parseCard(id: String, card: JSONObject, fetchedAt: Instant) -> [CachedPriceEntity] {
        var rows: [CachedPriceEntity] = []
        if let market = card.object("cardmarket") {
            let productId = optLong(market, "productId")
            let date = optInstant(market, "priceDate")
            let week = WeekAgo.of(market)
            rows.append(row(id, .cardmarket, .normal, "EUR", productId, market.object("normal"), "trend", "low", "avg", date, fetchedAt)
                .withWeekAgo(week, key: "normal"))
            if let holo = market.object("holo") {
                rows.append(row(id, .cardmarket, .reverseHolo, "EUR", productId, holo, "trend", "low", "avg", date, fetchedAt)
                    .withWeekAgo(week, key: "holo"))
            }
        }
        if let market = card.object("tcgplayer") {
            let productId = optLong(market, "productId")
            let date = optInstant(market, "priceDate")
            let variants = market.object("variants") ?? JSONObject()
            let week = WeekAgo.of(market)
            var seen = Set<PriceVariant>()
            var tcg: [CachedPriceEntity] = []
            for subType in variants.keys {
                guard let variant = PriceVariant.fromTcgplayerSubType(subType), let points = variants.object(subType) else { continue }
                guard seen.insert(variant).inserted else { continue }
                tcg.append(row(id, .tcgplayer, variant, "USD", productId, points, "market", "low", "mid", date, fetchedAt)
                    .withWeekAgo(week, key: subType))
            }
            if tcg.isEmpty {
                rows.append(row(id, .tcgplayer, .normal, "USD", productId, nil, "market", "low", "mid", date, fetchedAt))
            } else {
                rows += tcg
            }
        }
        return rows
    }

    // swiftlint:disable:next function_parameter_count
    private static func row(
        _ id: String, _ source: PriceSource, _ variant: PriceVariant, _ currency: String, _ productId: Int64?,
        _ points: JSONObject?, _ trendKey: String, _ lowKey: String, _ avgKey: String, _ priceDate: Instant?, _ fetchedAt: Instant
    ) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: id, source: source, variant: variant, currency: currency,
            trend: points.flatMap { optMinor($0, trendKey) }, low: points.flatMap { optMinor($0, lowKey) },
            avg: points.flatMap { optMinor($0, avgKey) }, priceDate: priceDate, fetchedAt: fetchedAt, productId: productId
        )
    }

    /// A `0` in the price guide means no price, as on the backend.
    static func optMinor(_ o: JSONObject, _ key: String) -> Int64? {
        guard !o.isNull(key), let value = o[key]?.doubleValue, value.isFinite, value > 0 else { return nil }
        return Money.toMinor(value)
    }

    private static func optLong(_ o: JSONObject, _ key: String) -> Int64? { o.isNull(key) ? nil : (o[key]?.int64Value ?? 0) }

    private static func optInstant(_ o: JSONObject, _ key: String) -> Instant? {
        o.isNull(key) ? nil : o[key]?.stringValue.flatMap(Instant.parse)
    }

}

/// A market's `weekAgo` (#186): each printing's price a week before the file, keyed like the history files
/// (Cardmarket `normal` / `holo`, TCGplayer sub types). Files from before #186 have none; a broken one is ignored.
private struct WeekAgo {
    let date: LocalDate
    let prices: JSONObject

    static func of(_ market: JSONObject) -> WeekAgo? {
        guard let week = market.object("weekAgo"), let text = week["date"]?.stringValue, let date = LocalDate.parse(text),
              let prices = week.object("prices") else { return nil }
        return WeekAgo(date: date, prices: prices)
    }
}

private extension CachedPriceEntity {
    func withWeekAgo(_ week: WeekAgo?, key: String) -> CachedPriceEntity {
        guard let week, let amount = PriceJSON.optMinor(week.prices, key) else { return self }
        var out = self
        out.weekAgoMinor = amount
        out.weekAgoDate = week.date
        return out
    }
}

/// Maps the history files onto cache rows. Cardmarket's `holo` is stored as reverse holo, as in `PriceJSON`.
public enum PriceHistoryJSON {
    /// `GET /v1/history/{month}?sets=…`: set → its month file; a set without a file (`null`) is left out.
    public static func parseEnvelope(_ json: String) throws -> [String: HistoryMonth] {
        guard let root = try JSONValue.parse(json).objectValue else { throw PriceAPIError.malformed("not an object") }
        guard let sets = root.object("sets") else { return [:] }
        var out: [String: HistoryMonth] = [:]
        for key in sets.keys where !sets.isNull(key) {
            guard let file = sets.object(key) else { throw PriceAPIError.malformed("set \(key)") }
            out[key] = try parseFile(file)
        }
        return out
    }

    public static func parseFile(_ file: JSONObject) throws -> HistoryMonth {
        guard let monthText = file["month"]?.stringValue, let month = YearMonth.parse(monthText) else {
            throw PriceAPIError.malformed("month")
        }
        guard let dayValues = file.array("days") else { throw PriceAPIError.malformed("days") }
        let days = try dayValues.map { value -> LocalDate in
            guard let text = value.stringValue, let day = LocalDate.parse(text) else { throw PriceAPIError.malformed("day") }
            return day
        }
        let cards = file.object("cards") ?? JSONObject()
        var out: [String: [PriceHistoryEntity]] = [:]
        for id in cards.keys {
            guard let card = cards.object(id) else { throw PriceAPIError.malformed("card \(id)") }
            out[id] = parseCard(id: id, card: card, month: month, days: days)
        }
        return HistoryMonth(cards: out)
    }

    private static func parseCard(id: String, card: JSONObject, month: YearMonth, days: [LocalDate]) -> [PriceHistoryEntity] {
        var rows: [PriceHistoryEntity] = []
        if let market = card.object("cardmarket") {
            if let values = market.array("normal") { rows.append(row(id, .cardmarket, .normal, month, days, values)) }
            if let values = market.array("holo") { rows.append(row(id, .cardmarket, .reverseHolo, month, days, values)) }
        }
        if let market = card.object("tcgplayer") {
            var seen = Set<PriceVariant>()
            for subType in market.keys {
                guard let variant = PriceVariant.fromTcgplayerSubType(subType), let values = market.array(subType) else { continue }
                if seen.insert(variant).inserted { rows.append(row(id, .tcgplayer, variant, month, days, values)) }
            }
        }
        return rows
    }

    private static func row(
        _ id: String, _ source: PriceSource, _ variant: PriceVariant, _ month: YearMonth, _ days: [LocalDate], _ values: [JSONValue]
    ) -> PriceHistoryEntity {
        let points: [(LocalDate, Int64?)] = days.enumerated().map { i, day in
            guard i < values.count, !values[i].isNull, let amount = values[i].int64Value, amount > 0 else { return (day, nil) }
            return (day, amount)
        }
        return PriceHistoryCodec.entity(cardId: id, source: source, variant: variant, month: month, points: points)
    }
}

/// Splits card ids into price requests. The backend reads and parses one file per set a request touches, so a request
/// mixing cards from dozens of sets can run past the Workers CPU limit. Cards are grouped by set: at most `maxIds`
/// ids and `maxSets` sets per request.
public enum PriceBatches {
    public static let maxSets = 2

    public static func of<C: Collection>(_ ids: C, maxIds: Int = PriceJSON.maxBatch, maxSets: Int = maxSets) -> [[String]] where C.Element == String {
        var batches: [[String]] = []
        var batch: [String] = []
        var sets = 0
        let bySet = groupedInOrder(Array(ids), by: PriceShards.of)
        for shard in bySet.keys.sorted(by: { $0.utf16.lexicographicallyPrecedes($1.utf16) }) {
            let setIds = bySet[shard]!
            for start in stride(from: 0, to: setIds.count, by: maxIds) {
                let part = Array(setIds[start..<min(start + maxIds, setIds.count)])
                if !batch.isEmpty, batch.count + part.count > maxIds || sets == maxSets {
                    batches.append(batch)
                    batch = []
                    sets = 0
                }
                batch += part
                sets += 1
            }
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }
}

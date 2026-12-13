// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public enum ScanReviewReason: String, Codable, Equatable, Sendable {
    case numberNotRead = "NUMBER_NOT_READ"
    case numberDiffers = "NUMBER_DIFFERS"
    case similarCards = "SIMILAR_CARDS"
    case checkVariant = "CHECK_VARIANT"
}

/// A normalized number and optional printed total, supplied by the collector-number reader.
public typealias ScanNumber = (number: String, total: String?)

public let defaultMinRivalMargin: Float = 0.02

public func carriesNumber(card: RefCard, reading: ScanNumber) -> Bool {
    numberTier(card: card, reading: reading) == 2
}

/// Stable partition: number and total agree first, number alone next, and all other hits last.
public func rerank(candidates: [Match], reading: ScanNumber?) -> [Match] {
    guard let reading else { return candidates }
    var tiers = [[Match]](repeating: [], count: 3)
    for match in candidates {
        tiers[numberTier(card: match.card, reading: reading)].append(match)
    }
    return tiers[2] + tiers[1] + tiers[0]
}

private func numberTier(card: RefCard, reading: ScanNumber) -> Int {
    let id = card.localId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let numeric = !id.isEmpty && id.unicodeScalars.allSatisfy { $0.properties.numericType == .decimal }
    let digits = numeric ? id.drop(while: { $0 == "0" }) : id[...]
    let key = numeric && digits.isEmpty ? "0" : String(digits)
    guard key == reading.number else { return 0 }
    return reading.total == nil || String(card.official) == reading.total ? 2 : 1
}

public func judgeMatch(
    reranked: [Match], reading: ScanNumber?, minSimilarity: Float = defaultMinSimilarity,
    minRivalMargin: Float = defaultMinRivalMargin
) -> ScanReviewReason? {
    guard let reading else { return .numberNotRead }
    guard let best = reranked.first, carriesNumber(card: best.card, reading: reading),
          best.similarity >= minSimilarity else { return .numberDiffers }
    if let rival = reranked.dropFirst().first(where: { carriesNumber(card: $0.card, reading: reading) }),
       best.similarity - rival.similarity < minRivalMargin {
        return .similarCards
    }
    return nil
}

private let firstEditionSets: Set<String> = [
    "base1", "base2", "base3", "base5", "gym1", "gym2", "neo1", "neo2", "neo3", "neo4",
]

public func scanNeedsVariantCheck(setId: String, printings: [String]?) -> Bool {
    PackPrintings.knownKeys(printings)?.contains("firstEdition") ?? firstEditionSets.contains(setId.lowercased())
}

/// Raw values match the domain enums used by the app and Android backups.
public enum CopyDefaults {
    public static let finish = "NORMAL"
    public static let edition = "UNLIMITED"
    public static let condition = "NEAR_MINT"

    public static func finishFor(printings: [String]?) -> String {
        let printed = PackPrintings.finishes.filter { printings?.contains($0) == true }
        guard printed.count == 1, let only = printed.first else { return finish }
        switch only {
        case "holo": return "HOLO"
        case "reverse": return "REVERSE_HOLO"
        default: return finish
        }
    }
}

public enum ScanDecision: Equatable, Sendable {
    case add(Match, finish: String, edition: String, condition: String)
    case review([Match], reason: ScanReviewReason, checkVariant: Bool)

    /// Classifies a gated frame using the embedding floor before OCR can move any candidate.
    public static func frameSignal(
        gate: GateResult, candidates: [Match], reading: ScanNumber?, minSimilarity: Float = defaultMinSimilarity,
        isHandled: (String) -> Bool = { _ in false }
    ) -> FrameSignal<[Match]> {
        switch gate {
        case .noOutline, .lowScore, .badShape: return .empty
        case .moving: return .unreadable
        case .accepted: break
        }
        guard let embeddingBest = candidates.first, embeddingBest.similarity >= minSimilarity else { return .unreadable }
        let ranked = isHandled(embeddingBest.card.key) ? candidates : rerank(candidates: candidates, reading: reading)
        let best = ranked[0]
        let reason: ScanReviewReason? = isHandled(best.card.key)
            ? .numberNotRead
            : judgeMatch(reranked: ranked, reading: reading, minSimilarity: minSimilarity)
        return .identified(key: best.card.key, related: Set(ranked.prefix(3).map(\.card.key)),
                           similarity: best.similarity, unsure: reason, payload: ranked)
    }

    /// Applies the variant gate to the result chosen by LiveScanDecider and keeps the first three distinct review picks.
    public static func resolve(_ event: ScanEvent<[Match]>) -> ScanDecision? {
        let candidates = event.payload
        guard let best = candidates.first else { return nil }
        let checkVariant = scanNeedsVariantCheck(setId: best.card.setId, printings: best.card.printings)
        let reason: ScanReviewReason
        switch event {
        case .add where !checkVariant:
            return .add(best, finish: CopyDefaults.finishFor(printings: best.card.printings),
                        edition: CopyDefaults.edition, condition: CopyDefaults.condition)
        case .add:
            reason = .checkVariant
        case let .review(_, reviewReason):
            reason = reviewReason
        }
        var seen: Set<String> = []
        let picks = candidates.filter { seen.insert($0.card.key).inserted }.prefix(3)
        return .review(Array(picks), reason: reason, checkVariant: checkVariant)
    }
}

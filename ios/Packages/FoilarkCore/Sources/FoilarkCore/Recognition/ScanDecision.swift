// SPDX-License-Identifier: GPL-3.0-or-later

@available(*, deprecated, renamed: "ReviewReason")
public typealias ScanReviewReason = ReviewReason

@available(*, deprecated, renamed: "NumberReading")
public typealias ScanNumber = NumberReading

public let defaultMinRivalMargin: Float = 0.02

public func carriesNumber(card: RefCard, reading: NumberReading) -> Bool {
    reading.matchTier(localId: card.localId, official: card.official) == 2
}

/// Stable partition: number and total agree first, number alone next, and all other hits last.
public func rerank(candidates: [Match], reading: NumberReading?) -> [Match] {
    rerank(candidates, reading: reading, localId: \.card.localId, official: \.card.official)
}

public func judgeMatch(
    reranked: [Match], reading: NumberReading?, minSimilarity: Float = defaultMinSimilarity,
    minRivalMargin: Float = defaultMinRivalMargin
) -> ReviewReason? {
    guard let reading else { return .numberNotRead }
    guard let best = reranked.first, carriesNumber(card: best.card, reading: reading),
          best.similarity >= minSimilarity else { return .numberDiffers }
    if let rival = reranked.dropFirst().first(where: { carriesNumber(card: $0.card, reading: reading) }),
       best.similarity - rival.similarity < minRivalMargin {
        return .similarCards
    }
    return nil
}

public enum ScanDecision: Equatable, Sendable {
    case add(Match, finish: Finish, edition: Edition, condition: Condition)
    case review([Match], reason: ReviewReason, checkVariant: Bool)

    /// Classifies a gated frame using the embedding floor before OCR can move any candidate.
    public static func frameSignal(
        gate: GateResult, candidates: [Match], reading: NumberReading?, minSimilarity: Float = defaultMinSimilarity,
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
        let reason: ReviewReason? = isHandled(best.card.key)
            ? .numberNotRead
            : judgeMatch(reranked: ranked, reading: reading, minSimilarity: minSimilarity)
        return .identified(key: best.card.key, related: Set(ranked.prefix(3).map(\.card.key)),
                           similarity: best.similarity, unsure: reason, payload: ranked)
    }

    /// Applies the variant gate to the result chosen by LiveScanDecider and keeps the first three distinct review picks.
    public static func resolve(_ event: ScanEvent<[Match]>) -> ScanDecision? {
        let candidates = event.payload
        guard let best = candidates.first else { return nil }
        let checkVariant = needsVariantCheck(setId: best.card.setId, printings: best.card.printings)
        let reason: ReviewReason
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

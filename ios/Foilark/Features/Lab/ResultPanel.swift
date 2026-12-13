// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

private let labCardAspect: CGFloat = 63.0 / 88.0
private let labCardShape = RoundedRectangle(cornerRadius: 4, style: .continuous)

/// Port of `ui/lab/ResultPanel.kt`: the identified card in one compact row (crop, collector number, name, set, scores).
/// `details` adds the top 5, the number OCR and the timings. `outdated`: the live card is from an earlier frame, so it
/// is dimmed.
struct ResultPanel: View {
    let result: LabResult?
    let identified: Bool
    let stable: Bool
    let outdated: Bool
    let details: Bool
    let onToggleDetails: () -> Void
    let message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                if let result {
                    BestMatch(result: result, identified: identified, stable: stable)
                        .opacity(outdated || !identified ? 0.45 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(LabText.tr("scan_lab_hint"))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                TextAction(LabText.tr(details ? "scan_lab_less" : "scan_lab_details"), action: onToggleDetails)
            }
            if details, let result {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(result.reranked.enumerated()), id: \.offset) { index, match in
                        LabCandidate(match: match, highlighted: index == 0)
                            .frame(maxWidth: .infinity)
                    }
                }
                Text(LabText.ocrLine(result))
                    .pearlText(.labelMedium.tabularFigures)
                    .foregroundStyle(Pearl.onSurface)
                Text(LabText.timingLine(result))
                    .pearlText(.labelSmall.tabularFigures)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            if let message {
                Text(message)
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurface)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BestMatch: View {
    let result: LabResult
    let identified: Bool
    let stable: Bool

    var body: some View {
        let best = result.best
        HStack(alignment: .top, spacing: 10) {
            crop
            VStack(alignment: .leading, spacing: 1) {
                CollectorNumber(localId: best.card.localId, printedTotal: best.card.official, style: .headlineLarge)
                Text(best.card.name)
                    .pearlText(.titleMedium)
                    .foregroundStyle(Pearl.onSurface)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(LabText.setLine(best.card))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(LabText.scores(result, identified: identified, stable: stable))
                    .pearlText(.labelMedium.tabularFigures)
                    .foregroundStyle(Pearl.onSurface)
            }
        }
    }

    private var crop: some View {
        Group {
            if let image = result.crop {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
            } else {
                Pearl.surfaceVariant
            }
        }
        .frame(width: 96 * labCardAspect, height: 96)
        .clipShape(labCardShape)
        .accessibilityLabel(LabText.tr("scan_lab_crop"))
    }
}

private struct LabCandidate: View {
    let match: Match
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardImage(
                url: match.card.thumbnailUrl.flatMap { URL(string: $0) }, localId: match.card.localId,
                printedTotal: match.card.official
            )
            .clipShape(labCardShape)
            .overlay(labCardShape.strokeBorder(highlighted ? Pearl.primary : Color.clear, lineWidth: 2))
            Text(LabText.candidateLabel(match.card))
                .pearlText(.labelSmall.tabularFigures)
                .foregroundStyle(Pearl.onSurface)
                .lineLimit(1)
            Text(LabText.candidateScore(match))
                .pearlText(.labelSmall.tabularFigures)
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(match.card.name), \(LabText.candidateLabel(match.card)), \(LabText.candidateScore(match))")
    }
}

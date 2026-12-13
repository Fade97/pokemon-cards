// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The contribution queue as Review uses it: the same calls as Android's `ReviewViewModel` makes on
/// `ContributionRepository`, under the labels of `ReviewContributions`.
extension ContributionRepository: ReviewContributions {
    func contribute(cardId: String, language: String, crop: Data, predicted: CardKey?) async throws -> Int64? {
        try await contribute(cardId: cardId, lang: language, jpeg: crop, predicted: predicted)
    }

    func contributeNotCard(crop: Data, predicted: CardKey?) async throws -> Int64? {
        try await contributeNotCard(jpeg: crop, predicted: predicted)
    }
}

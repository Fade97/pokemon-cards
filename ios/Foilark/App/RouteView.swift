// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The one place a route becomes a screen. Feature agents replace the view in `Features/<Feature>/` and keep its name
/// and parameters; a new route adds its case to `AppRoute` and one line here.
struct RouteView: View {
    let route: AppRoute

    var body: some View {
        switch route {
        case .scanHome: ScanView()
        case .lab: LabView()
        case .review: ReviewView()
        case let .reviewPick(itemId, query): ReviewPickView(itemId: itemId, query: query)
        case .collectionsHome: CollectionsView()
        case let .set(setId, languages): SetDetailView(setId: setId, languages: languages)
        case let .collectionsCard(cardId, language): CardDetailView(cardId: cardId, language: language)
        case let .collection(id): CollectionDetailView(collectionId: id)
        case .wishlist: WishlistView()
        case .searchHome: SearchView()
        case let .searchCard(cardId, language): CardDetailView(cardId: cardId, language: language)
        case .settingsHome: SettingsView()
        case .consent: ContributionConsentView()
        case .contributions: ContributionsView()
        case .design: DesignGalleryView()
        case .licenses: LicensesView()
        case .languages: LanguagesView()
        case .languagePicker: LanguagePickerView()
        }
    }
}

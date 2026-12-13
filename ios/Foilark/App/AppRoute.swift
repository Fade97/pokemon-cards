// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/**
 * The four tabs, in mockup order. Port of `ui/navigation/TopLevelDestination.kt`: [route] is the Android tab route,
 * [labelKey] the Android string name, [icon] the mockup outline icon (`ic_nav_*`).
 */
enum TopLevelDestination: String, CaseIterable, Identifiable, Codable, Sendable {
    case scan
    case collections
    case search
    case settings

    var id: Self { self }

    /** The Android tab route (`TopLevelDestination.route`). */
    var route: String { rawValue }

    /** Key in `Localizable.xcstrings`, the Android string name. */
    var labelKey: String {
        switch self {
        case .scan: "nav_scan"
        case .collections: "nav_collections"
        case .search: "nav_search"
        case .settings: "nav_settings"
        }
    }

    /** The Pearl outline icon, `TopLevelDestination.icon` (`R.drawable.ic_nav_*`). */
    var icon: PearlIcon {
        switch self {
        case .scan: .navScan
        case .collections: .navCollections
        case .search: .navSearch
        case .settings: .navSettings
        }
    }

    /** The first screen of the tab (the start destination of the tab's nested graph on Android). */
    var root: AppRoute {
        switch self {
        case .scan: .scanHome
        case .collections: .collectionsHome
        case .search: .searchHome
        case .settings: .settingsHome
        }
    }

    /**
     * The header shortcut (DESIGN.md, ADR 0014) always means Scan. The Scan tab is that screen itself, so it has none.
     */
    var showsScanShortcut: Bool { self != .scan }
}

/**
 * Every screen of the app with its parameters. One case per Android `composable(...)` route in `CardIndexApp.kt`,
 * `CollectionsNavigation.kt` and `SearchNavigation.kt`, plus the first-run language picker, which Android shows as a
 * gate before the NavHost.
 *
 * [path] encodes a route as the Android route string (`collections/set/sv1?languages=de%2Cen`), [init(path:)] decodes
 * it, so a route survives state restoration and the two apps name the same screen the same way. Feature screens only
 * add their view for a route in `RouteView`.
 */
enum AppRoute: Hashable, Codable, Sendable {
    // Scan tab (`CardIndexApp.kt`)
    case scanHome
    /** Recognition lab, a debug-only test bench reached from Scan. */
    case lab
    /** Review queue of unsure scans, from the Scan tray. */
    case review
    /** Review's "Find the card" (#129): search as a picker for item [itemId], prefilled with [query]. */
    case reviewPick(itemId: Int64, query: String)

    // Collections tab (`CollectionsNavigation.kt`)
    case collectionsHome
    /** [languages] are the ones chosen on Collections (#218); empty for all. Encoded sorted, as Android does. */
    case set(setId: String, languages: [String])
    case collectionsCard(cardId: String, language: String)
    /** [id] is a collection row id, or [AppRoute.allCards]. */
    case collection(id: Int64)
    case wishlist

    // Search tab (`SearchNavigation.kt`)
    case searchHome
    case searchCard(cardId: String, language: String)

    // Settings tab (`CardIndexApp.kt`)
    case settingsHome
    /** Scan contributions (#14): the consent text. */
    case consent
    /** Scan contributions (#14): the user's uploads. */
    case contributions
    /** Pearl component gallery (#96), debug only. */
    case design
    /** Open-source licenses (#136). */
    case licenses

    /** Settings → Card languages. No Android route: `LanguagesSection` is a block inside Android's Settings screen. */
    case languages

    /** First-run language picker (#39). No Android route: a gate in `CardIndexApp` before the NavHost. */
    case languagePicker

    /** Collection id of the All cards list, which has no row of its own (`CollectionsRoutes.ALL_CARDS`). */
    static let allCards: Int64 = -1

    /** The tab whose stack shows this route, so the tab stays selected on the screens opened from it (#101). */
    var tab: TopLevelDestination {
        switch self {
        case .scanHome, .lab, .review, .reviewPick: .scan
        case .collectionsHome, .set, .collectionsCard, .collection, .wishlist: .collections
        case .searchHome, .searchCard: .search
        case .settingsHome, .consent, .contributions, .design, .licenses, .languages, .languagePicker: .settings
        }
    }

    var isTabRoot: Bool { self == tab.root }

    // MARK: Android route strings

    /** The Android route string of this screen, arguments percent-encoded like `Uri.encode`. */
    var path: String {
        switch self {
        case .scanHome: "scan/home"
        case .lab: "lab"
        case .review: "review"
        case let .reviewPick(itemId, query): "review/pick/\(itemId)?query=\(Self.encode(query))"
        case .collectionsHome: "collections/home"
        case let .set(setId, languages):
            languages.isEmpty
                ? "collections/set/\(Self.encode(setId))"
                : "collections/set/\(Self.encode(setId))?languages=\(Self.encode(languages.sorted().joined(separator: ",")))"
        case let .collectionsCard(cardId, language): "collections/card/\(Self.encode(cardId))/\(Self.encode(language))"
        case let .collection(id): "collections/collection/\(id)"
        case .wishlist: "collections/wishlist"
        case .searchHome: "search/home"
        case let .searchCard(cardId, language): "search/card/\(Self.encode(cardId))/\(Self.encode(language))"
        case .settingsHome: "settings/home"
        case .consent: "contribute/consent"
        case .contributions: "contribute/mine"
        case .design: "design"
        case .licenses: "settings/licenses"
        case .languages: "settings/languages"
        case .languagePicker: "packs/picker"
        }
    }

    /** Decodes an Android route string; nil for anything that is not a screen of the app. */
    init?(path: String) {
        let pathPart: Substring
        var query: [String: String] = [:]
        if let mark = path.firstIndex(of: "?") {
            pathPart = path[..<mark]
            for pair in path[path.index(after: mark)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let key = String(kv[0]).removingPercentEncoding else { return nil }
                let raw = kv.count > 1 ? String(kv[1]) : ""
                guard let value = raw.removingPercentEncoding else { return nil }
                query[key] = value
            }
        } else {
            pathPart = Substring(path)
        }
        var parts: [String] = []
        for raw in pathPart.split(separator: "/", omittingEmptySubsequences: false) {
            guard let decoded = String(raw).removingPercentEncoding else { return nil }
            parts.append(decoded)
        }

        switch parts.count {
        case 1:
            switch parts[0] {
            case "lab": self = .lab
            case "review": self = .review
            case "design": self = .design
            default: return nil
            }
        case 2:
            switch (parts[0], parts[1]) {
            case ("scan", "home"): self = .scanHome
            case ("collections", "home"): self = .collectionsHome
            case ("collections", "wishlist"): self = .wishlist
            case ("search", "home"): self = .searchHome
            case ("settings", "home"): self = .settingsHome
            case ("settings", "licenses"): self = .licenses
            case ("settings", "languages"): self = .languages
            case ("contribute", "consent"): self = .consent
            case ("contribute", "mine"): self = .contributions
            case ("packs", "picker"): self = .languagePicker
            default: return nil
            }
        case 3:
            switch (parts[0], parts[1]) {
            case ("review", "pick"):
                guard let itemId = Int64(parts[2]) else { return nil }
                self = .reviewPick(itemId: itemId, query: query["query"] ?? "")
            case ("collections", "set"):
                guard !parts[2].isEmpty else { return nil }
                let languages = (query["languages"] ?? "").split(separator: ",").map(String.init).sorted()
                self = .set(setId: parts[2], languages: languages)
            case ("collections", "collection"):
                guard let id = Int64(parts[2]) else { return nil }
                self = .collection(id: id)
            default: return nil
            }
        case 4:
            guard !parts[2].isEmpty, !parts[3].isEmpty else { return nil }
            switch (parts[0], parts[1]) {
            case ("collections", "card"): self = .collectionsCard(cardId: parts[2], language: parts[3])
            case ("search", "card"): self = .searchCard(cardId: parts[2], language: parts[3])
            default: return nil
            }
        default:
            return nil
        }
    }

    // MARK: Deep links

    /** URL scheme of the app's deep links (`PriceAlertNotifications.CARD_URI_PATTERN`). */
    static let deepLinkScheme = "foilark"

    /** `foilark://card/{cardId}/{language}`: the card screen of a price alert (#76), as `PriceAlertNotifications.cardUri`. */
    static func cardDeepLink(cardId: String, language: String) -> URL {
        URL(string: "\(deepLinkScheme)://card/\(encode(cardId))/\(encode(language))")!
    }

    /** The screen a deep link opens: `foilark://card/{cardId}/{language}` opens the card in Collections. */
    init?(deepLink url: URL) {
        guard url.scheme?.lowercased() == Self.deepLinkScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "card"
        else { return nil }
        var parts: [String] = []
        for raw in components.percentEncodedPath.split(separator: "/") {
            guard let decoded = String(raw).removingPercentEncoding else { return nil }
            parts.append(decoded)
        }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self = .collectionsCard(cardId: parts[0], language: parts[1])
    }

    // MARK: Encoding

    /** The characters `android.net.Uri.encode` leaves alone: letters, digits and `_-!.~'()*`. */
    private static let unreserved = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-!.~'()*"
    )

    /** Percent-encodes a route argument as `Uri.encode` does. */
    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

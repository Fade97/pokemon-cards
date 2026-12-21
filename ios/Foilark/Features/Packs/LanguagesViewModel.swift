// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation
import os

/// The pack languages of format version 1 (docs/packs.md), in the order the picker lists them. A language without a
/// pack in the catalog shows as unavailable. `zh-tw` is Traditional Chinese (Taiwan and Hong Kong), #18.
/// Android `PACK_LANGUAGES`.
let packLanguages = ["en", "de", "fr", "it", "es", "pt", "nl", "pl", "ja", "zh-tw", "ko"]

private let traditionalChinese = "zh-tw"

/// The language names of the pack screens. Kept in an enum of their own, like `SearchLabels`.
enum PackLanguageNames {
    /// The language's name in the app's language (`UiLocale`), e.g. "German" for `de`, "Chinese (Traditional)" for
    /// `zh-tw`: in the language of the sentence around it (#250). Android `languageName`.
    static func languageName(_ code: String, locale: Locale = UiLocale.current) -> String {
        guard code == traditionalChinese else { return SearchLabels.languageName(code, locale: locale) }
        // TCGdex's zh-tw covers Taiwan and Hong Kong: name the script, not one region.
        // ICU names the script "Traditional Han" on its own but "Chinese (Traditional)" inside the language name, which
        // is what Android shows; Foundation only offers the first, so English is spelled out.
        if locale.language.languageCode?.identifier == "en" { return "Chinese (Traditional)" }
        let name = locale.localizedString(forIdentifier: "zh-Hant") ?? code
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

/// The pack language that fits the phone's language tag (`de-AT`, `zh_Hant_TW`): its language code, except Chinese,
/// which is `zh-tw` for the traditional script (Taiwan, Hong Kong, Macau) and `zh-cn` (no pack yet) for the simplified
/// one. Android `packLanguageOf(Locale)`.
func packLanguageOf(identifier: String) -> String {
    // Language, then an optional four-letter script and two-letter region; extensions (`-u-…`, `@…`) are dropped.
    let base = identifier.split(separator: "@").first.map(String.init) ?? identifier
    let parts = base.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
    guard let first = parts.first else { return "" }
    let language = first.lowercased()
    guard language == "zh" else { return language }
    var script: String?
    var region: String?
    for part in parts.dropFirst() {
        // A single character starts an extension (`-u-…`): nothing after it is script or region.
        if part.count == 1 { break }
        guard part.allSatisfy(\.isLetter) else { continue }
        if part.count == 4 { script = script ?? part.lowercased() }
        if part.count == 2 { region = region ?? part.uppercased() }
    }
    let traditional = script == "hant" || (script == nil && ["TW", "HK", "MO"].contains(region ?? ""))
    return traditional ? traditionalChinese : "zh-cn"
}

func packLanguageOf(_ locale: Locale) -> String {
    packLanguageOf(identifier: locale.identifier)
}

/// The phone's first language, as Android's `LocalConfiguration.current.locales[0]`.
func devicePackLanguage() -> String {
    packLanguageOf(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
}

/// One language of the picker or the settings list. Android `LanguageRow`.
struct LanguageRow: Equatable, Identifiable, Sendable {
    let code: String
    let wanted: Bool
    let installedVersion: Int?
    /// Bytes on disk.
    let storage: Int64
    let broken: Bool
    let progress: LanguageProgress?
    /// Download size of the full pack, from the catalog.
    let downloadSize: Int64?
    /// False when the catalog has no usable pack for it (yet).
    let available: Bool

    var id: String { code }

    init(
        code: String, wanted: Bool = false, installedVersion: Int? = nil, storage: Int64 = 0, broken: Bool = false,
        progress: LanguageProgress? = nil, downloadSize: Int64? = nil, available: Bool = false
    ) {
        self.code = code
        self.wanted = wanted
        self.installedVersion = installedVersion
        self.storage = storage
        self.broken = broken
        self.progress = progress
        self.downloadSize = downloadSize
        self.available = available
    }
}

/// Loading, offline or app-too-old state of the language catalog. Android `CatalogStatus`.
enum CatalogStatus: Equatable, Sendable {
    case loading
    case ready
    case unavailable(reason: String, needsAppUpdate: Bool = false)
}

/// Android `LanguagesUiState`.
struct LanguagesUiState: Equatable, Sendable {
    var rows: [LanguageRow] = []
    /// Size of the model download, counted once however many languages are picked; nil when it is installed.
    var modelDownload: Int64?
    var modelStorage: Int64 = 0
    var modelBroken = false
    var catalog: CatalogStatus = .loading
    var syncing = false
    var syncError: String?
    /// Installed languages whose cards aren't in the card catalog yet (`InstalledPacks.catalogPending`): a failed
    /// import, so search and the collection don't know them (review d5b).
    var catalogPending: [String] = []
    /// Packs may download over mobile data (#137); off means they wait for Wi-Fi.
    var mobileData = false

    var installed: [LanguageRow] { rows.filter { $0.wanted || $0.installedVersion != nil } }

    /// The last sync's failure as the list shows it (Android `packs_sync_failed`): not while a sync runs, and not when
    /// the catalog notice already says why (unreachable), except for a failed card import, which that notice doesn't
    /// explain.
    var shownSyncError: String? {
        guard let syncError, !syncing else { return nil }
        if catalog == .ready || PackSyncEngine.isCatalogImportReason(syncError) { return syncError }
        return nil
    }

    /// The languages to name in the "not in search yet" notice: only once no sync is running (a fresh install imports
    /// right after its download).
    var shownCatalogPending: [String] { syncing ? [] : catalogPending }
    var addable: [LanguageRow] { rows.filter { !$0.wanted && $0.installedVersion == nil } }

    /// What picking `languages` costs to download, model included.
    func downloadSize(_ languages: Set<String>) -> Int64 {
        let packs = rows.filter { languages.contains($0.code) }.reduce(Int64(0)) { $0 &+ ($1.downloadSize ?? 0) }
        return packs &+ (modelDownload ?? 0)
    }

    /// The first-run picker's choice: `picked` once the user touched it, else the device language, else English.
    /// Only languages with a pack count: a disabled row shows no tick, so it must not be downloaded either
    /// (a Dutch phone would otherwise "download" nothing, issue #56).
    func pickerChoice(_ picked: Set<String>?, deviceLanguage: String) -> Set<String> {
        let available = Set(rows.filter(\.available).map(\.code))
        let start: Set<String>
        if let picked {
            start = picked
        } else if let first = [deviceLanguage, "en"].first(where: { available.contains($0) }) {
            start = [first]
        } else {
            start = []
        }
        return start.intersection(available)
    }

    /// The state for what is installed, synced and in the catalog. Android `LanguagesViewModel.build`; `storageOf`
    /// reads the bytes on disk of an installed pack.
    static func build(
        installed: InstalledPacks,
        sync: PackSyncState,
        catalog: PackCatalog?,
        status: CatalogStatus,
        wanted: Set<String>,
        storageOf: (InstalledPack) -> Int64 = { $0.size }
    ) -> LanguagesUiState {
        var codes: [String] = []
        for code in packLanguages + installed.packs.keys.sorted() + wanted.sorted() where !codes.contains(code) {
            codes.append(code)
        }
        let rows = codes.map { code -> LanguageRow in
            let pack = installed.packs[code]
            let entry = catalog?.packs[code]
            return LanguageRow(
                code: code,
                wanted: wanted.contains(code),
                installedVersion: pack?.meta.version,
                storage: pack.map(storageOf) ?? 0,
                broken: installed.broken.contains(code),
                progress: sync.progress[code],
                downloadSize: entry?.size,
                available: entry?.usable == true
            )
        }
        // The model the catalog's packs use; only a download when it isn't the installed one.
        var catalogModel: PackModel?
        if let catalog {
            let usable = catalog.packs.keys.sorted().compactMap { catalog.packs[$0] }.first { $0.usable }
            catalogModel = usable?.model.flatMap { catalog.models[$0] }
        }
        var modelDownload: Int64?
        if let model = catalogModel, model.id != installed.model?.id || installed.modelBroken {
            modelDownload = model.size
        }
        var shown = status
        if case .unavailable(_, false) = status, catalog != nil { shown = .ready }
        return LanguagesUiState(
            rows: rows,
            modelDownload: modelDownload,
            modelStorage: installed.model?.size ?? 0,
            modelBroken: installed.modelBroken,
            catalog: shown,
            syncing: sync.running,
            syncError: sync.error,
            catalogPending: installed.catalogPending.sorted()
        )
    }
}

/// Language management (Settings) and the first-run picker. Opening either polls the catalog (docs/packs.md). Port of
/// `LanguagesViewModel.kt`. The screen starts `run()` with `.task`: it asks for the catalog and keeps `state` current
/// with the pack manager's observable state for as long as the screen is on.
@MainActor
@Observable
final class LanguagesViewModel {
    private(set) var state: LanguagesUiState
    private(set) var catalogStatus: CatalogStatus = .loading

    @ObservationIgnored private let packs: PackManager
    @ObservationIgnored private let settings: AppSettingsStore
    @ObservationIgnored private let setPacksOnMobileData: (Bool) async -> Void
    /// A newer request makes the answer of an older one stale.
    @ObservationIgnored private var catalogRequest = 0
    @ObservationIgnored private var storage: (installed: InstalledPacks, bytes: [String: Int64])?
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "Languages")

    /// `setPacksOnMobileData`: `AppContainer.setPacksOnMobileData`, which stores the switch and moves waiting pack work
    /// to the new rule.
    init(packs: PackManager, settings: AppSettingsStore, setPacksOnMobileData: @escaping (Bool) async -> Void) {
        self.packs = packs
        self.settings = settings
        self.setPacksOnMobileData = setPacksOnMobileData
        state = LanguagesUiState(mobileData: settings.packsOnMobileData)
        updateState()
    }

    convenience init?(container: AppContainer) {
        guard let packs = container.packManager else { return nil }
        self.init(
            packs: packs, settings: container.settings,
            setPacksOnMobileData: { [weak container] value in await container?.setPacksOnMobileData(value) }
        )
    }

    /// Asks for the catalog, then follows the pack manager until the calling task is cancelled.
    func run() async {
        refreshCatalog()
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.yield()
        for await _ in changes {
            // The reads of one pass are watched; the next change of any of them starts the next pass.
            let next = withObservationTracking {
                makeState()
            } onChange: {
                continuation.yield()
            }
            if next != state { state = next }
        }
    }

    /// Recomputes `state` from the pack manager, the catalog status and the mobile data setting.
    func updateState() {
        let next = makeState()
        if next != state { state = next }
    }

    private func makeState() -> LanguagesUiState {
        let installed = packs.installed
        // The bytes on disk are read once per installed snapshot, not on every progress tick.
        if storage?.installed != installed {
            storage = (installed, installed.packs.mapValues { $0.size })
        }
        let bytes = storage?.bytes ?? [:]
        var next = LanguagesUiState.build(
            installed: installed,
            sync: packs.state,
            catalog: packs.catalog,
            status: catalogStatus,
            wanted: packs.wanted,
            storageOf: { bytes[$0.lang] ?? 0 }
        )
        next.mobileData = settings.packsOnMobileData
        return next
    }

    func refreshCatalog() {
        catalogStatus = .loading
        catalogRequest += 1
        let request = catalogRequest
        Task { [weak self] in
            let status: CatalogStatus
            do {
                _ = try await self?.packs.refreshCatalog()
                status = .ready
            } catch let error as UnsupportedPackFormatException {
                status = .unavailable(reason: "unsupported pack format \(error.version.map(String.init) ?? "?")", needsAppUpdate: true)
            } catch is CancellationError {
                return
            } catch {
                status = .unavailable(reason: error.localizedDescription)
            }
            guard let self, request == self.catalogRequest else { return }
            self.catalogStatus = status
        }
    }

    func add(_ languages: Set<String>) {
        if languages.isEmpty { return }
        packs.addLanguages(languages)
    }

    @discardableResult
    func remove(_ lang: String) -> Task<Void, Never> {
        Task {
            do {
                try await packs.removeLanguage(lang)
            } catch {
                Self.log.error("removing \(lang, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The "Use mobile data for language packs" switch (#137).
    @discardableResult
    func setMobileData(_ value: Bool) -> Task<Void, Never> {
        Task { await setPacksOnMobileData(value) }
    }

    /// Downloads a broken or failed pack again in full.
    func repair(_ lang: String) {
        packs.repair(lang)
    }

    /// First run: the user picked `languages` (possibly none, "Not now").
    func finishPicker(_ languages: Set<String>) {
        add(languages)
        packs.pickerDone = true
    }
}

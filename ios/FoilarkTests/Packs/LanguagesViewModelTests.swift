// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import XCTest

@testable import Foilark

private let testHash = String(repeating: "a", count: 64)

/// A catalog with `packs` (language → download size; a negative size makes the pack unusable) on the models in `models`
/// (id → download size), the way the backend sends it.
func languagesCatalog(models: [String: Int64] = ["m1": 1000], packs: [String: Int64]) throws -> PackCatalog {
    func file(_ path: String, _ size: Int64) -> [String: Any] { ["path": path, "size": size, "sha256": testHash] }
    var modelDocuments: [String: Any] = [:]
    for (id, size) in models { modelDocuments[id] = ["embedder": file("models/\(id).tflite", size), "dim": 4] }
    var packDocuments: [String: Any] = [:]
    for (lang, size) in packs {
        var files: [String: Any] = ["cards": file("\(lang)/cards-1.json.gz", 1)]
        if size >= 0 { files["index"] = file("\(lang)/index-1.bin", 1) }
        packDocuments[lang] = [
            "version": 1, "model": models.keys.sorted().first ?? "m1", "dim": 4, "cards": size >= 0 ? 10 : 0, "modelSha256": testHash,
            "indexSha256": testHash, "keysSha256": testHash, "metadataCards": 10, "sets": 1, "files": files, "size": abs(size),
        ] as [String: Any]
    }
    let document: [String: Any] = ["formatVersion": 1, "models": modelDocuments, "packs": packDocuments]
    return try PackCatalog.parse(JSONSerialization.data(withJSONObject: document))
}

func languagesInstalled(_ versions: [String: Int], model: String? = "m1", broken: Set<String> = [], modelBroken: Bool = false) -> InstalledPacks {
    var packs: [String: InstalledPack] = [:]
    for (lang, version) in versions {
        let meta = PackMeta(
            lang: lang, version: version, model: model ?? "m1", dim: 4, cards: 10, modelSha256: testHash, indexSha256: testHash,
            keysSha256: testHash, metadataCards: 10, sets: 1
        )
        packs[lang] = InstalledPack(meta: meta, dir: URL(fileURLWithPath: "/nonexistent/\(lang)"))
    }
    let installedModel = model.map {
        InstalledModel(id: $0, dir: URL(fileURLWithPath: "/nonexistent/model"), dim: 4, embedderSha256: testHash, cornersSha256: nil)
    }
    return InstalledPacks(model: installedModel, packs: packs, broken: broken, modelBroken: modelBroken)
}

/// The rules of the first-run picker and the language list, ported from Android's `PickerChoiceTest`, plus the state
/// the list is built from.
final class LanguagesStateTests: XCTestCase {
    private func row(_ code: String, available: Bool) -> LanguageRow {
        LanguageRow(code: code, downloadSize: available ? 1 : nil, available: available)
    }

    private var state: LanguagesUiState {
        LanguagesUiState(rows: [row("en", available: true), row("de", available: true), row("nl", available: false)])
    }

    // MARK: PickerChoiceTest

    func testDefaultsToTheDeviceLanguageWhenItHasAPack() {
        XCTAssertEqual(state.pickerChoice(nil, deviceLanguage: "de"), ["de"])
    }

    func testFallsBackToEnglishWhenTheDeviceLanguageHasNoPack() {
        XCTAssertEqual(state.pickerChoice(nil, deviceLanguage: "nl"), ["en"])
        XCTAssertEqual(state.pickerChoice(nil, deviceLanguage: "sv"), ["en"])
    }

    func testPicksNothingWhileTheCatalogIsLoading() {
        XCTAssertEqual(LanguagesUiState().pickerChoice(nil, deviceLanguage: "de"), [])
    }

    func testKeepsTheUsersChoiceButDropsLanguagesWithoutAPack() {
        XCTAssertEqual(state.pickerChoice(["de", "nl"], deviceLanguage: "en"), ["de"])
        XCTAssertEqual(state.pickerChoice([], deviceLanguage: "en"), [])
    }

    func testMapsTheTraditionalChineseLocalesToTheZhTwPack() {
        func of(_ tag: String) -> String { packLanguageOf(Locale(identifier: tag)) }
        XCTAssertEqual(of("zh-TW"), "zh-tw")
        XCTAssertEqual(of("zh-HK"), "zh-tw")
        XCTAssertEqual(of("zh-Hant"), "zh-tw")
        XCTAssertEqual(of("zh-Hant-CN"), "zh-tw")
        XCTAssertEqual(of("zh_Hant_TW"), "zh-tw")
        XCTAssertEqual(of("zh-CN"), "zh-cn")
        XCTAssertEqual(of("zh-Hans-HK"), "zh-cn")
        XCTAssertEqual(of("zh-Hans"), "zh-cn")
        XCTAssertEqual(of("zh"), "zh-cn")
        XCTAssertEqual(of("ko-KR"), "ko")
        XCTAssertEqual(of("de-AT"), "de")
        XCTAssertEqual(of("DE"), "de")
        XCTAssertEqual(packLanguageOf(identifier: "zh-Hant-TW-u-ca-gregory"), "zh-tw")
        let zhTw = LanguagesUiState(rows: [row("en", available: true), row("zh-tw", available: true)])
        XCTAssertEqual(zhTw.pickerChoice(nil, deviceLanguage: of("zh-TW")), ["zh-tw"])
    }

    func testTheDevicePacksLanguageComesFromTheFirstPreferredLanguage() {
        XCTAssertEqual(packLanguageOf(identifier: Locale.preferredLanguages.first ?? "en"), devicePackLanguage())
    }

    // MARK: Names and sizes

    func testLanguageNamesAreInTheAppLanguage() {
        let english = Locale(identifier: "en")
        XCTAssertEqual(PackLanguageNames.languageName("de", locale: english), "German")
        XCTAssertEqual(PackLanguageNames.languageName("ja", locale: english), "Japanese")
        XCTAssertEqual(PackLanguageNames.languageName("ko", locale: english), "Korean")
        XCTAssertEqual(PackLanguageNames.languageName("zh-tw", locale: english), "Chinese (Traditional)")
        XCTAssertEqual(PackLanguageNames.languageName("de", locale: Locale(identifier: "de")), "Deutsch")
    }

    func testPackLanguagesAreTheFormatVersionOneOnesInPickerOrder() {
        XCTAssertEqual(packLanguages, ["en", "de", "fr", "it", "es", "pt", "nl", "pl", "ja", "zh-tw", "ko"])
    }

    // MARK: Download size

    func testDownloadSizeCountsTheModelOnce() throws {
        let catalog = try languagesCatalog(packs: ["en": 100, "de": 50])
        let built = LanguagesUiState.build(
            installed: .empty, sync: PackSyncState(), catalog: catalog, status: .ready, wanted: []
        )
        XCTAssertEqual(built.modelDownload, 1000)
        XCTAssertEqual(built.downloadSize(["en"]), 1100)
        XCTAssertEqual(built.downloadSize(["en", "de"]), 1150)
        XCTAssertEqual(built.downloadSize(["nl"]), 1000)
    }

    func testTheInstalledModelIsNoDownload() throws {
        let catalog = try languagesCatalog(packs: ["en": 100, "de": 50])
        let same = LanguagesUiState.build(
            installed: languagesInstalled(["en": 1]), sync: PackSyncState(), catalog: catalog, status: .ready, wanted: ["en"]
        )
        XCTAssertNil(same.modelDownload)
        XCTAssertEqual(same.downloadSize(["de"]), 50)
        XCTAssertEqual(same.modelStorage, 0, "nothing on disk in this fixture")
        let newer = LanguagesUiState.build(
            installed: languagesInstalled(["en": 1], model: "m0"), sync: PackSyncState(), catalog: catalog, status: .ready,
            wanted: ["en"]
        )
        XCTAssertEqual(newer.modelDownload, 1000, "the catalog's model is another one: switching is a download")
        let broken = LanguagesUiState.build(
            installed: languagesInstalled(["en": 1], modelBroken: true), sync: PackSyncState(), catalog: catalog,
            status: .ready, wanted: ["en"]
        )
        XCTAssertEqual(broken.modelDownload, 1000)
        XCTAssertTrue(broken.modelBroken)
    }

    // MARK: Failures (review d5b)

    func testAFailedCatalogImportIsShownEvenWhenTheCatalogIsUnreachable() throws {
        var installed = languagesInstalled(["en": 1, "de": 1])
        installed.catalogFilled = ["en": "en"]
        let reason = PackSyncEngine.catalogImportReason(CocoaError(.fileReadCorruptFile))
        let offline = LanguagesUiState.build(
            installed: installed, sync: PackSyncState(error: reason), catalog: nil, status: .unavailable(reason: "offline"),
            wanted: ["en", "de"]
        )
        XCTAssertEqual(offline.shownSyncError, reason)
        XCTAssertEqual(offline.shownCatalogPending, ["de"])

        // An ordinary sync failure stays behind the catalog notice, as on Android.
        let unreachable = LanguagesUiState.build(
            installed: installed, sync: PackSyncState(error: "No connection"), catalog: nil, status: .unavailable(reason: "offline"),
            wanted: ["en", "de"]
        )
        XCTAssertNil(unreachable.shownSyncError)

        // While a sync runs, a fresh install is still being imported: no notice yet.
        let running = LanguagesUiState.build(
            installed: installed, sync: PackSyncState(running: true, error: reason), catalog: nil, status: .loading, wanted: ["en", "de"]
        )
        XCTAssertNil(running.shownSyncError)
        XCTAssertEqual(running.shownCatalogPending, [])
    }

    // MARK: Rows

    func testRowsFollowThePickerOrderThenInstalledThenWanted() throws {
        let built = LanguagesUiState.build(
            installed: languagesInstalled(["xx": 1, "de": 2]), sync: PackSyncState(), catalog: nil, status: .loading,
            wanted: ["yy", "en"]
        )
        XCTAssertEqual(built.rows.map(\.code), packLanguages + ["xx", "yy"])
    }

    func testRowsTellInstalledWantedAvailableAndBroken() throws {
        let catalog = try languagesCatalog(packs: ["en": 100, "de": 50, "fr": -1])
        let built = LanguagesUiState.build(
            installed: languagesInstalled(["en": 3, "de": 1], broken: ["de"]),
            sync: PackSyncState(progress: ["de": .failed(reason: "disk full")]),
            catalog: catalog, status: .ready, wanted: ["en", "de", "fr"]
        )
        let en = try XCTUnwrap(built.rows.first { $0.code == "en" })
        XCTAssertEqual(en.installedVersion, 3)
        XCTAssertTrue(en.available)
        XCTAssertEqual(en.downloadSize, 100)
        XCTAssertFalse(en.broken)
        let de = try XCTUnwrap(built.rows.first { $0.code == "de" })
        XCTAssertTrue(de.broken)
        XCTAssertEqual(de.progress, .failed(reason: "disk full"))
        let fr = try XCTUnwrap(built.rows.first { $0.code == "fr" })
        XCTAssertFalse(fr.available, "no index file: the pack is not usable yet")
        XCTAssertNil(fr.installedVersion)
        let nl = try XCTUnwrap(built.rows.first { $0.code == "nl" })
        XCTAssertFalse(nl.available)
        XCTAssertNil(nl.downloadSize)
    }

    func testInstalledAreTheWantedOrInstalledOnesAndAddableTheRest() throws {
        let catalog = try languagesCatalog(packs: ["en": 100, "de": 50, "fr": 20])
        let built = LanguagesUiState.build(
            installed: languagesInstalled(["en": 1]), sync: PackSyncState(), catalog: catalog, status: .ready, wanted: ["de"]
        )
        XCTAssertEqual(built.installed.map(\.code), ["en", "de"])
        XCTAssertEqual(built.addable.map(\.code), ["fr", "it", "es", "pt", "nl", "pl", "ja", "zh-tw", "ko"])
        XCTAssertEqual(Set(built.addable.filter(\.available).map(\.code)), ["fr"])
    }

    func testTheSyncStateIsPassedOn() throws {
        var sync = PackSyncState(running: true, progress: ["en": .downloading(done: 5, total: 10)])
        sync.error = "no connection"
        let built = LanguagesUiState.build(
            installed: .empty, sync: sync, catalog: nil, status: .loading, wanted: ["en"]
        )
        XCTAssertTrue(built.syncing)
        XCTAssertEqual(built.syncError, "no connection")
        XCTAssertEqual(built.rows.first?.progress, .downloading(done: 5, total: 10))
    }

    // MARK: Catalog status

    func testAnUnreachableCatalogWithAStoredOneStillCountsAsReady() throws {
        let catalog = try languagesCatalog(packs: ["en": 100])
        let offline = CatalogStatus.unavailable(reason: "offline")
        func status(_ status: CatalogStatus, _ catalog: PackCatalog?) -> CatalogStatus {
            LanguagesUiState.build(installed: .empty, sync: PackSyncState(), catalog: catalog, status: status, wanted: []).catalog
        }
        XCTAssertEqual(status(offline, catalog), .ready)
        XCTAssertEqual(status(offline, nil), offline)
        XCTAssertEqual(status(.loading, catalog), .loading)
        // A catalog this app cannot read is no stored catalog: the notice says so, whatever is stored.
        let tooNew = CatalogStatus.unavailable(reason: "format 2", needsAppUpdate: true)
        XCTAssertEqual(status(tooNew, catalog), tooNew)
    }
}

/// The texts under each language of the list (`statusText`).
final class LanguagesLabelsTests: XCTestCase {
    private func row(
        installed: Int? = nil, storage: Int64 = 0, broken: Bool = false, progress: LanguageProgress? = nil, available: Bool = true
    ) -> LanguageRow {
        LanguageRow(
            code: "de", wanted: true, installedVersion: installed, storage: storage, broken: broken, progress: progress,
            downloadSize: 10, available: available
        )
    }

    func testSizesAreShortAndDecimal() {
        XCTAssertEqual(LanguageLabels.size(25_000_000), "25 MB")
        XCTAssertEqual(LanguageLabels.size(1_000_000), "1 MB")
        XCTAssertTrue(LanguageLabels.size(0).hasPrefix("0 "), "a number, not \"Zero KB\"")
    }

    func testStatusTexts() {
        XCTAssertEqual(
            LanguageLabels.status(row(progress: .downloading(done: 1_000_000, total: 25_000_000)), mobileData: false),
            "Downloading 1 MB of 25 MB"
        )
        XCTAssertEqual(LanguageLabels.status(row(progress: .installing), mobileData: false), "Installing…")
        XCTAssertEqual(
            LanguageLabels.status(row(progress: .failed(reason: "no space")), mobileData: false), "Download failed: no space"
        )
        XCTAssertEqual(
            LanguageLabels.status(row(broken: true), mobileData: false),
            "Damaged, so recognition skips this language. Download it again."
        )
        XCTAssertEqual(
            LanguageLabels.status(row(installed: 4, storage: 12_000_000), mobileData: false), "Version 4 · 12 MB"
        )
        XCTAssertEqual(LanguageLabels.status(row(available: false), mobileData: false), "Not available yet")
        // A pending download waits for Wi-Fi unless the mobile data switch is on (#137).
        XCTAssertEqual(LanguageLabels.status(row(), mobileData: false), "Waiting for Wi-Fi")
        XCTAssertEqual(LanguageLabels.status(row(), mobileData: true), "Waiting for a connection")
    }

    func testProgressWinsOverTheInstalledVersion() {
        // An update of an installed pack shows as a download, and a failed update as failed.
        XCTAssertEqual(
            LanguageLabels.status(row(installed: 4, progress: .installing), mobileData: false), "Installing…"
        )
        XCTAssertEqual(
            LanguageLabels.status(row(installed: 4, broken: true, progress: .failed(reason: "x")), mobileData: false),
            "Download failed: x"
        )
    }

    func testBrokenAndFailedRowsOfferADownloadAgain() {
        XCTAssertTrue(LanguageLabels.isFailed(row(broken: true)))
        XCTAssertTrue(LanguageLabels.isFailed(row(progress: .failed(reason: "x"))))
        XCTAssertFalse(LanguageLabels.isFailed(row(installed: 1)))
        XCTAssertFalse(LanguageLabels.isFailed(row(progress: .downloading(done: 1, total: 2))))
    }

    func testProgressFractionIsClamped() {
        XCTAssertEqual(LanguageLabels.fraction(done: 5, total: 10), 0.5)
        XCTAssertEqual(LanguageLabels.fraction(done: 5, total: 0), 0)
        XCTAssertEqual(LanguageLabels.fraction(done: 20, total: 10), 1)
        XCTAssertEqual(LanguageLabels.fraction(done: -1, total: 10), 0)
    }

    func testTheSizeColumnOfThePicker() {
        XCTAssertEqual(LanguageLabels.sizeText(LanguageRow(code: "en", downloadSize: 25_000_000, available: true)), "25 MB")
        XCTAssertEqual(LanguageLabels.sizeText(LanguageRow(code: "nl", downloadSize: nil, available: false)), "Not available yet")
        // A pack the catalog lists but cannot be used yet shows no size.
        XCTAssertEqual(LanguageLabels.sizeText(LanguageRow(code: "fr", downloadSize: 5, available: false)), "Not available yet")
    }

    func testTheTotalNamesTheSizeWithTheModel() throws {
        let catalog = try languagesCatalog(packs: ["en": 24_999_000])
        let state = LanguagesUiState.build(installed: .empty, sync: PackSyncState(), catalog: catalog, status: .ready, wanted: [])
        XCTAssertEqual(LanguageLabels.total(state, ["en"]), "Download: 25 MB")
    }

    func testTheStringCatalogHasEveryPacksText() {
        for key in [
            "packs_picker_title", "packs_picker_hint", "packs_picker_total", "packs_picker_download", "packs_picker_later",
            "packs_not_available", "packs_catalog_loading", "packs_catalog_unreachable", "packs_catalog_update_app",
            "packs_retry", "settings_languages", "packs_section_hint", "packs_none", "packs_all_installed", "packs_add",
            "packs_remove", "packs_remove_language", "packs_remove_title", "packs_remove_text", "packs_remove_last_text",
            "packs_download_again", "packs_installed", "packs_downloading", "packs_installing", "packs_waiting",
            "packs_waiting_wifi", "packs_mobile_data", "packs_mobile_data_hint", "packs_mobile_data_hint_on", "packs_failed",
            "packs_broken", "packs_model_storage", "packs_model_broken", "packs_sync_failed",
        ] {
            let text = Bundle.main.localizedString(forKey: key, value: "\u{1}missing", table: nil)
            XCTAssertNotEqual(text, "\u{1}missing", key)
            XCTAssertFalse(text.isEmpty, key)
        }
        XCTAssertEqual(Bundle.main.localizedString(forKey: "settings_languages", value: nil, table: nil), "Card languages")
        XCTAssertEqual(Bundle.main.localizedString(forKey: "packs_picker_download", value: nil, table: nil), "Download")
    }

    func testTheLanguagesRouteIsSettingsOwn() {
        XCTAssertEqual(AppRoute.languages.path, "settings/languages")
        XCTAssertEqual(AppRoute(path: "settings/languages"), .languages)
        XCTAssertEqual(AppRoute.languages.tab, .settings)
        XCTAssertFalse(AppRoute.languages.isTabRoot)
    }
}

/// The view model on a real pack manager against the fake backend.
@MainActor
final class LanguagesViewModelTests: PackTestCase {
    private var mobileDataCalls: [Bool] = []
    private var syncRequests = 0
    private var settings: AppSettingsStore!

    override func setUp() async throws {
        try await super.setUp()
        mobileDataCalls = []
        syncRequests = 0
        settings = AppSettingsStore(defaults: defaults)
        manager.requestSync = { [unowned self] in syncRequests += 1 }
    }

    private func makeModel() -> LanguagesViewModel {
        LanguagesViewModel(packs: manager, settings: settings, setPacksOnMobileData: { [unowned self] value in
            mobileDataCalls.append(value)
            settings.packsOnMobileData = value
        })
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            if ContinuousClock.now > deadline { return XCTFail("timed out: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func publishCatalog() {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.publish(de1, model: model)
    }

    func testBeforeTheCatalogArrivesEveryLanguageIsUnavailable() {
        let model = makeModel()
        XCTAssertEqual(model.state.catalog, .loading)
        XCTAssertEqual(model.state.rows.map(\.code), packLanguages)
        XCTAssertTrue(model.state.rows.allSatisfy { !$0.available })
        XCTAssertTrue(model.state.installed.isEmpty)
        XCTAssertFalse(model.state.mobileData)
    }

    func testRefreshingTheCatalogMakesTheListedLanguagesAvailable() async throws {
        publishCatalog()
        let model = makeModel()
        model.refreshCatalog()
        XCTAssertEqual(model.catalogStatus, .loading)
        try await waitUntil("catalog ready") { model.catalogStatus == .ready }
        model.updateState()
        XCTAssertEqual(model.state.catalog, .ready)
        XCTAssertEqual(Set(model.state.rows.filter(\.available).map(\.code)), ["en", "de"])
        XCTAssertGreaterThan(try XCTUnwrap(model.state.rows.first { $0.code == "en" }?.downloadSize), 0)
        XCTAssertEqual(model.state.modelDownload, Int64(modelBytes.count))
        XCTAssertNotNil(prefs.lastPolledAt, "opening the languages polls the catalog (docs/packs.md)")
    }

    func testAnUnreachableCatalogIsUnavailableWithoutAppUpdate() async throws {
        server.status["catalog.json"] = 500
        let model = makeModel()
        model.refreshCatalog()
        try await waitUntil("catalog failed") { model.catalogStatus != .loading }
        model.updateState()
        guard case let .unavailable(_, needsAppUpdate) = model.state.catalog else {
            return XCTFail("expected unavailable, got \(model.state.catalog)")
        }
        XCTAssertFalse(needsAppUpdate)
    }

    func testACatalogFormatThisAppDoesNotKnowAsksForAnAppUpdate() async throws {
        server.catalogOverride = #"{"formatVersion": 2, "models": {}, "packs": {}}"#
        let model = makeModel()
        model.refreshCatalog()
        try await waitUntil("catalog failed") { model.catalogStatus != .loading }
        model.updateState()
        guard case let .unavailable(_, needsAppUpdate) = model.state.catalog else {
            return XCTFail("expected unavailable, got \(model.state.catalog)")
        }
        XCTAssertTrue(needsAppUpdate)
    }

    func testAnOfflineRetryWithAStoredCatalogKeepsTheListUsable() async throws {
        publishCatalog()
        let model = makeModel()
        model.refreshCatalog()
        try await waitUntil("catalog ready") { model.catalogStatus == .ready }
        server.status["catalog.json"] = 500
        model.refreshCatalog()
        try await waitUntil("catalog failed") { model.catalogStatus != .loading && model.catalogStatus != .ready }
        model.updateState()
        XCTAssertEqual(model.state.catalog, .ready)
        XCTAssertTrue(model.state.rows.first { $0.code == "en" }?.available == true)
    }

    func testAnInstalledLanguageShowsItsVersionAndStorage() async throws {
        try await install([en1])
        let model = makeModel()
        model.updateState()
        let en = try XCTUnwrap(model.state.rows.first { $0.code == "en" })
        XCTAssertEqual(en.installedVersion, 1)
        XCTAssertTrue(en.wanted)
        XCTAssertGreaterThan(en.storage, 0)
        XCTAssertNil(en.progress)
        XCTAssertEqual(model.state.installed.map(\.code), ["en"])
        XCTAssertFalse(model.state.addable.contains { $0.code == "en" })
        XCTAssertGreaterThan(model.state.modelStorage, 0)
        XCTAssertFalse(model.state.modelBroken)
        XCTAssertNil(model.state.modelDownload, "the catalog's model is the installed one")
    }

    func testAddWantsTheLanguagesAndRequestsTheDownload() {
        let model = makeModel()
        model.add([])
        XCTAssertEqual(syncRequests, 0)
        model.add(["de", "fr"])
        XCTAssertEqual(manager.wanted, ["de", "fr"])
        XCTAssertEqual(syncRequests, 1)
        model.updateState()
        XCTAssertEqual(model.state.installed.map(\.code), ["de", "fr"], "wanted, not yet installed: they show as waiting")
        XCTAssertEqual(model.state.addable.count, packLanguages.count - 2)
    }

    func testFinishingThePickerAddsTheChoiceAndMarksItDone() {
        let model = makeModel()
        XCTAssertFalse(manager.pickerDone)
        model.finishPicker(["en", "de"])
        XCTAssertEqual(manager.wanted, ["en", "de"])
        XCTAssertTrue(manager.pickerDone)
        XCTAssertTrue(prefs.pickerDone)
        XCTAssertEqual(syncRequests, 1)
    }

    func testNotNowMarksThePickerDoneWithoutLanguages() {
        let model = makeModel()
        model.finishPicker([])
        XCTAssertTrue(manager.wanted.isEmpty)
        XCTAssertTrue(manager.pickerDone)
        XCTAssertEqual(syncRequests, 0, "nothing was chosen, nothing to download")
    }

    func testNotNowThroughTheContainerOpensTheTabsAndKeepsTheChoiceForSettings() {
        let container = AppContainer(defaults: defaults, packs: manager)
        XCTAssertTrue(container.isPickingLanguages)
        makeModel().finishPicker([])
        container.finishLanguagePicker()
        XCTAssertFalse(container.isPickingLanguages)
        XCTAssertFalse(AppContainer(defaults: defaults, packs: manager).isPickingLanguages)
    }

    func testRemovingALanguageDropsItsPack() async throws {
        try await install([en1, de1])
        let model = makeModel()
        await model.remove("de").value
        model.updateState()
        XCTAssertEqual(model.state.installed.map(\.code), ["en"])
        XCTAssertEqual(manager.wanted, ["en"])
        XCTAssertNil(version("de"))
        XCTAssertTrue(model.state.addable.contains { $0.code == "de" })
    }

    func testRepairMarksTheLanguageBrokenAndRequestsADownload() async throws {
        try await install([en1])
        syncRequests = 0
        let model = makeModel()
        model.repair("en")
        model.updateState()
        let en = try XCTUnwrap(model.state.rows.first { $0.code == "en" })
        XCTAssertTrue(en.broken)
        XCTAssertTrue(LanguageLabels.isFailed(en))
        XCTAssertEqual(syncRequests, 1)
        try await syncDone()
        model.updateState()
        XCTAssertFalse(try XCTUnwrap(model.state.rows.first { $0.code == "en" }).broken, "downloaded again in full")
    }

    func testTheMobileDataSwitchGoesThroughTheContainerCallback() async throws {
        let model = makeModel()
        await model.setMobileData(true).value
        XCTAssertEqual(mobileDataCalls, [true])
        model.updateState()
        XCTAssertTrue(model.state.mobileData)
        await model.setMobileData(false).value
        model.updateState()
        XCTAssertFalse(model.state.mobileData)
    }

    func testTheStateFollowsThePackManagerWhileTheScreenIsOn() async throws {
        let model = makeModel()
        let running = Task { await model.run() }
        defer { running.cancel() }
        manager.addLanguages(["de"])
        try await waitUntil("de wanted") { model.state.rows.first { $0.code == "de" }?.wanted == true }
        settings.packsOnMobileData = true
        try await waitUntil("mobile data") { model.state.mobileData }
    }

    func testTheModelAsksForTheCatalogWhenTheScreenOpens() async throws {
        publishCatalog()
        let model = makeModel()
        let running = Task { await model.run() }
        defer { running.cancel() }
        try await waitUntil("catalog ready") { model.state.catalog == .ready }
        XCTAssertTrue(server.paths().contains("catalog.json"))
        XCTAssertTrue(model.state.rows.first { $0.code == "en" }?.available == true)
    }

    func testTheContainerBuildsAModelOnlyWithARealPackService() {
        XCTAssertNotNil(LanguagesViewModel(container: AppContainer(defaults: defaults, packs: manager)))
        XCTAssertNil(LanguagesViewModel(container: AppContainer(defaults: defaults)))
    }
}

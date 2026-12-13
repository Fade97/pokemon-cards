# FoilarkCore: Android → Swift map

Pure logic shared by the iOS app, with Accelerate and CryptoKit when available. Swift 6, tested on Linux (`swift test`). Android reference:
`android/app/src/main/java/de/fabianduerkop/cardindex/`. Type names follow Kotlin, with Swift casing for enum cases
(`Finish.REVERSE_HOLO` → `Finish.reverseHolo`, raw value `"REVERSE_HOLO"`).

| Android | Swift folder | Swift types / functions |
|---|---|---|
| `model/CardEnums.kt` | `Model/CardEnums.swift` | `Region`, `EnergyType`, `Finish`, `Edition`, `Condition`, `Grader`, `CollectionKind`, `PriceSource` (the market), `AlertDirection` |
| `model/Money.kt` | `Model/Money.swift` | `Money` (+ `plainString` for the CSV price) |
| `model/PriceVariant.kt` | `Model/PriceVariant.swift` | `PriceVariant`, `.candidates`, `.fromTcgplayerSubType` |
| `model/Printings.kt` | `Model/Printings.swift` | `Printing`, `Printings`, `finishOrder` |
| `model/ReviewReason.kt` | `Model/ReviewReason.swift` | `ReviewReason`, `needsVariantCheck(setId:printings:)` |
| `data/db/Entities.kt`, `Wishlist.kt`, `PriceAlerts.kt`, `PriceHistory.kt` (entities) | `Model/Entities.swift` | `CardSetEntity`, `CardEntity`, `CardKey`, `OwnedCopyEntity`, `CollectionEntity`, `CollectionCopyCrossRef`, `CachedPriceEntity`, `WantedCardEntity`, `PriceHistoryEntity`, `PriceAlertEntity`, `newUUID`, `canonicalUUID` |
| `data/db/QueryResults.kt`, `WantedWithCard` | `Model/QueryResults.swift` | `CardSearchHit`, `CopyWithCard`, `SetCompletion`, `CollectionSummary`, `MembershipUuids`, `WantedWithCard`, … |
| `java.time.Instant/LocalDate/YearMonth` | `Model/Time.swift` | `Instant` (epoch millis, Room's storage), `LocalDate`, `YearMonth` |
| `data/backup/Backup.kt` | `Backup/Backup.swift` | `BackupData`, `BackupJSON` (format `cardindex-backup` v3), `BackupCSV`, `CsvBackup`, `BackupFormatError` |
| `data/backup/Csv.kt` | `Backup/Csv.swift` | `Csv` (RFC 4180, formula guard #131) |
| `data/backup/BackupRepository.kt` (rules) | `Backup/BackupImport.swift` | `ImportResult`, `BackupFile` (size cap, type sniffing), `BackupImportState` → `BackupImportPlanner` → `BackupImportPlan` |
| `org.json` (Android) | `Backup/JSONValue.swift` | `JSONValue`, `JSONObject`: ordered keys, Android's `toString(2)` layout and escaping |
| `data/backup/AndroidBackup.kt` | – | Android Auto Backup only; iOS uses `CollectionStore.isCollectionEmpty` + the same JSON |
| `data/search/CardSearch.kt` + `CatalogDao.searchBy*` SQL | `Search/` | `SearchTerms`, `CardSearch.search` (the SQL filter and order in Swift), `SearchCatalog`, `SearchPage` |
| `recognition/CollectorNumberReading.kt` | `Numbers/CollectorNumberReading.swift` | `NumberReading`, `recognitionNumberKey`, `parseCollectorNumber`, stable `rerank` |
| `data/db/Entities.kt` (`CardEntity.numberKey`) | `Model/Entities.swift` | `CardEntity.searchNumberKey` |
| `data/scan/ScanRepository.kt` (`CopyDefaults`) | `Model/CopyDefaults.swift` | Typed defaults and the single-finish rule |
| `recognition/ReferenceIndex.kt`, `LiveScanDecider.kt` | `Recognition/` | `RefCard`, `ReferenceIndex`, `ScanDecision`, `LiveScanDecider` |
| `data/packs/PackContent.kt`, `recognition/PackChecksums.kt` | `Packs/` | `PackCard.printingVariants`, `PackChecksums` |
| `data/collections/SetSlots.kt` | `Collections/SetSlots.swift` | `SetSlot`, `buildSetSlots`, `SetProgress`, `SetMissing`, `SetDetail`, `slotNumberKey`, `printOrderLess` |
| `data/collections/SetMilestones.kt` | `Collections/SetMilestones.swift` | `Milestone`, `Milestones`, `SetMilestones` (actor) |
| `data/collections/Recap.kt` | `Collections/Recap.swift` | `RecapPeriod`, `Recap`, `Recaps` |
| `CollectionRepository.kt`, set-completion and wishlist SQL, `data/scan/ScanTarget.kt` (rules) | `Collections/CollectionRules.swift` | `OwnedCopyEntity.normalized/forSave`, `CollectionEntity.newCustom/updated`, `CollectionRules`, `WishlistRules`, `ScanTarget` |
| `data/prices/Prices.kt` | `Prices/Prices.swift` | `PriceQuote`, `PriceSelection`, `CollectionValue`, `PriceSourcePreference`, `PriceRegion`, `MarketLinks`, `PriceFreshness` |
| `ui/scan/HitReveal.kt` (rule) | `Prices/Prices.swift` | `HitReveal` (€20 / $20, main market only) |
| `data/prices/PriceHistory.kt`, `PriceHistoryRepository.isFinal` | `Prices/PriceHistory.swift` | `PricePoint`, `PortfolioPoint`, `HistoryRange`, `PriceShards`, `PriceHistoryCodec`, `PriceHistorySelection` |
| `data/prices/WeeklyPriceChange.kt` | `Prices/WeeklyPriceChange.swift` | `PriceDirection`, `WeeklyTrend`, `WeeklyChange`, `WeeklyDirection`, `WeeklyPriceChange` |
| `PriceJson` (`PriceApi.kt`), `PriceHistoryJson`, `PriceBatches` | `Prices/PriceJSON.swift` | `PriceJSON`, `PriceHistoryJSON`, `PriceBatch`, `HistoryMonth`, `PriceBatches`, `PriceAPIError` |
| `data/alerts/PriceAlerts.kt`, `PriceAlertRepository.create` | `Prices/PriceAlerts.swift` | `PriceAlert`, `PriceKey`, `MarketPrice`, `PriceAlertRules`, `PriceAlertChecker`, `PriceAlertSchedule` (Berlin 07:00, DST computed) |
| `data/images/CardImages.kt` | `Contracts/ImageCache.swift` | `ImageQuality`, `cardImageUrl` |

## Contracts (Wave B implements them)

| Protocol | Android counterpart |
|---|---|
| `CollectionStore` | `CollectionRepository`, `BackupRepository`, `CatalogSource`, `CopyDao`/`CollectionDao`/`WishlistDao`, `CardSearch` |
| `PriceRepository` | `PriceRepository` (brief: `PriceSource`; renamed, `PriceSource` is the market enum) |
| `PriceHistoryRepository` (alias `PriceHistorySource`) | `PriceHistoryRepository` |
| `PriceAlertStore` | `PriceAlertStore` |
| `SettingsStore` + `SettingsKeys` | `AppSettings` (same keys as the SharedPreferences) |
| `ImageCache` | Coil disk cache + `ScanImageStore` |
| `ContributionUploader` | `ContributionApi` |

Streams are `AsyncStream` where Kotlin returns `Flow`; one-shot calls are `async throws`.

## Rules the store must follow

- Backup import: read `BackupImportState` (uuids from `BackupImportState.referencedCopyUuids`), plan with
  `BackupImportPlanner`, apply the plan in one transaction, schedule the alert check when `plan.schedulesAlertCheck`.
- Saving copies: `forSave(now:)` then replace the copy's custom-collection memberships with exactly the chosen ones.
- Search: `CardSearch.search` is the reference for the SQL; keep its filter and order when writing SQL for GRDB.

# Language packs (iOS)

Port of Android `data/packs/` and `data/catalog/`. Contract: `docs/packs.md`. The pure logic (catalog, planner,
checksums, delta apply, gzip) is `FoilarkCore/Packs`; this folder is the platform side: files, network, scheduling.

| Android | Swift |
|---|---|
| `PackManager` | `PackManager` (`@MainActor @Observable`: state, wanted, installed, catalog, sync lock) + `PackSyncEngine` (off-main work) |
| `PackStore`, `PackMeta`, `InstalledPack/Model/Packs` | `PackStore` (state.json, atomic commits, garbage collection, catalog cache), `InstalledPacks.swift` |
| `PackHttp` | `PackHttp` (URLSession, one streaming session per request, `Range` resume, 10 s timeouts) |
| `PackLoader`, `LoadedPacks`, `PackLoad` | `PackLoader.swift` (same checks, same `verified` stamps; builds a `ReferenceIndex`) |
| `PackSyncWorker` | `PackSyncCoordinator` (queue, backoff, `BGAppRefreshTask`) + `PackNetworkMonitor` (`NWPathMonitor`) |
| `PackPreferences` | `PackPreferences` (moved here from `Platform/Settings`) |
| `PackCatalogImporter` | `PackCatalogImporting` (protocol for the card database, owned by the collections service) + `PackCatalogImportRules` |
| `AppContainer.packs`, `setPacksOnMobileData` | `AppContainer.live()`, `AppContainer.packManager`, `AppContainer.setPacksOnMobileData` |

Storage: `Application Support/Foilark/packs` (not in the cache, excluded from iCloud and device backups).

## Info.plist (project.yml owner)

Without these the app runs; nothing polls in the background and `registerBackgroundRefresh` logs and skips.

```yaml
UIBackgroundModes: [fetch]
BGTaskSchedulerPermittedIdentifiers: [de.fabianduerkop.foilark.pack-sync]
```

## Sync state machine

`PackSyncState.running/progress/error/failed`, per language `LanguageProgress`: `downloading(done,total)` →
`installing` → (entry removed). A sync ends in `SyncOutcome`: `done`, `retry` (network, disk I/O; partial downloads
stay), `failed` (checks, unknown catalog format, malformed files, no disk space). A language left halfway when a sync
stops is `failed(reason)` after `failed`, and drops out of `progress` after `retry` or `done`.

# Foilark Android screen audit

14 December 2026 · Sunprint · [Review #273](https://github.com/Fade97/pokemon-cards/issues/273)

**Keep Collection, Scan and Search in the bottom bar.** Fix the two ways a collector can land on the wrong screen first. Then retire **Sets and binders** and the standalone **Wishlist**. Move **All cards** into **Owned** as a view of individual copies. This leaves one home with the current collection value, binders and sets.

## First priority

| What happened on Android 16 | Why it matters | Change and acceptance check |
|---|---|---|
| [Tapped Charizard ex 199/165, got Blastoise ex 200/165][review-pair]. The Confirm text also named Blastoise. | A fast confirmation could save the wrong card. [Session rows][session] all open the same queue. [Review][review-vm] takes the first unskipped item in [oldest-first order][queue]. | [#275](https://github.com/Fade97/pokemon-cards/issues/275) Pass the selected scan ID. Check the preview and Confirm against both rows, including with older items waiting. If already resolved, report that and refresh. Keep oldest-first for the general Review button. |
| Search → Scan → Close returned to Collection. With Settings previously open, Android Back returned to Settings. Opening Search manually restored the query. Scan → Choose languages → Back also landed in Collection. | [Scan][scan] sends Close and Back to Collection. [Language shortcuts][app] switch navigation stacks. This loses the user's place during a batch. | [#274](https://github.com/Fade97/pokemon-cards/issues/274) Return to the caller with query, scroll, target and session intact. Open language management on top of the current task. Keep intentional jumps such as “Open collection” explicit. |
| [Camera permission says pictures stay on the device. Consent explains cropped image uploads.][privacy-pair] | The categorical promise can be wrong if a contributor is asked for permission again. [Uploads require accepted consent][contribution-repo]. This is a wording issue. | [#276](https://github.com/Fade97/pokemon-cards/issues/276) Explain local recognition and the optional sharing of card crops in both permission messages. Check with contributions off, on and after revoking camera access. |

**Review should work without opening the camera.** Show “2 scans to check” on Collection only while work is pending. The session records what happened during that batch. The Review count covers all still-open items, including previous batches. Mark resolved rows accordingly. Keep the existing confirmation line for a named binder and let users change it in Review when the current target differs from the original one.

## One home, with all current actions

[Compare the same €636.21 total and three binders on the two home screens.][home-pair] Both the binder icon and the value open the second overview. In the example, Kanto starters and Trade binder add up to €738.12 because copies can belong to both. Explain the overlap in the value breakdown so the €636.21 total remains credible.

| Current entry | Proposed home | Preserve before removing anything |
|---|---|---|
| [Sets and binders][manager] → value | Tap the value on [Collection][library] to open a breakdown | Market, currency, coverage, oldest price, unique-copy counting, Pro portfolio chart and ranges, recaps and their share action. Show a recap link when ready. |
| Sets and binders → lists | Collections tab, binders first, then sets | Per-binder value, create and edit, pinned set, weekly changes, remembered section, language filters carried into the set. Keep a shortcut to Sets in long lists. |
| [Wishlist][wish], Wishlist tab and Saved | One Saved tab | [Same three cards, complementary actions][saved-pair]. Keep art, sorting, prices, an explicit “You own it now”, Find, Remove and add Undo. Wishes alone never count as ownership or value. |
| All cards | Owned → Prints / Copies | [Prints][model] groups by card and language. Copies shows individual records, including quantity, finish, edition, condition, grade, value and sorting. Label counts by unit. Keep the route into copy editing. |
| [Two different first-card prompts][empty-pair] | One empty Collection | Keep creating an empty binder and opening Saved possible before the first card. When no language is installed, offer language setup first. Preserve the ability to skip and browse existing data. |

**Migration check.** Try zero cards, wishes only, an empty binder, two differently graded copies of one print, one copy shared by two binders and a set filtered to one language. Compare values, counts and actions with the current build under both entitlements. Retire the duplicate routes only after these cases work.

## Screen-by-screen decisions

The [app graph][app], [collection graph][collection-graph] and [search graph][search-graph] register 18 destinations. Card detail has three entry routes and Search has two modes. Those share implementations. First-run language selection sits outside the graphs. That gives **16 distinct screens, including two developer tools**.

| Screen | Decision | Specific change |
|---|---|---|
| 1 · [First-run languages][languages] | Keep, simplify | [Download and Not now are both below the fold][language-pair]. Pin the actions and total size. Keep suggested language, mobile-data choice, unavailable states and retry. After skipping, [both Scan and Search require a pack][nopack-pair]. Explain this on home. |
| 2 · Collection | Keep as sole home | Preserve the value and card fan. Give pending reviews the redundant header shortcut's space. Show a loading state while the first data arrives. |
| 3 · Sets and binders | Merge | Move its distinct features as above. Remove both routes into this duplicate overview from the header and total. |
| 4 · Wishlist | Merge | Its standalone route is used from the empty manager. Make Saved reachable in that state. |
| 5 · [Binder detail][binder] | Rework | [Only the empty binder offers targeted scanning][binder-pair]. Keep “Scan into this binder” available when populated. Offer adding owned copies. Hide sorting at zero, show €0.00 consistently for empty binders and reserve “No price” for unpriced cards. Shorten the three-line trend text and keep a full spoken description. |
| 6 · [Set detail][set] | Keep, clarify progress | [Five owned cards look like zero progress][set-pair]. Lead with “5 of 207 collected”, followed by “Main 0/165 · Secret 5/42”. Count distinct slots. Keep All, Owned, Missing, pin, language filters, card and number views. |
| 7 · [Card detail][card] | Keep, rework Add copy | [Art, number, price and the free week fit together][copy-pair]. Keep market, date, print scope, offers, history and Pro ranges. Enable previous/next from sorted binder or set lists when the [order][browse] is unambiguous. Preserve Back and notification entry. |
| 8 · [Search][search] | Keep both modes | [Repeated names make number and set decisive][search-pair]. Emphasize those identifiers. Distinguish loading from missing prices. Retain keyboard, pagination, retry and the picker that returns a candidate to Review. |
| 9 · Scan | Keep the live layout | [The batch count, latest card, target and Undo are valuable][scan-pair]. Use one short status for a queued scan. Put its reason beside the card. Preserve pause, torch, fallback search and permission recovery. |
| 10 · [Review][review] | Fix first | Keep it separate for deliberate comparison. Open the selected item, expose pending work outside Scan and preserve candidate selection, compare, edit, retry, defer, discard and Undo. |
| 11 · [Settings][settings] | Regroup | [Languages, pricing and backups compete for space][settings-pair]. Group collection preferences, appearance, data, privacy and About. Use one persistent System / Light / Dark setting shared with the header. The current temporary override conflicts with “follows your phone”. |
| 12 · [Contribute scans][contributions] | Keep separate | Explain the data and withdrawal up front. Keep the explicit versioned consent, age check, privacy link and ability to leave without enabling uploads. |
| 13 · My contributions | Keep separate | Keep reachable after opting out. Preserve upload states. Confirm a single withdrawal as well as withdrawing all. |
| 14 · [Open-source licenses][licenses] | Keep under About | Keep library lookup and the text dialog with privacy, imprint, source and feedback nearby. |
| 15 · [Lab][lab] | Developer tools only | Move the shortcut out of Scan options, add visible Back and restrict registration to debug builds. |
| 16 · [Design system][gallery] | Developer tools only | Keep for component checks. Update examples to the current screens and register only in debug builds. |

## Keep short tasks in context

| Surface | Recommendation |
|---|---|
| [Add or edit copy][copy] | Move binder, quantity, language, finish and condition to the first view. “1st edition” and “Shadowless” precede binder selection even on Charizard ex 006/165. Put exceptional editions, grading, purchase details and photos under more options. Preserve existing values and manual overrides where catalog data is incomplete. Protect copy deletion and photo removal. |
| Value, images and alerts | Keep viewer, price source, offers and alert editing on the card. Mark the bell as Pro before opening its explanatory sheet. Let an alert in Settings open its card and allow undoing a deletion. |
| Binder and set tools | Keep name, description, cover and deletion in the binder editor. Explain that deleting a binder keeps copies. Retain missing-slot actions, milestone, slot map, owned numbers, certificate, missing-list sharing and recap sharing. |
| Scan and Review tools | Keep session history, receipt, target, variant changes, scanner options and image comparison close to the camera. Retain access to the full pending queue beyond the 50 recent session rows. |
| Data and preferences | Keep language install, repair and last-pack warnings. Preview additions and updates before [merging an import][backup]. Keep JSON backup, CSV export and the photo exclusion warning. Confirm insertion of debug sample data. |

## Evidence and limits

Opened all 16 screens on an Android 16 emulator with the Sunprint debug APK `5de75f13…` on 14 December 2026. The linked pairs are captures of that build at one phone size in light mode, using sample data and still images fed to the emulator camera. The two-card test stopped before Confirm. The empty-state pass used a fresh temporary app profile.

Checked navigation and implementation against source. Pro-only behavior, rare errors, destructive operations, actual sharing, uploads, withdrawal and backup writes were assessed from code. Physical-camera speed, TalkBack, large text, dark mode and tablet layouts remain unverified. No app behavior changed in this audit.

[app]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/CardIndexApp.kt
[session]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/scan/ScanSessionSheet.kt
[review-vm]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/review/ReviewViewModel.kt
[queue]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/../data/db/ReviewQueue.kt
[scan]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/scan/ScanScreen.kt
[contribution-repo]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/../data/contributions/ContributionRepository.kt
[manager]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/CollectionsScreen.kt
[library]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/LibraryScreen.kt
[wish]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/WishlistScreen.kt
[model]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/LibraryModel.kt
[collection-graph]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/CollectionsNavigation.kt
[search-graph]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/search/SearchNavigation.kt
[languages]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/packs/LanguageScreens.kt
[binder]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/CollectionDetailScreen.kt
[set]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/SetDetailScreen.kt
[card]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/CardDetailScreen.kt
[browse]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/BrowseOrder.kt
[search]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/search/SearchScreen.kt
[review]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/review/ReviewScreen.kt
[settings]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/settings/SettingsScreen.kt
[contributions]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/contributions/ContributionScreens.kt
[licenses]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/settings/LicensesScreen.kt
[lab]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/lab/LabScreen.kt
[gallery]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/components/DesignGallery.kt
[copy]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/collections/CopySheet.kt
[backup]: ../../android/app/src/main/java/de/fabianduerkop/cardindex/ui/../data/backup/BackupRepository.kt
[review-pair]: ../../design/screenshots/sunprint/audit/review.png
[privacy-pair]: ../../design/screenshots/sunprint/audit/privacy.png
[home-pair]: ../../design/screenshots/sunprint/audit/collection.png
[saved-pair]: ../../design/screenshots/sunprint/audit/wishlist.png
[empty-pair]: ../../design/screenshots/sunprint/audit/empty-home.png
[language-pair]: ../../design/screenshots/sunprint/audit/languages.png
[nopack-pair]: ../../design/screenshots/sunprint/audit/no-languages.png
[binder-pair]: ../../design/screenshots/sunprint/audit/binder.png
[set-pair]: ../../design/screenshots/sunprint/audit/set.png
[copy-pair]: ../../design/screenshots/sunprint/audit/copy.png
[search-pair]: ../../design/screenshots/sunprint/audit/search.png
[scan-pair]: ../../design/screenshots/sunprint/audit/scan.png
[settings-pair]: ../../design/screenshots/sunprint/audit/settings.png

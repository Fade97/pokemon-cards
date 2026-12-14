# Play launch: name, package, listing, closed test

Issue #15, ADR 0009. Research done on 2026-11-18. **This is not legal advice.** The register searches below are a
first screen to drop obvious conflicts. They are not a clearance search. Before filing a trademark or spending
money on the brand, get a professional search.

Decisions for Fabian are marked **Decision**. Anything not verified is marked **Assumption**.

## 1. Name

### Status quo: "Card Index" has a conflict

The current working name and `app_name` is **Card Index**. It collides in the same field:

- USPTO application **CARD INDEX**, class 9, filed by Consultech Ventures LLC
  ([TMview US500000050041255](https://www.tmdn.org/tmview/#/tmview/detail/US500000050041255)).
- Google Play app with the package `com.consultech.cardindex`, the same applicant.

So the name has to change before the listing, and the package must not contain `cardindex` (section 2).

### How the names were checked

| Source | What was searched | How |
|---|---|---|
| TMview (covers EUIPO `EM`, DPMA `DE`, WIPO `WO`, USPTO `US`) | Each name, mode "contains" and mode "fuzzy". Only filed and registered marks. Hits outside classes 9, 16, 28, 35, 41, 42 were ignored. | [tmdn.org/tmview](https://www.tmdn.org/tmview/), search API, 2026-11-18 |
| Google Play | Search `q=<name>`, apps, `hl=en`, `gl=DE`, first 8 results | `https://play.google.com/store/search?q=<name>&c=apps` |
| Web | Exact-phrase web search for the leading candidates | Web search, 2026-11-18 |
| Domains | `.com` (Verisign RDAP), `.app` (Google Registry RDAP), `.de` (DENIC whois) | 200 / `connect` = registered, 404 / `free` = available |

**Assumptions:** DPMA and USPTO were searched through TMview, not through DPMAregister or the USPTO search
directly. TMview data can lag the offices by days to weeks, so very recent filings may be missing. Common-law use
(unregistered names) was only screened by web and Play search. Apple's App Store was not searched systematically.

### Shortlist (no clear conflict found)

| Name | Trademarks (classes 9/41/42) | Google Play | Web | .com / .app / .de | DE + EN |
|---|---|---|---|---|---|
| **Binderkeep** | No exact hit. Fuzzy: KINDERKEEP (US, 9/42, filed), not close in meaning. | No app with this name | Nothing found | taken / taken / **free** | "Binder" is used in both languages; "keep" is plain English |
| **Lumifoil** | No hit in the relevant classes (2 "contains" hits in other classes) | No app with this name | Only a 2016 architecture project | taken / **free** / **free** | Coined; "Folie" makes "foil" clear in DE |
| **Prismbook** | No hit, exact or fuzzy | Only "BOOK PRISM" and "PRISM – Book Summaries" (books) | A small book publisher ("Prism Book Group") | taken / **free** / **free** | Coined, easy in both |
| Kartothek | No exact hit. Fuzzy: KARTOTEK (EM, classes 16/18/24, no overlap). | No app with this name | Two unrelated GitHub projects | **free** / **free** / taken | German word for "card index"; reads as foreign in EN |
| Sleevebox | No exact hit. Fuzzy: SLEEVELOX (EM/US, 17/35/39/42). | No app with this name, but "Sleeve – TCG Card Tracker" exists | **SLEEVE** is a mark of Metaforge Apps Inc. for trading-card apps ([Justia](https://trademarks.justia.com/owners/metaforge-apps-inc-3825569)) | taken / taken / free | Good, but see the risk |

Notes:

- **Kartothek** is the descriptive German word for a card index, so it is weak as a trademark in DE (likely
  refused as descriptive for this kind of software). **Assumption.** It is also close in meaning to
  **KARDEX** (Kardex Holding AG, registered in classes 9/42 in EM, DE, WO and US), and several TCG apps on Play
  already call themselves "Kardex". The real advantage is that `kartothek.com` and `.app` are free.
- **Sleevebox** sits next to the SLEEVE mark and the "Sleeve" TCG app in exactly this market. Keep it only as a
  fallback.
- **Prismbook**: "Prism Star" is a Pokémon TCG card mechanic. "Prism" is a common word, but some players will read it
  as a nod to Pokémon. Low risk, worth knowing.
- Registered `.com` domains with no site may be parked and could be for sale. Not checked.

### Dropped (conflict found)

| Name | Conflict |
|---|---|
| Card Index | US CARD INDEX, class 9 (filed) + same-name Play app `com.consultech.cardindex` |
| Foilfolio | foilfolio.com is a Disney Lorcana collection tracker (same field) |
| Holobinder | holobinder.com is a Pokémon card collection app |
| Mintbinder | mintbinder.co.uk is a Pokémon card collection app |
| Holofolio | US HOLOFOLIO, class 9 (filed); Play has "Holofoil", "HOLO", "HoloDex" TCG scanners |
| Cardfolio | US CARD-FOLIO, classes 9/42 (filed) |
| Cardkeep | CARDKEEP EM/WO, class 9 (registered); several "CardKeep" apps on Play |
| Cardnest | Play: "CardNest: CardScan & Organizer" and more |
| Nine Pocket | Play: "Nine Pocket MTG Binder & Decks", "9Pocket TCG" |
| Binderly | Play: "Binderlyst: MTG Card Scanner"; US/WO BINDERY, class 42 |
| Binderbook | US IBINDERBOOK, class 42 |
| Mintfolio | Play: "The Mint Folio"; EM MINDFOLIO, classes 9/42 |
| Setmark | Play: "Setmark", "SetMark"; US SETMARK |
| Setkeeper | WO SETKEEPER, classes 9/41/42 |
| Scanfolio | Two iOS scanner apps named "ScanFolio" |
| Pagefold | Play: "Pagefold: PDF Scanner & Maker" |
| Pagekeep | Play: "Pagekeep: PDF Scanner & OCR" |
| Pocketkeep | Play: "Pocket Keep", "PocketKeep" |
| Foliant | Play: "Foliant: PDF Editor & Scanner"; WO FOLIANT |
| Foilwise | Play: "Foilwise" (another app with the same name) |
| Stacklet | US STACKLET, classes 9/42 (registered) |
| Prismfolio | US PRISMFOLIO, classes 9/36/42 (filed) |
| Sleevio, Sleevekeep | Close to SLEEPIO/SLEVIO (class 9) or the SLEEVE mark |
| Kardex | Registered mark of Kardex Holding AG |

Avoided on purpose: anything with "Poké", "-mon", "-dex" (reads as Pokédex), "Pika", Pokéball shapes, red/white
split circles.

### Recommendation: top 3

1. **Binderkeep**: clean in every check, says what the app does in both languages, `.de` free.
2. **Lumifoil**: clean, distinctive coined name, `.app` and `.de` free.
3. **Prismbook**: clean, `.app` and `.de` free; mind the "Prism Star" association.

Kartothek is the alternative if the `.com` matters more than trademark strength.

**Decided (2026-11-18): Foilark** (section 1b). Lumifoil was picked first and dropped the same day. After that, before the listing: (a) register the domain(s), (b) optionally file a
DE or EU trademark in classes 9 and 42 (DPMA online filing for up to three classes costs about EUR 290;
**Assumption**, check the current fee list), (c) apply section 2.

### 1b. Second round (2026-11-18): Foilark

Lumifoil was dropped after the first pick: `lumifoil.com` has belonged to Signify (formerly Philips Lighting) since
2007, and LunaLEC and Aerofoil Energy sell lighting products called Lumifoil. Binderkeep was out too: someone else
registered `binderkeep.com` (2026-08) and `binderkeep.app` (2026-10), with a "BinderKeep" page.

Fabian asked for a new round that keeps the foil/holo feel. Same sources as above. In addition, `.com` had to be free.

- **Domains:** of about 80 coined names, 13 had `.com`, `.de` and `.app` all free.
- **TMview** (EM/DE/WO/US, "contains" and "fuzzy", only filed or registered marks, classes 9/16/28/35/41/42):
  - 12 of the 13 had no hit. The odd one out was Lumisheen, with "LUMISHEEP", US class 16.
  - Control run: "card index" finds the known US class 9 filing, so the check does find conflicts.
- **Play and web** (exact names): no app and no use for any of the 12.

The 12 clean names: Foilark, Lumiholo, Shimmerfold, Foilnook, Irisfoil, Foilglint, Sheenvault, Foiltide,
Foilcrate, Foilshelf, Lustrebook, Sheenbook.

**Foilark** (foil + ark, a safe place for the collection), the details:
- **Domains:** `foilark.com`, `.de` and `.app` were all free on 2026-11-18.
- **Trademarks:** no mark "Foilark". "ARK" on its own is registered in the EU in classes 9/42. The compound looks
  far enough from it (**Assumption**, not legal advice).
- **Similar names:** foilack (car wrapping, Münster) and FoilArt (craft foils) are one letter away, in other fields.
- **Risk:** the name can be misread as "Foi-lark".

## 2. applicationId

**Recommendation:** `de.fabianduerkop.<name>` (lowercase, no dashes), for example `de.fabianduerkop.binderkeep`.

- It follows the existing convention (Meterkat is `de.fabianduerkop.meterkat`) and relies only on a namespace
  Fabian already controls, not on buying a product domain.
- It cannot change after the first upload to Play, and Play Console asks for it when the app is created, before
  any upload (Meterkat experience, 2026-11-07). So it has to be fixed before step 1 of section 4.
- The Kotlin `namespace` stays `de.fabianduerkop.cardindex`, as the council review said: no package renaming,
  no churn in imports, tests or `BuildConfig`. Debug builds keep the `.debug` suffix.
- No code hard-codes the package (checked: no `FileProvider` authorities, no literal package strings outside
  `build.gradle.kts`).

**Decision:** confirm `de.fabianduerkop.<name>` or pick a domain-based id (`app.<name>`, only if that domain is
registered first).

Diff to apply once the name is chosen (replace `binderkeep` / `Binderkeep`):

```diff
--- a/android/app/build.gradle.kts
+++ b/android/app/build.gradle.kts
@@ -8,11 +8,13 @@ plugins {
 
 android {
+    // Kotlin package. Deliberately separate from the applicationId and never renamed (#15).
     namespace = "de.fabianduerkop.cardindex"
     // Platform android-37.1: AGP 9 addresses Android 17 by release and minor API level.
     compileSdk { version = release(37) { minorApiLevel = 1 } }
 
     defaultConfig {
-        applicationId = "de.fabianduerkop.cardindex"
+        // Play package (#15). It can never change after the first upload to Play.
+        applicationId = "de.fabianduerkop.binderkeep"
         minSdk = 26
         targetSdk = 36
         versionCode = 1
--- a/android/app/src/main/res/values/strings.xml
+++ b/android/app/src/main/res/values/strings.xml
@@ -1,6 +1,6 @@
 <?xml version="1.0" encoding="utf-8"?>
 <resources>
-    <string name="app_name">Card Index</string>
+    <string name="app_name">Binderkeep</string>
 
     <string name="nav_scan">Scan</string>
     <string name="nav_collections">Collections</string>
```

Follow-ups in the same PR:

- `android/README.md`: the `adb` commands use the installed package (lines 3–4, 32, 41, 134, 157). Replace
  `de.fabianduerkop.cardindex.debug/` and `de.fabianduerkop.cardindex/` in front of the activity with the new id;
  the class part after `/` (`de.fabianduerkop.cardindex.MainActivity`, the test runner class) stays.
- `README.md` title and `docs/DESIGN.md` ("working title").
- Leave internal identifiers alone: the backup format `cardindex-backup`, the Gradle property
  `cardindex.apiBaseUrl`, `CARDINDEX_DATA`, the Cloudflare resource names. Renaming them gains nothing and the
  backup format is user data.
- The API stays on `cards-api.fdu.gg` until the product domain exists; moving it is a separate change (app
  `API_BASE_URL` + Worker route), not tied to the package.

## 3. Play listing draft

The name is Foilark (section 1b). The app UI is English only for now; only the contribution consent is also in German (`values-de`,
#253), so the DE listing describes an English app. **Decision:** ship DE store text now, or only once the app has a
German translation.

### Short description (max. 80 characters)

| | Text | Length |
|---|---|---|
| EN | Scan Pokémon TCG cards offline, track your collection and Cardmarket prices. | 76 |
| DE | Pokémon-TCG-Karten offline scannen, Sammlung und Cardmarket-Preise im Blick. | 76 |

Fallback without the trademark (if a reviewer objects): "Scan TCG cards offline, sort them into binders and see
Cardmarket prices." (73) / "Sammelkarten offline scannen, in Ordner sortieren, Cardmarket-Preise sehen." (75).

### Full description (EN)

```
Foilark is a free, open-source collection app for Pokémon TCG cards.

SCAN ON YOUR PHONE
Point the camera at a card. Foilark recognizes it on the phone itself; no photo is sent unless you choose to contribute scans. It reads the
collector number to tell similar cards apart, and works offline once your language packs are installed.

MANY LANGUAGES
English, German, French, Italian, Spanish, Portuguese and Japanese cards. Download only the
languages you collect; new sets arrive as small updates.

YOUR COLLECTION
• All your cards in one place, with quantity, finish, edition, condition or grade, and purchase price
• Set collections are created automatically and show how complete each set is
• Your own collections for binders, trade piles and wishlists
• Unsure scans wait in a review queue with the top three matches

PRICES
Current Cardmarket (EUR) and TCGplayer (USD) prices, updated daily, with a link to the card on the marketplace.
Cardmarket prices mix all card languages, and the app says so.

PRIVATE BY DESIGN
No account, no ads, no tracking. Your collection stays on your phone and in your own Android backup.
Free JSON/CSV export. If you want to help improve recognition, you can choose to send cropped card scans as
training data; they are never published. That is off by default and can be withdrawn in the app
at any time.

OPEN SOURCE
The app is licensed under GPLv3, the server under AGPLv3. Source code: https://github.com/Fade97/pokemon-cards

Foilark is an unofficial fan-made app. It is not affiliated with, endorsed, sponsored or approved by Nintendo,
Creatures Inc., GAME FREAK inc. or The Pokémon Company. Pokémon and all related names are trademarks of their
respective owners. Card images are provided by TCGdex. Cardmarket and TCGplayer are trademarks of their owners;
Foilark is not affiliated with them.
```

### Full description (DE)

```
Foilark ist eine kostenlose Open-Source-App für deine Pokémon-TCG-Sammlung.

SCANNEN AUF DEM HANDY
Halte die Kamera auf eine Karte. Foilark erkennt sie direkt auf dem Handy; kein Foto verlässt das Gerät, außer du trägst freiwillig Scans bei.
Die App liest die Kartennummer, um ähnliche Karten zu unterscheiden, und funktioniert offline, sobald die
Sprachpakete installiert sind.

VIELE SPRACHEN
Englische, deutsche, französische, italienische, spanische, portugiesische und japanische Karten. Lade nur die Sprachen, die du sammelst; neue Sets kommen als kleine Updates.

DEINE SAMMLUNG
• Alle Karten an einem Ort, mit Anzahl, Ausführung, Edition, Zustand oder Grading und Kaufpreis
• Set-Sammlungen entstehen automatisch und zeigen, wie vollständig jedes Set ist
• Eigene Sammlungen für Ordner, Tauschstapel und Wunschlisten
• Unsichere Scans landen in einer Prüfliste mit den drei besten Treffern

PREISE
Aktuelle Cardmarket- (EUR) und TCGplayer-Preise (USD), täglich aktualisiert, mit Link zur Karte auf dem Marktplatz.
Cardmarket-Preise gelten für alle Kartensprachen zusammen, und die App weist darauf hin.

PRIVATSPHÄRE
Kein Konto, keine Werbung, kein Tracking. Deine Sammlung bleibt auf deinem Handy und in deinem eigenen
Android-Backup. Kostenloser Export als JSON/CSV. Wer die Erkennung verbessern möchte, kann zugeschnittene
Kartenscans als Trainingsdaten senden; sie werden nie veröffentlicht. Das ist standardmäßig aus und in der App
jederzeit widerrufbar.

OPEN SOURCE
Die App steht unter GPLv3, der Server unter AGPLv3. Quellcode: https://github.com/Fade97/pokemon-cards

Foilark ist eine inoffizielle Fan-App. Sie steht in keiner Verbindung zu Nintendo, Creatures Inc., GAME FREAK inc.
oder The Pokémon Company und wird von diesen weder unterstützt noch gesponsert oder genehmigt. Pokémon und alle
zugehörigen Namen sind Marken ihrer jeweiligen Inhaber. Kartenbilder stammen von TCGdex. Cardmarket und TCGplayer
sind Marken ihrer Inhaber; Foilark steht in keiner Verbindung zu ihnen.
```

Keep the in-app "About" screen in line with this disclaimer (README already carries it).

### Category and tags

- **Category: Tools.** Pokellector, HoloDex and Shiny (Pokémon card scanners) are all listed under Tools
  (Play pages, 2026-11-18). BinderWiz uses Entertainment.
- Tags are picked from Play's fixed list in the Console; choose collection/organizer-like tags if offered.

### Content rating (IARC questionnaire)

Category: **All other app types** (a utility, not a game, not social).

| Question | Answer |
|---|---|
| Violence, blood, fear | No |
| Sexuality, nudity | No |
| Crude language | No |
| Controlled substances (drugs, alcohol, tobacco) | No |
| Gambling, simulated gambling | No. Showing card prices is not gambling; no loot boxes, no paid packs. |
| Users interact or exchange content with each other | No. Contributed scans are used only to train the recognition; they are not published and not shown to other users (ADR 0016). |
| Shares the user's location with others | No |
| Digital purchases | No for the MVP. Yes once Pro (#16) ships; update the questionnaire then. |
| Unrestricted internet / web browser | No (links open in the external browser) |

Expected result: PEGI 3, USK 0, ESRB Everyone. **Assumption** until the questionnaire returns.

### Target audience

**Decision:** Pokémon cards appeal to children. Choosing an age group under 13 brings the app under the Families
policy (SDK and data rules). Recommendation: target **13+** (or 16+) and answer the "appeals to children" question
honestly; Play may still ask for changes. **Assumption:** whether ML Kit and LiteRT meet the Families SDK
requirements was not checked.

### Data safety form

Based on the code on `main` (2026-11-22): the release manifest asks only for `CAMERA` and `INTERNET` (`POST_NOTIFICATIONS` is debug-only until price alerts ship, #138). The app
talks to the own backend (`cards-api.fdu.gg`: prices, language packs, contributions) and to the TCGdex CDN
(`assets.tcgdex.net`, card images). There is no analytics, crash reporting, ads SDK, Firebase or account.

| Data | Collected? | Why |
|---|---|---|
| **Photos** (Photos and videos) | **Yes, optional** | Only with the opt-in contribution: the rectified card crop of a confirmed scan, metadata stripped on the phone and again on the server (`ContributionApi.kt`, `backend/src/contributions.ts`). Sent with the card id, language, consent version, a random id and withdrawal key, and, after a correction, the scanner's top match (card id and language). |
| Device or other IDs, Diagnostics | No | ML Kit's telemetry (per-installation ID, diagnostics; [ML Kit data disclosure](https://developers.google.com/ml-kit/android-data-disclosure)) is stripped: the app removes datatransport's only upload backend (CCT) in `AndroidManifest.xml`, so the SDK deletes its events on the phone. Checked on the S25 on 2026-11-22 (`Unknown backend … deleting event batch`). |
| **App activity → Other user-generated content** (card ids of the collection) | **Yes, ephemeral** | Price requests (`POST /v1/prices`, `PriceApi.kt`) send the card ids of the collection, processed in memory and not stored. Ephemeral processing is an answer per declared type, not a reason to leave it out (#15, council launch review 2026-11-22). The collection itself stays on the phone. |
| Card images from TCGdex | No | The app loads public image URLs; no user data in the request. |
| IP address | No data type | Play has none for IP. Mention Cloudflare (error logs only: `invocation_logs: false` in `wrangler.jsonc`) and TCGdex in the privacy policy. |
| Android Backup | No | Google's backup, not the app's. |
| Android vitals | No | Collected by Google Play, not by the app. |

Per data type:

| Field | Photos | Other user-generated content |
|---|---|---|
| Purpose | App functionality (improving recognition) | App functionality (prices) |
| Required or optional | Optional | Required |
| Ephemeral | No | Yes |
| Shared with third parties | No (training only, never published; ADR 0016) | No |

General answers:

- **Encrypted in transit:** Yes (all endpoints are HTTPS).
- **Users can request deletion:** Yes. Contributions can be withdrawn one by one or all at once in the app
  (*My contributions*), which deletes them from the server.
- **Account creation:** None, so no account-deletion URL yet. Pro (#16) adds Google Sign-In and changes this.
- **Independent security review:** No.

**If a release ships with a PostHog token (opt-in usage statistics, #263, [ADR 0017](../adr/0017-opt-in-usage-statistics.md)):**
builds without `foilark.posthogToken` have no switch and the answers above stand. With a token, change these:

| Data | Collected? | Purpose | Optional | Shared |
|---|---|---|---|---|
| **App activity → App interactions** (card added, scan to Review, language added, collection made, app lifecycle) | Yes | Analytics | Yes (off by default, consent screen) | No (PostHog is our processor) |
| **Device or other IDs** (random PostHog ID, created on consent) | Yes | Analytics | Yes | No |

The listing line "No account, no ads, no tracking" then becomes "No account, no ads. Usage statistics only if you
turn them on." Section 7 of the privacy policy already describes the statistics.

**Decision (Photos, not shared, 2026-11-22):** contributed crops are used only to train and test the recognition
and are never published ([ADR 0016](../adr/0016-contributions-training-only.md)); Cloudflare stores them as our
processor. So Photos are **collected (optional), not shared**.

**Gaps before the form can be submitted:**

- A **privacy policy URL** is required: `https://foilark.app/privacy` (DE/EN, PR #75, #70; the same page as
  `https://cards-api.fdu.gg/privacy`). Website for the listing: `https://foilark.app`. It must cover: no account, local-only collection,
  the opt-in contribution (what, training only, withdrawal, retention, 16+ confirmation), ML Kit (on-device, telemetry stripped), Cloudflare (IP in request logs,
  `observability` retention) and TCGdex image requests. As a trader, Fabian also needs the Impressum (§ 5 DDG):
  `https://foilark.app/imprint` (#226).
- Store **contact email** (public).

### Graphics and screenshots

Required by Play: app icon 512 × 512 PNG; feature graphic 1024 × 500; at least 2 phone screenshots (up to 8,
9:16, 1080 × 1920 or more is the practical size). Make each set in EN and DE.

1. Live scan: a card in the frame with the corner overlay and the recognized card.
2. Review queue: top-3 picker with variant chips.
3. Set collection: completion (e.g. 87/165) with the language filter.
4. Card detail: Cardmarket EUR and TCGplayer USD prices, mixed-language label.
5. Custom collections (binder, trade pile, wishlist).
6. Language packs: first-run picker, offline after download.
7. Privacy: export/backup and the contribution switch (off by default).
8. Optional: dark mode.

**Decision:** card art in screenshots is TPC's copyright, and the store listing is marketing, not app use
(legal review #253). No real card art in the store graphics: take the screenshots with own placeholder images in
place of the card art (own photos of blank or self-drawn cards via "Prefer my own photos", or replace the thumbnails
when editing), no Pokémon logo; for the feature graphic use own artwork. No Pokéball shapes in the icon (ADR 0009).

**Exception, tester flyers only (Fabian, 2026-11-30):** the M2 flyers `e-zettel` and `council/sol` show real cards
(Pikachu and Glurak-ex from 151, German) on the table, in the camera and in the app, for recognition at the counter.
This is TPC's artwork in a hand-out, so the copyright risk is Fabian's; the store listing keeps the rule above.
The repo is public, so it keeps only the art-free versions: `REAL_CARDS=1` (`design/marketing/scan_photo.py`,
`build.mjs`) fetches the scans from TCGdex and writes the real-card flyers to the gitignored `design/marketing/local/`.

## 4. Closed test plan

Rules for personal accounts created after 2023-11-13 ([Play Console Help](https://support.google.com/googleplay/android-developer/answer/14151465),
read 2026-11-18): at least **12 testers opted in continuously for the 14 days** right before applying for
production. Testers who leave and rejoin start over. After the test: Dashboard → *Apply for production*
(questions about recruiting, feedback, changes, readiness); review takes up to about 7 days.

### Only Fabian can do this

- [x] Personal developer account exists (Fabian, 2026-11-22).
- [x] EU **trader status** (DSA): **trader**. Fabian is a sole trader (2026-11-22), so Play shows name, address,
      phone and email in the listing; the imprint at `https://foilark.app/imprint` names the same provider
      (Fabian Dürkop, Kleinunternehmer § 19 UStG; #226).
- [ ] Payments profile, only when Pro / Play Billing comes.
- [x] Choose the name (section 1b): Foilark. applicationId `de.fabianduerkop.foilark` (section 2) is applied.
- [x] Register `foilark.com` / `foilark.de` / `foilark.app` (Strato, 2026-11-18; DNS Cloudflare). foilark.app is
      the website; the other two redirect to it (#226).
- [ ] Recruit testers and approve the Google Group.
- [ ] Sign the declarations in the Console (content rating, data safety, target audience, ads: no ads).
- [ ] Deploy the backend (`cd backend && pnpm run deploy`) before uploading a build with a new consent version
      (`train-2`, #253). An app released first keeps its scans queued until the backend knows the version.
- [ ] Before training on FORB / TCG-AR: get the authors' written OK for model training and published weights (#256).
- [ ] Before Pro: the legal prerequisites in #255 (TCGplayer / Cardmarket rights, Play VAT, § 312k / § 356a BGB, terms).

### Prepared by agents (follow-up issues)

- [x] Apply the section 2 diff.
- [x] signed release AAB with Play App Signing (upload key outside the repo,
      signing config only from env or a git-ignored file), smoke-tested on talos via bundletool (#88).
      Steps in `android/README.md`, "Signed release". The S25 follows in #83.
- [x] Privacy policy (EN/DE, PR #75) deployed with the placeholders filled: `https://foilark.app/privacy`.
- [x] Imprint (§ 5 DDG) at `https://foilark.app/imprint`, linked from Settings → About (#226).
- [x] In-app "About" with the disclaimer, licenses and the privacy link (Settings → About; licenses #136).
- [ ] Screenshots and feature graphic (section 3).
- [x] A feedback channel for testers: the GitHub issue form `tester-feedback.yml`, linked from Settings → About (#88),
      plus a private email link with the same details for testers without a GitHub account.
- [ ] Optional: CI upload to the internal/closed track with a service account limited to testing tracks.

### Timeline

| Day | Step |
|---|---|
| −7 … −1 | Account created and verified. Name, package, privacy policy, listing, content rating, data safety, target audience done. Build uploaded to **internal testing** first (fast, no 12-tester rule) to catch R8/install problems. |
| −3 … 0 | Recruit **15–20** testers (buffer for dropouts) and add them to a Google Group. Set the closed track's **countries** to cover every tester (otherwise "not available in your country", and they never count). |
| 0 | Closed track released (review can take hours to days). Send the opt-in link `https://play.google.com/apps/testing/<applicationId>`, which works only after the release. The 14 days count from each tester's opt-in. |
| 1–14 | Testers use scan, review, collections, prices, export. Ship at least one update (the production form asks about changes). Reminder mid-way so nobody opts out. Track opted-in count in the Console. |
| 15+ | When the Console shows ≥ 12 testers with 14 days: *Apply for production*, answer from the collected feedback. |
| ~15–22 | Production review (≤ 7 days, sometimes longer). Then production and open testing unlock. |

About 4 weeks from account creation to production, if nothing is rejected.

### Recruiting testers

The full plan (roadmap, channels, material, copy, funnel) is in [tester-recruiting.md](tester-recruiting.md).

- Friends and family with Android phones (best engagement; they must keep the app installed and opted in).
- German TCG players (local game store, club, Discord) who collect anyway.
- Communities that trade closed-test participation (for example on Reddit) fill numbers quickly, but Google asks
  about engagement, and pure exchange testers rarely give feedback. Use them only as a top-up. **Assumption**:
  how strictly Google rates engagement is not documented.
- Testers need a Google account on Android. Ask them to open the app a few times during the 14 days.

### Decisions summary

| # | Decision | Recommendation |
|---|---|---|
| 1 | App name | **Foilark** (Fabian, 2026-11-18, second round, section 1b; Lumifoil was dropped the same day) |
| 2 | applicationId | `de.fabianduerkop.foilark` (applied), namespace stays `de.fabianduerkop.cardindex` |
| 3 | Domain | Register `.de` (and `.app` if free) for the chosen name |
| 4 | Contributed photos as "shared" in Data safety | No: collected (optional), not shared (ADR 0016, section 3) |
| 5 | Target audience | 13+ |
| 6 | Card art in store screenshots | None: own placeholder images, own art for the feature graphic (#253) |
| 7 | DE store text with an English-only app | Ship it, add a German UI later |
| 8 | Trademark filing | Optional; DE/EU classes 9 + 42 after the name is fixed |

# 0014. UI direction: Pearl

Status: accepted (2026-11-18). Builds on ADR 0010 and replaces its palette and chrome; its number hierarchy and
owned/missing rules stay.

## Context

After the rename to Lumifoil (#15), three new directions were studied in `design/mockups/lumifoil/` (#86): Pearl,
Afterglow and Archive. Fabian preferred Pearl, and a two-provider council approved it after two review rounds. The
study is a scaled 360 px browser mockup with synthetic data. This ADR records the visual rules for the native app;
it does not say which screens already follow them (see "Implementation status").

## Decision

**Pearl** is the app's visual direction. It is the light, calm successor to Index:

- **Surfaces**: cool porcelain. Page `#FAFBFC`, raised `#EEF2F4`, ink `#26353C`, dividers `#D9E1E5`. Secondary text
  is `#5E6A72`, a little darker than the study's `#657078`, so it reaches 4.5:1 on raised surfaces too.
- **Actions**: sea-glass `#356C6C` with white text, one solid button per screen; other actions are outlined or text
  buttons. Selection (navigation pill, selected chips) uses the pale selection tint `#DFEDEB` with sea-glass on it.
- **Night**: a companion dark scheme designed on its own terms, not an inversion: deep blue-green slate surfaces
  (`#111718` up to `#2A3435`), light sea-glass `#8CCBC2`, muted error and warning containers. Card art stays the
  brightest thing on screen. It follows the system setting.
- **Camera**: the camera area keeps its own dark roles in both themes, since it always shows a photo.
- **Type**: Schibsted Grotesk throughout, in `sp`, so it follows the system font size. Headings use weight 650 with
  tight tracking, body text is 15 sp, and nothing is smaller than 12 sp. The study's 360 px canvas and 12 px
  captions are reference geometry, not production sizes.
- **Collector numbers stay the strongest type** (from ADR 0010): `006/165` at 64 sp bold on scan, review and detail,
  the total muted and lighter, tabular figures. Prices use proportional figures, since Schibsted's tabular set also
  widens `.` and `,`.
- **Owned and missing**: owned slots are **solid** (sea-glass, white number), missing slots are **hollow** (an
  outline dark enough for 3:1, number in secondary text). Shape carries the meaning, not colour alone; every slot
  also says "owned" or "missing" to TalkBack. This follows the council correction in the study. Energy colours no
  longer fill checklist slots, and #97 dropped them from the collection screens altogether: the card art already
  shows the type, and a second colour code next to solid/hollow would blur the owned/missing signal.
- **Shapes**: corners 5 dp (slots), 7 dp (chips, card images), 10 dp (buttons, fields), 14 dp (featured cover),
  22 dp (sheets). **Spacing** in steps of 2, 4, 8, 12, 16, 24 and 32 dp, a 20 dp screen gutter, 48 dp touch targets.
- **Icons**: one outline set on a 24 dp grid, 1.7 stroke, round caps. No filled or third-party icon sets.
- **Brand**: the wordmark is the lower-case app name, "foilark" since the rename in #106 (it was "lumifoil" when
  this ADR was written), next to the Foilark mark. Since 2026-11-19 that mark is a trading card crossed by a curved
  foil sweep, filled in sea-glass; it replaced the faceted prism and is also the launcher icon (porcelain card on
  sea-glass). Masters and rules: `design/logo/`. No Poké Ball, no card back.
- **Foil**: one still, thin horizontal band of four pale stops, only on the **featured set cover**. No gradients,
  shimmer or animation on buttons, chips, bars or backgrounds. Amended by ADR 0015: the card viewer may draw a
  simulated, tilt-driven foil light over the official art of a print the user owns as Holo or Reverse Holo.
- **Focus and states**: a 2 dp focus ring in its own blue, separate from sea-glass, so focus never looks like
  selection. Disabled controls use Material's dimmed roles. Errors and warnings show text in a tinted box and are
  announced; colour is never the only signal.

### Header shortcut: scan, not manual add

The header shortcut opens **scanning** and is labelled with the scan icon and the word "Scan". It is never a bare
plus. Why:

- Scanning is how cards get into the app; the study's plus also opened the scanner.
- Manual add needs a chosen card first, so it belongs on the card detail and search screens, not in a header.
- A plus next to "New collection" could mean three different things. A word cannot.

The existing "New" button on the Collections home stays (spoken as "New collection"); it creates a collection, not a
card.

### Navigation

The four destinations, their order (Scan, Collections, Search, Settings), the start screen and Back behaviour stay
as they are. The study's order puts Collections first; changing the order or start screen is a behaviour change and
is left out.

## Implementation status (2026-11-18)

- Done in #96: colour roles for both schemes, type, shapes, spacing, icons, wordmark and mark, app bars, navigation
  bar, buttons, chips, focus ring, notices, rows, completion bar, count badge, the foil cover component, and the
  scan shortcut on the Collections home. A debug-only gallery (Settings → Design system gallery) shows every piece.
  A unit test checks the contrast of the main role pairs in both schemes.
- Not done yet: the screens themselves still use their Index layouts on the new roles. #97 (collections, sets,
  featured cover), #98 (scanner and review), #99 (card detail, search, prices) and #100 (settings and supporting
  flows) adapt them. #101 validates the whole app on devices, with TalkBack.

## Alternatives considered

- **Afterglow**: a dark gallery with chartreuse actions. Strong at night, but needs a separate light design for
  daylight use.
- **Archive**: warm paper and serif headings. Most tactile, but serif type limits small labels.
- **Keep Index**: the blue palette no longer fits the Lumifoil name and its foil idea.

## Amendment — Sunprint for Android (2026-12-14, #264)

Fabian selected [Sunprint](../../design/mockups/sunprint/index.html) after comparing three studies. The key
task is to check the exact print and its value. This amendment supersedes the visual rules above where they
differ. The study's holdings, prices, scans and Pro data are illustrative only.

- Paper `#FFFCF8` and ink `#281E29` by day, plum `#241E28` and light ink `#FFF5EE` at night. Use coral for
  the in-app mark and tab underline, deeper contrast for small text and progress. Keep Schibsted Grotesk,
  48 dp touch targets, system font scaling, the separate focus ring and solid/hollow checklist slots.
- Collection opens first. Keep the total and fan of owned cards above a Collections tab. Lead with the
  user’s binders, including empty ones, followed by owned sets with the featured set first. Each row opens
  the corresponding detail. Align binder values with set values and show price coverage for partial totals.
  The plus button creates a binder.
- Owned and Saved keep individual prints one tap away, sortable by value, name, number and newest.
  The total counts each copy in the preferred currency, regardless of how many binders include it.
- The binder button and the total open Sets and binders, including the existing collection manager,
  wishlist and recaps. The bottom bar holds Collection, Scan and Search. Appearance and Settings are in
  the Collection and Search headers. The search results use the same print rows as the collection.
- Scan opens full screen for continuous batches (#271). Keep the 63:88 guide clear of text and
  controls. The target binder sits above the camera, with status and Pause below it. A paper
  panel keeps the session count, value, global Review queue and latest decision in reach.
  In landscape the panel moves beside the camera. Tap the count for the session breakdown,
  recent decisions and receipt. Keep the collector number alongside the name in the result.
- Open a card from either list to browse its prints in the displayed order. Swiping replaces the current
  detail so Back returns to the list. A confirmed scan can also open a card and return to Scan. The
  detail backdrop reuses the decoded image on Android 12 and later. Earlier versions and missing images
  use a tinted surface. Keep the viewer, own photos, wishlist eligibility and copy workflow.
- Put the card name and number on the rounded sheet above the market quote. Market selection stays
  local to the card. The source sheet and expandable details preserve price dates, printing, condition
  caveats, mixed-language labels and offer links. Keep Add and the alert bell within reach at the bottom.
- Free accounts get a seven-day interactive chart on each card and weekly percentage changes on lists.
  With Pro, include a selector for 7, 30, 90, 180 or 365 days. The chart follows
  the displayed market and printing.
  The bell opens alert management for Pro and explains availability otherwise. The app ships without
  the study's sample cards or prices.

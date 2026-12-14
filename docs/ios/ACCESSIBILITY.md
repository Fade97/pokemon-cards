# iOS accessibility (task d3)

What the SwiftUI app does for VoiceOver, Dynamic Type, keyboard focus and the display settings, how it maps to the
Android app (`ui/`, #101, #120, #121, #168), and how to check it. Source: `ios/Foilark/Features`, `ios/Foilark/DesignSystem`.

## How it is checked

| Check | Where | Runs |
|---|---|---|
| Demo flow at AX5 (`UICTContentSizeCategoryAccessibilityXXXL`), screenshots `…-ax5-NN-…` | `FoilarkUIAccessibilityTests` in `ios/FoilarkUITests/FoilarkUITests.swift` | CI job `ui`, iPhone and iPad, artifact `ui-flow` |
| `performAccessibilityAudit(for: .all)` after every screenshot of that flow (contrast, hit region, element description, Dynamic Type, clipped text, traits) | same | same; findings in the log and in `audit-*-summary.txt` in the artifact |
| Default-size flow, dark, and no-Pro Collections | `FoilarkUIFlowTests` | CI job `ui` |

Failing audit types: element description, hit region, traits, element detection (an issue not in `exclusions` fails the
test). Contrast, clipped text and Dynamic Type are logged and attached but do not fail, see "Audit" below.

## VoiceOver

| Android | iOS |
|---|---|
| `contentDescription`, `clearAndSetSemantics` on rows (collector number, name, set, language, price, owned) | One element per row with the same summary: `accessibilityElement(children: .ignore)` + `accessibilityLabel(...)` from the shared label helpers (`SearchLabels.spoken`, `CollectionsHome.setDescription`, `SetDetailLabels.slotDescription`, `CollectorNumber`) |
| `heading()` | `.accessibilityAddTraits(.isHeader)` (`SectionHeader`, `AppBarTitle`, `SheetTitle`) |
| `selectable(role = Tab/RadioButton)`, `toggleable(role = Switch/Checkbox)` | `.isSelected`, `.isToggle` with `a11y_switch_on/off` values |
| `progressBarRangeInfo` | `CompletionBar` value in percent, on a 48 pt tall element over the 3 pt bar (the audit flagged the bar's hit area, task d5b) |
| `customActions` on the card viewer (zoom, pan) | `accessibilityAction` in `ViewerAccessibility`, escape gesture closes the viewer |
| `liveRegion = Polite` (scan reading and latest row, search count, review undo, copy sheet note, set detail, share) | `AccessibilityNotification.Announcement` (SwiftUI has no live regions). Scan: `ScanAnnouncements` — added, saved for review, wanted, valuable (said in words, #168), taken back, save failed |
| Chart summary | `accessibilityChartDescriptor` on the price history |
| Decorative images (`contentDescription = null`) | `PearlIconView`, `CardImage` and decorative `Image(decorative:)` are hidden |

## Dynamic Type

Every Pearl text style scales with its iOS text style (`PearlTextModifier`). At the accessibility sizes
(`dynamicTypeSize.isAccessibilitySize`):

- `DataRow`, the Review header and copy rows stack instead of sitting side by side; chips and sheet choices wrap (`FlowLayout`).
- Collector numbers (`006/165`) shrink to fit (down to 40 %) instead of ending in an ellipsis.
- Search rows, Review candidates, viewer title and app bar titles show the whole text instead of one or two lines.
- The card detail art keeps a minimum height (240 pt) when the text alone fills the screen.
- The set grid's cells grow with the text (up to 2.2×), so numbers stay legible and the grid does not turn into tiny squares.
- Sheets scroll (`SheetScroll`); the copy sheet's grade field takes the line.

- The bottom bar and the iPad sidebar rows grow up to the largest regular size (`xxxLarge`, `NavigationLabelSizing.cap`)
  and stay there at the accessibility sizes, as the system tab bar does; a long press shows the icon and the whole label in
  the large content viewer (`accessibilityShowsLargeContentViewer`, task d5b). Up to `xxxLarge` the bar scales as Android's
  does, its label shrinking to fit down to 12 pt; the sidebar label shrinks to fit (75 %) instead of ending in "…".

## Keyboard and focus (iPad with hardware keyboard)

- Focus order follows the layout: app bar first, content, bottom bar (Android #120). The bar is a container that comes first in the scaffolds' `VStack`.
- `focusRing(shape, gap:)` draws Pearl's 2 pt ring. It must be applied **inside the button's label** (the button's own focus is
  not visible outside it); the system focus effect is switched off wherever the ring is used.
- Review's footer draws its buttons first at the accessibility sizes (so the summary is the part that scrolls), but
  VoiceOver reads it in the default order: what Confirm saves, "Edit copy", the target, then the buttons
  (`accessibilitySortPriority`, task d5b).
- Escape closes sheets (`escapeDismisses()`, a hidden `keyboardShortcut(.cancelAction)` button in the sheet content) and the card viewer
  (`onKeyPress`).

## Display settings

| Setting | Behaviour |
|---|---|
| Reduce Motion | `pearlAnimation` / `withPearlAnimation` snap; viewer zoom, page turn and slide-away snap; reveal halo and focus cue omitted; the foil light stays still; scroll jumps do not animate |
| Reduce Transparency | Camera scrims (`cameraScrim`) and the viewer bar gradient become opaque |
| Increase Contrast | Quiet roles (`outline`, `outlineVariant`, `onSurfaceVariant`, `missingSlotOutline`) move toward the text colour (`Pearl.role(contrastBlend:)`) |
| Bold Text | Pearl text is one step heavier (+150 on the wght axis, `PearlTextStyle.boldTextStep`), also the strong runs of Review's "151, German" line, the set slot titles and the collector number |

## Audit

Results of `performAccessibilityAudit(for: .all)` at AX5 on an iPhone simulator (counts of issues per screen; the first
run is the app as it was, the last the app with this task):

| Screen | Before | After |
|---|---|---|
| Scan | audit timed out | contrast 1 (camera picture, no element) |
| Review | contrast 3, no description 1 | contrast 2 |
| Collections | no description 1 (amount), contrast 1 | contrast 1 |
| Collections, sets | contrast 3 | contrast 2 |
| Set | not reached (flow failed) | contrast 1, Dynamic Type 8 (slot numbers) |
| Card | not reached | contrast 3 |
| Viewer | not reached | contrast 1 |
| Copy sheet | not reached | none |
| Search | contrast 3, clipped 2 | contrast 3, clipped 1 |
| Settings, Languages | contrast 1 each | contrast 1 each |
| Licenses | contrast 2 | contrast 2 |

Not just numbers: before, the AX5 flow did not get past Scan on an iPhone (the camera area squeezed the buttons and the tray
off the screen), the Collections header wrapped "Scan" to "Sc / an", Review's footer covered the form and its buttons
broke by letters, Languages' "Remove" broke to "Remov / e". All of that is fixed; the screenshots of the run are the proof
(`…-ax5-NN-…` in artifact `ui-flow`).

What remains, and why it does not fail the test:

| Finding | Why it stays |
|---|---|
| contrast on "Collections", "Search", "Settings" (tab bar), "Collecti…" clipped (iPad sidebar) | the app shell (`App/AppNavigationBar`, owned by the platform task): labels shrink to one line by design. Pearl colours are 12:1 there (`DesignSystemTests`); the audit measures the selected pill behind the icon |
| contrast on text over the camera or card art, placeholders ("025") | the audit samples the pixels behind the text; the scrim is 75 % black and the Pearl pairs are ≥ 4.5:1 (`DesignSystemTests`). Reduce Transparency makes the scrim opaque |
| Dynamic Type 8 on the set slots | the compact slot's number is a fixed share of its tile on purpose (Android `minimumNumberSize`, #250); at AX sizes the tiles grow with the text |
| clipped "Name, set or number" on Search | the field's placeholder at AX5 shrinks to fit (50 %); legible on the screenshot |
| audit timeouts ("failed to complete in time") on Scan and Licenses | the camera picture and the long licence text; the screen is shot and reviewed by eye |

Exclusions in the test (`exclusions`): a bare currency amount flagged "not human-readable", and "Potentially inaccessible
text" found by the audit's text recognition on the iPad.

### Contrast findings checked pixel by pixel (task d5b)

Every contrast finding of run 49194276473 (`audit-*-summary.txt`, artifact `ui-flow`) was cropped out of its screenshot at
the element's frame and measured (darkest glyph colour against the dominant background, WCAG ratio). None is a Pearl pair
below 4.5:1 at rest; nothing in the tokens changed.

| Finding | Measured | Verdict |
|---|---|---|
| Tab labels "Collections", "Search", "Settings" | ink #26353C / sea-glass #475E62 on #FAFBFC: 12.2:1 / 6.7:1 | false positive (the audit samples the pill and icon); the labels now stop growing at `xxxLarge` |
| "Sets", "Binders", "Wishlist" (view switch), "3 sets", "All cards, 13 copies", "€146.60" | frames under the tab bar, off screen or at another scroll position than the shot (card art, bar pixels) | false positive: the element is clipped by the scroll view or not on screen when audited. The tokens there: onSurface 12:1, primary on surfaceContainer 5.3:1, onSurfaceVariant on surfaceContainer 4.9:1 |
| "12 of 13 copies priced in EUR…", "1 copy in your collection", licence text | onSurfaceVariant #5E6A72 on #FAFBFC: 5.4:1 | false positive |
| "151, German" on Review | the line under the footer's scroll fade (#221) | by design: the fade marks more content; the line is at full contrast once scrolled up |
| "006" (card detail), "025" (search rows) | the card image's label over the card art | false positive: no text is drawn, the art is the image |
| "Live · on device", the viewer title | grey on the 75 % camera / viewer scrim: 5.6:1 / 5.2:1 | pass |

## Open items

- None from task d3's list. The iPad hang is fixed (below); the tab bar and sidebar labels use the large content viewer.

## The iPad Collections hang (task d5b)

What happened: on an iPad at AX5, once the accessibility audit (or VoiceOver, or XCUITest's scroll to an element) had
scrolled Collections next to the featured set, the main thread stayed at 100 % for minutes and XCUITest gave up
("main thread busy for 30 s"). Without the audit the same flow passed.

Cause, from `sample` of the app during the hang (CI probe, run 49206449168): every frame ran a SwiftUI transaction in
which the `LazyVStack` re-measured its height estimates (`LazyStack.measureEstimates`, `LazyHVStack.lengthAndSpacing`)
and the scroll view moved its offset to keep the visible rows in place (`ScrollViewAdjustedState.adjustOffsetIfNeeded`).
At AX5 the featured set card is many times taller than a set row, so the estimate for the rows not laid out changed with
every set of rows realised, the offset moved, other rows were realised, and the loop never settled.

Fix: Collections lays its rows out in a plain `VStack` (a collection has tens of sets, not thousands), and the view switch
pinned under the bar is an overlay instead of a lazy pinned section header (`PinnedCollectionsSwitch`). The pin flag lives
in an observable box (`CollectionsSwitchPin`, with 8 pt hysteresis) that only the switch and the bar read, and
`PearlScrollView` reports "scrolled" through `onGeometryChange` once per change instead of a preference on every pass.

Test: `FoilarkUICollectionsTimingTests` (CI job `ui`, iPhone and iPad) runs the audit on Collections at AX5 (landscape,
portrait) and at the default size, then taps the featured set; opening it must take under 30 s (3 to 4 s on CI, before
the fix it never finished). The AX5 flow walks set → card → viewer → copy sheet on the iPad again.

Since the sidebar rows stop growing at `xxxLarge`, the audit reports "Dynamic Type font sizes are partially unsupported"
on them (informational, like the system tab bar); the large content viewer shows the label.

# iOS accessibility (task d3)

What the SwiftUI app does for VoiceOver, Dynamic Type, keyboard focus and the display settings, how it maps to the
Android app (`ui/`, #101, #120, #121, #168), and how to check it. Source: `ios/Foilark/Features`, `ios/Foilark/DesignSystem`.

## How it is checked

| Check | Where | Runs |
|---|---|---|
| Demo flow at AX5 (`UICTContentSizeCategoryAccessibilityXXXL`), screenshots `…-ax5-NN-…` | `FoilarkUIAccessibilityTests` in `ios/FoilarkUITests/FoilarkUITests.swift` | CI job `ui`, iPhone and iPad, artifact `ui-flow` |
| `performAccessibilityAudit(for: .all)` after every screenshot of that flow (contrast, hit region, element description, Dynamic Type, clipped text, traits) | same | same; findings in the log and in `audit-*-summary.txt` in the artifact |
| Default-size flow, dark, and no-Pro Collections | `FoilarkUIFlowTests` | CI job `ui` |

The audit is `strict` in the test class: an issue not listed in `exclusions` fails the test.

## VoiceOver

| Android | iOS |
|---|---|
| `contentDescription`, `clearAndSetSemantics` on rows (collector number, name, set, language, price, owned) | One element per row with the same summary: `accessibilityElement(children: .ignore)` + `accessibilityLabel(...)` from the shared label helpers (`SearchLabels.spoken`, `CollectionsHome.setDescription`, `SetDetailLabels.slotDescription`, `CollectorNumber`) |
| `heading()` | `.accessibilityAddTraits(.isHeader)` (`SectionHeader`, `AppBarTitle`, `SheetTitle`) |
| `selectable(role = Tab/RadioButton)`, `toggleable(role = Switch/Checkbox)` | `.isSelected`, `.isToggle` with `a11y_switch_on/off` values |
| `progressBarRangeInfo` | `CompletionBar` value in percent |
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

Not changed on purpose: the bottom tab bar's labels shrink to 12 pt on one line (`AppNavigationBar`, owned by the app shell;
the system tab bar caps its labels the same way).

## Keyboard and focus (iPad with hardware keyboard)

- Focus order follows the layout: app bar first, content, bottom bar (Android #120). The bar is a container that comes first in the scaffolds' `VStack`.
- `focusRing(shape, gap:)` draws Pearl's 2 pt ring. It must be applied **inside the button's label** (the button's own focus is
  not visible outside it); the system focus effect is switched off wherever the ring is used.
- Escape closes sheets (`escapeDismisses()`, a hidden `keyboardShortcut(.cancelAction)` button in the sheet content) and the card viewer
  (`onKeyPress`).

## Display settings

| Setting | Behaviour |
|---|---|
| Reduce Motion | `pearlAnimation` / `withPearlAnimation` snap; viewer zoom, page turn and slide-away snap; reveal halo and focus cue omitted; the foil light stays still; scroll jumps do not animate |
| Reduce Transparency | Camera scrims (`cameraScrim`) and the viewer bar gradient become opaque |
| Increase Contrast | Quiet roles (`outline`, `outlineVariant`, `onSurfaceVariant`, `missingSlotOutline`) move toward the text colour (`Pearl.role(contrastBlend:)`) |
| Bold Text | Pearl text is one step heavier (+150 on the wght axis, `PearlTextStyle.boldTextStep`) |

## Audit exclusions

None yet beyond what the audit does not see; see the results section of the task report.

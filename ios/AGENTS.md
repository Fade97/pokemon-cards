# Agent rules for ios/

Context: repo Fade97/pokemon-cards = Foilark, a Pokémon TCG card scanner. The Android app (Kotlin/Compose, ~28k lines,
`android/app/src/main/java/de/fabianduerkop/cardindex/`) is the reference. We are building the native SwiftUI iOS app in
`ios/` to **full feature and visual parity** with it. Read first: `docs/ios/BUILD-PLAN.md`, `docs/adr/0017-native-swiftui-ios.md`,
`ios/README.md`, `docs/DESIGN.md`, and the Android files named in your task.

Layout and ownership (never edit outside your task's own paths; if you must, stop and say why in your reply):
- `ios/Packages/FoilarkCore/` pure Swift, Foundation only, MUST build and test on Linux (no UIKit/SwiftUI/CoreGraphics/Accelerate
  without `#if canImport`). One library target `FoilarkCore`, subfolders per area. `Package.swift` is owned by task a1 only.
- `ios/Packages/FoilarkVision/` (LiteRT 2.4.1 embedder), `ios/Packages/FoilarkCV/` (OpenCV 5.1.0 shim) exist already.
- `ios/Foilark/` app target: `App/`, `DesignSystem/`, `Features/<Feature>/`, `Platform/<Area>/`, `Resources/`.
- `ios/project.yml` (XcodeGen) generates the project; `.xcodeproj` is not committed.

Porting rules:
- Mirror the Android behaviour exactly: same rules, thresholds, texts (English strings from
  `android/app/src/main/res/values/strings.xml`, put them in `ios/Foilark/Resources/Localizable.xcstrings` keyed by the
  Android string name — create the file if missing, add only your keys), same data formats (pack format `docs/packs.md`,
  backend API `backend/src`, backup JSON/CSV).
- Keep Swift type names close to the Kotlin ones so later agents can find the counterpart.
- Port the Android unit tests for everything you port (`android/app/src/test/...`) to XCTest. Swift 6 language mode,
  strict concurrency clean.
- Visual parity: follow the Pearl direction (ADR 0014) and the Android screenshots in `design/screenshots/pearl-101/`
  (light + dark). iOS idioms are fine where Android uses platform widgets (sheets, nav bars, haptics), but colours,
  type scale, spacing, copy and layout follow Android.

Verification and delivery:
- FoilarkCore: `cd ios/Packages/FoilarkCore && swift test` (Linux toolchain on Vulcan: `zsh -lc` puts Swift 6.1.3 on PATH;
  run heavy commands with `nice -n 10`). On Windows there is no Swift: rely on the CI `core` job.
- App/packages: only GitHub Actions macOS can build (`.github/workflows/ios.yml`, jobs core/app/vision; `ios-cv.yml`).
  Push and check `gh run list --branch <your branch>` / `gh run view <id> --log-failed`; iterate until green.
  At most ~5 macOS jobs run at once for the whole repo; don't re-push in tight loops.
- Start: `git status` must be clean (if not, stop and report, never discard). Then
  `git fetch origin && git checkout -B <your task branch> origin/feat/foilark-ios-app`.
- Commit on that branch and push. On Fabian-PC, pushing workflow files needs:
  `git -c credential.helper= -c "credential.helper=!gh auth git-credential" push -u origin <branch>` (works for all pushes).
- Before your final push: `git fetch origin && git merge origin/feat/foilark-ios-app` into your branch (other tasks land
  there while you work), resolve conflicts, and make CI green on that merged state. Never declare a top-level type whose
  name already exists elsewhere in the app target (`grep -rn "struct <Name>\b\|class <Name>\b\|enum <Name>\b" ios/`).
- No PR, no merge into the feature branch, no force-push to shared branches, no secrets in code or logs.
- Final reply: branch, head SHA, CI run URL + job results (or `swift test` summary), what was ported (Android file →
  Swift file), tests ported/added, deviations from Android with reason, open items, one-line result.

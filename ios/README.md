# Foilark for iOS

Native SwiftUI app, iOS 17+, iPhone and iPad. Decision: [ADR 0017](../docs/adr/0017-native-swiftui-ios.md), plan:
[docs/ios/BUILD-PLAN.md](../docs/ios/BUILD-PLAN.md). Bundle id `de.fabianduerkop.foilark`, version 0.1.0.

## Building

There is no Mac in this project. **The app is built by GitHub Actions** (`.github/workflows/ios.yml`, path-filtered
on `ios/**`); push a branch and read the run.

| Job | Runner | Does |
|---|---|---|
| `core` | `ubuntu-latest`, `swift:6.1` container | `swift test` in `Packages/FoilarkCore` |
| `app` | `macos-26`, newest installed Xcode | `xcodegen`, build and run `FoilarkTests` on an iPhone and an iPad simulator, code signing off; uploads the `.xcresult` on failure |

The `.xcodeproj` is **generated** from [`project.yml`](project.yml) by [XcodeGen](https://github.com/yonaskolb/XcodeGen)
and is not committed (nor is the generated `Foilark/Info.plist`). Never edit a `.pbxproj`; change `project.yml`.
On a Mac, `brew install xcodegen && cd ios && xcodegen` produces the same project.

The pure Swift core also builds on Linux or Windows-with-a-toolchain without a Mac:

```sh
cd ios/Packages/FoilarkCore && swift test
```

### Versions and signing

- Marketing version `0.1.0` (`MARKETING_VERSION` in `project.yml`, mirrored by `FoilarkCore.version`; a unit test
  checks they match).
- Build number is `CURRENT_PROJECT_VERSION` (default 1). CI passes the run number on the `xcodebuild` command line.
- Swift 6 language mode with strict concurrency.
- Signing is manual and off: `DEVELOPMENT_TEAM` is empty. The release job (plan task 0.4) injects team, profile and
  identity; CI builds use `CODE_SIGNING_ALLOWED=NO`.

## Layout

```
project.yml                 XcodeGen spec (app, unit tests, UI tests, local package)
Foilark/                    App target (SwiftUI)
  App/                      entry point, navigation, later AppContainer
  DesignSystem/             Pearl tokens (ported from android .../ui/theme/Color.kt), later Schibsted Grotesk, components
  Features/                 (later) Scan, Review, Collections, CardDetail, Search, Settings, Packs
  Platform/                 (later) Camera (AVFoundation), Persistence (GRDB), Network (URLSession), Background
  Resources/                Assets.xcassets (AppIcon from design/logo), PrivacyInfo.xcprivacy, later Localizable
Packages/
  FoilarkCore/              pure Swift, Foundation only, builds and tests on Linux
  FoilarkVision/            (later) LiteRT, OpenCV, Vision OCR; iOS/macOS only
FoilarkTests/               simulator unit tests, later parity tests and golden fixtures
FoilarkUITests/             UI tests, later the screenshot flow
scripts/asc/                (later) App Store Connect API helpers
scripts/ci/                 (later) keychain import, profile fetch, upload
```

Folders marked "later" do not exist yet.

## App icon

`Foilark/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` is `design/logo/foilark-app-icon.svg`
rendered at 1024 × 1024: square, opaque, no rounded corners (iOS applies the mask). Re-render with
`magick -background none -density 384 design/logo/foilark-app-icon.svg -resize 1024x1024 -background "#356C6C" -alpha remove -alpha off PNG24:AppIcon-1024.png`.

## Privacy

`PrivacyInfo.xcprivacy`: no tracking, no collected data. It grows with the required-reason APIs the app actually uses.
The camera description states that images stay on the device.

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
- Signing is manual and off: `DEVELOPMENT_TEAM` is empty. The release workflow (below) injects team, profile and
  identity; CI builds use `CODE_SIGNING_ALLOWED=NO`.

## Release

TestFlight builds come from `.github/workflows/ios-release.yml` on a `macos-26` runner with Xcode 26.6. Nothing is
signed or uploaded from a laptop.

### Cutting a TestFlight build

Either of:

- **Tag** `ios-vX.Y.Z` and push it. `X.Y.Z` has to equal `MARKETING_VERSION` in `project.yml`, or the run stops
  before it builds. Bump the version (and `FoilarkCore.version`) in a normal commit first.
  `git tag ios-v0.1.0 && git push origin ios-v0.1.0`
- **Manual run**: Actions, "iOS release", "Run workflow", on `main` or `feat/foilark-ios-app`, or
  `gh workflow run ios-release.yml --ref main`. Inputs: `upload` (off means archive, export and signing only, as a
  dry run) and `upload_tool` (`altool`, the default, or `xcodebuild`). Manual runs only work once the workflow file is
  on the default branch.

Other branches can't run it, because the `app-store` environment refuses them.

What the run does (scripts in [`scripts/ci/`](scripts/ci)):

1. `release-info.mjs` looks up the app record and the builds already uploaded. The build number
   (`CURRENT_PROJECT_VERSION`) is the larger of `GITHUB_RUN_NUMBER` and the highest uploaded build + 1, so it always
   goes up.
2. `keychain.sh create|import`: a temporary keychain with a random password, unlocked, first in the search list,
   partition list set for codesign. The distribution `.p12` goes into it.
3. `profile.sh install`: `asc/profile.mjs --download` makes sure "Foilark App Store" exists and is valid, then installs
   it as `~/Library/MobileDevice/Provisioning Profiles/<UUID>.mobileprovision`.
4. `xcodebuild archive` (Release, `generic/platform=iOS`, `CODE_SIGN_STYLE=Manual`, `CODE_SIGN_IDENTITY="Apple
   Distribution"`, `FOILARK_PROFILE_SPECIFIER="Foilark App Store"`, team from the secret). Only the app target maps
   that to `PROVISIONING_PROFILE_SPECIFIER`; package targets such as GRDB's resource bundle reject a profile.
5. `export.sh`: `-exportArchive` with a generated `ExportOptions.plist` (`app-store-connect`, manual signing, profile
   mapping, `uploadSymbols`).
6. `upload.sh`: writes the API key to `~/.appstoreconnect/private_keys/AuthKey_<id>.p8` and runs
   `xcrun altool --upload-package` (Xcode 26.6 still ships altool with the upload verbs, and `--upload-package` is
   the variant that isn't deprecated). The fallback is `xcodebuild -exportArchive` with `destination=upload`, using the
   same key. Each run uploads one build. The build then shows up in TestFlight as "Processing" and goes to the
   internal group "Team" (`asc/testflight.mjs`).
7. `if: always()`: the key file, the profile and the keychain are deleted. The `.ipa` and the archive's dSYMs are
   kept as artifacts for 7 days, plus the archive and export logs if the run failed.

If the App Store Connect app record doesn't exist yet, the upload step fails with "No App Store Connect app record".
Create the record once in the web UI (see [`scripts/asc/README.md`](scripts/asc/README.md)) and run the workflow again.

### Secrets

All six live in the GitHub environment **`app-store`**. It deploys only from `main`, `feat/foilark-ios-app` and
tags `ios-v*`.

| Secret | What |
|---|---|
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | Team ASC API key (Admin): profile, build lookup, upload |
| `APPLE_TEAM_ID` | Team id (`DEVELOPMENT_TEAM`, export `teamID`) |
| `IOS_DIST_P12`, `IOS_DIST_P12_PASSWORD` | Apple Distribution certificate + private key, base64 `.p12` (legacy 3DES/SHA1 encryption) |

Vault `secret/services/apple` holds the originals. The workflow passes each secret only to the steps that need it,
never prints one, and the keychain password is random and masked.

### Rotating

- **Distribution certificate** (expires yearly, see `app.json`): follow "Rotating the certificate" in
  [`scripts/asc/README.md`](scripts/asc/README.md). That covers `cert.mjs --rotate`, `profile.mjs`, pushing the new
  `IOS_DIST_P12` / `IOS_DIST_P12_PASSWORD` with `gh secret set --env app-store`, and revoking the old certificate
  after a release goes through. You don't touch the profile in CI: each run fetches it fresh.
- **ASC API key**: create a new key in ASC (Users and Access, Integrations), update Vault, then
  `gh secret set ASC_KEY_ID|ASC_ISSUER_ID|ASC_KEY_P8 --env app-store` (value on stdin) and revoke the old key.
- **Team id** doesn't change.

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
  FoilarkVision/            LiteRT 2.4.1 embedder (CPU + Metal), later corner model + Vision OCR; iOS only, CI job `vision`
  FoilarkCV/                OpenCV 5.1.0 (slim static xcframework): card quad detection, rectify, cubic resize; workflow ios-cv.yml
FoilarkTests/               simulator unit tests, later parity tests and golden fixtures
FoilarkUITests/             UI tests, later the screenshot flow
scripts/asc/                App Store Connect API helpers (bundle id, cert, profile, TestFlight)
scripts/ci/                 release: keychain, profile, export, upload; parity fixture fetch
```

Folders marked "later" do not exist yet.

## App icon

`Foilark/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` is `design/logo/foilark-app-icon.svg`
rendered at 1024 × 1024: square, opaque, no rounded corners (iOS applies the mask). Re-render with
`magick -background none -density 384 design/logo/foilark-app-icon.svg -resize 1024x1024 -background "#356C6C" -alpha remove -alpha off PNG24:AppIcon-1024.png`.

## Privacy

`PrivacyInfo.xcprivacy`: no tracking, no collected data. It grows with the required-reason APIs the app actually uses.
The camera description states that images stay on the device.

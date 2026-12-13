# FoilarkCV

FoilarkCV is the iOS 17+ Swift package for classic card detection, perspective rectification, and
bicubic resize. It uses OpenCV 5.1.0, the same version as Android. The static XCFramework is built
from the official tag at `e4f78fbcf1a773fbed69e14500e8b734963eb585`. The upstream fat framework has
only one arm64 slice. The source build supplies distinct slices for arm64 devices and arm64/x86_64
simulators and includes `core`, `imgproc`, `geometry`, and `flann`. OpenCV 5.1 puts contour geometry
and perspective-matrix calculation in `geometry`, which depends on `flann`.

The [dependency prerelease](https://github.com/Fade97/pokemon-cards/releases/tag/deps-opencv-5.1.0)
contains `opencv2-5.1.0.xcframework.zip` with the upstream Apache-2.0 license and third-party notices. The
binary target pins the ZIP's SHA-256 in [Package.swift](Package.swift).

## Calling from Swift

Import `FoilarkCV` and pass top-down, 8-bit BGRA bytes. Pass the camera's stride when rows have
padding. The guide, if supplied, is an integral rectangle in full-frame pixel coordinates. It can
include the scan guide's search margin. Detection returns four portrait-ordered corners
(top-left, top-right, bottom-right, bottom-left) in the full frame. `detectCard` also returns
the classic detection score for the scan gate.

```swift
guard let quad = FoilarkCV.detectCardQuad(
    frame, width: width, height: height, bytesPerRow: stride, guideRect: searchRect
) else { return }

let crop = FoilarkCV.rectify(frame, width: width, height: height, bytesPerRow: stride, quad: quad)
```

`rectify` defaults to 252 × 352. Both pixel transforms return tightly packed BGRA with alpha 255.
For collector-number OCR, request a 630 × 880 rectification, crop the bottom-left strip
(`x: 0..<315, y: 796..<871`), then pass that strip to `resizeCubic` with double its width and height.
The scanner owns the outline gate, centered fallback, and number-strip crop.

`resizeArea` is OpenCV's `INTER_AREA` resize of the whole image or of an integral `region` (an OpenCV submatrix, as
Android's `submat`). FoilarkVision uses it for the embedder's 224 × 224 input and the learned corner detector's
192 × 256 guide-area input.

## Size

The ZIP is **21,648,262 bytes** (20.65 MiB). The unpacked XCFramework is **68,843,550 bytes**
(65.65 MiB), including headers and all three architecture slices.

| Target | Stripped static archive (bytes) | Linked app-size estimate (bytes) |
| --- | ---: | ---: |
| iOS device arm64 | 15,567,400 | +3,413,696 |
| iOS simulator arm64 | 15,887,616 | +3,522,560 |
| iOS simulator x86_64 | 27,953,992 | +11,209,096 |

The estimate is the difference between two minimal executable sizes. The OpenCV host links the
shim and calls all three operations. Both hosts use release optimization, symbol stripping, and
dead-code stripping. The device result is about **3.26 MiB** of additional executable size before
IPA compression. The simulator slices serve development and testing.
[Packaging run and measurements](https://github.com/Fade97/pokemon-cards/actions/runs/49099198616)

## Parity

The detector follows Android's 640 px working image, eight edge maps, contour scoring,
outer-outline preference, side fitting, and Lab gradient snap. Like Android, the shim applies
`INTER_AREA` with `BORDER_REPLICATE` when rectifying and `INTER_CUBIC` when enlarging the number strip.
The shim converts to BGR first, so alpha has no effect on the CV operations.

ARM and x86 can select different OpenCV SIMD implementations. This iOS build disables optional
KleidiCV optimizations. Numerical rounding and near-tied
contour scores can change the winning quad or output pixels. Android and iOS pass a guide as an
OpenCV submatrix, so blur at the guide edge can use adjacent frame pixels. Python's array crop is
isolated for that operation, and its float32 intermediates can round differently. The synthetic
XCTest checks corner error and output dimensions. Real-photo fixtures are needed to measure
recognition parity across platforms.

Keep the slim OpenCV build for the first iOS release. Revisit Vision/vImage if the measured cost
becomes material, and compare corners, crop pixels, and recognition results on the shared fixtures
before switching.

## Rebuild and verify

The [iOS CV workflow](../../../.github/workflows/ios-cv.yml) uses Xcode 26.6 on `macos-26`.
Regular runs call `xcodebuild test` on an iPhone simulator. Start a manual run with
`build-opencv` enabled to build the dependency from the pinned source tag. The workflow compiles
the slices in parallel with OpenCV's iOS framework builder, assembles them with
`xcodebuild -create-xcframework`, and uploads the ZIP and size/checksum report. The release asset
is pinned by content. For a future
dependency update, publish the new archive and update both the URL and checksum in the manifest.

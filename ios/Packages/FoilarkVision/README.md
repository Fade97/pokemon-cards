# FoilarkVision

On-device recognition for the iOS app: the port of Android's `recognition/` package (plan task 2.3,
[BUILD-PLAN](../../../docs/ios/BUILD-PLAN.md)). Detection and pixel transforms come from [FoilarkCV](../FoilarkCV)
(OpenCV 5.1.0), the pure logic (index, kNN, 180° check, two-pass, outline gate, number rerank) from
[FoilarkCore](../FoilarkCore); this package adds the models (LiteRT), Apple Vision OCR and the engine around them.
iOS 17+, not linked into the app yet.

```swift
let packs = try LoadedPacks(model: InstalledModel(id: id, embedderFile: e, cornersFile: c), packs: contents)
let engine = try RecognitionEngine(packs: packs, numberReader: VisionNumberReader())
await engine.startMetalUpgrade()                       // optional: Metal compiles in the background, CPU meanwhile

// Photo (upright CGImage): classic detection on the whole image, OCR + rerank.
let result = try await engine.recognize(BGRAImage(cgImage: photo)!)
// Camera frame: copy the BGRA pixel buffer, detect inside the scan guide.
let frame = BGRAImage(pixelBuffer: pixelBuffer)!
let guide = ScanGuide.forFrame(width: frame.width, height: frame.height).searchArea
let (detection, scan) = try await engine.scan(frame, guide: guide, kind: engine.hasLearnedDetector ? .learned : .classic)
result.best.card; result.quad; result.flipped; result.reading; result.timings   // Android RecognitionResult
```

## Android → iOS

| Android (`recognition/`) | iOS | Notes |
|---|---|---|
| `RecognitionEngine.kt` | `RecognitionEngine.swift` | an `actor` on its own serial `DispatchSerialQueue` (synchronous CPU work and the OCR wait stay off the cooperative pool); same steps: detect → rectify 252×352 → embed crop + 180° crop → kNN + 180° check → number strip 630×880, `NUM_BOX`, 2× cubic → OCR → rerank; `identifyTwoPass`, `readNumber`, `detect(area:kind:)`, `Timings` (ms as `Double`), `RecognitionResult`, `ModelInfo` |
| `CardDetector.kt` (`detect`, `rectify`, `centerCropFallback`) | FoilarkCV `detectCard`/`rectify`, FoilarkCore `ScanGuide.centerCropFallback` | |
| `CornerDetector.kt` | `CornerDetector.swift` | guide area → 192×256 `INTER_AREA` (OpenCV) → RGB/255 → LiteRT CPU → corners × area + offset, score = mean peak; `passesGate` = score ≥ 0.10 and card-shaped (`detect_app`) |
| `Embedder.kt` | `Embedder.swift` | `embed(image:)` resizes with OpenCV `INTER_AREA` (bit-identical to Android/Python); the Swift area resize stays for `embed(rgbPixels:)` |
| `NumberReader.kt` (`NumberReader`, `TimedNumberReader`) | `NumberReader.swift` | same single-read/timeout/busy rules, 5 s timeout |
| `MlKitNumberReader.kt` | `VisionNumberReader.swift` | `VNRecognizeTextRequest`, `.accurate`, language correction off, `en-US`; of each line's top 3 candidates the first with a `number/total` pattern wins (Vision has no whitelist); CPU-only on the simulator |
| `CollectorNumberReading.kt` | `CollectorNumberReading.swift` (`parseCollectorNumber`, `numberKey`) + FoilarkCore `rerank` | parsing is not in FoilarkCore yet |
| `PackChecksums.kt` | FoilarkCore `PackChecksums` | the engine checks model SHA-256s when `InstalledModel` carries them |
| `data/packs/LoadedPacks` | `LoadedPacks` / `InstalledModel` | input only; download and storage are the pack store's job |

## Preprocessing (same as Android)

| Step | Android `Embedder.embed` | Here |
|---|---|---|
| Resize | OpenCV `INTER_AREA` to 224 × 224 (squash, no crop) | `Preprocess.resizeArea`, a port of OpenCV's area tables; within 1 of OpenCV on downscaling (checked against `cv2` for 367×512, 448×448, 300×420) |
| Channels | BGR crop → RGB | input is RGB bytes, 3 per pixel, no row padding |
| Scale | byte / 255, float32 NHWC `1×224×224×3` | same; ImageNet normalisation is inside the model |
| Output | L2-normalised in Float | same (`Embedder.normalized`) |
| GPU | used only if it agrees with the CPU on `probeImage()` (cosine ≥ 0.995) | same probe formula and threshold for Metal |

## Distribution: LiteRT 2.4.1, `CLiteRT` + `LiteRtMetalAccelerator`

What exists in December 2026:

| Option | State | Verdict |
|---|---|---|
| CocoaPods `TensorFlowLiteC` / `TensorFlowLiteCMetal` | last stable 2.17.0 (July 2024), last nightly June 2025; trunk is read-only | outdated, no new releases possible |
| `TensorFlowLiteC.xcframework.zip` on the LiteRT GitHub releases | current (2.4.x), static, classic Interpreter C API | **no Metal delegate** shipped ("Core ML and Metal delegate C libraries are not shipped") |
| `CLiteRT.xcframework.zip` + `LiteRtMetalAccelerator.xcframework.zip` on the LiteRT GitHub releases | current, what Google's own SPM package [LiteRT-Swift](https://github.com/google-ai-edge/LiteRT-Swift) uses; CompiledModel C API, CPU (XNNPACK) built in, Metal as a plugin | **chosen** |

So this package uses the LiteRT 2.x CompiledModel C API (`import CLiteRT`, the framework's own module map) for both
backends: one code path, CPU = the same XNNPACK kernels as Android's CPU interpreter, Metal = the counterpart of
Android's `CompiledModel` GPU path. We do not depend on Google's LiteRT-Swift wrapper; the C calls are in
`LiteRTRunner.swift` (≈ 200 lines).

The two zips are mirrored **unchanged** as assets of the prerelease
[`deps-litert-2.4.1`](https://github.com/Fade97/pokemon-cards/releases/tag/deps-litert-2.4.1) (with the Apache-2.0
license text and a notice), so builds do not depend on upstream assets. Their SHA-256 (= `swift package
compute-checksum`) equal the checksums in Google's LiteRT-Swift v2.4.1 manifest:

| Asset | SHA-256 |
|---|---|
| `CLiteRT.xcframework.zip` | `e75ec6718f308ee131186f00bcf40d88e9d95d8926f9d9f52fa6edc9d9f43c68` |
| `LiteRtMetalAccelerator.xcframework.zip` | `eb984375967dac4be077b5d0c008342d8ac987875af71a90d75829738b163ea9` |

**Bumping LiteRT:** download the new `CLiteRT` and `LiteRtMetalAccelerator` zips from the LiteRT release, compare
their SHA-256 with Google's LiteRT-Swift manifest of that version, `gh release create deps-litert-<v> --prerelease`
with the zips, `LICENSE-LiteRT.txt` and `NOTICE.md`, then change `liteRTVersion` and the two checksums in
`Package.swift` (the only place that names the version) and regenerate the reference (below).

## Binary size

Both frameworks are dynamic, arm64 only (device and Apple-silicon simulator slices; no x86_64 simulator).

| Framework | iOS device (arm64) | gzip -9 (≈ download) | Simulator (arm64) |
|---|---|---|---|
| `CLiteRT` | 8,145,264 B (7.8 MiB) | 2.8 MB | 8,149,464 B |
| `LiteRtMetalAccelerator` | 8,838,576 B (8.4 MiB) | 2.9 MB | 7,821,312 B |
| **Total** | **16.2 MiB installed** | **≈ 5.7 MB** | |

Metal is optional at runtime but linked by this package; dropping `LiteRtMetalAccelerator` from `Package.swift`
saves half (the embedder then reports the CPU fallback). The model itself is downloaded with the packs (9.3 MB).

## Measurements (GitHub Actions `macos-26`, Xcode 26.6, iPhone simulator, Debug; two runs)

Model `mnv3_256_prod_f16-0635d6230b38` (float16 weights), from the public catalog, SHA-256 verified.

| What | Result |
|---|---|
| Output | 256 floats, finite, L2 norm 1 ± 1e-4, dim = catalog `models.<id>.dim` = every pack's `dim` |
| Cosine vs Python `ai-edge-litert` 2.4.1 CPU, 224×224 synthetic input | **1.000000** |
| Cosine vs Python, 367×512 synthetic input (area resize vs. `cv2.INTER_AREA`) | **1.000000** |
| CPU, 1 thread | median 13.0–14.5 ms (min 8.5) |
| CPU, 2 threads | median 9.4–10.6 ms (min 6.4) |
| CPU, 4 threads | median **9.1–10.3 ms** (min 5.7); model load 23–120 ms |
| CPU, 4 threads incl. 367×512 resize | 136–160 ms: the Swift area resize is slow in a Debug (`-Onone`) build; in the app the crop comes resized from OpenCV (task 0.6/2.3) or this needs vImage/Release |
| Metal | the simulator **does** expose a Metal device ("Apple iOS simulator GPU", paravirtualised on the runner); LiteRT's Metal accelerator loaded, took every op and matched the CPU at cosine **0.99998**. Embedder init with Metal (CPU load + Metal compile + probe) **31 s** on the runner; Metal embed median **5.6 ms** (min 4.5, max 55) |

The simulator runs on the runner's Apple-silicon host, so CPU numbers are indicative only; real iPhone numbers come
from the Lab view (task 4.6).

## Tests

`xcodebuild test -scheme FoilarkVision -destination 'platform=iOS Simulator,name=iPhone 17'` (CI: `vision` job in
`.github/workflows/ios.yml`). The tests download `catalog.json` and the English pack's embedder from
`https://cards-api.fdu.gg/v1/packs/` (network needed), feed synthetic gradient+noise images (`SyntheticImage.swift`,
no card art) and compare with `Tests/FoilarkVisionTests/Resources/reference-embeddings.json`. When the catalog
switches to a new model, the cosine check is skipped with a log line until the reference is regenerated:

```sh
uv venv .venv && uv pip install -p .venv ai-edge-litert==2.4.1 opencv-python-headless numpy
.venv/Scripts/python -I scripts/make_reference.py <model.tflite> <model-id> Tests/FoilarkVisionTests/Resources/reference-embeddings.json
```

## Risks for real devices

- **Metal ≠ CPU numerics.** Fine for this float16 model (0.99998 on the simulator GPU), but a dynamic-range int8 model
  ("w8") drifts badly on GPUs (Android #54, cosine 0.89). The probe check falls back to the CPU; keep packs on f16/f32.
  The simulator GPU is not an A-series GPU: agreement and speed must be re-checked on the iPhone/iPad.
- **Metal start-up cost.** Building the Metal embedder took 31 s on the CI simulator. On devices it should be much
  faster, but it still belongs off the main thread (build the embedder in the background, start on CPU, switch later)
  and LiteRT's compiler cache (`kLiteRtEnvOptionTagCompilerCacheDir`) should be tried.
- **Plugin loading.** LiteRT finds the Metal accelerator via `runtimeLibraryDir` = the
  `LiteRtMetalAccelerator.framework` directory (`Embedder.metalAcceleratorDirectory()`). In an app it sits in
  `Frameworks/`; signing, embedding and App Store validation of the two dynamic frameworks are untested until the
  release job (0.4) archives an app with this package.
- **Binary size.** +16 MiB installed / ≈ 6 MB download for both frameworks; there is no thinned or static
  CompiledModel build for iOS in the release (only `CLiteRT_static`, 11 MB zip, which would replace, not shrink).
- **Young API.** The CompiledModel C API moved fast through 2.x (headers mention TODOs, `CLiteRT` lacks some headers
  the Swift wrapper excludes). Pin the version; bump deliberately with the reference test.
- **arm64-only simulator slices.** Intel Macs cannot run the tests; irrelevant for CI (`macos-26` is arm64).

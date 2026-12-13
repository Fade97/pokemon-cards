# Recognition lab

Port of Android's `ui/lab/` (`LabScreen`, `LabViewModel`, `ResultPanel`, `FinishBurst`) and of `RealPhotoTest`. Route
`lab` (`Features/Scan/LabView.swift`), linked from Scan in debug builds only (`ScanView`).

| Android | iOS |
|---|---|
| `LabScreen.kt` | `LabScreen.swift` (`LabScreen`, `LabHost`), `LabFrameOverlay.swift` |
| `LabViewModel.kt` | `LabViewModel.swift` |
| `ResultPanel.kt` (`ResultPanel`, `LabSettings`) | `ResultPanel.swift`, `LabSettings.swift` |
| `FinishBurst.kt` | `FinishBurst.swift` (the burst recorder and `burst.json`, not an animation) |
| `RealPhotoTest.kt` (androidTest) | `LabEvaluation.swift`, run from the Lab's "Real photos" section |

The Lab talks to the engine through `LabEngine` (`LabEngine.swift`); `VisionLabEngine.swift` is the one file that sees
FoilarkVision. Tests run on a fake engine.

## Measuring real photos on the iPhone

1. Put the photos and a `labels.json` in one folder (Files, iCloud Drive or "On My iPhone"):

   ```json
   { "IMG_0001.jpg": ["de/30th:008"], "IMG_0002.jpg": ["de/30th:009", "en/30th:009"] }
   ```

   Keys are `<lang>/<set id>:<collector number>` as in the packs (`best.lang/best.setId:best.localId`, the number as
   printed in the pack: `008`, not `8`). A wrong key format is refused, not counted as a miss.
2. Lab → Details → Real photos → Choose folder → Run all. Every photo is decoded upright with the long side at 2048 px,
   searched in the guide area, and run once per configuration: learned and classic outline, all languages and German
   only (when German is installed); the learned outline with two passes when "Two-pass (photos)" is on.
3. Share results (JSON). The file is also written next to the photos when Files allows it. Shape (Android's
   `results.json` plus `meta`, `top3`, stage timings):

   ```json
   { "meta": { "device": "iPhone16,2", "backend": "Metal", "twoPass": true, … },
     "summary": { "LEARNED+TWOPASS": { "n": 73, "right": 62, "top3": 70, "shown": 66, "shownWrong": 2,
                  "medianDetectMs": 88, "medianEmbedMs": 41, "medianKnnMs": 6, "medianTotalMs": 140, … } },
     "rows": [ { "detector": "LEARNED+TWOPASS", "file": "IMG_0001.jpg", "best": "de/30th-008", "correct": true,
                 "top3": true, "similarity": 0.87, "detectMs": 85, "embedMs": 40, "knnMs": 5, … } ],
     "skipped": [] }
   ```

   `right` is top-1, `top3` counts a right card among the first three after the number rerank, `shown` is what the app
   would show as identified (similarity ≥ the minimum), `shownWrong` the wrong ones among them. "Read numbers" turns the
   Vision OCR on (Android's run has it off).

## Differences from Android

- The shutter button freezes the latest camera frame (1280 × 960) instead of taking a full-resolution still; the
  guide area and two-pass detection apply as on Android.
- "Embedder: GPU / CPU" is new: GPU compiles the Metal embedder in the background and the CPU serves meanwhile; CPU loads a
  fresh engine, since an engine cannot go back from Metal.
- No bundled assets: the Lab runs on the installed language packs (Android prefers bundled assets from `ml/app_assets.py`).
- "Save photos" writes to `Documents/LabPhotos`, finish bursts to `Documents/finish-bursts/<id>/` (Android: Pictures and
  the app's external files dir); the burst is shared from the Lab with "Share last".
- The Lab is compiled in every configuration but only linked from Scan in debug builds.

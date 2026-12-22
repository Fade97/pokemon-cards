# Android app

Kotlin + Jetpack Compose app (ADR 0001). Package `de.fabianduerkop.cardindex`, debug builds install as
`de.fabianduerkop.foilark.debug` next to a release build.

## Requirements

- JDK 17
- Android SDK with platform 37.1 (`compileSdk`; `targetSdk` is 36). Point Gradle at it with `local.properties` (gitignored):
  `sdk.dir=/path/to/Android/sdk`, or set `ANDROID_HOME`.

The Gradle wrapper downloads the right Gradle version on the first run.

## Build and test

Run everything from this folder (`android/`):

```sh
./gradlew :app:assembleDebug        # debug APK: app/build/outputs/apk/debug/app-debug.apk
./gradlew :app:testDebugUnitTest    # JVM unit tests (Room DAOs run in-memory on Robolectric)
./gradlew :app:lintDebug            # lint, report in app/build/reports/
./gradlew :app:assembleRelease      # R8 + resource shrinking, unsigned unless the upload key is set up (below)
```

CI (`.github/workflows/android.yml`) runs all four on every push and pull request that touches `android/`; the
release build checks the R8 keep rules.

## Separate Sunprint test installation

Build the **Foilark Dev** APK with `./gradlew :app:assembleDevelop`. Install it with
`adb install -r app/build/outputs/apk/develop/app-develop.apk`. Its package
`de.fabianduerkop.foilark.develop` keeps its own database, packs, preferences and scanner permissions.
It uses the debug signing key, the coral adaptive icon and the standard API. Enable **Settings → Developer tools → Pro features** to test all implemented Pro features.
The Dev APK uses real local price history without a tester credential (see below). Run the shared test suite with `./gradlew :app:testDebugUnitTest`.

For a quick test, choose **Settings → Developer tools → Add sample data**. To try your own
collection, export JSON from the other installation and go to **Settings → Backup → Import**.
Check the merge preview before confirming. Photos and language packs are separate from this backup.

### Recording a demo

In **Foilark Dev**, enable **Settings → Developer tools → Video demo mode** before starting your
screen recorder. The logo, foilark and “free” stay at the top left. The system bars hide and a swipe
from the edge brings them back temporarily. On narrow screens the scanner may show just the binder
icon for the destination. Close is on the right.

The setting survives a restart. It pauses the simulated Pro entitlement without changing your saved
Pro switch. Turn demo mode off in the same menu to restore the usual controls and Pro setting.
The mode applies to Foilark windows only. It does not record video or hide personal collection data.

## Run on a device or emulator

```sh
adb install -r app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n de.fabianduerkop.foilark.debug/de.fabianduerkop.cardindex.MainActivity
```

To smoke-test an unsigned release APK (R8 problems show up only there), sign it with the debug key just for the
test. The bundle Play gets is tested as in "Smoke test the bundle" below.

```sh
apksigner sign --ks ~/.android/debug.keystore --ks-pass pass:android \
  --out /tmp/cardindex-release.apk app/build/outputs/apk/release/app-release-unsigned.apk
adb install -r /tmp/cardindex-release.apk
adb shell am start -n de.fabianduerkop.foilark/de.fabianduerkop.cardindex.MainActivity
```

## Signed release (issue #88)

Play gets an Android App Bundle signed with the **upload key**. Play App Signing keeps the app signing key and
re-signs every APK it delivers, so a lost upload key can be reset in the Play Console. On the first upload pick
"Let Google manage and protect your app signing key".

The upload key (PKCS12, alias `upload`) lives in Vault under `secret/services/pokemon-cards`:
`UPLOAD_KEYSTORE_B64`, `UPLOAD_KEYSTORE_PASSWORD`, `UPLOAD_KEY_ALIAS`, `UPLOAD_KEY_PASSWORD`. It is never committed
(`*.jks`, `*.keystore` and `keystore.properties` are git-ignored). Its certificate SHA-256 is
`DB:DB:DD:E9:08:20:5D:E4:82:62:58:91:B5:DF:40:FB:34:D0:8F:B1:44:54:F8:F8:10:8D:85:61:D7:8D:86:40`.

```sh
VAULT_ADDR=https://vault.… VAULT_TOKEN=… ./release-bundle.sh
# → app/build/outputs/bundle/release/app-release.aab, R8 mapping in app/build/outputs/mapping/release/
```

`release-bundle.sh` writes the keystore into a temp dir only this user can read, passes it to Gradle through the
environment and deletes it afterwards. Without Vault, `app/build.gradle.kts` reads the same four values from
environment variables (`UPLOAD_KEYSTORE_FILE` is the path to the keystore) or from `android/keystore.properties`:

```properties
storeFile=/path/outside/the/repo/upload.jks
storePassword=…
keyAlias=upload
keyPassword=…
```

The environment wins per value. Without any of them `bundleRelease` and `assembleRelease` build unsigned, which is
what CI does; a half-filled config fails the build. Play accepts each `versionCode` once: `release-bundle.sh`
sets it to the UTC hour (`yyMMddHH`, e.g. `26112215`) through `-Pfoilark.versionCode`; set `VERSION_CODE=…` for a
second upload within the same hour. Other builds stay at 1. Upload `mapping.txt` with the bundle.

### Smoke test the bundle

R8 problems appear only in release builds, so install the bundle itself before uploading it. With
[bundletool](https://github.com/google/bundletool/releases) (a jar; tested with 1.18.1):

```sh
umask 077; tmp=$(mktemp -d)   # upload key from Vault into $tmp/upload.jks, its password into $tmp/pass
java -jar bundletool.jar build-apks --bundle=app/build/outputs/bundle/release/app-release.aab \
  --output=$tmp/foilark.apks --connected-device --device-id=$ANDROID_SERIAL \
  --ks=$tmp/upload.jks --ks-key-alias=upload --ks-pass=file:$tmp/pass --key-pass=file:$tmp/pass
java -jar bundletool.jar install-apks --apks=$tmp/foilark.apks --device-id=$ANDROID_SERIAL
rm -rf "$tmp"
adb shell am start -n de.fabianduerkop.foilark/de.fabianduerkop.cardindex.MainActivity
```

bundletool takes passwords only as `pass:` or `file:`. Without `--ks` it signs with the debug key, which is fine
for the test, but then an installed upload-key build has to be uninstalled first. Check: first run and language
pack download, the Scan tab (`adb logcat -s ScanViewModel` shows `engine ready: …`), adding a card to the
collection, prices on the card screen, Settings → About. The emulator camera shows no card; to get cards
into the collection there, push a small JSON backup (format below) to `/sdcard/Download`, run
`adb shell content call --uri content://media --method scan_volume --arg external_primary` so the file picker
lists it, and use Settings → Backup → Import.

### Tester feedback

Settings → About → **Send feedback** opens the GitHub issue form `.github/ISSUE_TEMPLATE/tester-feedback.yml`
with the app version, phone and Android version filled in (`ui/settings/TesterFeedback.kt`). Issues from it get
the label `tester feedback`. The query parameters are the form's field ids, so rename them only together.

## Live scan (Scan tab)

Scan opens a full-screen viewfinder for a stack of cards (#271). Tap the binder name above the
frame to change where the next copies go. Tap the picture to refocus or use Pause below it.
The count opens the session. **Review** opens the whole pending queue, including older sessions.
The last result stays below the count with **Undo** and, for added copies, **Change**.

The session shows its added and queued counts, price coverage, oldest quote, goals and receipt.
The latest 50 decisions appear newest first. Tap a queued item to review that specific scan.
The pending count on Collection opens the full queue even without camera access. Older copies stay in the totals.
Opening a sheet suspends analysis and drops incomplete recognition evidence. A card already
confirmed in the frame stays protected against a second add. Closing a sheet preserves a manual pause.

The Scan tab scans without a shutter (issue #8). Every camera frame (CameraX, latest frame only) goes through the
pipeline below; `LiveScanDecider` turns the frames into one decision per physical card:

- **Added**: the collector number confirms the best match (after the rerank), its similarity reaches 0.45, no
  other candidate with the same number is within 0.02, and two frames in a row agree. The card goes into All Cards
  as its own copy (normal, unlimited, near mint), with Undo in the tray.
- **Review**: the card stays unsure for 2 s, or is taken away unsure; the crop and the top 3 go to the review queue
  (Room tables `review_items` / `review_candidates`, crop JPEGs under `files/review/`). Cards from sets with 1st
  edition prints always go there, since a photo can't tell the edition.
- **Once per card**: a decided card is ignored while it stays in view and for 2.5 s after it was last seen; a
  different card replaces it after an empty guide (0.8 s) or three agreeing frames. Cards already decided skip the
  number OCR.

The embedder runs on the GPU (LiteRT `CompiledModel`, `litert-gpu`) when the GPU reproduces the CPU embedding of a
probe image (cosine ≥ 0.995); otherwise on the CPU at about 4 frames per second. A dynamic-range int8 ("w8") model
never passes that check, because the CPU runs it with int8 activations and the GPU in float (issue #54); a float16
model does. `EmbedderGpuProbe` (androidTest) compares CPU and GPU per model file and prints cosine and latency:
`ANDROID_SERIAL=<device> ./gpu-probe.sh model_f32.tflite model_f16.tflite ...` from this folder. The thresholds are first guesses; tune them with `RealPhotoTest` and on devices.

The Scan tab recognizes the cards of the installed language packs. Without any, a debug build with the lab assets
(below) uses those instead, so scanning works before the pack service is deployed.

## Language packs (issue #39)

Format, checks and download rules: [`docs/packs.md`](../docs/packs.md). The app side is in `data/packs/`:

- **First run** asks for the card languages (`ui/packs/`), with each pack's download size from `catalog.json` plus
  the model once. "Not now" leaves it to **Settings → Card languages**, which adds and removes languages, shows the
  installed version and storage, and offers **Download again** for a pack that failed its checks.
- **Sync** (`PackManager`, run by `PackSyncWorker` on WorkManager): waits for an unmetered network unless the
  Settings switch "Use mobile data for language packs" is on (#137; flipping it moves waiting work). Full pack or delta chain
  (`PackPlanner`), downloads resumed with `Range` (`PackHttp`), size + SHA-256 checked after every download (a file
  that fails is fetched again at most twice), deltas applied in memory and checked against their `result`, a delta
  that fails falls back to the full pack. A new model downloads the model plus the full packs of every installed
  language and switches in one commit; the old model and packs stay in use until all new files are verified.
- **Polling**: the catalog is requested with `If-None-Match` once a day (periodic work) and when the language
  settings open.
- **Storage**: `noBackupFilesDir/packs/` (re-downloadable, so not in the Android backup). `state.json` names the
  active model and pack directories and is replaced atomically; anything it doesn't name is deleted. The chosen
  languages are in SharedPreferences, which are backed up, so a restored phone downloads them again.
- **On load** (`PackLoader`): SHA-256 of the model and of each `index.bin`, index size = `cards × dim × 4`, and the
  card file's indexed ids = `keysSha256`. A pass is remembered with the file's size and mtime. A pack that fails is
  marked broken: recognition skips that language and Settings offers a fresh download.
- **Card catalog**: each installed pack's sets and cards go into Room (`PackCatalogImporter`), replacing the rows
  scans and backups only filled in. Cards a pack drops are retired, never deleted (owned copies keep them). A set
  row takes its name from the pack in the phone's language if installed, else English.
- The backend base URL is the `API_BASE_URL` BuildConfig field (prices and packs, same Worker); see Prices below.

## Card grading (Foilark Dev only)

Open **Settings → Developer tools → Card grading · Beta**. Use a single bare card on a plain,
dark matte surface. Keep the camera parallel and leave at least 5 mm of mat visible on each side. Take three photos per face,
first in soft light, then with a low lamp from the left and from the right. Move the lamp, keeping
the phone and card still. The app checks framing, resolution, clipping, detail and similarity.
If the automatic outline fails, **Check card outline** keeps the captured photo. Drag the four
circles to the intersections of the straight outer edges, leaving the rounded corners inside,
and select **Use photo**. Choose **Retake** if the surrounding mat is cropped. Only the rectified
image can enter the calibration queue. The original frame stays in memory during adjustment.

Aim for at least 1260 × 1760 source pixels on the card. The app allows a preliminary inspection
down to 630 × 880 with a limited-detail warning. Move closer for fine wear. Insufficient detail,
an inconsistent view or too little lighting change still calls for another shot.

The detector refits the four outer edges and rectifies the card to 1260 × 1760. Inspection photos
include 80 additional pixels of the actual mat on each side for checking edges and corners. Only the
central card area feeds the automated checks. The number of
pixels in this crop says nothing about measurement error. The cyan guides show the inner rim.
Check one edge at a time, adjust the sliders or single-pixel controls, and choose **No border**
on layouts without a meaningful frame. The ratio gives each opposing border its share of their
combined width. Both faces need verified borders for a numerical estimate.

Select a suspected scratch or corner to magnify it, compare all three lights, and dismiss
reflections, printed lines and duplicates. Long-press to mark missed damage. The app suggests up
to eight rim and eight line candidates per face. It checks for asymmetric silhouettes, white stock
against darker rims and narrow bright lines under raking light. It cannot reliably identify layer
separation, dents or hairline marks. The finish hint compares highlights in the traditional art and
text areas. This separate three-photo heuristic can fail on full art or glare. Confirm the finish
yourself or leave it **Unsure**. Lack of reflections alone cannot establish a standard finish.

Only confirmed wear affects the experimental 1–10 interval, along with centering. The report
explains the local scoring rules. The interval has no calibrated confidence level or established
equivalence to a grading service. Validation on physical cards is tracked in #308. In ordinary grading, photos and marks
stay in memory and disappear on exit, restart or **Next card**. The app leaves the collection and
its official grader fields untouched. Synthetic checks are in the `testDevelop` source set.

### Calibration for desktop review

On a paired Dev installation enable **Calibration** in **Card grading** before the first shot.
Check the front, turn over and take the other three photos. **Finish and sync to PC** queues
the complete example for private upload, including the narrow margin around each card. All marking and measurement happens on the desktop.
**Next card** keeps the capture mode for this session. Opening the tool again starts offline.
See the [calibration desk](../ml/grading/README.md) for pairing, data handling and evaluation.

## Capture lab (Foilark Dev)

Open **Settings → Developer tools → Lab**. Choose **Labels** before taking a photo.
The shutter records the whole image even for **No card**, without using a detector, OCR or
language pack. **Gallery** opens a preview. Tap the check mark to save a copy or discard it.
The original gallery item stays untouched. Labels carry over to the next shot.
For a card in a binder pocket, select **Holder → Binder** and choose its sleeve separately.

For **Split card**, choose **First half**, take the photo, then photograph the counterpart.
The lab selects **Second half** automatically. Only consecutive first and second halves are
linked. **Together** saves both in one frame. Select the photo count to review and edit labels.
Changing a half's position or card type breaks its link. **Undo** removes the last saved copy.
The session persists across app restarts. Use **⋯ → Recognition diagnostics** for the existing
recognition and finish-burst tools.

The app keeps single photos and their manifest in its own external files directory. These photos stay
out of the collection, device gallery, backups and upload queue.
Pull the directory before uninstalling Foilark Dev or clearing its storage.

```sh
adb pull /sdcard/Android/data/de.fabianduerkop.foilark.develop/files/lab-captures ./lab-captures
```

`session.json` format 1 contains an ordered `photos` array. Each row gives the image UUID,
relative JPEG filename, UTC timestamp, source, subject, sleeve and holder. Split photos also
have a `part`. Only linked halves share a `pairId`. Camera JPEGs retain their orientation
metadata. Gallery copies are re-encoded with a target long edge of at most 4096 px.

### Tilt bursts in Capture lab

Choose **Tilt burst** at the top. Install the card language in Settings first. Under **Labels**, select Standard,
Holo or Reverse holo and the sleeve and holder. For single frames with other labels, switch back to **Photo**.
The left control switches between room light and daylight. Turning on the torch overrides that choice.

Hold one card upright until the name and language match your card. In a Dev build with the finish model,
tilt slowly to see a live estimate without recording. The Lab samples eight matching frames at least 200 ms
apart. A change of card or a gap over 1.5 seconds starts a new preview.

**Rim model** compares Standard, Holo and Reverse holo using the illustration, text area and four
borders. It runs even when a language pack lists only one printing. The displayed score is the winning
softmax value, not a calibrated probability. The model needs four usable frames out of eight.
Strong glare or very little movement prompts a retry. The older two-way asset still supports catalog
results and a separate reverse score with an undecided interval between 0.35 and 0.65.

To save a burst, set the labels yourself. Tap the centre button once and tilt slowly.
The recorder saves eight matching frames at least 200 ms apart. If the card leaves the frame, bring it back
to continue. Tap the square or Back to discard a partial burst. Leaving the camera also cancels it.
**Last burst** scores the saved JPEG crops, which may differ slightly from the live preview. Neither estimate
changes your labels, the burst manifest, the scanner or your collection.

To build with the [rim classifier](../ml/REPORT.md#finish-detection-146), set `FINISH_RUN` to the private
output directory of `augment_finish.py --rim`. Copy only the fitted weights to the ignored Dev asset
path. Run from `android/`.

```sh
mkdir -p app/src/develop/assets
cp "$FINISH_RUN/model.json" app/src/develop/assets/finish-model.json
./gradlew :app:assembleDevelop
```

Without this optional asset, recording still works. Debug and release builds do not package it.

Saved bursts use the finish dataset format in [the ML guide](../ml/README.md). Each folder holds full frames,
rectified crops and a `burst.json` manifest. A top loader or binder takes priority for `holder`, and the optional
`sleeve` field keeps the sleeve underneath it. Burst capture leaves the photo history and undo list unchanged.

On a [paired Develop installation](../ml/bursts/README.md), **Lab → ⋯ → Sync tilt bursts** shows the
backup count for this installation. The switch pauses or resumes uploads, including earlier recordings.
Uploads use any connected network, including mobile data. An in-flight upload may finish after pausing.
The app keeps local files. The ordinary scan sharing preference is independent.
Unpaired devices keep the files locally. To copy them manually, run the following commands.

```sh
adb pull /sdcard/Android/data/de.fabianduerkop.foilark.develop/files/finish-bursts/. ./finish-bursts/
python3 ml/finish_set.py summary --root ./finish-bursts
```

## Recognition lab (debug builds)

Debug builds expose **Lab** under **Settings → Developer tools**. The lab is a test bench for the recognition models from
[`ml/`](../ml/) (issues #7, #8) that shows every intermediate result. It runs the pipeline of `ml/pipeline.py` on
the phone (on the CPU, like the parity tests):

1. **Card outline** inside a dashed 63:88 guide (`ScanGuide.kt`; only the guide plus a 7 % margin is searched, so
   neighbouring cards on a binder page are ignored). Two detectors, switchable under **Details → Outline**:
   - **Learned** (default, `CornerDetector.kt`): a small LiteRT heatmap model that finds the printed card edge,
     not the sleeve or binder-pocket edge. I/O as in the ml README ("Learned corner detector: exact I/O").
   - **Classic** (`CardDetector.kt`): a port of `ml/detect.py` on the same OpenCV version.
2. A **gate** (`OutlineGate.kt`): the outline must reach a minimum score (learned 0.10, classic 0.30; slider) and
   stay put between two frames.
3. **Rectify** to 63:88 → **embedding** on LiteRT (`Embedder.kt`) for the crop and its 180° rotation → cosine kNN
   over the reference index (`ReferenceIndex.kt`), limited to the languages switched on under **Details →
   Languages** (a stand-in for language packs) → collector-number OCR with ML Kit → rerank.
4. A card counts as **identified** at similarity ≥ 0.45 (slider), and as **stable** when every identified frame of
   the last 1.2 s (at least 3) agrees.

**Photo** runs the same steps on a full-resolution photo; with **Save photos** (under Details) it is also stored
in `Pictures/CardIndexLab` for evaluation. **Gallery** photos use the classic detector on the whole image.

The models, index and card list are not in the repository. Build them into `app/src/main/assets/recognition/`
(git-ignored) before building the app. The lab and the parity tests use these assets; without them the lab loads
the installed language packs instead (the build and the unit tests need neither):

```sh
cd ml
CARDINDEX_DATA=/path/to/pokemon-cards-data python fetch.py        # reference images, if not there yet
CARDINDEX_DATA=/path/to/pokemon-cards-data python app_assets.py   # needs <data>/export/mnv3_256_real_w8.tflite
                                                                  # and corners_mnv3_w8.tflite
```

`app_assets.py` needs only numpy, opencv and ai-edge-litert; it embeds every reference image with the same
`.tflite` the app runs. Debug builds contain native code for arm64-v8a and x86_64 only (OpenCV is large).

### Tests on a device

`RecognitionParityTest` compares the app pipeline (classic detector) with the Python pipeline on synthetic photos:

```sh
python ml/synth.py --per-card 1 --seed 777 --name parity --groups en/sv03.5 de/sv03.5 ja/SV2a en/me03 en/me04 de/30th
python ml/app_parity.py --every 5          # writes <data>/app-parity/ (PNGs + expected.json)
adb push <data>/app-parity/. /sdcard/Android/data/de.fabianduerkop.foilark.debug/files/parity/
./gradlew :app:connectedDebugAndroidTest   # results.json lands next to the images
```

With the first model (2026-11-16, 206 photos): same top-1 as Python on 97.6 % (Galaxy S25 Ultra) and 98.1 %
(emulator), top-1 93.7 % on both sides, 64 ms per photo without OCR on the phone.

`RealPhotoTest` runs the photo pipeline on labelled real photos (`realphotos/` with `labels.json`, see the class
comment; the photos are the user's own and never go into the repository). Result on the Galaxy S25 Ultra with the
retrained model, 29 photos of German cards, similarity minimum 0.45:

| Outline | Languages | Right | Shown | Shown but wrong | Outline time |
|---|---|---|---|---|---|
| Learned | all | 26 | 27 | 3 | 24 ms |
| **Learned** | **German only** | **28** | 26 | **1** | 24 ms |
| Classic | all | 25 | 22 | 0 | 40 ms |
| Classic | German only | 26 | 22 | 0 | 37 ms |

Two of the three wrong matches with all languages are the right card in English; the third is a badly cut outline.

Without bundled lab assets the test uses the installed language packs, as the app does. Install the debug and
test APKs with `adb install -r` (Gradle's `connectedAndroidTest` uninstalls the app afterwards, which deletes the
packs and the photos), then run `adb shell am instrument --user 0 -w -e class
de.fabianduerkop.cardindex.recognition.RealPhotoTest de.fabianduerkop.foilark.debug.test/androidx.test.runner.AndroidJUnitRunner`.
Result on 2026-11-17 with the German, English and Japanese packs (45,170 cards), 73 photos of German cards
(64 de/30th, 9 de/me04), similarity minimum 0.45:

| Outline | Languages | Right | Shown | Shown but wrong | Outline time |
|---|---|---|---|---|---|
| Learned | all | 61 | 69 | 8 | 25 ms |
| **Learned** | **German only** | **64** | 68 | **6** | 32 ms |
| Classic | all | 33 | 49 | 16 | 43 ms |
| Classic | German only | 40 | 46 | 10 | 41 ms |

**Two-pass detection (issue #78).** Photos in the lab (shutter and gallery) use two-pass detection with the learned
outline (`RecognitionEngine.identifyTwoPass`, `recognition/TwoPass.kt`, a port of `two_pass` in `ml/detect.py`):
detect, cut the guide box around the quad (card at 78 % of the box height, 63:88, 7 % margin, clipped to the
photo), run the learned corner detector again on that box (skipped when the box is under 24 px), recognise both
crops in both orientations and keep the second only with a strictly higher top-1 similarity. Live scan stays one
pass; `ml/REPORT.md` ("Two-pass corner detection (#78)") measured no gain in guide framing. The lab chip
"Two-pass (photos)" turns it off for a comparison; the detail line says "second pass kept" when the second crop won.

`RealPhotoTest` runs one pass by default and the learned outline with two-pass when given `-e twoPass true`. It then
writes `results-twopass.json` instead of `results.json` (the classic outline stays one pass), and both files carry
`medianTotalMs` (detection plus identification, no OCR) and `secondPassKept` per configuration:
```
adb shell am instrument --user 0 -w -e class de.fabianduerkop.cardindex.recognition.RealPhotoTest de.fabianduerkop.foilark.debug.test/androidx.test.runner.AndroidJUnitRunner
adb shell am instrument --user 0 -w -e class de.fabianduerkop.cardindex.recognition.RealPhotoTest -e twoPass true de.fabianduerkop.foilark.debug.test/androidx.test.runner.AndroidJUnitRunner
adb pull /sdcard/Android/data/de.fabianduerkop.foilark.debug/files/realphotos/results.json
adb pull /sdcard/Android/data/de.fabianduerkop.foilark.debug/files/realphotos/results-twopass.json
```
Not measured on a phone yet (#78, #83).

## Scan contributions (issue #14)

Opt-in uploads that train and test the recognition and are never published (ADR 0016); the API contract is in
issue #14 and `backend/README.md` (PR #41).

- **Settings → Privacy → Contribute my scans** is off by default. Turning it on opens the consent screen
  (training only, version `train-2`, sent with every upload; also in German, `values-de`). "I agree" stays disabled
  until the user confirms they are 16 or older (#253). Scans queued under an older consent version are never sent.
  It also says that models trained before a withdrawal keep what they learned, and that only this phone can
  withdraw. Turning it off deletes scans that haven't been sent.
- **Review** offers the same consent screen once per installation after a saved correction to the scanner's
  first choice (card or language). Dismissing the offer or turning sharing off suppresses further prompts.
  Opting in covers future scans only. The correction that triggered the offer stays on the device.
- **What is sent**: the rectified crop of a scan the user confirmed, either auto-added in live scan or confirmed in
  Review, with the confirmed card id, the print's language and the consent version, and after a correction the
  scanner's top match (#244). The JPEG passes through `JpegMetadata.strip` (only JFIF and image segments stay),
  and no location, device or account data is sent.
  **Undo** on an auto-added card withdraws its contribution, because a wrong match must not stay in the dataset
  under that label.
- **Queue** (`data/contributions/`, Room table `contributions`): `ContributionWorker` (WorkManager, network
  required) sends withdrawals first, then uploads. A `429` is waited out as `Retry-After` says, three times per
  run; other network errors retry with backoff. `400/409/413/415/422` drop that scan. Each scan gets its id (UUID
  v4) and withdraw token (32 random bytes, base64url) when it is queued, and every attempt sends the same ones
  (`?id=`, `Authorization: Bearer`): after a lost answer the retry gets the stored copy back (`200`) instead of
  making a second one without a token on the phone.
- **My contributions** lists every scan with its state; withdraw one or all. Withdrawing a scan not sent yet only
  deletes it locally. For a sent one the app calls `DELETE` with the stored token (`404` counts as done) and then
  forgets it. The withdraw token lives only in the app's database and is redacted from `toString()`, so it never
  reaches a log. Neither the tokens nor the consent are in the Android backup (#253): a restored phone asks for
  consent again and can't withdraw scans sent from the old one.

## Collections, images and prices

[Sunprint](../docs/adr/0014-ui-direction-pearl.md#amendment--sunprint-for-android-2026-12-14-264)
opens on **Collection**. Below the total, **Collections** shows custom binders followed by the sets
you own cards from. Tap **+** to create a binder. Each binder shows the value of its copies in the preferred
market. Open a row to see its contents. An empty binder shows zero. If only some copies have prices, the
row shows how many are included. A copy contributes to every binder it belongs to and counts once toward
the overall value. Tap the total for price coverage, history and recaps. **Owned** switches between
prints and individual copies. **Saved** is the wishlist. Choose a print to see its price and swipe
across its art to browse in list order. Back returns to the list. The header theme switch shares
its preference with **Settings → Appearance**. Closing Scan returns to the screen that opened it.

- **Collections** (`ui/collections/`, `data/collections/`): All Cards, one automatic set collection per owned set
  (completion counts distinct collector numbers, so EN/DE prints of one number count once; JP sets are separate
  sets), and custom collections. Card metadata comes through the `CatalogSource` seam (`data/catalog/`), which reads
  the card rows in Room. The installed language packs fill them. Debug builds offer **Add sample data**
  in Settings so the screens can be tried without scanning.
- **Card images** (`data/images/`, `ui/components/CardImage.kt`): `{imageUrl}/low.webp` in grids and
  `{imageUrl}/high.webp` on the card screen, from the TCGdex CDN. Coil keeps them in a 250 MB disk cache
  (`cacheDir/card_images`) regardless of cache headers. No art is in the APK. The user's own photo of a copy
  (`filesDir/scans/<copy uuid>.jpg`, set in the copy sheet) replaces the CDN image when the card has none or when
  **Settings → Appearance → Prefer my own photos** is on.
- **Prices** (`data/prices/`): the backend's `POST /v1/prices` (≤ 100 ids per call; a `429` is waited out as its
  `Retry-After` says), cached in `cached_prices` per card, market and printing and refreshed when older than
  12 hours. `PriceSelection` values a copy through `PriceVariant.candidates`; TCGplayer (TCGCSV's English category) prices
  English copies only, other languages get Cardmarket. The main market follows the region
  (Cardmarket EUR, TCGplayer USD in the US, Canada and US territories) and can be switched in Settings. Tap
  the market on a card to compare its available quotes. This selection lasts only for the open detail.
  Free users can inspect seven calendar days of the displayed card price (#270). Room v12 stores the
  optional `week` series on each cached price row. Existing rows get it at the next price refresh. The
  chart needs at least two actual observations from the last seven UTC dates. A missing day stays
  unselectable. Weekly percentage badges compare the current quote with the matching `weekAgo` price.
  If that quote is missing, a card chart can still show the change between its first and last observations.
  Collection and set badges compare totals for the same copies at both dates, weighted by quantity.
  They require coverage of at least half the currently priced value. The API base
  URL is the `API_BASE_URL` BuildConfig field, by default the deployed backend at `https://cards-api.fdu.gg`.
  Build against another backend with `./gradlew :app:assembleDebug -Pcardindex.apiBaseUrl=https://…`
  (`cardindex.priceApiBaseUrl` still works).

## Pro: price history (issue #17)

- **Entitlements** (`data/pro/`): `Entitlements.isPro` decides whether the Pro screens show; the backend checks Pro
  again on every Pro request (ADR 0007). Sign-in and billing (#16) don't exist yet, so release builds are never Pro.
  In Dev and debug, **Settings → Developer tools → Pro features** enables card and portfolio charts, weekly
  amounts, recaps and alerts. Video demo mode temporarily presents the free app. The 7D card chart always uses
  the public price response.
- **Dev history without a token** (#300): Dev and debug builds package the nightly importer's monthly price
  files from `~/.local/share/pokemon-cards-prices/files/history/<set>/YYYY-MM.json` when available. Set
  `-Pcardindex.historyDir=/path/to/history` to use another archive. Only include price files intended for
  everyone receiving the APK. Release builds exclude the archive and local reader.
  For each requested card, the app merges the available months with previously observed prices and the
  latest public week, including its week-ago comparison. Without an archive, history starts with that week.
  Gaps can remain if the app misses more than a week. Rebuilding with a newer archive fills those gaps.
- **Private debug builds** can still use the protected monthly API by setting `cardindex.proTestToken`
  (see `backend/README.md`, "Price history"). The debug APK then contains the credential and must stay private.
  The develop variant always ignores this property.
- **History cache** (`data/prices/PriceHistory*.kt`, Room `price_history` + `price_history_fetches`, DB v2): one row
  per card, market, printing and month, with the month's days and amounts packed as text. Fetched from
  `GET /v1/history/<month>?sets=…` (20 sets per call), for owned, saved or opened cards. A past month is fetched
  once on or after the 8th of the next month (the backend rebuilds it until the 3rd), the current month again after 12 hours.
  Months older than 13 are dropped.
- **Charts** (`ui/collections/PriceHistoryViews.kt`): the card screen shows the daily price of the printing its price
  box shows (same `PriceVariant.candidates` rule); the collections screen shows the portfolio under the value header:
  today's copies valued with each day's prices, a copy's last price carried over gaps, copies without a price in the
  main market left out (as in the total). Choose 7, 30, 90, 180 or 365 days. Touch the line to read the
  nearest recorded day, including the last point. Tap the selected date to return to the current quote.

## Pro: price alerts (issue #76)

- **Rules** (`data/alerts/PriceAlerts.kt`, Room `price_alerts`, DB v3): one per card, market and printing, "rises to X
  or more" or "falls to X or less" in the market's currency (EUR Cardmarket trend, USD TCGplayer market).
  Pro users can set and delete rules with the bell next to Add. Settings → Price alerts lists all of them.
- **Check** (`PriceAlertChecker`, `PriceAlertWorker`): a daily periodic WorkManager job from 07:00 Europe/Berlin
  (after the 05:30 import), only when online and only with Pro. It forces a price refresh of every alerted card
  (`POST /v1/prices`, 100 cards per call) and evaluates each rule: an armed rule whose price is on its side of the
  threshold fires one notification and disarms; it re-arms, silently, once the price is back on the other side. No
  price or another currency changes nothing. The job is scheduled while alerts exist and cancelled with the last one.
- **Notifications**: channel `price_alerts`; `POST_NOTIFICATIONS` (Android 13+) is asked when the first alert is created.
  Only debug builds declare it (`src/debug/AndroidManifest.xml`) and create the channel, since release builds can't
  reach alerts before sign-in and billing (#16, #138); move the permission to the main manifest with #16.
  A notification opens the card (`foilark://card/<id>/<language>`, handled only inside the app). Without the
  permission the rules still fire and disarm; the lists show when they last did and warn that notifications are off.
- This is a soft gate by decision ([ADR 0013](../docs/adr/0013-price-alerts-on-device.md)): the rules and the check are
  plain Kotlin so they can move to the backend with sign-in and push (#16).
- Try it in a debug build: switch on Pro in Settings, add an alert on a card with a price (e.g. "rises to" a cent
  under the current price), then tap **Settings → Pro (debug build) → Check price alerts now**. It notifies once; a
  second tap stays quiet until the price crosses back.

## Backup (JSON and CSV)

**Settings → Backup** exports all copies, custom collections, price alerts and the wishlist (both JSON only) through the Storage
Access Framework and imports them back. Both formats are matched **by copy and collection uuid**, never by the local row id, so importing the
same file twice changes nothing, and a backup can be merged into a phone whose collection changed since:

- A row from the file replaces the local one when its `updatedAt` is not older and its content differs. A newer
  local edit stays. When an import changes a row whose timestamp equals the local one (e.g. a CSV edited in a
  spreadsheet), the row gets the import time as `updatedAt`.
- Collection membership is merged as a union: an import adds copies to collections, it never removes them.
- Catalog rows (sets, cards) in the file only fill gaps; data from language packs wins. Copies of cards that
  neither the file nor the phone knows are skipped and counted. The file carries the catalog rows of every owned
  and every alerted card.
- Price alerts are matched by uuid too. A new uuid is added with its state (`armed`, `triggeredAt`), so a fired
  alert doesn't notify again after a restore; an alert the phone already has stays as it is (the app can't edit
  an alert, only the check changes its state). Like copies, an alert on a card neither the file nor the phone
  knows is skipped and counted. An import that adds alerts schedules the daily check.
- Wishlist entries (`wanted`, #134) are matched by uuid too and added when new, unless that print is already on the
  wishlist. An entry on a card neither the file nor the phone knows is skipped and counted. The file carries the
  catalog rows of wanted cards as well.
- Own photos (`filesDir/scans/`) are in neither the JSON/CSV export nor the Android backup or device transfer
  (`backup_rules.xml`, `data_extraction_rules.xml`: database and settings only, which keeps the app far below
  Auto Backup's 25 MB quota). Copying a phone's collection keeps the copies; their photos stay on the old phone.

### JSON format, version 3

```json
{
  "format": "cardindex-backup",
  "version": 3,
  "exportedAt": "2026-11-17T10:00:00Z",
  "sets": [{ "id": "sv03.5", "name": "151", "series": "Scarlet & Violet", "language": "en",
             "printedTotal": 165, "region": "INTERNATIONAL" }],
  "cards": [{ "id": "sv03.5-006", "language": "de", "setId": "sv03.5", "localId": "006", "name": "Glurak-ex",
              "rarity": null, "energyType": "FIRE", "imageUrl": "https://assets.tcgdex.net/de/sv/sv03.5/006" }],
  "copies": [{ "uuid": "6f1c3c2e-…", "cardId": "sv03.5-006", "cardLanguage": "de", "quantity": 2,
               "finish": "HOLO", "edition": "UNLIMITED", "condition": "LIGHTLY_PLAYED", "grader": null,
               "grade": null, "purchasePriceMinor": 2450, "purchaseCurrency": "EUR", "purchaseDate": "2025-08-02",
               "createdAt": "2025-08-02T18:00:00Z", "updatedAt": "2026-03-12T09:30:00Z" }],
  "collections": [{ "uuid": "0b9e…", "name": "Trade binder", "description": null,
                    "coverCopyUuid": "6f1c3c2e-…",
                    "updatedAt": "2026-03-12T09:30:00Z", "copies": ["6f1c3c2e-…"] }],
  "alerts": [{ "uuid": "8a6b3a52-…", "cardId": "sv03.5-006", "cardLanguage": "de", "source": "CARDMARKET",
               "variant": "HOLO", "direction": "ABOVE", "thresholdMinor": 5000, "currency": "EUR",
               "createdAt": "2026-11-01T08:00:00Z", "triggeredAt": null, "armed": true }],
  "wanted": [{ "uuid": "c41d…", "cardId": "sv03.5-025", "cardLanguage": "de",
               "createdAt": "2026-11-18T08:00:00Z", "updatedAt": "2026-11-18T08:00:00Z" }]
}
```

- Enums are stored by name: `finish` NORMAL, HOLO, REVERSE_HOLO, OTHER; `edition` UNLIMITED, FIRST_EDITION,
  SHADOWLESS; `condition` NEAR_MINT … POOR (null for graded copies); `grader` PSA, CGC, BGS, OTHER;
  `region` INTERNATIONAL, JP; alert `source` CARDMARKET, TCGPLAYER; `variant` NORMAL, HOLO, REVERSE_HOLO,
  FIRST_EDITION, FIRST_EDITION_HOLO; `direction` ABOVE (fires at or above the threshold), BELOW (at or below).
- A collection's `coverCopyUuid` (#172, optional) is the copy the user picked as the binder's cover; missing or
  null means the automatic cover (the most valuable card). It came without a version bump: an older app reads the
  file and only drops the picked cover.
- An alert's fields are the `price_alerts` columns under the same names. `thresholdMinor` is in the market's
  currency (`currency`); `armed` is false after the alert fired, until the price is back across the threshold.
  Sign-in and sync (#16) will upload alerts with these names and uuids, so keep them stable.
- Money is in minor units (cents) with an ISO 4217 code; dates are ISO-8601 (`LocalDate` for the purchase date,
  UTC instants for the timestamps). Fields that are null may be left out.
- `version` is bumped when an older app would misread the file or silently drop part of it; other new optional
  fields don't bump it. The app refuses files with a higher version than it knows, and still reads every older
  one. Version 2 added `alerts`: a version-1 app would restore such a file without its alerts and not say so.
  Version 3 added `wanted` (the wishlist) for the same reason.

### CSV format

The CSV is a spreadsheet view of the copies, not a full backup: it has no price alerts and no wishlist. One row per copy, UTF-8 with a byte order mark (so Excel shows Japanese names), comma separated, RFC 4180 quoting:

`uuid, card_id, language, set_id, set_name, set_total, set_region, number, name, quantity, finish, edition,
condition, grader, grade, purchase_price, purchase_currency, purchase_date, collections, created_at, updated_at`

`purchase_price` is a decimal (`24.50`; `24,50` is read too), `collections` lists custom collection names separated
by ` | `, matched by name on import (case-insensitive) and created when missing. Only `card_id`, `language`,
`set_id`, `number` and `name` are required on import; a row without `uuid` is a new copy each time it is imported.

## Layout

| Path | What |
|---|---|
| `app/src/main/java/.../ui/theme/` | Index design tokens: colour schemes, Schibsted Grotesk type scale, energy colours |
| `app/src/main/java/.../ui/components/CollectorNumber.kt` | The collector number (`006/165`), the signature type |
| `app/src/main/java/.../ui/` | App shell (bottom navigation) and one package per top-level screen |
| `app/src/main/java/.../recognition/` | On-device recognition pipeline (detector, embedder, index, number OCR) |
| `app/src/main/java/.../data/db/` | Room schema and DAOs (ADR 0006) |
| `app/src/main/java/.../data/collections/`, `data/catalog/` | Collection repository, set slots, the catalog seam |
| `app/src/main/java/.../data/packs/`, `ui/packs/` | Language packs: catalog, planner, downloads, deltas, store, worker, picker and settings |
| `app/src/main/java/.../data/contributions/`, `ui/contributions/` | Scan contributions: queue, API client, worker, consent and list |
| `app/src/main/java/.../data/prices/` | Price API client, cache refresh, price selection, region and market links, Pro price history |
| `app/src/main/java/.../data/pro/` | Pro entitlements (debug switch until #16) |
| `app/src/main/java/.../data/alerts/` | Pro price alerts: rules, daily check, worker and notifications |
| `app/src/main/java/.../data/images/` | CDN image URLs, the user's own photos |
| `app/src/main/java/.../data/backup/` | JSON/CSV export and import |
| `app/src/debug/` | Debug-only sample data |
| `app/schemas/` | Exported Room schema JSON, one file per database version. Commit it with every schema change. |
| `app/proguard-rules.pro` | R8 keep rules for release builds |
| `release-bundle.sh` | Signed release AAB with the upload key from Vault |

## Design

- Product and architecture: [`docs/DESIGN.md`](../docs/DESIGN.md), decisions in [`docs/adr/`](../docs/adr/).
- UI direction "Index" (ADR 0010): clickable mockups in [`design/mockups/c-index.html`](../design/mockups/c-index.html)
  and [`c-index-more.html`](../design/mockups/c-index-more.html). The theme takes its colours, radii and type from
  their `:root` tokens.

## Third-party assets

- Schibsted Grotesk (variable font, `res/font/schibsted_grotesk.ttf`) from
  [google/fonts](https://github.com/google/fonts/tree/main/ofl/schibstedgrotesk), SIL Open Font License 1.1.
  License text and source: `app/src/main/assets/licenses/schibsted-grotesk/`.

## Versions

All versions live in `gradle/libs.versions.toml`. `compileSdk` is 37.1 (platform `android-37.1`), which current
AndroidX needs; `targetSdk` stays 36. Unit tests run Robolectric on SDK 35 because SDK 36+ needs Java 21.

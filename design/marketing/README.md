# Tester flyer (German)

M2 from [tester-recruiting.md](../../docs/release/tester-recruiting.md) (#261): the flyer for the store or league
visit and the join card for WhatsApp/Signal. German, because both go to German collectors. Ten styles to compare:
A–D stay close to the brand, E–J are experiments that look nothing alike. Pick one, or test two at different stores.
Three more, designed independently by the council, are in [council/](council/README.md).

**Use these two** (council pick, 2026-11-30, three review rounds): `e-zettel` for shop pinboards and `council/sol`
(„Karte vor die Linse“) for the counter, card fairs and chat groups. If only one join card goes into the groups, take
the one from `council/sol`.

| Variant | Style | Hook |
|---|---|---|
| `a-phone` | Dark photo, porcelain join panel | „Deine Karten. Offline erkannt.“ |
| `b-swiss` | Light page, oversized type, pill photo window, sea-glass colour block | „Scannen ohne Netz.“ |
| `c-holo` | Holo foil full bleed, tilted headline with outline echo, stickers, QR on a white card | „Werde Tester.“ |
| `d-card` | The flyer is a collector card of our own design (holo frame, abilities, „01/12“) | „Nur 12 Tester-Karten.“ |
| `e-zettel` | Hand-written note on squared school paper with a taped-on photo of the app scanning a card and five tear-off tabs (QR and URL each); the join card pins it to a cork board, without QR code and tabs | „Tester gesucht! für meine Pokémon-Karten-App“ |
| `f-beipack` | German medicine package leaflet, folded, with a blister of twelve holo-foil squares | „Zu Risiken und Nebenwirkungen scannen Sie den Code …“ |
| `g-manga` | Black-and-white four-panel manga strip; panel five is the reader with the QR code | „Panel 5: Du.“ |
| `h-arcade` | Arcade attract screen: pixel-art shop, pixel logo, a high-score table with twelve empty slots, scan lines | „Tester-Highscore · 12 Plätze frei“ |
| `i-kurier` | Tabloid front page: Fraktur masthead, „Exklusiv“ flag, flash press photo, yellow join box | „Karten-App scannt ohne Netz!“ |
| `j-rave` | Techno party flyer: liquid chrome on black, the features billed as a line-up, the Google Group as „Gästeliste“ | „Offline“ |

Each variant has four files in `out/<variant>/`:

| File | Use |
|---|---|
| `flyer-a6-bleed.pdf` | Print shop: A6 with 3 mm bleed (page 111 × 154 mm, TrimBox 105 × 148 mm, set by `trimbox.py`). |
| `flyer-a4-4up.pdf` | Four flyers (94 %) on one A4 sheet with a hairline to cut along, for printing at home at 100 %. |
| `flyer-a6-preview.png` | Preview of the trimmed A6. |
| `join-card-1080x1920.png` | Join card to send in chats. |

The QR code points to `https://foilark.app/test`, a page that comes with #260. **Don't hand out a flyer until
that page is live** and the day-0 gates in the plan are met. For `e-zettel`, cut the six slits between the tear-off
tabs up to the dashed line before you pin it up.

## Images

Generated on 2026-11-27, no Pokémon characters, card designs, Poké Balls, birds or text (ADR 0009):

| File in `assets/source/` | Made with | Used in |
|---|---|---|
| `hero-phone-green.png` | Codex (gpt-image via the Codex CLI) | A |
| `scan-green.png` | Codex | B |
| `foil.png` (brightened copy `assets/foil.jpg`) | Codex | C |
| `tilt-green.png` | Antigravity (Gemini), 848 × 1264 upscaled 2× | D |
| `wild/cork.png` (cropped to the cork, `assets/cork.jpg`) | Codex, 2026-11-30 | E (join card) |
| `wild/blister.png` (cropped, `assets/blister.jpg`) | Codex, 2026-11-30 | F |
| `wild/manga.png` (cut into `assets/manga-1…4.png`) | Antigravity (Gemini), 2026-11-30 | G |
| `wild/pixel-shop.png`, `wild/pixel-phone.png` (magenta keyed out) | Antigravity (Gemini), 2026-11-30 | H |
| `wild/press-photo.png` (`assets/press-photo.jpg`, labelled „Symbolbild (KI-generiert)“ on the flyer) | Codex, 2026-11-30 | I |
| `wild/rave-chrome.png` (`assets/rave-chrome.jpg`) | Codex, 2026-11-30 | J |
| `scan-scene.png` (phone with a green screen over a magenta card), `blank-card.png` (art-free card) | Codex, 2026-11-30 | E, council/sol join card |

The other candidates are on Vulcan in `~/data/pokemon-cards-data/marketing/flyer-gen-2026-11-27/`, prompts in
the `prompts.md` there.

The phones show real app screens without card art (debug build on talos, `design/screenshots/`), put into the
green screen with `compose_screen.py`: A the set 151 grid (`ui-screen-set.png`), B the copy sheet
(`ui-screen-copy.png`), D the trade binder (`ui-screen-binder.png`). Swap them for release-build screenshots once
they exist. Type is Schibsted Grotesk from the app, colours are the Pearl tokens (ADR 0014).

`assets/scan-phone.png` shows Foilark scanning a card. `scan_photo.py` builds it from the generated scene
`assets/source/scan-scene.png` (Codex; the phone screen is chroma green, the card on the mat flat magenta): it puts a
card on the mat and into the camera preview, renders the scan screen with `scan-screen.mjs` (`scan-screen.html`
rebuilds the live screen from the capture `design/screenshots/pearl-98/light-03-live-hold-still.png`), puts it into
the phone with `compose_screen.py` and crops `scan-photo.jpg` (e-zettel) and `scan-phone-crop.jpg` (council/sol).
Swap the screen for a real capture from the phone once there is one.

**Real cards stay local.** In the repo the card is art-free (`assets/source/blank-card.png`) and the phone says
„Hold still“. For printing, Fabian decided on real cards (play-launch.md §3, exception for these flyers): Pikachu
025/165 from 151 (German) on the mat and in the camera, the phone showing it just added (result box, „Added. Take
the next card.“, the latest scan in the tray, „1 added this session“, all with the app's strings and colours), and
real cards in Sol's hero photo. The scans are TPC's artwork and this repo is public, so `REAL_CARDS=1` fetches them
from the TCGdex CDN (or a local copy via `FOILARK_REF`) and writes every picture and flyer with them to the
gitignored `local/` folder:

```bash
REAL_CARDS=1 python scan_photo.py                 # local/scan-phone.png, crops, Sol's hero
REAL_CARDS=1 node build.mjs e-zettel              # local/out/e-zettel/
REAL_CARDS=1 node council/sol/build.mjs           # local/out/sol/
```

E–J bring their own type from Google Fonts, all in `assets/fonts/` with their licence texts: Permanent Marker and
Arimo (Apache 2.0), Caveat, Comic Neue, Bangers, Press Start 2P, Anton, PT Serif, UnifrakturMaguntia and Unbounded
(SIL OFL 1.1). They leave the Pearl palette on purpose.

## Rebuild

```bash
# only when a photo or an app screen changes (needs Pillow and numpy)
cd design/marketing
python compose_screen.py assets/source/hero-phone-green.png assets/ui-screen-set.png assets/hero-phone.png
python compose_screen.py assets/source/scan-green.png assets/ui-screen-copy.png assets/scan.png
python compose_screen.py assets/source/tilt-green.png assets/ui-screen-binder.png assets/tilt.png
python scan_photo.py      # the scanning photo, art-free card (REAL_CARDS=1 for the real one, see above)

ffmpeg -i assets/source/wild/pixel-phone.png -vf "colorkey=0xFF00FF:0.32:0.08,crop=640:900:190:40" assets/pixel-phone.png

node build.mjs            # all variants
node build.mjs c-holo     # one variant
```

A variant is `variants/<name>.html` (text) plus `variants/<name>.css` (layout) on top of `base.css` (font, tokens,
bleed page, A4 sheet). Sizes are in `cqw`, so one layout serves every format; `.story` styles the join card and
`var(--bleed)` lets backgrounds reach into the print bleed. The script takes playwright-core and Chromium from the
`marketing-images` skill (`MARKETING_IMAGES=<dir>` and `CHROME_PATH` override them). It warns when text runs past
the bottom edge of the A6 or the join card. Every QR code keeps a white quiet zone of four modules. Join cards
carry no QR code (nobody can scan their own screen) but say „Tippe auf den Link in der Nachricht“ and show the URL.
Check a new QR code with a phone on a print proof, and for `e-zettel` also a torn-off tab.

QR code: `segno` (`pip install segno`), error level M, ink `#26353C`:

```bash
segno --error m --border 0 --dark '#26353C' --light transparent \
  -o design/marketing/assets/qr-foilark-test.svg https://foilark.app/test
```

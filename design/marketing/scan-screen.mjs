// Renders scan-screen.html (the live scan screen with a card in the camera preview) into assets/ui-screen-scan.png,
// or with REAL_CARDS=1 (a real card, shown as just added) into the gitignored local/ui-screen-scan.png.
//   node design/marketing/scan-screen.mjs     (scan_photo.py calls it)
// Guide and card outline positions are set below, in screen pixels, to match the card in the preview photo.
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const skill = process.env.MARKETING_IMAGES || join(homedir(), '.claude/skills/marketing-images');
const { chromium } = await import(pathToFileURL(join(skill, 'node_modules/playwright-core/index.mjs')).href);
const { findChromium } = await import(pathToFileURL(join(skill, 'scripts/chromium.mjs')).href);

const real = process.env.REAL_CARDS === '1';
const src = real ? 'local' : 'assets/source';
const layout = {
  real,
  photo: `${src}/scan-preview.png`, // the camera preview, written by scan_photo.py
  thumb: `${src}/scan-thumb.png`, // the added card's thumbnail
  photoPos: '50% 50%',
  guide: { left: 138, top: 300, width: 804, height: 1123 }, // the dashed frame the app asks to fill
  quad: { left: 214, top: 436, width: 688, height: 958, rotate: -0.8 }, // the card outline it found
};

const browser = await chromium.launch({ executablePath: findChromium() });
const page = await browser.newPage({ viewport: { width: 1080, height: 2400 } });
await page.goto(pathToFileURL(join(here, 'scan-screen.html')).href);
await page.evaluate(async (l) => {
  await document.fonts.ready;
  document.body.classList.toggle('added', l.real);
  document.getElementById('photo').src = l.photo;
  document.getElementById('photo').style.setProperty('--pos', l.photoPos);
  document.getElementById('thumb').src = l.thumb;
  for (const id of ['guide', 'quad']) {
    const s = document.getElementById(id).style; const b = l[id];
    Object.assign(s, { left: `${b.left}px`, top: `${b.top}px`, width: `${b.width}px`, height: `${b.height}px` });
    if (b.rotate) s.transform = `rotate(${b.rotate}deg)`;
  }
  await Promise.all([...document.images].map((i) => i.decode()));
}, layout);
const out = real ? 'local/ui-screen-scan.png' : 'assets/ui-screen-scan.png';
await page.screenshot({ path: join(here, out) });
await browser.close();
console.log('wrote', out);

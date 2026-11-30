// Renders scan-screen.html (the live scan screen with a card in the camera preview) into assets/ui-screen-scan.png.
//   node design/marketing/scan-screen.mjs
// Guide and card outline positions are set below, in screen pixels, to match the card in the preview photo.
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const skill = process.env.MARKETING_IMAGES || join(homedir(), '.claude/skills/marketing-images');
const { chromium } = await import(pathToFileURL(join(skill, 'node_modules/playwright-core/index.mjs')).href);
const { findChromium } = await import(pathToFileURL(join(skill, 'scripts/chromium.mjs')).href);

const layout = {
  photoPos: '50% 50%',
  guide: { left: 138, top: 300, width: 804, height: 1123 }, // the dashed frame the app asks to fill
  quad: { left: 196, top: 376, width: 688, height: 958, rotate: -1.2 }, // the card outline it found
};

const browser = await chromium.launch({ executablePath: findChromium() });
const page = await browser.newPage({ viewport: { width: 1080, height: 2400 } });
await page.goto(pathToFileURL(join(here, 'scan-screen.html')).href);
await page.evaluate(async (l) => {
  await document.fonts.ready;
  document.getElementById('photo').style.setProperty('--pos', l.photoPos);
  for (const id of ['guide', 'quad']) {
    const s = document.getElementById(id).style; const b = l[id];
    Object.assign(s, { left: `${b.left}px`, top: `${b.top}px`, width: `${b.width}px`, height: `${b.height}px` });
    if (b.rotate) s.transform = `rotate(${b.rotate}deg)`;
  }
  await Promise.all([...document.images].map((i) => i.decode()));
}, layout);
await page.screenshot({ path: join(here, 'assets/ui-screen-scan.png') });
await browser.close();
console.log('wrote assets/ui-screen-scan.png');

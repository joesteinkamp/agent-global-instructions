// stamp.mjs: copy each image with a code strip added above it, so a grader can prove it
// looked at every image, not just one.
//
//   node stamp.mjs <list.tsv>      # lines: <src png>\t<dst png>\t<code>
//
// The strip is added on top (the image is never covered), so nothing in the design is
// hidden. The grader is asked to read back each image's code; task-eval.sh counts how
// many it got right (imagesVerified). Rendering happens in Chromium, so the pack needs no
// image library.
import { createRequire } from 'node:module';
import fs from 'node:fs';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const list = fs.readFileSync(process.argv[2], 'utf8').split('\n').filter(Boolean).map((l) => l.split('\t'));
const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : {});
let n = 0;
try {
  const page = await browser.newPage();
  for (const [src, dst, code] of list) {
    const png = await page.evaluate(async ([u, code]) => {
      const img = await new Promise((res, rej) => { const i = new Image(); i.onload = () => res(i); i.onerror = rej; i.src = u; });
      // Sized to the width: graders downscale big screenshots, and a fixed strip on a
      // 2560px-wide, 16000px-tall capture would shrink past reading.
      const font = Math.max(28, Math.round(img.width / 32)), strip = Math.round(font * 1.7);
      const c = new OffscreenCanvas(img.width, img.height + strip), x = c.getContext('2d');
      x.fillStyle = '#111'; x.fillRect(0, 0, img.width, strip);
      x.fillStyle = '#ffeb3b'; x.font = `bold ${font}px monospace`; x.textBaseline = 'middle';
      x.fillText(`IMAGE CODE ${code}`, Math.round(font / 2), strip / 2);
      x.drawImage(img, 0, strip);
      const buf = new Uint8Array(await (await c.convertToBlob({ type: 'image/png' })).arrayBuffer());
      let bin = ''; for (let i = 0; i < buf.length; i += 32768) bin += String.fromCharCode(...buf.subarray(i, i + 32768));
      return btoa(bin);
    }, ['data:image/png;base64,' + fs.readFileSync(src).toString('base64'), code]);
    fs.writeFileSync(dst, Buffer.from(png, 'base64'));
    n++;
  }
} finally {
  await browser.close().catch(() => {});
}
console.log(`stamped ${n}/${list.length}`);
process.exit(n === list.length ? 0 : 1);

// canary.mjs <word> <out.png>: renders a control image a grader must read back.
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');
const [word, out] = process.argv.slice(2);
const b = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : {});
try {
  const p = await b.newPage({ viewport: { width: 560, height: 160 } });
  await p.setContent(`<body style="margin:0;display:grid;place-items:center;height:100vh;background:#fff;color:#111;font:700 48px system-ui,sans-serif">${word.replace(/[<&]/g, '')}</body>`);
  await p.screenshot({ path: out });
} finally { await b.close(); }

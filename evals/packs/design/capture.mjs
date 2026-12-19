// capture.mjs: the design pack's evidence runner.
//
//   node capture.mjs --config <design.json> --base <url> --out <dir> [--label after|before]
//
// One headless Chromium session. For every route × breakpoint × state it writes a
// PNG (DSF 2) and records axe-core violations, console errors, failed first-party
// requests, and whether anything still animates under prefers-reduced-motion.
// Output: <out>/<label>/shots/*.png and <out>/<label>/capture.json.
//
// It records evidence only. Gates and verdicts are computed by gates.mjs, so a
// capture can be re-graded without re-running the browser.
//
// Dependencies: Playwright (resolved from NODE_PATH, as the harness already does),
// and axe-core from the path in TASK_EVAL_AXE (task-eval.sh installs a pinned copy
// into a cache dir; nothing is installed globally).
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

function args(argv) {
  const a = {};
  for (let i = 2; i < argv.length; i++) if (argv[i].startsWith('--')) a[argv[i].slice(2)] = argv[i + 1]?.startsWith('--') || argv[i + 1] === undefined ? true : argv[++i];
  return a;
}
const A = args(process.argv);
for (const k of ['config', 'base', 'out']) if (!A[k]) { console.error(`capture.mjs: --${k} is required`); process.exit(2); }
const cfg = JSON.parse(fs.readFileSync(A.config, 'utf8'));
const label = A.label || 'after';
const OUT = path.join(A.out, label);
fs.mkdirSync(path.join(OUT, 'shots'), { recursive: true });
const AXE = process.env.TASK_EVAL_AXE && fs.existsSync(process.env.TASK_EVAL_AXE) ? fs.readFileSync(process.env.TASK_EVAL_AXE, 'utf8') : null;

const breakpoints = cfg.breakpoints?.length ? cfg.breakpoints : [390, 768, 1280];
const height = cfg.viewportHeight || 900;
const base = String(A.base).replace(/\/$/, '');
const baseOrigin = new URL(base).origin;
const states = cfg.states || {};
const slug = (s) => String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'root';

// A state is a list of steps. Kept deliberately small: anything richer belongs in
// the project's own test suite, not in a screenshot recipe.
async function runSteps(page, steps = []) {
  for (const s of steps) {
    if (s.click) await page.locator(s.click).first().click({ timeout: 5000 });
    else if (s.hover) await page.locator(s.hover).first().hover({ timeout: 5000 });
    else if (s.focus) await page.locator(s.focus).first().focus({ timeout: 5000 });
    else if (s.fill) await page.locator(s.fill).first().fill(String(s.value ?? ''), { timeout: 5000 });
    else if (s.press) await page.keyboard.press(s.press);
    else if (s.wait) await page.waitForTimeout(Math.min(Number(s.wait) || 0, 5000));
    else if (s.waitFor) await page.locator(s.waitFor).first().waitFor({ timeout: 5000 });
    else throw new Error('unknown step ' + JSON.stringify(s));
  }
}

const result = { schemaVersion: 1, label, base, breakpoints, startedAt: new Date().toISOString(), axeAvailable: !!AXE, shots: [] };
let browser;
try {
  browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : {});
  for (const route of cfg.routes || []) {
    const routeStates = route.states || ['default'];
    for (const bp of breakpoints) {
      for (const st of routeStates) {
        const id = `${slug(route.name || route.path)}-${bp}-${slug(st)}`;
        const shot = { id, route: route.name || route.path, path: route.path, breakpoint: bp, state: st, file: `shots/${id}.png`, consoleErrors: [], failedRequests: [], axe: null, motionUnderReducedMotion: null, error: null };
        const ctx = await browser.newContext({ viewport: { width: bp, height }, deviceScaleFactor: 2 });
        const page = await ctx.newPage();
        // A failed load is logged as a console error too; G-04 reports it with its URL,
        // so it isn't counted twice here.
        page.on('console', (m) => { if (m.type() === 'error' && !/^Failed to load resource/.test(m.text())) shot.consoleErrors.push(m.text().slice(0, 300)); });
        page.on('pageerror', (e) => shot.consoleErrors.push('uncaught: ' + String(e.message).slice(0, 300)));
        page.on('response', (r) => {
          const u = r.url();
          // The browser asks for /favicon.ico on its own; a page that declares no icon isn't broken.
          if (r.status() >= 400 && u.startsWith(baseOrigin) && new URL(u).pathname !== '/favicon.ico') shot.failedRequests.push(`${r.status()} ${u.slice(baseOrigin.length) || '/'}`);
        });
        page.on('requestfailed', (r) => { if (r.url().startsWith(baseOrigin)) shot.failedRequests.push(`failed ${r.url().slice(baseOrigin.length)}`); });
        try {
          await page.goto(base + route.path, { waitUntil: 'load', timeout: 30000 });
          await page.waitForTimeout(cfg.settleMs ?? 300);
          // Scroll through once so lazy-loaded and scroll-revealed content renders before a
          // full-page shot; otherwise the shot shows blank sections a real visitor never sees.
          if (cfg.fullPage !== false) {
            await page.evaluate(async () => {
              const step = Math.max(200, Math.floor(innerHeight * 0.8));
              // behavior:'instant' — a page with scroll-behavior:smooth would otherwise animate each
              // step, get interrupted by the next one, and never reach the bottom.
              for (let y = 0; y < document.documentElement.scrollHeight; y += step) { scrollTo({ top: y, behavior: 'instant' }); await new Promise((r) => setTimeout(r, 80)); }
              scrollTo({ top: document.documentElement.scrollHeight, behavior: 'instant' }); await new Promise((r) => setTimeout(r, 120));
              scrollTo({ top: 0, behavior: 'instant' });
            });
            await page.waitForTimeout(cfg.settleMs ?? 300);
          }
          if (st !== 'default') {
            if (!states[st]) throw new Error(`state "${st}" is not defined in the config's states`);
            await runSteps(page, states[st]);
            await page.waitForTimeout(150);
          }
          await page.screenshot({ path: path.join(OUT, shot.file), fullPage: cfg.fullPage !== false, animations: 'disabled', caret: 'hide' });
          if (AXE) {
            await page.evaluate(AXE);
            shot.axe = await page.evaluate(async () => {
              const r = await window.axe.run(document, { resultTypes: ['violations'] });
              return r.violations.map((v) => ({ id: v.id, impact: v.impact, help: v.help, nodes: v.nodes.length, targets: v.nodes.slice(0, 3).map((n) => n.target.join(' ')) }));
            });
          }
          // Reduced motion: re-render with the preference and count elements that
          // still have a running transition or animation.
          await page.emulateMedia({ reducedMotion: 'reduce' });
          await page.waitForTimeout(100);
          shot.motionUnderReducedMotion = await page.evaluate(() => {
            const out = [];
            const walk = (root) => {
              for (const el of root.querySelectorAll('*')) {
                const s = getComputedStyle(el);
                // Only movement counts: a color or opacity fade isn't motion (WCAG 2.3.3).
                const props = s.transitionProperty.split(',').map((x) => x.trim());
                const durs = s.transitionDuration.split(',').map((d) => parseFloat(d));
                const MOVES = /^(all|transform|translate|rotate|scale|top|left|right|bottom|inset|margin|padding|width|height|max-height|offset|scroll)/;
                const tr = props.some((p, i) => MOVES.test(p) && (durs[i % durs.length] || 0) > 0.01);
                const an = s.animationName !== 'none' && s.animationDuration.split(',').some((d) => parseFloat(d) > 0.01) && s.animationPlayState !== 'paused';
                if (tr || an) out.push((el.id ? '#' + el.id : el.localName) + (an ? ' (animation)' : ' (transition)'));
                if (el.shadowRoot) walk(el.shadowRoot);
              }
            };
            walk(document);
            const waapi = document.getAnimations ? document.getAnimations().filter((a) => a.playState === 'running').length : 0;
            return { count: out.length + waapi, sample: out.slice(0, 5), waapiRunning: waapi };
          });
          const size = await page.evaluate(() => ({ w: document.documentElement.scrollWidth, h: document.documentElement.scrollHeight }));
          shot.horizontalOverflow = size.w > bp + 1;
          shot.pageSize = size;
        } catch (e) {
          shot.error = String(e.message).split('\n')[0].slice(0, 300);
        }
        result.shots.push(shot);
        await ctx.close();
      }
    }
  }
} finally {
  if (browser) await browser.close().catch(() => {});
}
result.finishedAt = new Date().toISOString();
fs.writeFileSync(path.join(OUT, 'capture.json'), JSON.stringify(result, null, 2));
console.log(`capture: ${result.shots.length} shot(s), ${result.shots.filter((s) => s.error).length} error(s) → ${path.join(OUT, 'capture.json')}`);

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
// "First party" is the app's origin plus any API origins the config lists (a frontend on
// :5173 talking to :4000 is still the app). Compared by URL origin, never string prefix.
const firstParty = new Set([baseOrigin, ...(cfg.apiOrigins || []).map((o) => new URL(o).origin)]);
const originOf = (u) => { try { return new URL(u).origin; } catch { return ''; } };
// Requests the config expects to fail (an error-state route, a mocked 500), as regexes on the path.
const expectFail = (cfg.expectFailedRequests || []).map((r) => new RegExp(r));
const MAX_H = 16000; // CSS px: past this, DSF 2 exceeds Chromium's canvas limit when diffing
const states = cfg.states || {};
const slug = (s) => String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'root';

// A state is a list of steps. "force": true on a click or hover skips Playwright's
// wait for a stable element (a CTA that keeps animating never becomes stable).
// A state is a list of steps. Kept deliberately small: anything richer belongs in
// the project's own test suite, not in a screenshot recipe.
async function runSteps(page, steps = []) {
  for (const s of steps) {
    if (s.click) await page.locator(s.click).first().click({ timeout: 5000, force: !!s.force });
    else if (s.hover) await page.locator(s.hover).first().hover({ timeout: 5000, force: !!s.force });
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
        // bypassCSP: axe is injected as a script, which a strict script-src would block.
        const ctx = await browser.newContext({ viewport: { width: bp, height }, deviceScaleFactor: 2, bypassCSP: true });
        const page = await ctx.newPage();
        // A failed load is logged as a console error too; G-04 reports it with its URL,
        // so it isn't counted twice here.
        shot.crossOriginFailures = [];
        page.on('console', (m) => { if (m.type() === 'error' && !/^Failed to load resource/.test(m.text())) shot.consoleErrors.push(m.text().slice(0, 300)); });
        page.on('pageerror', (e) => shot.consoleErrors.push('uncaught: ' + String(e.message).slice(0, 300)));
        const record = (u, what) => {
          const o = originOf(u); const rel = o ? u.slice(o.length) || '/' : u;
          if (expectFail.some((re) => re.test(rel))) return;
          if (firstParty.has(o)) shot.failedRequests.push(`${what} ${o === baseOrigin ? rel : u}`);
          else shot.crossOriginFailures.push(`${what} ${u.slice(0, 200)}`);
        };
        page.on('response', (r) => {
          // The browser asks for /favicon.ico on its own; a page that declares no icon isn't broken.
          if (r.status() >= 400 && !(originOf(r.url()) === baseOrigin && new URL(r.url()).pathname === '/favicon.ico')) record(r.url(), String(r.status()));
        });
        page.on('requestfailed', (r) => record(r.url(), 'failed'));
        try {
          const rp = String(route.path || '/');
          await page.goto(base + (rp.startsWith('/') ? rp : '/' + rp), { waitUntil: 'load', timeout: 30000 });
          await page.evaluate(() => document.fonts && document.fonts.ready).catch(() => {});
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
          // "default" may carry setup steps too (dismiss a cookie banner); other states must exist.
          if (st !== 'default' && !states[st]) throw new Error(`state "${st}" is not defined in the config's states`);
          if (states[st]) { await runSteps(page, states[st]); await page.waitForTimeout(150); }
          const full = cfg.fullPage !== false;
          const docH = await page.evaluate(() => document.documentElement.scrollHeight);
          shot.truncated = full && docH > MAX_H ? docH : null;
          await page.screenshot({ path: path.join(OUT, shot.file), fullPage: full && docH <= MAX_H, clip: full && docH > MAX_H ? { x: 0, y: 0, width: bp, height: MAX_H } : undefined, animations: 'disabled', caret: 'hide' });
          if (AXE) {
            await page.evaluate(AXE);
            shot.axe = await page.evaluate(async () => {
              const r = await window.axe.run(document, { resultTypes: ['violations'] });
              return r.violations.map((v) => ({ id: v.id, impact: v.impact, help: v.help, nodes: v.nodes.length, targets: v.nodes.slice(0, 3).map((n) => n.target.join(' ')) }));
            });
          }
          // Measured on the same render as the screenshot (scrolled-through, fonts ready),
          // before the reduced-motion reload below.
          const size = await page.evaluate(() => ({ w: document.documentElement.scrollWidth, h: document.documentElement.scrollHeight }));
          shot.horizontalOverflow = size.w > bp + 1;
          shot.pageSize = size;
          // Content cut off at the viewport edge even when overflow-x:hidden keeps the page
          // from scrolling: visible text or controls whose box crosses the right edge.
          shot.clippedElements = await page.evaluate((vw) => {
            const out = [];
            for (const el of document.querySelectorAll('a,button,input,select,textarea,label,h1,h2,h3,h4,p,li,img,[role=button]')) {
              const r = el.getBoundingClientRect(); const s = getComputedStyle(el);
              if (!r.width || !r.height || s.visibility === 'hidden' || s.display === 'none' || Number(s.opacity) === 0) continue;
              // Inside a horizontal scroller (a tab strip, a carousel) crossing the edge is the design.
              let p = el.parentElement, scroller = false;
              while (p && p !== document.body) { const o = getComputedStyle(p).overflowX; if (o === 'auto' || o === 'scroll') { scroller = true; break; } p = p.parentElement; }
              if (scroller) continue;
              if (r.right > vw + 1 && r.left < vw) out.push((el.id ? '#' + el.id : el.localName) + ` (${Math.round(r.right)}px)`);
            }
            return out.slice(0, 8);
          }, bp);
          // Reduced motion: reload with the preference, replay the default state, and count
          // animations that are actually running and move something. A declared-but-idle
          // transition (Tailwind's `transition`) is not motion, and neither is a color or
          // opacity fade (WCAG 2.3.3). Hover-triggered transitions are replayed by the state.
          await page.emulateMedia({ reducedMotion: 'reduce' });
          await page.reload({ waitUntil: 'load', timeout: 30000 });
          // Sampled every 25ms, starting before the state's steps replay: a 150ms transition
          // must be caught while it runs, not after it has ended.
          // The window ends 600ms after the steps finish (window.__teStop), capped at 15s.
          const sample = page.evaluate(() => new Promise((resolve) => {
            const seen = new Map(); const t0 = performance.now(); window.__teStop = false;
            const tick = () => { for (const x of probe()) seen.set(x, 1); if (!window.__teStop && performance.now() - t0 < 15000) setTimeout(tick, 25); else resolve([...seen.keys()]); };
            function probe() {
            const MOVES = /^(transform|translate|rotate|scale|top|left|right|bottom|inset|margin|padding|width|height|max-height|max-width|offset|scroll)/;
            const out = [];
            for (const a of document.getAnimations ? document.getAnimations() : []) {
              if (a.playState !== 'running') continue;
              const t = a.effect && a.effect.getComputedTiming ? a.effect.getComputedTiming() : {};
              if ((Number(t.duration) || 0) <= 10 && t.iterations !== Infinity) continue;
              const kf = a.effect && a.effect.getKeyframes ? a.effect.getKeyframes() : [];
              const props = a.transitionProperty ? [a.transitionProperty] : [...new Set(kf.flatMap((k) => Object.keys(k)))];
              if (!props.some((p) => MOVES.test(p.replace(/[A-Z]/g, (c) => '-' + c.toLowerCase())))) continue;
              const el = a.effect && a.effect.target;
              const who = el ? (el.id ? '#' + el.id : el.localName + (el.classList && el.classList[0] ? '.' + el.classList[0] : '')) : '?';
              out.push(`${who} (${a.animationName || a.transitionProperty || 'waapi'})`);
            }
            return out;
            }
            tick();
          }));
          // A step that navigates destroys the sampler's page; that's no evidence, not a crash.
          sample.catch(() => {});
          if (states[st]) await runSteps(page, states[st]).catch(() => {});
          await page.waitForTimeout(600);
          await page.evaluate(() => { window.__teStop = true; }).catch(() => {});
          const moving = await sample.catch(() => []);
          shot.motionUnderReducedMotion = { count: moving.length, sample: moving.slice(0, 5), waapiRunning: moving.length };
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

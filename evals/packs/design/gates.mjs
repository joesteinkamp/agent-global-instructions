// gates.mjs: deterministic gates for the design pack. No model involved.
//
//   node gates.mjs --config <design.json> --run <run dir> [--goal "<text>"] [--meta <json file>]
//
// Reads <run>/after/capture.json (and <run>/before/capture.json when present),
// pixel-diffs each after shot against its before twin, and writes
// <run>/verdict.json plus <run>/diffs/*.png. It prints the TASK_EVAL result line
// last, and exits 0 for pass, 1 for fail, 3 for blocked.
//
// Gates (IDs are stable; never renumber):
//   G-01 evidence-completeness  every route × breakpoint × state has a screenshot
//   G-02 accessibility-floor    no serious/critical axe violation on a touched route
//   G-03 console-clean          no console error or uncaught exception
//   G-04 first-party-requests   no 4xx/5xx or failed request to the app's origin
//   G-05 reduced-motion         nothing still moves under prefers-reduced-motion (motion
//                               transitions and running animations; color fades don't count)
//   G-06 no-horizontal-overflow no page wider than the viewport on a touched route
//   G-07 undeclared-regression  untouched routes changed by under the threshold
//   G-08 token-drift            (warn) computed values on the DESIGN.json scale: not built in v1
//   G-09 clipped-content        (warn) text or controls cut off at the right edge of a touched
//                               route even though the page itself doesn't scroll sideways
//
// Missing evidence is "blocked", never a silent pass: no screenshots (G-01), or no axe
// (G-02 can't run).
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const A = {};
for (let i = 2; i < process.argv.length; i++) if (process.argv[i].startsWith('--')) A[process.argv[i].slice(2)] = process.argv[++i];
for (const k of ['config', 'run']) if (!A[k]) { console.error(`gates.mjs: --${k} is required`); process.exit(2); }
const cfg = JSON.parse(fs.readFileSync(A.config, 'utf8'));
const RUN = A.run;
const read = (p) => (fs.existsSync(p) ? JSON.parse(fs.readFileSync(p, 'utf8')) : null);
const after = read(path.join(RUN, 'after', 'capture.json'));
const before = read(path.join(RUN, 'before', 'capture.json'));
const meta = A.meta ? read(A.meta) || {} : {};
const threshold = cfg.regressionThresholdPct ?? 0.5;

const routes = cfg.routes || [];
const anyTouched = routes.some((r) => r.touched);
const isTouched = (name) => { const r = routes.find((x) => (x.name || x.path) === name); return !anyTouched || !!(r && r.touched); };

// ---- pixel diff, done in the browser so the pack needs no image library ----
async function diffAll() {
  const out = {};
  if (!after || !before) return out;
  fs.mkdirSync(path.join(RUN, 'diffs'), { recursive: true });
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : {});
  try {
    const page = await browser.newPage();
    for (const s of after.shots) {
      const b = before.shots.find((x) => x.id === s.id);
      const fa = path.join(RUN, 'after', s.file), fb = b && path.join(RUN, 'before', b.file);
      if (!b || !fs.existsSync(fa) || !fs.existsSync(fb)) continue;
      const toUrl = (f) => 'data:image/png;base64,' + fs.readFileSync(f).toString('base64');
      const r = await page.evaluate(async ([ua, ub]) => {
        const load = (u) => new Promise((res, rej) => { const i = new Image(); i.onload = () => res(i); i.onerror = rej; i.src = u; });
        const [ia, ib] = await Promise.all([load(ua), load(ub)]);
        const w = Math.max(ia.width, ib.width), h = Math.max(ia.height, ib.height);
        const px = (img) => { const c = new OffscreenCanvas(w, h); const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, w, h); x.drawImage(img, 0, 0); return x.getImageData(0, 0, w, h).data; };
        const da = px(ia), db = px(ib);
        const c = new OffscreenCanvas(w, h), x = c.getContext('2d');
        x.drawImage(ib, 0, 0); x.fillStyle = 'rgba(255,255,255,.75)'; x.fillRect(0, 0, w, h);
        const out = x.getImageData(0, 0, w, h);
        let changed = 0;
        for (let i = 0; i < da.length; i += 4) {
          if (Math.abs(da[i] - db[i]) > 24 || Math.abs(da[i + 1] - db[i + 1]) > 24 || Math.abs(da[i + 2] - db[i + 2]) > 24) {
            changed++; out.data[i] = 230; out.data[i + 1] = 20; out.data[i + 2] = 60; out.data[i + 3] = 255;
          }
        }
        x.putImageData(out, 0, 0);
        const blob = await c.convertToBlob({ type: 'image/png' });
        const buf = new Uint8Array(await blob.arrayBuffer());
        let bin = ''; for (let i = 0; i < buf.length; i += 32768) bin += String.fromCharCode(...buf.subarray(i, i + 32768));
        return { pct: (changed / (w * h)) * 100, sizeChanged: ia.width !== ib.width || ia.height !== ib.height, png: btoa(bin) };
      }, [toUrl(fa), toUrl(fb)]);
      const file = `diffs/${s.id}.png`;
      fs.writeFileSync(path.join(RUN, file), Buffer.from(r.png, 'base64'));
      out[s.id] = { pct: Math.round(r.pct * 1000) / 1000, sizeChanged: r.sizeChanged, file };
    }
  } finally {
    await browser.close().catch(() => {});
  }
  return out;
}

const diffs = await diffAll();
const shots = after ? after.shots : [];
const R = [];
const gate = (id, name, status, detail, hard = true) => R.push({ id, name, status, detail, hard });

// G-01
{
  const expected = [];
  const bps = cfg.breakpoints?.length ? cfg.breakpoints : [390, 768, 1280];
  for (const r of routes) for (const bp of bps) for (const st of r.states || ['default']) expected.push(`${r.name || r.path}@${bp}/${st}`);
  const ok = shots.filter((s) => !s.error && fs.existsSync(path.join(RUN, 'after', s.file)) && fs.statSync(path.join(RUN, 'after', s.file)).size > 0);
  const have = new Set(ok.map((s) => `${s.route}@${s.breakpoint}/${s.state}`));
  const missing = expected.filter((e) => !have.has(e));
  const errs = shots.filter((s) => s.error).map((s) => `${s.id}: ${s.error}`);
  // Two routes with one name would share screenshot ids and mask each other's errors.
  const names = routes.map((r) => r.name || r.path);
  const dups = [...new Set(names.filter((n, i) => names.indexOf(n) !== i))];
  gate('G-01', 'evidence-completeness', expected.length && !missing.length && !dups.length && !errs.length ? 'pass' : 'fail',
    !expected.length ? 'the config lists no routes' : dups.length ? `route names must be unique: ${dups.join(', ')}` : errs.length && !missing.length ? `${errs.length} shot(s) errored: ${errs.slice(0, 2).join('; ')}` : missing.length ? `missing ${missing.length}/${expected.length}: ${missing.slice(0, 4).join(', ')}${errs.length ? ' — ' + errs.slice(0, 2).join('; ') : ''}` : `${ok.length}/${expected.length} screenshots`);
}
// G-02
{
  if (!after?.axeAvailable) gate('G-02', 'accessibility-floor', 'fail', 'axe-core was not available, so accessibility could not be checked: the run is blocked, not passed');
  else {
    const bad = [];
    for (const s of shots) if (isTouched(s.route)) for (const v of s.axe || []) if (v.impact === 'serious' || v.impact === 'critical') bad.push(`${s.id}: ${v.id} (${v.impact}, ${v.nodes} node${v.nodes === 1 ? '' : 's'}) ${v.targets[0] || ''}`);
    const uniq = [...new Set(bad)];
    gate('G-02', 'accessibility-floor', uniq.length ? 'fail' : 'pass', uniq.length ? `${uniq.length} serious/critical: ${uniq.slice(0, 4).join(' | ')}` : '0 serious/critical axe violations on touched routes');
  }
}
// G-03
{
  // The reduced-motion reload replays the page, so the same error can be logged twice.
  const errs = [...new Set(shots.flatMap((s) => s.consoleErrors.map((e) => `${s.id}: ${e}`)))];
  gate('G-03', 'console-clean', errs.length ? 'fail' : 'pass', errs.length ? `${errs.length} error(s): ${errs.slice(0, 3).join(' | ')}` : 'no console errors');
}
// G-04
{
  const reqs = [...new Set(shots.flatMap((s) => s.failedRequests.map((e) => `${s.route}: ${e}`)))];
  const cross = [...new Set(shots.flatMap((s) => (s.crossOriginFailures || []).map((e) => `${s.route}: ${e}`)))];
  // A failed third-party request is reported but doesn't fail the gate: list the app's own
  // API origins under "apiOrigins" in the config to make theirs count.
  const xs = cross.length ? ` (+${cross.length} cross-origin: ${cross.slice(0, 2).join(' | ')}; list API origins in "apiOrigins" to gate them)` : '';
  gate('G-04', 'first-party-requests', reqs.length ? 'fail' : cross.length ? 'warn' : 'pass', reqs.length ? reqs.slice(0, 4).join(' | ') + xs : 'no failed first-party requests' + xs);
}
// G-05
{
  const m = shots.filter((s) => s.motionUnderReducedMotion && s.motionUnderReducedMotion.count > 0);
  gate('G-05', 'reduced-motion', m.length ? 'fail' : 'pass', m.length ? m.slice(0, 3).map((s) => `${s.id}: ${s.motionUnderReducedMotion.sample.join(', ') || s.motionUnderReducedMotion.waapiRunning + ' WAAPI'}`).join(' | ') : 'nothing animates under reduced motion');
}
// G-06
{
  const o = shots.filter((s) => s.horizontalOverflow && isTouched(s.route));
  gate('G-06', 'no-horizontal-overflow', o.length ? 'fail' : 'pass', o.length ? o.slice(0, 4).map((s) => `${s.id}: page ${s.pageSize.w}px wide`).join(' | ') : 'no page wider than its viewport');
}
// G-07
{
  if (!before) gate('G-07', 'undeclared-regression', 'warn', 'no "before" capture, so regressions on untouched routes were not checked', false);
  else if (!anyTouched) gate('G-07', 'undeclared-regression', 'warn', 'no route is marked "touched": every route counts as touched, so nothing is checked for undeclared change', false);
  else {
    // A height change counts only past a few pixels: webfont timing alone can move a page 1px.
    const grew = (s) => { const b = before.shots.find((x) => x.id === s.id); return b && b.pageSize && s.pageSize && Math.abs(b.pageSize.h - s.pageSize.h) > (cfg.sizeTolerancePx ?? 8); };
    const untouched = shots.filter((s) => !isTouched(s.route) && !s.error);
    const reg = untouched.filter((s) => diffs[s.id] && (diffs[s.id].pct > threshold || (diffs[s.id].sizeChanged && grew(s))));
    const undiffed = untouched.filter((s) => !diffs[s.id]);
    const tail = undiffed.length ? ` — ${undiffed.length} untouched shot(s) had no "before" twin to diff: ${undiffed.slice(0, 3).map((s) => s.id).join(', ')}` : '';
    gate('G-07', 'undeclared-regression', reg.length ? 'fail' : undiffed.length ? 'warn' : 'pass',
      (reg.length ? reg.slice(0, 4).map((s) => `${s.id}: ${diffs[s.id].pct}% changed${diffs[s.id].sizeChanged && grew(s) ? ', height changed' : ''}`).join(' | ') : `untouched routes changed ≤ ${threshold}%`) + tail);
  }
}
gate('G-08', 'token-drift', 'skip', 'not built in v1', false);
// G-09
{
  const c = shots.filter((s) => isTouched(s.route) && s.clippedElements && s.clippedElements.length);
  gate('G-09', 'clipped-content', c.length ? 'warn' : 'pass', c.length ? c.slice(0, 4).map((s) => `${s.id}: ${s.clippedElements.slice(0, 3).join(', ')}`).join(' | ') : 'nothing cut off at the right edge on touched routes', false);
}
const trunc = shots.filter((s) => s.truncated);

const hardFail = R.some((g) => g.hard && g.status === 'fail');
const noAxe = !after?.axeAvailable;
const verdict = !shots.length || R[0].status === 'fail' || noAxe ? 'blocked' : hardFail ? 'fail' : 'pass';
const v = {
  schemaVersion: 1,
  pack: 'design',
  runId: path.basename(RUN),
  timestamp: new Date().toISOString(),
  goal: A.goal || meta.goal || null,
  repo: meta.repo || null,
  evidence: {
    base: after?.base || null,
    before: before ? { source: meta.beforeSource || 'unknown', base: before.base } : null,
    breakpoints: after?.breakpoints || [],
    screenshots: shots.map((s) => ({ id: s.id, route: s.route, path: s.path, breakpoint: s.breakpoint, state: s.state, touched: isTouched(s.route), file: 'after/' + s.file, before: before && before.shots.find((x) => x.id === s.id) ? 'before/' + s.file : null, diff: diffs[s.id] || null, error: s.error })),
  },
  gates: { passed: R.filter((g) => g.status === 'pass').length, failed: R.filter((g) => g.status === 'fail').length, warned: R.filter((g) => g.status === 'warn').length, skipped: R.filter((g) => g.status === 'skip').length, results: R },
  graders: [],
  graderStatus: 'not-run',
  verdict,
  blockedReason: verdict === 'blocked' ? (R[0].status === 'fail' || !shots.length ? R[0].detail || 'no screenshots' : R.find((g) => g.id === 'G-02').detail) : null,
  notes: trunc.length ? [`${trunc.length} full-page shot(s) cut at ${16000}px tall (canvas limit): ${trunc.slice(0, 3).map((s) => s.id).join(', ')}`] : [],
};
fs.writeFileSync(path.join(RUN, 'verdict.json'), JSON.stringify(v, null, 2));
const hard = R.filter((g) => g.hard);
console.log(`TASK_EVAL pack=design verdict=${verdict} gates=${hard.filter((g) => g.status !== 'fail').length}/${hard.length} screenshots=${shots.filter((s) => !s.error).length} grader=none run=${RUN}`);
process.exit(verdict === 'pass' ? 0 : verdict === 'fail' ? 1 : 3);

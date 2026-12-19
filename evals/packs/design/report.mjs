// report.mjs: <run>/verdict.json → <run>/report.html (contact sheet + gates).
//   node report.mjs --run <run dir>
// Images are referenced relative to the run dir, so serve or open the dir as a whole.
import fs from 'node:fs';
import path from 'node:path';

const i = process.argv.indexOf('--run');
if (i < 0 || !process.argv[i + 1]) { console.error('report.mjs: --run <run dir> is required'); process.exit(2); }
const RUN = process.argv[i + 1];
const v = JSON.parse(fs.readFileSync(path.join(RUN, 'verdict.json'), 'utf8'));
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const tone = { pass: 'ok', fail: 'bad', blocked: 'bad', warn: 'warn', skip: 'muted', 'with-issues': 'warn' };

const byRoute = {};
for (const s of v.evidence.screenshots) (byRoute[`${s.route} · ${s.state}`] ||= []).push(s);
const img = (f, alt) => (f ? `<a href="${esc(f)}"><img loading="lazy" src="${esc(f)}" alt="${esc(alt)}"></a>` : '<div class="none">no image</div>');

const rows = Object.entries(byRoute).map(([k, list]) => `
  <section><h3>${esc(k)}${list[0].touched ? ' <span class="tag">touched</span>' : ''}</h3>
  <div class="grid">${list.map((s) => `
    <figure><figcaption><b>${s.breakpoint}px</b>${s.diff ? ` · ${s.diff.pct}% changed` : ''}${s.error ? ` · <span class="bad">${esc(s.error)}</span>` : ''}</figcaption>
      <div class="trip">${v.evidence.before ? `<div><small>before</small>${img(s.before, 'before ' + s.id)}</div>` : ''}<div><small>after</small>${img(s.error ? null : s.file, 'after ' + s.id)}</div>${s.diff ? `<div><small>diff</small>${img(s.diff.file, 'diff ' + s.id)}</div>` : ''}</div>
    </figure>`).join('')}</div></section>`).join('');

const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Design Eval</title><style>
:root{--bg:#fafaf9;--fg:#1c1917;--muted:#57534e;--line:#e7e5e4;--card:#fff;--ok:#15803d;--warn:#b45309;--bad:#b91c1c}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#0c0a09;--fg:#f5f5f4;--muted:#a8a29e;--line:#292524;--card:#1c1917;--ok:#4ade80;--warn:#fbbf24;--bad:#f87171}}
:root[data-theme="dark"]{--bg:#0c0a09;--fg:#f5f5f4;--muted:#a8a29e;--line:#292524;--card:#1c1917;--ok:#4ade80;--warn:#fbbf24;--bad:#f87171}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 ui-sans-serif,system-ui,sans-serif}
main{max-width:1280px;margin:0 auto;padding:28px 16px 64px}h1{margin:0;font-size:28px}h2{margin:32px 0 10px;font-size:19px}h3{font-size:15px;margin:22px 0 8px}
.sub{color:var(--muted);margin:4px 0 0}.ok{color:var(--ok)}.warn{color:var(--warn)}.bad{color:var(--bad)}.muted{color:var(--muted)}
.verdict{display:inline-block;margin-top:14px;font-weight:700;font-size:22px;text-transform:uppercase;letter-spacing:.04em}
table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--line)}th,td{text-align:left;padding:8px 10px;border-bottom:1px solid var(--line);vertical-align:top;font-size:14px}
th{color:var(--muted);font-weight:600}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,360px),1fr));gap:12px}
figure{margin:0;background:var(--card);border:1px solid var(--line);border-radius:8px;padding:8px}figcaption{font-size:13px;color:var(--muted);margin-bottom:6px}
.trip{display:flex;gap:6px}.trip>div{flex:1;min-width:0}small{display:block;color:var(--muted);font-size:11px}
img{width:100%;height:auto;max-height:520px;object-fit:cover;object-position:top;border:1px solid var(--line);border-radius:4px;display:block}
.tag{font-size:11px;border:1px solid currentColor;border-radius:4px;padding:0 5px;color:var(--warn)}.none{font-size:12px;color:var(--muted);padding:20px 0}
code{font:13px ui-monospace,monospace}
</style></head><body><main>
<h1>Design eval</h1>
<p class="sub">${esc(v.runId)} · ${esc(v.timestamp)}${v.repo ? ` · ${esc(v.repo.name)} @ <code>${esc(v.repo.sha)}</code>` : ''}</p>
${v.goal ? `<p><b>Goal:</b> ${esc(v.goal)}</p>` : ''}
<div class="verdict ${tone[v.verdict]}">${esc(v.verdict)}</div>${v.blockedReason ? `<p class="bad">${esc(v.blockedReason)}</p>` : ''}
<p class="sub">Before: ${v.evidence.before ? esc(v.evidence.before.source) : 'none'} · Grader: ${esc(v.graderStatus)}</p>
<h2>Gates</h2><table><tr><th>ID</th><th>Gate</th><th>Status</th><th>Detail</th></tr>
${v.gates.results.map((g) => `<tr><td>${esc(g.id)}</td><td>${esc(g.name)}${g.hard ? '' : ' <span class="muted">(advisory)</span>'}</td><td class="${tone[g.status]}"><b>${esc(g.status)}</b></td><td>${esc(g.detail)}</td></tr>`).join('')}
</table>
${(v.graders || []).map((gr) => `<h2>Grader: ${esc(gr.cli)} · ${esc(gr.model)} <span class="muted">(${esc(gr.family)}; shown ${esc(gr.imagesShown ?? '?')}/${esc(gr.imagesTotal ?? '?')} images, read the codes of ${esc(gr.imagesVerified ?? '?')})</span></h2><p><b>${esc(gr.verdict)}</b>${gr.overallScore != null ? ` · ${gr.overallScore}/100` : ''}</p><ul>${Object.entries(gr.dimensions || {}).map(([k, d]) => `<li>${esc(k)}: <b>${esc(d?.score)}</b> ${esc(d?.evidence || '')}</li>`).join('')}</ul><ul>${(gr.findings || []).map((f) => `<li><b>${esc(f.severity)}</b> ${esc(f.title)} <span class="muted">(${esc(f.evidence?.ref)})</span> ${esc(f.fix || '')}</li>`).join('')}${(gr.unsourcedFindings || []).map((f) => `<li><b>${esc(f.severity)}</b> ${esc(f.title)} <span class="muted">(unsourced: ${esc(f.evidence?.ref)})</span></li>`).join('')}</ul>`).join('')}${v.graderNote ? `<p class="warn">Grader note: ${esc(v.graderNote)}</p>` : ''}
<h2>Screenshots</h2>${rows}
</main></body></html>`;
fs.writeFileSync(path.join(RUN, 'report.html'), html);
console.log('report: ' + path.join(RUN, 'report.html'));

# Design pack

For any change that touches UI. Joe's rule (2026-12-18): screenshots are
evaluated every time new design work is done.

```sh
~/.ai/task-eval example --write   # once: a draft at ~/.ai-context/<repo>-evals/design.json;
                                  # list the routes, then propose committing it as evals/design.json
~/.ai/task-eval run --goal "Add a Team plan card"   # every UI change; /verify runs this
```

## Config (`evals/design.json`)

- `serve`: `{"static": "dist"}`, or `{"command": "npm run dev -- --port {port}", "build": "…"}`.
  The engine builds (when `build` is set) and serves the working tree itself on a free
  127.0.0.1 port, and stops it on exit. Set `build` whenever the static dir is gitignored
  (`dist/`): without it the run may serve output from before your edit, so it says so
  and isn't a receipt, and the clean "before" tree has nothing to serve. `--base <url>` uses a server that's already up,
  but such a run is no receipt (nothing proves that server is this tree). For Next.js,
  serve a production build (`next build` + `next start -p {port}`): `next dev` holds a
  lock a second dev server can't take.
- `routes`: `name`, `path`, `touched` (this work changed it) and `states`.
- `states`: named step lists (`click`, `hover`, `focus`, `fill`+`value`, `press`, `wait`, `waitFor`).
  `"force": true` on a click or hover skips the wait for a stable element. A `default` entry,
  if present, runs before every default shot (dismiss a cookie banner).
- `apiOrigins`: other origins that count as the app for G-04 (an API on another port).
- `expectFailedRequests`: path regexes for requests that are meant to fail (an error state).
- `breakpoints`: from `DESIGN.json` if you have it; default 390 / 768 / 1280.
- `regressionThresholdPct` (default 0.5), `sizeTolerancePx` (default 8), `settleMs`, `fullPage`
  (full-page shots are cut at 16000px tall, the diff canvas limit, and the verdict notes it).

## Evidence

Every route × breakpoint × state, **before and after**:

- a PNG at DSF 2
- axe-core violations
- console errors
- failed first-party requests (and cross-origin ones, reported separately)
- animations that move things while `prefers-reduced-motion` is set, sampled as they run
- page width vs viewport, and text or controls cut off at the right edge
- a pixel diff against the before shot

"Before" is the approved baseline if one exists
(`task-eval baseline accept <run>`, kept in `~/.ai-context/<repo>-evals/baselines/`).
Otherwise it's the default branch, captured from a temporary worktree that
borrows `node_modules`. `--before <url>` or `--before none` overrides it.

## Gates (stable IDs)

| ID | Gate | Hard |
|---|---|---|
| G-01 | evidence-completeness: every expected screenshot exists, none errored, route names unique (fail → `blocked`) | yes |
| G-02 | accessibility-floor: no serious/critical axe violation on a touched route (no axe → `blocked`) | yes |
| G-03 | console-clean | yes |
| G-04 | first-party-requests: no 4xx/5xx/failed request to the app's origins (favicon excepted); cross-origin failures warn | yes |
| G-05 | reduced-motion: no running animation that moves something (idle transitions and fades don't count) | yes |
| G-06 | no-horizontal-overflow on a touched route | yes |
| G-07 | undeclared-regression: untouched routes change ≤ threshold | yes (warns with no before) |
| G-08 | token-drift | stub in v1 |
| G-09 | clipped-content: text or controls crossing the right edge of a touched route (horizontal scrollers excepted) | warn |

## Grader

One model from another family, by default. Routing by the author's family:

| Author | Grader | `--panel` adds |
|---|---|---|
| Anthropic | agy Gemini 4 Carbon high | codex GPT-6 Luna |
| Google | claude Opus | codex GPT-6 Luna |
| OpenAI / xAI | agy Gemini 4 Carbon high | claude Opus |

Override with `TASK_EVAL_GRADER=cli:model` and `TASK_EVAL_PANEL`. The author's
family comes from `--author`, `TASK_EVAL_AUTHOR`, or the host's environment
markers (`CLAUDECODE` for Claude Code; `CODEX_THREAD_ID` / `CODEX_SESSION_ID` for
codex). Markers are inherited, so codex launched from Claude Code carries both: only
exactly one family's markers decide, and anything else needs `--author`. It is
normalised to anthropic/google/openai/xai. A grader whose *model*
is the author's family is skipped whatever CLI carries it. A failing grader
falls through to the next one; when none succeeds, a passing run becomes
`with-issues` with a `graderNote`. So does a pass graded only by a fallback
below T1 (GPT-6 Luna, the only model codex's free plan reaches, separated the
live golden by 23 points and raised no blocker when agy was out of quota). `--gates-only` runs no grader and is never a
receipt.

The grader gets copies of the touched routes' after and diff images (ids ending
`~diff`) plus a canary, in its own directory, not the run dir. Every grader CLI runs with that
directory as its working directory, and `DESIGN.md` is copied in, so nothing else in the
repo (a golden's `expected.json`, the run's own verdict) is in easy reach. Gate details go in
a fenced block marked as untrusted page data. It scores goal fit, hierarchy,
system consistency, responsive behaviour and states, and lists findings with
severity. Refs are normalised (an image path becomes its id), unsourced findings
are kept aside, and a `blocker` anywhere or a grader `fail` lowers `pass` to
`with-issues`. The verdict records how many images it was shown of how many.

Probed 2026-12-18: agy (Gemini Carbon), codex (GPT-6 Luna) and claude (Sonnet)
each read a random word back from a PNG in headless mode. grok was not probed
(its usage limit had been reached).

## Goldens

`goldens/run.sh` checks the gates only, with no model and no network:

- **good** passes
- **good** also guards against false fails: an idle transform transition with no
  reduced-motion override, and a failed cross-origin image (G-04 warns)
- **bad** fails on exactly G-02 (contrast), G-03 (a console error), G-04 (a
  missing logo), G-05 (a scaling pulse), G-06 (560px promo at 390) and G-07 (an
  undeclared change to /about)
- **blocked** is blocked

`goldens/run.sh --live` also asserts that the grader scores good at least 30
points above bad and raises at least one blocker on bad, with the gate details
withheld from its prompt so it has to see the defects. That spends quota.
Withheld-gates run (2026-12-18): good 90, bad 32, two blockers.

## Known gaps

- G-08 token drift isn't built.
- Each image copy carries a random code in a strip above it (`stamp.mjs`), and the
  grader must read every code back: `imagesVerified` counts the matches, and fewer
  than `imagesShown` drops a pass to `with-issues`. A code proves the image was opened,
  not that the grader studied the design in it.
- Prompt injection is mitigated (fenced gate text, copied images, read-only tools),
  not isolated: graders still have read tools.
- G-09 only sees the right viewport edge, not clipping inside an `overflow:hidden` card.
- G-07's pixel diff ignores channel changes ≤ 24 and divides by the whole page, so a
  faint divider or a small broken control on a tall page can pass it.
- An agy session has no Stop hook, so for it only the rule and `/verify`
  carry the mandate (decision 5: no hard block).
- Command-mode serving of the before tree borrows the current `node_modules`.
  A dependency change between branches can make the before capture fail; it's
  then reported as before=none.

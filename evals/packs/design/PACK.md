# Design pack

For any change that touches UI. Joe's rule (2026-12-19): screenshots are
evaluated every time new design work is done.

```sh
~/.ai/task-eval example > evals/design.json   # once per project, then list the routes
~/.ai/task-eval run --goal "Add a Team plan card"   # every UI change; /verify runs this
```

## Config (`evals/design.json`)

- `serve`: `{"static": "dist"}`, or `{"command": "npm run dev -- --port {port}", "build": "…"}`.
  Skip it by passing `--base <url>` for a server that's already up.
- `routes`: `name`, `path`, `touched` (this work changed it) and `states`.
- `states`: named step lists (`click`, `hover`, `focus`, `fill`+`value`, `press`, `wait`, `waitFor`).
- `breakpoints`: from `DESIGN.json` if you have it; default 390 / 768 / 1280.
- `regressionThresholdPct` (default 0.5), `settleMs`, `fullPage`.

## Evidence

Every route × breakpoint × state, **before and after**:

- a PNG at DSF 2
- axe-core violations
- console errors
- failed first-party requests
- elements still animating under `prefers-reduced-motion`
- page width vs viewport
- a pixel diff against the before shot

"Before" is the approved baseline if one exists
(`task-eval baseline accept <run>`, kept in `~/.ai-context/<repo>-evals/baselines/`).
Otherwise it's the default branch, captured from a temporary worktree that
borrows `node_modules`. `--before <url>` or `--before none` overrides it.

## Gates (stable IDs)

| ID | Gate | Hard |
|---|---|---|
| G-01 | evidence-completeness: every expected screenshot exists (fail → `blocked`) | yes |
| G-02 | accessibility-floor: no serious/critical axe violation on a touched route | yes |
| G-03 | console-clean | yes |
| G-04 | first-party-requests: no 4xx/5xx/failed request to the app's origin (favicon excepted) | yes |
| G-05 | reduced-motion: nothing animates under the preference (CSS and WAAPI) | yes |
| G-06 | no-horizontal-overflow on a touched route | yes |
| G-07 | undeclared-regression: untouched routes change ≤ threshold | yes (warns with no before) |
| G-08 | token-drift | stub in v1 |

## Grader

One model from another family, by default. Routing by the author's family:

| Author | Grader | `--panel` adds |
|---|---|---|
| Anthropic | agy Gemini 4 Carbon high | codex GPT-6 Luna |
| Google | claude Opus | codex GPT-6 Luna |
| OpenAI / xAI | agy Gemini 4 Carbon high | claude Opus |

Override with `TASK_EVAL_GRADER=cli:model` and `TASK_EVAL_PANEL`. The author's
family comes from `--author`, `TASK_EVAL_AUTHOR`, or Claude Code's
environment; when it's unknown, grading is skipped and the run says so.

The grader sees the touched routes' after and diff images plus a canary. It
scores goal fit, hierarchy, system consistency, responsive behaviour and
states, and lists findings with severity. A `blocker` lowers `pass` to
`with-issues`.

Probed 2026-12-19: agy (Gemini Carbon), codex (GPT-6 Luna) and claude (Sonnet)
each read a random word back from a PNG in headless mode. grok was not probed
(its usage limit had been reached).

## Goldens

`goldens/run.sh` checks the gates only, with no model and no network:

- **good** passes
- **bad** fails on exactly G-02 (contrast), G-05 (pulse animation), G-06
  (560px promo at 390) and G-07 (an undeclared change to /about)
- **blocked** is blocked

`goldens/run.sh --live` also asserts that the grader scores good at least 30
points above bad and raises at least one blocker on bad. That spends quota.
First live run: good 91, bad 26, with the two blockers it should find.

## Known gaps

- G-08 token drift isn't built.
- An agy session has no Stop hook, so for it only the rule and `/verify`
  carry the mandate (decision 5: no hard block).
- Command-mode serving of the before tree borrows the current `node_modules`.
  A dependency change between branches can make the before capture fail; it's
  then reported as before=none.

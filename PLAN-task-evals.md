# Plan — task evals, starting with design work

Status: **Round 1 answered (2026-12-19); waiting on the rival draft diff.**

## Decisions (Joe, /grill-me round 1, 2026-12-19)

| # | Question | Answer |
|---|---|---|
| 1 | Home | The harness ships the runner (`~/.ai/evals/tasks/design/`); each project adds `evals/design.json` |
| 2 | Enforcement | A template rule, plus `/verify` failing with no manifest, plus an advisory Stop-hook nudge. No hard block |
| 3 | Baselines | "Before" is captured from the default branch in a temp worktree; approved baselines go in `~/.ai-context/<repo>-evals/`, never in git |
| 4 | Grader | A cross-vendor model, advisory: scored and allowed to raise blockers, never averaged. Gates stay deterministic |

## Problem

`evals/` checks that the **instructions** still say something (anchor greps:
`behaviours.md` + `run.sh`). Nothing checks the **work** an agent produces for
a type of task. For design work the evidence that matters is visual:
screenshots at breakpoints, before/after, accessibility, motion. Today `/verify`
asks for that in prose, so every session writes its own throwaway Playwright
script. The PagePin verify on 2026-12-18 did exactly that
(`scratchpad/verify-run.js`). Consequences:

- Evidence differs by session, and some sessions skip it. Nothing fails if no
  screenshots were taken.
- There's no baseline, so "did this regress adjacent screens" can't be
  answered.
- The visual grade is whatever the authoring model says about its own
  screenshots, and that breaks the sole-checker rule.

Joe, 2026-12-19: *"these screenshots to evaluate should be a part of evals all
the time when doing new design work"*, and build out an eval system for
different tasks, starting with design.

## Shape

**One eval system, one pack per task type.** A pack answers the same four
questions for its kind of work:

1. **Evidence:** what must be captured, mechanically, every time.
2. **Gates:** deterministic checks that fail the work (no model involved).
3. **Rubric:** what a grader scores, with weights and blockers.
4. **Goldens:** a passing and a failing example, so the grader is graded too.

```
evals/
  behaviours.md, run.sh        # unchanged: instruction anchors
  tasks/
    README.md                  # the pack contract (the four parts above)
    design/
      PACK.md                  # evidence, gates, rubric, goldens: prose source
      capture.mjs              # the evidence runner (Playwright)
      report.mjs               # manifest.json → contact sheet + gate verdict HTML
      grade.md                 # grader prompt (cross-vendor, multimodal)
      config.example.json      # what a project supplies
      goldens/                 # pass + fail fixtures and expected verdicts
    code/      PACK.md stub    # named, not built
    research/  PACK.md stub
    writing/   PACK.md stub
```

`install.sh` copies the packs to `~/.ai/evals/tasks/`, so every project can use
them, the same way `~/.ai/*.md` playbooks are shipped today.

### Design pack: evidence (mandatory for any change that touches UI)

`node ~/.ai/evals/tasks/design/capture.mjs --config evals/design.json --out <ctx>`

- **Routes × breakpoints × states.** Breakpoints come from `DESIGN.json`
  `breakpoints`, falling back to 390/768/1280. States are named step lists in
  the config (`default`, `hover`, `focus`, `empty`, `error`, `modal-open`…).
  The agent adds any state the task touched.
- **Before and after, every time.** "Before" is the same capture run against
  the default branch in a temporary worktree, or the approved baseline if one
  exists.
- **Per shot:** a PNG at DSF 2, axe-core violations, console errors, failed
  requests, a reduced-motion re-render, and computed contrast for text nodes.
- **Pixel diff** against the before shot (`pixelmatch`), producing a diff image
  and a changed-pixels %.
- **Output:** `manifest.json` (machine-readable, the AX surface) +
  `report.html` (contact sheet, before/after/diff sliders, gate table).

### Design pack: gates (deterministic, exit non-zero)

- Any serious or critical axe violation on a touched route.
- An uncaught console error, or a 4xx/5xx on a first-party request.
- A transition or animation that still runs under reduced motion.
- A route that changed above a threshold when it was **not** declared touched
  (unintended regression).
- A missing screenshot for any route × breakpoint × state in the config. This
  makes "no screenshots" impossible to pass.
- Token drift: a computed color/spacing/radius/type value off the `DESIGN.json`
  scale on a touched route. Warn-only for v1.

### Design pack: rubric (model-graded, advisory score + blockers)

A grader from a **different model family** than the author (routing per
`~/.ai/model-routing.md`) gets the contact sheet, the diff images, the goal
statement and DESIGN.md. It scores goal fit, hierarchy, consistency with the
system, responsive behaviour and state coverage, each with evidence and a gap.
It can raise a blocker (e.g. "content clipped at 390"). The grade is reported
next to the author's own grade, never averaged.

### Design pack: goldens

A tiny fixture site with a known-good change and a known-bad change (a clipped
element at 390, a contrast drop, an undeclared regression on a second route).
`evals/tasks/design/goldens/run.sh` asserts that the gates pass the good change
and fail the bad one for the right reasons. That job needs no model, so it runs
in CI. The grader golden (does the model catch the clipping?) is `--live` only.

### Wiring: making it "all the time"

- **`/verify`:** for any UI change, step 2/3 *runs the design pack* instead of
  describing screenshots in prose. The pack's report becomes the visual
  evidence section of verify's report.
- **`/critique --gate`, `/figma-parity`, `/handoff`:** consume the same
  manifest instead of capturing their own.
- **Stop hook (advisory, decision 2):** `hooks/quality-nudge.sh` notices UI-file edits with no fresh manifest and suggests the pack. It never blocks.
- **template.md (additive, one bullet in Design system & UI):** "**Design work
  ships with its eval run.**" Any change that touches UI runs the design pack
  before handoff; no manifest, no handoff.
- **Project config:** the starter pack's `/setup` evals scope seeds
  `evals/design.json` from `DESIGN.json` and the routes it can find.
- **Anchor:** a new BEH entry pins the template bullet, so deleting the rule
  fails `evals/run.sh`.

## Defaults I've assumed (overridable)

- Node + the pre-installed Playwright, with axe-core and pixelmatch as pinned
  deps vendored under the pack. No global install.
- Artifacts go to `~/.ai-context/<repo>-evals/<slug>-<date>/` and never into
  the project tree (same rule as verify).
- Unattended runs write files and start no server; attended runs serve the
  report on 0.0.0.0 per the preview rules.
- Other task packs are stubs that name their evidence and gates, and are built
  later on demand.

## Three lenses

- **UX (Joe):** design work always arrives with the same report:
  before/after/diff at every breakpoint, with gates on top. Nothing to
  remember.
- **DX:** one command, one config file per project, deterministic exit code,
  goldens that run in CI with no secrets.
- **AX:** `manifest.json` is the contract. An agent reads verdicts instead of
  eyeballing PNGs, the gate list is explicit, and the cross-vendor grader gets a
  fixed input shape. Traded away: capture time per UI change (≈30–90s for a
  few routes).

## Done when

1. `capture.mjs` + `report.mjs` run on a fixture and on one real project
   (PagePin's test site, or `joesteinkamp-com`, read-only).
2. The goldens pass the good change and fail the bad change on the expected
   gates, and that job is in `test.sh`/CI.
3. `/verify`'s skill text invokes the pack, and the template bullet and its BEH
   anchor land, with examples regenerated.
4. The full CI matrix passes (shellcheck, test.sh, evals/run.sh,
   verify-skills.sh).
5. A cross-vendor refuter has reviewed the plan and the diff, with
   disagreements surfaced.
6. A Change Log entry is **proposed**, not written.

## Falsifier

- A UI change can reach handoff with no manifest, and nothing complains.
- The bad golden passes the gates.
- The grader rates the bad golden at or above the good one (live run).
- On a real project the capture is so slow or flaky that agents skip it.
  Measure the time and the flake rate on two runs.

# Model routing

<!-- Two kinds of section. Everything OUTSIDE the generated block is the stable
     method: hand-edited here in the repo, copied to every machine by
     customize.sh --global. Everything INSIDE the generated block is this
     machine's data: written by /update-model-routing into
     ~/.ai/model-routing.md, never committed, never hand-edited. The repo copy
     carries only a stub there, which seeds a fresh install. -->

Routing answers four questions, in this order: **what kind of work is it, which
tier does the task need, which model is best at that kind at that tier, and can
this machine reach it right now.** The first two depend only on the task. The
third is shared data, the same on every machine (`~/.ai/routing/strengths.json`,
installed from the harness). The fourth is per machine and changes daily.

**Run `model-pick <kind>` before you delegate or choose a model.** It applies
everything below and prints one line to repeat in your report: *kind → pick →
why*. Exit 0 is a pick; **exit 3 means a login would fix it: stop and tell the
user the command it prints, don't fall back**; exit 4 means nothing feasible, with
reasons. Where the script can't run, apply the same rules by hand from the data files.

**Advisory only.** Benchmarks measure benchmarks, not your workload. The
maintainer's observations outrank the boards, and the user's explicit choice
always wins.

## Decide what the agent must resolve

Ask what could go wrong even if the final prose were perfect. Choose the kind
for that operation and the highest tier any part of the assignment requires.
Keep that tier and its demands for every parallel copy. When phases have
separate owners, route each phase independently. Before launch, state the
operation, tier and reason alongside the picker's result.

| Assignment | Decision required | Command |
|---|---|---|
| Write a candidate scorecard or reconcile panel feedback | Weigh evidence and apply a rubric to reach a consequential judgment | `model-pick research --tier T1 --demand reasoning-high --demand fabrication-low` |
| Polish an approved scorecard | Improve wording while preserving ratings and rationale | `model-pick writing --tier T2` |
| Extract links already listed in the scorecard | Copy exact values | `model-pick mechanical --tier T3` |

If an edit reopens a rating, route the reassessment at T1. Apply the same
test to strategy memos, performance reviews and technical recommendations.
`reasoning-high` is a demand applied to a kind. There is no `reasoning` kind.

## Kinds of work

| Kind | Covers | Default task tier |
|---|---|---|
| `architecture` | planning a system, backend or data model | T1 |
| `frontend` | planning a front-end: structure, components, state, styling approach | T1 |
| `build` | all execution: writing and changing code against a plan | T2 |
| `review` | reviewing code or a change | T2 (T1 for the review that decides "done") |
| `product-design` | product and UI design: flows, screens, layouts | T1 |
| `graphic-design` | illustration, images, graphics (needs an image model) | T2 |
| `motion-design` | video and animation (needs a video model) | T2 |
| `research` | finding, weighing and synthesising evidence | T2 |
| `writing` | copy, docs, prose | T2 |
| `mechanical` | search, renames, extraction, formatting, cheap fan-out | T3 |

- **Demands filter on top of a kind:** `--demand long-context`, `reasoning-high`,
  `fabrication-low`. A candidate must meet every one; if none does, `model-pick`
  says so instead of picking. Thresholds: `long-context` is the top band on AA-LCR
  or MRCR, or 500k+ context; `reasoning-high` is T1 on the reasoning boards (AA
  index, HLE); `fabrication-low` is the top quartile on an independent
  non-hallucination board. Accuracy-critical work (a memo, a strategy) declares
  both `reasoning-high` and `fabrication-low`: either one alone picks wrong.
- **A model's output type gates its kinds.** A text-only model never stands in
  for an image or video kind, whatever its overall tier.

## Tiers

| Tier | For | Cost of getting it wrong |
|---|---|---|
| **T1** | Judgment: decomposing a plan, architecture, refutation that has to count, weighing contested evidence, the review that decides "done" | The whole task heads the wrong way |
| **T2** | Building against a clear brief: multi-file implementation, debugging with a repro, routine PR review, research that needs weighing, UI to a spec | One wasted attempt; a T1 review catches it |
| **T3** | Mechanical work with checkable output: search, file summaries, docs lookup, extraction, renames, formatting, first-pass triage | Almost nothing; the output gets checked anyway |

- **A model has a tier per kind, and an order inside each tier.** Opus can be T1
  for `frontend` and T2 for `architecture`. Each kind lists its models as ordered
  rank groups per tier; models in one group are a genuine tie, broken by price.
  A model also keeps an **overall tier**, used only for kinds it isn't ranked in.
  A tier belongs to the model, not the CLI: Opus through `agy` is the same Opus.
- **Evidence order: the maintainer's observation, then the median board, then
  price.** An observation (`~/.ai/routing/observations.json`) names exact
  versions, e.g. `product-design: GPT-6.3 Astra > Claude Opus 5.5`, and moves the
  better model directly above the worse one, promoting its tier if needed. It
  never carries over to a successor: when either model gets a newer version the
  entry goes stale, stops routing, and the refresh asks for a new judgment.
- **Tier by the median board; an even split takes the lower tier.** Read the
  tier each independent board's standings support, then take the middle one:
  with three boards, the tier two of them agree on. With an even count, take
  the lower of the two middle tiers. Only a board's own final numbers count: a
  preliminary score, or one read from a mirror or a blog, goes in the evidence
  but doesn't count. Averaging the scores doesn't work, because the boards use
  different scales (an index, a percentage, an Elo rating). Applied per kind.
- **Proxy and unmeasured kinds say so.** A kind whose boards measure something
  nearby (product design: the boards rank the produced page, not UX reasoning) is
  `proxy`, and the pick carries that note. A kind with no maintained board
  (`architecture` today) is `unmeasured`: the installer orders it, and a user can
  replace that order in `~/.ai/routing/unmeasured.local.json`.
- **Effort is a separate dial.** Every effort variant of a model shares its tier.
  Set effort by how much reasoning the task needs; a T1 model on low effort often
  beats a T2 model on max. Try that before moving up a tier.
- **Local models** (`lm`) sit on the same scale: `strong` counts as T2, `light` as T3.
- **A pinned tier overrides the evidence.** The generated block may carry a
  `Pinned tiers:` line, meaning the user set a model's overall tier by hand.
  Regeneration keeps the pin and still records the evidence beside it.

## Which tier a task needs

The kind gives a default tier (table above). Ask these to move off it, in order,
and stop at the first that applies; pass the answer as `model-pick --tier`:

1. **Will anything check the output?** No test, reviewer, or human downstream → at least **T2**. T3 is only cheap because something checks it.
2. **Is it a judgment call?** Choosing an approach, deciding "done", refuting a claim, weighing evidence that conflicts → **T1**.
3. **Is it expensive to undo?** Schema, auth, public API, migrations, or most of the codebase → **T1 plans it**, T2 may build it.
4. **Is the brief complete?** If the worker would have to guess intent, have T1 finish the brief first, or send the task a tier up.
5. **Is it mechanical, with checkable output?** → **T3**.
6. **Otherwise** → the kind's default.

- **Escalate one tier, once.** A worker that fails the same check twice, or reports low confidence, gets redone one tier up, never a third time at the same tier.
- **The tier walk goes up before it goes down.** When nothing at the task's tier is callable here, take the kind's best one tier up; only when nothing above is callable either does it drop, and the pick says so.
- **Floors:** refutation and the review that decides "done" come from a **different model family** than the author. Any other model, local ones included, may add an *extra* review lens, never the one that counts.
- **A refuter is the best other-family T1 in the refuted kind.** Refuting a product design draws on the `product-design` ranking; refuting a plan for a backend draws on `architecture`; a code review that decides "done" draws on `review`, whose order breaks ties by each vendor's flagship. Run `model-pick <kind> --refute <author family>`. Delegated work (building, research, fan-out) goes to whichever model the kind ranks first, whatever its family and whoever leads; family decides only who refutes.
- **When no other-family T1 is callable, do the best you can and say so.** `model-pick` falls back to the best other-family model at any tier and flags it as a degraded refuter; report it as such. Don't drop independence to get a stronger model (a same-family model is not a substitute), and don't stall waiting for one.

## When the lead is below the tier

The rules above say what tier a task needs. They don't do anything unless the lead
also knows its own tier. A T2 lead that plans the work itself, and spawns
subagents that inherit its model, runs the whole job at T2 without any error.

- **Know your own tier, for the kind at hand.** Look up the model you're running
  as in the kind's ranking (`~/.ai/routing/strengths.json`), else its overall tier
  in *Model tiers* below. If it isn't listed, treat yourself as T2.
- **Below T1, escalate judgment instead of making it.** The T1 points are
  planning, changing approach, a contested call, being stuck after one retry,
  and deciding "done". At each one, bring in a T1 model before you commit, using
  the first path the host supports:
  1. **Claude Code's advisor**, if `advisorModel` is set. It reads the whole
     conversation, so there's no brief to write. Call it before substantive
     work, when stuck, when changing approach, and before declaring done.
  2. **A subagent with an explicit T1 model.** Claude Code: the Agent tool's
     `model` param (`opus`). Cursor: the subagent tool's model param. The
     global instructions are the user's standing request to pick a model per
     spawn, so don't wait for it to be repeated in chat.
  3. **A cross-vendor T1 delegate** from *Model tiers* (e.g. `claude -p --model
     opus`, `codex exec -m <T1 slug>`), via `~/.ai/orchestration.md`.
- **The advisor fixes the tier, not independence.** It's the same family as an
  Anthropic lead, so the review that decides "done" still goes to a different
  family (see *Floors*).
- **Delegate down, not sideways.** T3 work goes to a T3 model or a T2 at low
  effort, not to a spawn that inherits the lead's model. Inheriting is right only
  when the subtask's tier matches the lead's.
- **Say which path you used.** One line in the report, e.g. "plan checked by the
  Opus advisor", or "no T1 path available, planned at T2".

## Reach and health

- **Only route to what this machine can reach right now.** Each model has reach
  types: `cli` (a CLI here runs it headless; `~/.ai/model-catalog.json`), `api`
  (an API key is set; presence only, never the value), and `app` (a person runs
  it, e.g. in the ChatGPT app; the apps signed in here are `APPS=` in
  `my-context.env`, and an empty list means none). An app model is never
  callable by an agent. With no catalog yet, run `/update-model-routing` (reach).
- **A health check reads logins and quota without spending any.** The
  SessionStart hook (or `~/.ai/model-health.sh` where hooks can't run) records
  each CLI's login, plan and per-pool quota in `~/.ai/model-health.json`, cached
  24 hours, plus whether this machine has a display. `model-pick` refreshes it
  when it is older than that. After a delegate fails on auth, run
  `~/.ai/model-health.sh --refresh`.
- **Logged out stops the run; a plan that lacks the model doesn't.** When the best
  candidate can only be reached through a logged-out CLI whose plan could serve
  it, stop and give the user the login command: they can fix it in seconds, and a
  silent fallback would run the job on a worse model. When the plan simply
  doesn't include the model, or its quota is spent, fall back down the order and
  say so in one line. Record a plan refusal with `~/.ai/model-health.sh --deny
  <cli> <model> "<error>"` so the next pick skips it.
- **Offer an app model only when it is a full tier better.** On a machine with a
  display, when the best model for the kind is app-only and a full tier above
  what can be called here, say so and offer the prompt for the user to run there.
  Headless machines never offer.

## Choosing within a tier

- **Independence is per model family, not per CLI.** Families: Anthropic, OpenAI, Google, xAI (Grok), Meta, Cursor (Composer). Opus through `agy` refuting Opus through `claude` is a same-model check.
- **Only route to a model marked reachable.** Model lists show models the account can't call (a free Cursor plan listed Opus but ran only `auto`). The generated table records a probe result for each model.
- **Cost means "which pool has room."** Each CLI bills its own pool: `claude` uses the Anthropic plan, `codex` uses ChatGPT quota, `agy` uses Google AI quota with a separate pool for its Claude and GPT models, and `grok` (Grok Build, formerly Cursor's `agent`) uses its account's pool.
- **Rank by kind before pool health.** Within a tier, the kind's order decides,
  not the pool: the better model for the work runs even on a free pool. Pool
  health only removes candidates. `~/.ai/pools` records each CLI's plan and any
  lockout, one `cli|plan|status|until|note` line per CLI (plan
  `free`/`paid`/`api`/`unknown`, status `ok`/`locked`). The installer writes the
  plans from signals that cost no quota; whoever hits a quota wall writes the
  lock. **Never route to a `locked` line whose `until` date hasn't passed.** Read
  `~/.ai/pools` fresh each time you route; it outranks the generated table's
  Primary/Fallback order, which was fixed when `/update-model-routing` last ran.
- **Keep free pools out of fan-out.** A free pool that runs dry can lock out for
  weeks (Codex, October 2026, twice, after one rival draft). Use it for the single
  task its model ranks first at, never for a wave (`model-pick --fanout` drops it).
- **Spread same-tier work across pools** rather than sending a whole wave to one benchmark leader and running it dry.
- **On a 429 or quota error, stay at the same tier through another CLI.** Never drop a tier to get around a quota limit.
- **A rate limit passes; an exhausted quota has a date.** A plain 429 or "slow
  down" is retried later and recorded nowhere. An error naming a reset time
  ("try again at Nov 17th") is a lockout: replace that CLI's line in
  `~/.ai/pools` with `<cli>|<plan>|locked|<YYYY-MM-DD>|<the error, briefly, no "|">`, so
  the next session routes around it instead of finding the wall again. (agy's
  per-pool quota is already in the health file; write a lock only for a dated error.)

## Keeping it current

- **Strengths are shared; reach is per machine.** `/update-model-routing reach`
  re-probes this machine's CLIs. `/update-model-routing strengths` re-reads the
  boards for every kind and renders a review page (proposed order per kind,
  evidence per move, every place a board contradicts an observation, every stale
  observation); nothing is written until the maintainer approves, and the
  approved data lands in the harness by pull request. Bare `/update-model-routing` runs both.
- **Routing data older than 30 days gets a warning** in every pick and at session start.
- **Observations are proposed, never written unasked.** When the user says one
  model beats another at a kind, propose the version-exact entry for
  `routing/observations.json`; write it only on their approval. Users who don't
  want the maintainer's observations set `"suppress": ["<by>"]` in
  `~/.ai/routing/observations.local.json`, or `AIGI_IGNORE_OBSERVATIONS=1`.

## Calling each CLI

| CLI | List models | Pick model | Pick effort | Gotcha |
|---|---|---|---|---|
| `claude` | none: aliases `fable` `opus` `sonnet` `haiku` follow the newest model on their own | `--model <alias\|id>` | `--effort low…max` | Subagents: the Agent tool's `model` param per spawn, or `model:` in a role file. Advisor: `advisorModel` in settings, or `--advisor <model>` per session; it must rank at least as high as the main model |
| `codex` | `codex debug models` (JSON; `visibility: hide` = don't route) | `-m <slug>` | `-c model_reasoning_effort=<lvl>` | Headless form: see `~/.ai/orchestration.md`. **A ChatGPT login's plan** is the `chatgpt_plan_type` claim in `~/.codex/auth.json`'s `id_token` (undocumented; the installer reads it). An API key has no plan to exhaust |
| `agy` | `agy models` | `--model <slug>` | effort suffix in the slug, or `--effort` | **`-p` must come last.** It treats the next token as the prompt, so `agy -p --model …` sends "--model" as the prompt |
| `grok` | `grok models` | `--model <slug>` | `--reasoning-effort <lvl>` where the model has levels (grok-4.7 has none: the flag is ignored with a warning) | Grok Build, formerly Cursor's `agent` (it still answers to that name; an older install may have only `agent`/`cursor-agent`, whose models came from `agent --list-models` with effort in the slug). `grok about` prints the plan as `Subscription Tier`. **Plan-dependent:** `grok models` lists only what the account can run. Headless form, sandbox and MCP gotchas: see `~/.ai/orchestration.md` |

<!-- generated:begin — /update-model-routing rewrites everything from here down to the end marker -->

## This machine

- **Last updated:** never. This is the repo's seed stub.

Not generated on this machine yet. Run `/update-model-routing` to fill in the
model-tier table (each reachable model with its tier, family, price, and the
exact command string per CLI) and the vendor-by-task recommendations. Until
then, use the rules above with each CLI's live model list, and assume nothing
is reachable until a call succeeds.

<!-- generated:end -->

# Plan: route by kind of work, not one tier per model

**Status:** DRAFT v2, 2026-12-18, Claude. Grilled with Joe (3 rounds, §0). v1 was attacked by a
rival draft (Gemini 4 Neon) and a refuter (Gemini 4 Neon xhigh); both reports are in
`~/.ai-context/agent-global-instructions-model-kinds/agents/`. §12 lists what changed and why.
Nothing is built until Joe approves this file.
**Branch:** `ai/claude-model-kinds` in `../agent-global-instructions-kinds`.
**Inspired by:** Hermes `~/.hermes/plans/model-kinds.md` (work kinds + demands + floor + cost). This
brings the portable half into the harness; Hermes keeps its gates, privacy lanes and floors.
This file is temporary and is deleted once the work lands.

## 0. Joe's decisions (2026-12-17/18)

| # | Decision |
|---|---|
| D1 | Each model gets a **tier per kind**, and each kind an **explicit order inside a tier**. A model keeps an overall tier as the fallback for kinds it isn't rated in. |
| D2 | **Rank before pool health.** Within a tier the kind's order decides; pool health only skips a locked / quota-exhausted pool and keeps free pools out of bulk fan-out. |
| D3 | **10 kinds** (v1 said 11; the list always had 10). Code: `architecture`, `frontend` (both planning), `build` (all execution), `review`. Design: `product-design` (product + UI), `graphic-design` (illustration, images, graphics), `motion-design` (video, animation). General: `research`, `writing`, `mechanical`. |
| D4 | **Demands** filter candidates: `long-context`, `reasoning-high`, `fabrication-low`. |
| D5 | **Refuters** use the ranking of the kind refuted, T1, different family than the author; if none, the best other-family model, and say so. |
| D6 | **Every model included**, each with reach types `cli` / `api` / `app`. |
| D7 | **Evidence order:** Joe's observation > median board rank > price. Proxy-only kinds labelled `proxy`; board-less kinds `unmeasured`, ordered by the installer. |
| D8 | **Observations public, in this repo, version-exact.** Never carried to a successor; a new version of either model marks the entry stale for re-judging. Agent proposes, Joe approves. |
| D9 | `frontend` follows the boards until a bake-off. |
| D10 | **Live per-machine reach**, zero-quota health check cached 24 h; auth/quota error forces a refresh. Logged out → stop with the login command. Plan lacks model / quota out → silent fallback, one line. App models: unavailable headless; with a display, offered only when a full tier above the best callable. |
| D11 | Refresh builds an **HTML review page**; nothing written until Joe approves. |
| D12 | Staleness warning past 30 days; no scheduled refresh. |
| D13 | Agents state **kind → pick → why** when delegating. Advisory; the user's choice wins. |
| D14 | Phase 1 this repo (one PR) · 2 Hermes reads the new data · 3 later: blind bake-off, architecture benchmark run. |

## 1. Why the current design can't express this

- `MODEL-ROUTING.md`: "A tier belongs to the model… one model, one tier, by the median board." Opus can't be
  T1 for design and T2 for architecture.
- "Vendor by task" has 7 text/code categories; no design, image or video kind.
- Reach = "which CLI answers `Reply with: ok`". API-key and app models (Astra 6.3 on Joe's other machine,
  GPT-Image, Nano Banana 3, Gemini Omni, Muse Video) don't exist to it.
- BEH-29's pool-first rule makes a better model on a free pool lose to anything on an unknown pool.
- A mid-week logout is discovered by a failed run.

## 2. Data: what lives where

| Data | Same on every machine? | Lives in | Written by |
|---|---|---|---|
| **Models** (canonical id, name, family, series, version, outputs, overall tier, flagship, demands met, api key env var, apps, price) | yes | repo `routing/strengths.json` → installed to `~/.ai/routing/` | `/update-model-routing strengths`, Joe approves, PR |
| **Kind rankings** (per kind: evidence status, boards, ordered tiers) | yes | same file | same |
| **Observations** | yes | repo `routing/observations.json` → `~/.ai/routing/` | agent proposes, Joe approves, PR |
| **Local overrides** (other users clearing Joe's observations, their own order for unmeasured kinds) | no | `~/.ai/routing/observations.local.json`, `~/.ai/routing/unmeasured.local.json` | the user; never in a checkout |
| **CLI reach** (which slug each CLI calls, effort style, probe result) | no | `~/.ai/model-catalog.json` **v1, unchanged schema** + `~/.ai/model-routing.md` | `/update-model-routing reach` |
| **Health** (login, plan, per-pool quota + reset, api key presence, display, runtime plan denials) | no, changes daily | `~/.ai/model-health.json` (24 h TTL) | `hooks/model-health.sh` |
| **Pools** (plan + durable lockouts) | no | `~/.ai/pools` (unchanged) | installer, quota walls (unchanged) |
| **Apps signed in here** | no | `APPS=` in `my-context.env` (e.g. `chatgpt,gemini`) | the user, via the customizer's existing env pattern |

- **No catalog v2.** Shared model metadata moves to `strengths.json`; the v1 catalog keeps doing only CLI reach,
  so its markdown parity check, `test.sh` pins and Hermes's `model-drift` keep working. v1's reach slugs are joined
  to strengths by canonical id via a new optional `models[].id` field (v1 readers ignore unknown fields).
- **Canonical ids** (`claude-opus-5.5`, `gpt-6.3-astra`) with `series` + `version`, so joins never depend on
  display names and staleness is a deterministic `(series, newer version)` check **against strengths.json, not the
  local catalog** (a machine that can't reach Astra 6.3 must still mark `Opus 5.5 > Astra 6.2` stale).
- **CLI aliases** (`claude --model opus`) roll forward silently. The reach refresh records the version an alias
  resolves to (from the CLI's own report where it has one; otherwise flagged `alias-unresolved`), and the
  resolver treats a mismatch with strengths as "unrated" until the next strengths refresh.
- JSON because the toolchain is bash 3.2 + jq.

### `routing/strengths.json` (contract `contracts/strengths-v1.schema.json`)
```json
{ "schemaVersion": 1, "generatedAt": "2026-12-18",
  "models": { "gpt-6.3-astra": { "name": "GPT-6.3 Astra", "family": "OpenAI", "series": "gpt-astra",
      "version": "6.3", "outputs": ["text"], "tier": "T1", "flagship": true,
      "demands": ["reasoning-high"], "apiKeyEnv": "OPENAI_API_KEY", "apps": ["chatgpt"], "priceIn": 0, "priceOut": 0 } },
  "kinds": { "product-design": { "evidence": "proxy", "requiredOutput": "text",
      "proxyNote": "boards rank the produced web page, not UX reasoning",
      "boards": ["contra-frontier-design", "arena-webdev", "designarena-website"],
      "tiers": { "T1": [["gpt-6.3-astra"], ["claude-fable-5.2"], ["claude-opus-5.5"]], "T2": [["claude-sonnet-5.5"]], "T3": [] },
      "why": { "gpt-6.3-astra": "Contra 1885 #1; Arena WebDev 1949 #1 (2026-12-17)" } } },
  "boards": { "contra-frontier-design": { "name": "…", "url": "…", "measures": "…", "retrieved": "2026-12-17" } } }
```
- Each tier is an ordered list of **rank groups**: models in one group are a genuine tie ("no clear winner"),
  broken by price (D7), then pool health.
- `requiredOutput` (`text`/`image`/`video`) stops a text-only model falling back into `graphic-design` or
  `motion-design` on its overall tier (rival's modality rule).
- Demand thresholds live in `MODEL-ROUTING.md`: `long-context` = AA-LCR / MRCR top band or ≥500k context;
  `reasoning-high` = T1 on the reasoning boards (AA index, HLE); `fabrication-low` = top quartile on an
  independent non-hallucination board.

### `routing/observations.json`
```json
{ "schemaVersion": 1, "entries": [
  { "kind": "product-design", "better": "gpt-6.3-astra", "worse": "claude-opus-5.5", "by": "Joe", "date": "2026-12-17", "note": "" } ] }
```
- Stale is **computed**, not stored: an entry is stale when strengths.json holds a newer version in either
  model's series, or either id is gone. Stale entries never route and show on the review page.
- Applying active entries: a stable topological sort of the kind's order (board order breaks ties); `better`
  is placed directly above `worse`, and its effective tier becomes `min(tier(better), tier(worse))` by rank
  (it is promoted, never demoted). Nothing else moves. Cycles are a validation error.
- `observations.local.json` uses the same format plus `"suppress": ["<by>"]` to ignore another author's
  entries; `AIGI_IGNORE_OBSERVATIONS=1` ignores all shared ones.

## 3. Choosing at runtime: `model-pick`

Repo root beside `swarm` and `lm`, installed to `~/.local/bin` by `customize.sh --global` (`pv_write`), in the
CI shellcheck list and `test.sh` pins, allowed in `settings-permissions.snippet.json` (`Bash(model-pick:*)`).
Read-only except for refreshing the health cache; if `~/.ai/` isn't writable (Codex `workspace-write`) it uses
the stale cache and says so. Headless agy delegates never run it: the lead resolves before delegating.

```
model-pick <kind> [--tier T1|T2|T3] [--demand <d>]... [--refute <author-family>] [--fanout] [--json]
```
1. **Load** `~/.ai/routing/*` (+ local overrides), the catalog, `~/.ai/pools`, health (refreshed first if older
   than 24 h, unless `AIGI_NO_PROBE=1`). Warn when strengths are >30 days old.
2. **Task tier.** `--tier` is the tier the *task* needs, from the existing "Which tier a task needs" questions
   in `MODEL-ROUTING.md` (they stay). Default per kind: T1 for architecture, frontend, product-design and any
   `--refute`; T2 for build, review, research, writing, graphic-design, motion-design; T3 for mechanical. The
   walk starts at that tier: routine build gets the kind's best **T2**, not its T1. If nothing at that tier is
   callable it escalates one tier up, never down (a drop below is reported, never silent).
3. **Candidates** = the kind's rank groups at the walked tier, with active observations applied; then unrated
   models whose overall tier matches and whose `outputs` include `requiredOutput`, by price.
4. **Filters:** demands (all must be met; if none qualify, exit 4 naming the unmet demand); `--refute F` keeps
   family ≠ F at T1, and if empty falls back to the best other-family model at any tier with
   `degradedRefuter: true` (D5); `--fanout` drops free-plan pools.
5. **Reach, per candidate in order** (`cli` reaches, then `api`, then `app`):
   - `cli`, CLI healthy, no runtime plan denial for (cli, model) → **pick**.
   - plan denial, `locked` (future `until`), quota at 0 for that pool → skip with reason; continue.
   - `api`, key env var present (presence only, never the value) → pick; absent → skip.
   - `app` → not callable; remember the best. With a display, offer it when it is a full tier above the final pick.
   - **Logged-out rule:** exit 3 `{"verdict":"login-needed","cli":"codex","fix":"codex login"}` **only if** the
     candidate that would have won has no other healthy reach (Opus via a healthy `agy` while `claude` is logged
     out is not a stop) **and** the logged-out CLI's plan could serve it (`unknown` counts as could). A CLI in
     `~/.ai/clis` that the reach refresh never probed because it was already logged out is treated the same way.
6. **Output:** the pick (cli, slug, effort style), fallbacks, skipped candidates with reasons, warnings, and the
   one line, e.g. `product-design → Claude Opus 5.5 via claude (T1 #3) — #1 GPT-6.3 Astra app-only here, #2 Fable 5.2 needs credits; proxy kind`.
   Exit 0 pick · 3 login needed · 4 nothing feasible (reasons) · 2 usage.
7. **Runtime feedback** (the agent calls these after a delegate fails): `model-health.sh --refresh` on an
   auth error; `--deny <cli> <model> "<reason>"` on a plan refusal (cached until the next reach refresh);
   a quota error with a reset date still writes the durable `locked` line to `~/.ai/pools` (BEH-29's origin).

`MODEL-ROUTING.md` documents the same algorithm for hosts where the script can't run.

## 4. Health check: `hooks/model-health.sh`

Dual-mode like `worktree-reap.sh`: SessionStart hook (Claude, Codex, Cursor; `timeout: 20` in the wiring) and a
CLI installed at `~/.ai/model-health.sh` for agy and hook-restricted hosts.
- Probes only CLIs in `~/.ai/clis`, **in parallel**, each through the installer's timeout lookup
  (`timeout` / `gtimeout` / `~/.local/bin/timeout`) at 8 s, `< /dev/null`, joined with `wait`; a hang or error is
  `unknown`, never `logged-out`. `AIGI_NO_PROBE=1` skips all probes. Signals (verified zero-quota on this box,
  2026-12-17; macOS unverified until the first run there): `claude auth status`, `codex login status` +
  `~/.codex/auth.json` plan claim, `grok about`, `agy usage` (per pool: Gemini vs Claude/GPT, 5-hour and weekly,
  with ISO reset times).
- **agy per-pool quota stays in `model-health.json`**, with its reset timestamp, never as a whole-CLI line in
  `~/.ai/pools` (a 5-hour Claude-pool zero must not lock Gemini all day).
- Display: `AIGI_HEADLESS` override; macOS true when no `SSH_CONNECTION`/`SSH_TTY` and `launchctl managername` is
  Aqua; Linux `DISPLAY`/`WAYLAND_DISPLAY`; MSYS/Cygwin true unless SSH. Dates via `date -r` / epoch, no GNU-only flags.
- API keys: presence booleans for the env vars strengths.json names. Values never read into output (BEH-48, PR #100).
- Emits a context line **only** when something needs the user (a logged-out CLI, strengths >30 days). Never blocks.

## 5. Kinds → boards

| Kind | Evidence | Boards |
|---|---|---|
| architecture | unmeasured | none maintained (CHINI-bench has no current models) → installer order |
| frontend | proxy | Arena Frontend & WebDev, 21st.dev Design-System Reuse, Contra |
| build | measured | Terminal-Bench, AA coding index, SWE-bench Verified, Vals |
| review | proxy | no review board → reasoning boards (AA index, HLE, Vals); family flagship breaks ties |
| product-design | proxy | Contra Frontier Design, Arena WebDev, DesignArena website/agentic, FigmaEval (snapshot) |
| graphic-design | measured | Arena Text-to-Image (+portraits, text rendering), Image Edit, AA Text-to-Image, DesignArena image/SVG/slides |
| motion-design | measured | Arena Text- & Image-to-Video, AA Text-to-Video, DesignArena video |
| research | measured | AA (HLE, Omniscience, non-hallucination), Vals |
| writing | proxy | Arena Text (creative writing) |
| mechanical | measured | AA index against cost per task |

Median rank across boards uses only models every counted board ranks; a model missing from a board is ranked on the
boards that have it, and the row says so. Every number cites its board and retrieval date.

## 6. `/update-model-routing`

Bare invocation runs **both** modes (D11); `reach` or `strengths` runs one.
- **reach** (per machine; current steps 1–5, 10–11): list, probe, price; write the v1 catalog (+ `id`) and the
  generated markdown block. No research.
- **strengths** (shared): research §5's boards via parallel unnamed subagents (code / design / general), build
  `strengths.next.json`, validate with `contracts/check-routing.sh`, then **render the review page with a script**,
  `lib/render-routing-review.sh` (bash + jq `@html`, self-contained, light/dark): per kind current vs proposed
  order, evidence per row, a red block for every board-vs-observation contradiction and every stale observation,
  unmeasured kinds for the installer. Written to `~/.ai-context/model-strengths-<date>/review.html`; served on
  `0.0.0.0` over Tailscale when someone's there, path only when unattended. On Joe's approval: copy into a
  worktree, open a PR (the approval covers the PR). Nothing is written to the repo or `~/.ai/routing/` first.

## 7. Files

| File | Change |
|---|---|
| `MODEL-ROUTING.md` | Stable method rewritten: kinds, demands + thresholds, per-kind tiers and rank groups, task-tier walk, evidence order, rank-before-pools, refuter rule, reach types, health behaviour, boards table, `model-pick`. "Which tier a task needs" and BEH-35 kept. |
| `routing/strengths.json`, `routing/observations.json` | NEW, seeded (§8). |
| `contracts/strengths-v1.schema.json`, `contracts/observations-v1.schema.json`, `contracts/check-routing.sh`, fixtures | NEW (fictional fixtures; `test.sh` inventory + tripwire updated). |
| `contracts/model-catalog-v1.schema.json` | add optional `models[].id`. |
| `model-pick` | NEW (§3). |
| `hooks/model-health.sh`, `install-hooks.sh`, `hooks/README.md` | NEW hook + wiring (SessionStart after `load-memory`; `test.sh` `SessionStart[0]` pin unchanged). |
| `lib/render-routing-review.sh` | NEW. |
| `skills/update-model-routing/SKILL.md` | §6; the 7 pinned strings kept or moved with their pins. |
| `template.md` (+ `examples/`) | Under "Pick each agent's model" (BEH-17): run `model-pick <kind>`, state kind → pick → why, logged-out stops. New headlines only with anchors. |
| `playbooks/orchestration.md` | refuter (49–50), pool ranking (131–137), staleness (143–144). |
| `customize.sh`, `uninstall.sh`, `settings-permissions.snippet.json` | install `model-pick`, `~/.ai/model-health.sh`, `~/.ai/routing/`; `APPS` env; uninstall removes the scripts, keeps user files. |
| `evals/behaviours.md` | rewrite BEH-29 and BEH-34 in place (below); add anchors for kind → pick → why, logged-out stop, observations proposed not written, no app offer within a tier. |
| `test.sh`, `.github/workflows/ci.yml` | goldens (§9), shellcheck glob gains `model-pick`. |
| `CHANGELOG.md` | entry proposed to Joe before the PR is called ready. |

**Anchored rules this replaces** (read `origin:` first, per AGENTS.md):
- **BEH-29 "Rank by quota before benchmark score"** → "Rank by kind before pool health". Its origin (every
  refutation sent to a *locked* codex) still holds: locked lines are never routed, quota errors with a date still
  write the lock. **Residual risk, accepted in D2:** a free pool with no quota signal (codex) can be drained by
  single high-ranked tasks; one rival draft drained it in October. Guards: free pools never take `--fanout`, the
  first quota error writes the lock, `model-pick` reads it fresh (G16).
- **BEH-34 "Cross-vendor review goes to the flagship…"** → D5. **Behaviour change for Joe to see:** the refuter is
  the best other-family T1 *in the refuted kind*, not the other vendor's flagship. Flagship survives as the `review`
  kind's tie-break. Consequence on this box today: Astra is app-only here, so Gemini is the other-family refuter for
  Anthropic design work. Gemini 4 is near Opus on three of four design boards (Arena WebDev Carbon #7 1758 vs
  Opus #2 1818; Arena Frontend Neon #6, Carbon #8; DesignArena HII Neon 48, Carbon 46 vs Opus 50) and far
  behind only on Contra (Neon #14, Carbon #24 of 32; all fetched 2026-12-18). Whether it lands T1 or T2 in
  product-design is the median-board call the seed refresh makes; if T2, the refuter runs with
  `degradedRefuter: true` and says so.
- **BEH-35 "Tier by the median board"** stays, applied per kind.

## 8. Seed data (Joe sees it on the review page before merge)

- Strengths from the 2026-12-17 research, sources cited by URL in the file and PR (no `~/.ai-context` attachments).
  E.g. product-design: Astra 6.3, Fable 5.2, Opus 5.5…; frontend: Astra 6.3, Opus 5.5…; graphic-design:
  GPT-Image-2.5/2.6 Sunburst first, Nano Banana 3 #4–#10 by board; motion-design: Muse Video 2, Gemini Omni Flash.
- `architecture` unmeasured → installer order, Joe's: GPT-6.3 Astra first (he said Astra plans architecture), then
  the reasoning-board order.
- Observations, only where Joe gave versions: product-design `gpt-6.3-astra > claude-opus-5.5` (active),
  `claude-opus-5.5 > gpt-6.2-astra` (stale), `claude-opus-5.4 > gpt-5.2-astra` (stale; name as Joe said it, unconfirmed).
- "Nano Banana stronger for people and novel scenes": no observation (Joe 2026-12-18: the boards decide, they change).
  graphic-design order comes from the boards on each refresh.

## 9. Evals (written first; fictional fixtures; each mutation-tested)

| # | Input | Pass | Fail |
|---|---|---|---|
| G1 | product-design T1: A (free pool, healthy) #1, B (unknown pool) #2 | A | B |
| G2 | #1's only CLI logged out, plan could serve | exit 3 + fix | falls back |
| G2b | #1 logged out on `claude`, healthy on `agy` | pick via agy | exit 3 |
| G2c | logged-out CLI whose plan can't serve #1 | skip, continue | exit 3 |
| G3 | runtime denial (cli, #1) cached | #2 + reason | #1 / exit 3 |
| G4 | #1 app-only, headless | best callable, no offer | offer / app pick |
| G5 | app model a full tier above pick, display | pick + offer | no offer |
| G6 | app model same tier above, display | no offer | offer |
| G7 | `--refute anthropic`, other-family T1 exists | it | any Anthropic (incl. Opus via agy) |
| G7b | `--refute anthropic`, no other-family T1 | best other-family + `degradedRefuter` | exit 4 / Anthropic |
| G8 | observation B > A across tiers: [A T1, C T1, B T2] | B (promoted T1) above A, C unmoved relative to A | B stays T2 / C displaced |
| G9 | observation whose `worse` has a newer version in strengths (not in local catalog) | stale, ignored | applied |
| G10 | each demand alone and combined; none qualify | correct filter; exit 4 naming the demand | silent pick |
| G11 | `--fanout`, free pool #1 | next non-free | free pool |
| G12 | `build`, no `--tier` | kind's best T2 | its T1 |
| G13 | `motion-design`, text-only overall-T1 unrated model | video model | text model |
| G14 | rank group of two, different prices | cheaper | first listed |
| G15 | health >24 h / `--refresh` / `AIGI_NO_PROBE=1` | refreshed / refreshed / not probed | stale used / probes run |
| G16 | free pool #1, quota error with date mid-session | first call routes there; lock written; next pick skips | keeps routing / never routes |
| G17 | lock `until` = today, past, future | skip, route, skip | wrong any |
| G18 | strengths 31 days old | pick + warning | no warning |
| G19 | agy Claude pool 0%, Gemini pool healthy | Gemini models routable | all agy skipped |
| G20 | review page with `<script>` in evidence | escaped | raw |
| G21–G29 | Added after the 2026-12-18 verify: satisfied observation keeps order; wrong-output observation ignored; never-probed logged-out CLI the catalog rules out is skipped; empty APPS offers nothing; fan-out keeps API reach; refuter starts at T1 under --tier; logged-out with exit 1; no catalog names /update-model-routing; chained observations settle | as named | the pre-fix behaviour |
Plus validator fixtures (cycle, unversioned id, unknown kind, rank group with unknown id) and behaviour anchors
(`evals/run.sh` greps; static, as today).

## 10. Three lenses

- **UX (Joe):** one line per delegation says what ran and why; a logout stops loudly with the fix; his judgments are
  versioned and re-asked when a model changes; refreshes are a page, not a diff.
- **DX:** one JSON edit + validator changes an order; v1 catalog untouched, so nothing downstream breaks; other users
  clear Joe's opinions locally without forking. Cost: two data files, a resolver, a hook.
- **AX:** one command, fixed vocabulary (10 kinds, 3 demands), exit codes and JSON reasons; agents never parse tables.
- **Traded away:** learning from outcomes (the resolver is a lookup; bake-offs feed it in phase 3); single-shot free
  pool drains (D2, guarded not prevented); Joe's opinions ship to other users by default, labelled `by: Joe`.

## 11. Falsifiers

- Agents can't pick a kind, or >1 in 5 delegations land in `mechanical` → taxonomy wrong; revisit before phase 2.
- Boards and Joe disagree on the same kind for two refreshes → the proxy measures the wrong thing; mark it unmeasured.
- A "healthy" CLI fails auth in the first week, or a status command turns out to spend quota → drop to on-failure detection.
- Transcripts show delegations without the kind → pick → why line → the rule isn't landing; wire `model-pick` into the delegation path.
- Most picks fall through to the overall-tier fallback → rankings cover the wrong models; widen the research.
- Degraded refuters on most kinds here → D5 needs a second look with Joe.

## 12. What changed from v1 (and why)

| v1 | v2 | From |
|---|---|---|
| "11 kinds" | 10: the list never had an 11th | refuter H4, rival |
| catalog v2 + dual-write | v1 catalog kept; shared metadata in strengths.json with canonical ids | refuter C2/H3 |
| order from #1 always | task-tier walk, routine build gets T2 | refuter C1, rival |
| refuter T1 only, exit 4 | degraded fallback per D5 | refuter C4, rival |
| stop on any logged-out CLI | stop only when no other healthy reach and the plan could serve | refuter H2, rival |
| staleness vs local catalog | vs strengths.json, computed | refuter C2 |
| agy 0% → pools | per-pool quota in health json | refuter H1 |
| no modality rule | `requiredOutput` / `outputs` | rival |
| ties undefined | rank groups, price breaks ties; observations by topological sort with promotion | refuter H5 |
| skill writes HTML | deterministic renderer script | rival |
| installer prompt for apps | `APPS` env; local overrides file | refuter M1 |
| health serial | parallel, timeout lookup, SSH-aware display, `AIGI_NO_PROBE` | refuter H1, rival |
Rejected from the rival: per-machine research of kind rankings (contradicts Joe's "strengths are the same on every
machine"; costs quota on every box) and shipping observations empty (contradicts D8).

## 13. Done

**Build done (the `/goal` checks this; nothing in it waits on Joe):** shellcheck (with `model-pick`), `./test.sh`,
`./evals/run.sh`, `./verify-skills.sh` pass; G1–G20 pass and each fails when its guard is removed; examples
regenerated; `model-pick product-design` on this box prints a pick with a why line and exits 0; `model-health.sh`
finishes in <15 s and prints nothing when healthy; the review page for the seed data is written to `~/.ai-context/`;
a draft Change Log entry is shown in chat; `git status` clean on the branch.
**Handoff (Joe's gates):** approve the seed review page and the Change Log entry → push, PR, CI green.
**Must not change:** `~/.ai/pools` format, the v1 catalog's existing fields, any pinned headline without its anchor.

## 14. Joe's answers at approval (2026-12-18)

1. 10 kinds confirmed.
2. D5 stands; the "Gemini ranks 14th+" claim was Contra only and is corrected in §7.
3. Nano Banana: boards decide, no observation.

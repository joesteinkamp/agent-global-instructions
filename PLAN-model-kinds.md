# Plan: route by kind of work, not one tier per model

**Status:** DRAFT v1, 2026-12-18, Claude. Grilled with Joe (3 rounds, decisions in §0).
Rival draft and refutation pending (§13). Nothing is built until Joe approves this file.
**Branch:** `ai/claude-model-kinds` in `../agent-global-instructions-kinds`.
**Inspired by:** Hermes `~/.hermes/plans/model-kinds.md` (work kinds + demands + floor + cost,
`bin/model-resolve`, `free-lane/models.yaml`). This plan brings the *portable* half of that into
the harness so it works on every machine; Hermes keeps its gates, privacy lanes and floors.
This file is temporary and is deleted once the work lands.

## 0. Joe's decisions (2026-12-17/18)

| # | Decision |
|---|---|
| D1 | Each model gets a **tier per kind**, and each kind has an **explicit order inside a tier**. A model keeps an overall tier as the fallback for kinds it has no rating in. |
| D2 | **Rank before pool health.** Within a tier, the kind's order decides. Pool health only skips a locked / quota-exhausted pool and keeps free pools out of bulk fan-out. Reverses today's "Rank by quota before benchmark score". |
| D3 | **11 kinds.** Code: `architecture`, `frontend` (both planning), `build` (all execution), `review`. Design: `product-design` (product + UI), `graphic-design` (illustration, images, graphics), `motion-design` (video, animation). General: `research`, `writing`, `mechanical`. |
| D4 | **Demands** filter candidates on top of a kind: `long-context`, `reasoning: high`, `fabrication: low` (from Hermes). Long context is a demand, not a kind. |
| D5 | **Refuters** use the ranking of the kind being refuted, always T1, from a different family than the author; if none, best other-family model and say so. Plans always get a T1 refuter. |
| D6 | **Include every model**, each with a reach type: `cli` (an agent runs it headless), `api` (runs if a key is present), `app` (a person runs it). |
| D7 | **Evidence order:** Joe's observation > median board rank > price. Kinds with only proxy boards are labelled `proxy`; kinds with none are `unmeasured` and the installer orders them. |
| D8 | **Observations are public, in this repo, version-exact** (`product-design: GPT-6.3 Astra > Claude Opus 5.5`). An entry never carries over to a successor; a new version of either model marks it stale for re-judging. Old entries stay as history, never routed on. The agent proposes entries when Joe states one; Joe approves. |
| D9 | `frontend` **follows the boards** (Astra 6.3 above Opus 5.5 today) until a bake-off says otherwise. |
| D10 | **Live, per-machine reach.** A SessionStart health check reads zero-quota status signals, cached **24 h**; any auth/quota error from a delegate forces a fresh check. **Logged out → stop and give the login command, no fallback.** Plan lacks the model / quota out → fall back down the order silently, one line saying so. App models on a headless box are unavailable; with a display, offer the prompt only when the app model is a **full tier** above the best callable one. Hosts that block hooks: the agent runs the check itself. |
| D11 | `/update-model-routing` pulls third-party boards, builds an **HTML review page** (proposed order per kind, evidence per move, every board-vs-observation contradiction), writes nothing until Joe approves. |
| D12 | **Staleness warning** at >30 days; no scheduled refresh. |
| D13 | Agents state **kind → pick → why** in one line when delegating. Advisory; the user's explicit choice wins. |
| D14 | **Phases:** 1 harness (one PR, Change Log approved first) · 2 Hermes references the new catalog · 3 later: blind bake-off, CHINI-bench run (API spend). |

## 1. Why the current design can't express this

- `MODEL-ROUTING.md` gives a model **one tier** ("A tier belongs to the model, not the CLI… one
  model, one tier, by the median board"). Opus can't be T1 for design and T2 for architecture.
- "Vendor by task" has 7 text/code categories and no design, image or video kind at all.
- Reach is "which CLI answers a `Reply with: ok` probe". Models reachable only by API key or app
  (GPT-6.3 Astra on Joe's other machine, GPT-Image, Nano Banana 3, Gemini Omni, Muse Video) don't exist to it.
- The pool-health rule (`paid > unknown > free > locked`, benchmark only a tie-break) means Astra
  on a free pool loses to anything on an unknown pool even when it's clearly better at the kind.
- Reach is regenerated only when someone runs the skill; a logout mid-week is found by a failed run.

## 2. Two layers of data

| Layer | What | Same on every machine? | Lives in | Written by |
|---|---|---|---|---|
| **Strengths** | per kind: models in order, tier, evidence, proxy/unmeasured label | yes | **repo**, `routing/strengths.json` (committed, public) | `/update-model-routing strengths` → review page → Joe approves → PR |
| **Observations** | Joe's version-exact judgments | yes | **repo**, `routing/observations.json` | agent proposes, Joe approves → PR |
| **Reach** | which model each CLI / key / app can call here, effort flags, price, overall tier, flagship | no | `~/.ai/model-catalog.json` (v2) | `/update-model-routing reach` (per machine, cheap) |
| **Health** | logged in? quota left? display present? | no, and it changes daily | `~/.ai/model-health.json` (24 h TTL) | `hooks/model-health.sh` |
| **Pools** | plan + lockouts | no | `~/.ai/pools` (unchanged format) | installer, quota walls (unchanged) |

- Strengths are researched **once** and shared through git, instead of every machine re-searching
  the web and drifting. A fresh install gets them with the repo. Reach stays per machine.
- `routing/` is a new top-level dir: two JSON data files + their schemas in `contracts/`.
  JSON because the validator and resolver are bash + jq (no YAML parser on a stock machine).
- Model identity across layers: a canonical **model name with version** (`GPT-6.3 Astra`,
  `Claude Opus 5.5`), the same string the catalog already uses in `models[].name`.

### `routing/strengths.json` (contract `contracts/strengths-v1.schema.json`)
```json
{ "schemaVersion": 1, "generatedAt": "2026-12-18",
  "kinds": {
    "product-design": {
      "evidence": "proxy",
      "boards": ["contra-frontier-design", "arena-webdev", "designarena-website"],
      "order": [
        {"model": "GPT-6.3 Astra",   "tier": "T1", "why": "Contra 1885 #1; Arena WebDev 1949 #1; DesignArena HII 62 #1", "source": "boards"},
        {"model": "Claude Fable 5.2","tier": "T1", "why": "...", "source": "boards"},
        {"model": "Claude Opus 5.5", "tier": "T1", "why": "...; FigmaEval #1 (snapshot)", "source": "boards"}
      ] } },
  "boards": { "contra-frontier-design": {"name": "...", "url": "...", "measures": "...", "retrieved": "2026-12-17"} } }
```
`evidence` is `measured | proxy | unmeasured`. `source` is `boards | observation | installer`.

### `routing/observations.json`
```json
{ "schemaVersion": 1, "entries": [
  {"kind": "product-design", "better": "GPT-6.3 Astra", "worse": "Claude Opus 5.5", "by": "Joe", "date": "2026-12-17", "note": "", "status": "active"},
  {"kind": "product-design", "better": "Claude Opus 5.5", "worse": "GPT-6.2 Astra", "by": "Joe", "date": "2026-12-17", "status": "stale", "staleBecause": "GPT-6.3 Astra shipped"} ] }
```
- Pairwise, not a full order: that's what people actually observe, and it composes with board order
  (an active observation moves `better` above `worse` in that kind; nothing else moves).
- `status: stale` is set by the refresh skill when either model has a newer version in the catalog
  (same family, same product line, higher version). Stale entries never route.
- Cycles between observations are a validation error, shown on the review page.

## 3. The resolver: `model-pick` (bash + jq, repo root beside `swarm`, installed to `~/.local/bin`)

Agents shouldn't hand-merge four files. One command answers "who do I send this to":

```
model-pick <kind> [--demand long-context|reasoning-high|fabrication-low]... [--author-family <f>]
           [--role author|refuter] [--fanout] [--json]
```
Algorithm, pure lookup, no model calls:
1. Read `strengths.json`, `observations.json`, the catalog, health (refresh if older than 24 h by
   running the health script), `~/.ai/pools`.
2. Start from the kind's order; apply active observations; unrated models fall back to their overall tier, after rated ones of the same tier.
3. Filter by demands (evidence fields on the catalog model), by `--role refuter` (T1 only,
   family ≠ `--author-family`), by `--fanout` (no free pools for bulk).
4. For each candidate in order, resolve reach on this machine:
   - `cli` reach, CLI healthy → **pick**.
   - CLI **logged out** → **stop**: exit 3, `{"verdict":"login-needed","cli":"codex","fix":"codex login"}`. No fallback.
   - plan lacks model / locked / quota out → skip, record the reason, continue.
   - `api` reach, key env var present (name only, never printed) → pick; absent → skip.
   - `app` reach → skip as callable; remember the best one. If there's a display and it is a
     full tier above the eventual pick → add `{"offer":"app","model":"GPT-6.3 Astra","app":"ChatGPT"}`.
5. Output: pick (cli, model slug, effort style), ordered fallbacks, the one-line
   **kind → pick → why** string, skipped candidates with reasons, `strengthsAge` and a staleness
   warning past 30 days. Exit 0 pick · 3 login needed · 4 nothing feasible (with reasons) · 2 usage.

Added to the CI shellcheck list (`./*.sh swarm model-pick hooks/*.sh …`) and `test.sh`'s file pins.
`MODEL-ROUTING.md` stays the human explanation; the stable method names `model-pick` as the way to
apply it and the doc tables as the fallback where the script isn't installed.

## 4. Health check: `hooks/model-health.sh`

- SessionStart hook (Claude, Codex; Cursor `sessionStart`; agy has none → instruction fallback).
- Zero-quota signals only, all verified on this box 2026-12-17:
  `claude auth status` (`loggedIn`), `codex login status`, `grok about` (`Subscription Tier`),
  `agy usage` (weekly / 5-hour remaining + reset per pool), plus `~/.codex/auth.json` plan claim (existing).
  Run **in parallel**, each with `timeout 10`, joined with `wait`, so the whole check stays under 15 s;
  a hang is `unknown`, never `logged-out`.
- Display: `$DISPLAY`/`$WAYLAND_DISPLAY`, or macOS with a GUI session (`launchctl managername` = Aqua);
  SSH-only / headless → `display: false`.
- API keys: presence of documented env var names only (`OPENAI_API_KEY`, `GEMINI_API_KEY`, …).
  Never prints or stores values (BEH-48).
- Writes `~/.ai/model-health.json` atomically; skips work if the file is <24 h old unless
  `--force`. Emits a context line **only when something needs the user** ("codex is logged out:
  run `codex login`"). Silent otherwise. Never blocks; 15 s total budget.
- `agy usage` at 0% writes a dated `locked` line to `~/.ai/pools` (Hermes has `bin/agy-quota-lock`
  doing this; the harness version replaces it in phase 2).

## 5. Kinds → boards (the stable method; the skill researches these first)

| Kind | Evidence | Boards (independent first) |
|---|---|---|
| architecture | **unmeasured** | none maintained (CHINI-bench has no current models; SysDesign-Bench stale) → installer orders; Joe's observations |
| frontend | proxy | Arena Frontend & WebDev, 21st.dev Design-System Reuse, Contra |
| build | measured | Terminal-Bench, AA coding index, SWE-bench Verified, Vals |
| review | proxy | no vendor-neutral review board → reasoning boards (AA index, HLE, Vals) + the flagship rule |
| product-design | proxy | Contra Frontier Design, Arena WebDev, DesignArena website/agentic, FigmaEval (snapshot) |
| graphic-design | measured | Arena Text-to-Image (+portraits, text rendering), Arena Image Edit, AA Text-to-Image, DesignArena image/SVG/slides |
| motion-design | measured | Arena Text-to-Video & Image-to-Video, AA Text-to-Video, DesignArena video |
| research | measured | AA (HLE, Omniscience, non-hallucination), Vals |
| writing | proxy | Arena Text (creative writing) |
| mechanical | measured | AA index against cost per task |
| demand long-context | measured | AA-LCR, MRCR |

Rules carried over: a board's own final numbers only; median of the boards' tiers, an even split
takes the lower; every number cited with its retrieval date; "no clear winner" over a manufactured order.
New: proxy kinds say what the proxy measures ("ranks the produced web page, not UX reasoning").

## 6. The skill, split in two

`/update-model-routing` keeps its name (Joe knows it) and gains a mode argument:
- **`reach`** (default, per machine, the current steps 1–5 + 10–11): list, probe, price, write
  catalog v2 + the generated markdown block. Gains `api`/`app` reach rows: api from key presence,
  app from `~/.ai/apps` (one line per app the user has signed in on this machine, e.g. `chatgpt|plus`),
  asked once by the installer. No research.
- **`strengths`** (shared, the current steps 6–7 rebuilt per kind): research §5's boards via
  parallel unnamed subagents by kind group (code / design / general), build the proposed
  `strengths.json`, mark stale observations, then write the **review page**
  (`~/.ai-context/model-strengths-<date>/review.html`): per kind, current vs proposed order with
  moves highlighted, evidence per row, a red block for every board-vs-observation contradiction and
  every stale observation, and `unmeasured` kinds listed for the installer to order. Joe approves or
  edits in chat; on approval the skill writes `routing/strengths.json` in a worktree and opens a PR.
  Nothing is written to the repo or `~/.ai/` before approval.
- The two modes keep their own staleness: strengths age (30 days → warning) vs reach (refreshed by the
  health check daily, by `reach` on demand).

## 7. Files

| File | Change |
|---|---|
| `MODEL-ROUTING.md` | Stable method rewritten around kinds: kinds + demands, per-kind tiers and order, evidence order, rank-before-pools (D2), refuter rule (D5), reach types, health behaviour (D10), boards table (§5), `model-pick`. Generated block gains per-kind summary. |
| `routing/strengths.json`, `routing/observations.json` | NEW, seeded from the 2026-12-17 research + Joe's confirmed observations (§8). |
| `contracts/model-catalog-v2.schema.json`, `contracts/strengths-v1.schema.json`, `contracts/observations-v1.schema.json` | NEW. Catalog v2 adds `reach[].type` (`cli`/`api`/`app`), `reach[].apiKeyEnv`/`app`, `models[].kinds` evidence fields for demands. |
| `contracts/check-model-catalog.sh` | v1 + v2; validates the two new files (version-exact names, cycles, stale rules, every ordered model exists in a catalog fixture or is marked unreachable). |
| `model-pick` (repo root, installed to `~/.local/bin` like `swarm`) | NEW, §3. CI shellcheck glob gains it. |
| `hooks/model-health.sh` + `install-hooks.sh` wiring | NEW, §4. |
| `skills/update-model-routing/SKILL.md` | §6. |
| `template.md` (+ regenerated `examples/`) | Routing pointer: consult `model-pick <kind>` before delegating, state kind → pick → why, logged-out stops the run. Keep existing pinned headlines; add new headlines only with test/eval anchors. |
| `playbooks/orchestration.md` | "Rank by quota" references → rank-before-pools; delegation step calls `model-pick`. |
| `customize.sh` / `install.sh` / `uninstall.sh` | install `model-pick`, the hook, `~/.ai/apps` question; uninstall removes them. |
| `evals/behaviours.md`, `test.sh`, `contracts/fixtures/` | §10. |
| `CHANGELOG.md` | entry proposed to Joe before the PR is called ready. |

**Anchored rules this replaces (AGENTS.md: read `origin:` before removing a rule):**
- **BEH-29 "Rank by quota before benchmark score"** (origin 2026-10-27: every refutation went to a
  *locked* free codex pool because it edged a benchmark). D2 replaces the headline with
  "Rank by kind before pool health", but the origin case still holds: a `locked` line with a future
  `until` is never routed (G15/G16), and a quota error that names a reset date still writes the lock.
  New risk D2 opens: a free pool with **no quota signal** (codex has none; agy has `agy usage`) can be
  drained one task at a time. Guard: free pools never take `--fanout`, every quota error writes the lock
  at once, and `model-pick` reads the lock fresh each call (G16). BEH-29 is rewritten, not deleted.
- **BEH-34 "Cross-vendor review goes to the flagship; delegated work goes to the benchmark"**
  (origin: Argon was Google's flagship but tiered T2 by split boards, so Claude had no T1 reviewer).
  **Behaviour change, called out for Joe:** D5 retires the flagship rule for refutation. The refuter
  is the best T1 *in the refuted kind's ranking* from another family, not the other vendor's flagship.
  Per-kind tiers dissolve the Argon case (a model can be T1 in `review` while T2 overall). The
  `review` kind's order is seeded from the reasoning boards with each family's flagship as the
  tie-break, so the old intent survives as evidence rather than as an override. BEH-34 is rewritten to D5.
  The catalog's `flagship` field stays (schema, validator and its `test.sh` cases at 4260–4352 unchanged).
- **BEH-35 "Tier by the median board"** stays, applied per kind.

**Catalog v1 compatibility:** Hermes `bin/model-drift` reads v1 and readers must reject other versions.
During phase 1 the skill writes **both** `model-catalog.json` (v1, derived from v2) and
`model-catalog.v2.json`. Phase 2 moves Hermes to v2; v1 is dropped one refresh after that.

## 8. Seed data (needs Joe's eyes on the review page before merge)

- Strengths seeded from the two research reports of 2026-12-17 (`~/.ai-context` copies attached
  to the PR): e.g. product-design proxy order GPT-6.3 Astra, Fable 5.2, Opus 5.5…; frontend GPT-6.3
  Astra, Opus 5.5…; graphic-design GPT-Image-2.5/2.6 Sunburst first, Nano Banana 3 #4–#10 by board;
  motion-design Muse Video 2, Gemini Omni Flash. Architecture `unmeasured`.
- Observations seeded **only** where Joe gave versions: product-design `GPT-6.3 Astra > Claude Opus 5.5`
  (active), `Claude Opus 5.5 > GPT-6.2 Astra` (stale: 6.3 shipped), `Claude Opus 5.4 > GPT-5.2 Astra`
  (stale, history; the name "GPT-5.2 Astra" is as Joe said it, not confirmed by any source).
- `architecture` is `unmeasured`, so the installer orders it (D7). Joe is the installer and said
  Astra 6.3 plans architecture: seeded `source: installer`, GPT-6.3 Astra first, then the reasoning-board order.
- The unversioned prior "Nano Banana is stronger for people and novel scenes" becomes a **question on the
  review page**, not an entry (boards disagree: Arena Portraits top 5 are all GPT-Image).

## 9. Three lenses

- **UX (Joe):** one sentence per delegation tells him what ran and why; a logout stops loudly with the
  fix instead of silently degrading; his judgments become first-class, versioned, and get re-asked
  when a model changes; the refresh is a page he reviews, not a diff.
- **DX (people maintaining or installing this):** swapping an order = one JSON edit with a validator;
  a fresh install works on boards alone; `unmeasured` kinds ask the installer instead of guessing.
  Cost: two more data files, a schema bump, a dual-write transition.
- **AX (agents):** one command, short fixed vocabulary (11 kinds, 3 demands, 2 roles), machine-checkable
  exit codes, JSON with reasons; no table parsing, no guessing which tier wins.
- **Traded away:** a public file of Joe's opinions is a judgment call other users inherit unless they
  clear it (the installer offers to start with an empty observations file: they're labelled `by`).
  Determinism over learning: the resolver is a lookup; it doesn't learn from outcomes (bake-offs do, in phase 3).

## 10. Evals (written before the build; part of done)

Routing goldens in `test.sh` against fixture data (fictional model names), each mutation-tested:
| # | Input | Pass | Fail |
|---|---|---|---|
| G1 | kind product-design; Astra rank 1 T1, free pool, healthy; Opus rank 2 T1 unknown pool | Astra | Opus (old pools-first rule) |
| G2 | top pick's CLI logged out | exit 3 `login-needed` + fix | falls back to #2 |
| G3 | top pick's plan lacks the model | #2, reason recorded, exit 0 | exit 3 / stops |
| G4 | top pick `app` only, headless | best callable, no offer | offers app / picks app |
| G5 | `app` model a full tier above best callable, display present | callable pick + offer | no offer |
| G6 | same, only same tier above | no offer | offer |
| G7 | `--role refuter --author-family anthropic` | best T1 non-Anthropic in the kind | any Anthropic model |
| G8 | active observation `B > A`, boards say A first | B first | A first |
| G9 | observation whose `better` has a successor | ignored, flagged stale | still applied |
| G10 | `--demand long-context`, top model lacks it | next qualifying | top model |
| G11 | `--fanout`, free pool rank 1 | next non-free | free pool |
| G12 | kind unmeasured, installer order absent | overall-tier fallback + warning | silent pick |
| G13 | strengths >30 days old | pick + staleness warning | no warning |
| G14 | health file >24 h | refreshed before picking | stale health used |
| G15 | locked pool with past `until` | routable | skipped |
| G16 | free pool, no quota signal, rank 1; a quota error with a reset date lands mid-session | first call routes there; after the error the lock is written and the next `model-pick` skips it | keeps routing to it / never routes there |
Behaviour evals in `evals/behaviours.md` (anchors): kind → pick → why line; logged-out stops; observations
proposed not written; no app offer within a tier. Validator fixtures: cycle, unversioned name, stale miss.

## 11. Falsifiers

- **The kinds don't fit real requests:** agents label >1 in 5 delegations `mechanical` or can't
  choose a kind → the taxonomy is wrong; revisit before phase 2.
- **Boards and Joe keep disagreeing** on the same kind across two refreshes → the proxy is measuring
  the wrong thing for that kind; mark it `unmeasured` and lean on observations / bake-off.
- **The health check lies:** a "healthy" CLI fails on auth in the first real week, or a status command
  turns out to spend quota → zero-quota detection isn't reliable; fall back to on-failure detection only.
- **`model-pick` is skipped:** transcripts show delegations without the kind → pick → why line →
  the instruction isn't landing; make the delegation path call it rather than relying on the rule.
- **Shared strengths drift from what machines reach** (orders full of models nobody here can call) →
  fine by design, but if every pick falls to the overall-tier fallback the split isn't paying.

## 12. Done (phase 1)

**Build done (what a `/goal` checks; nothing in it waits on Joe):** shellcheck, `./test.sh`,
`./evals/run.sh`, `./verify-skills.sh` all pass; goldens G1–G16 pass and each fails when its guard is
removed; `model-pick product-design` on this box prints a callable pick with a why line and exits 0;
the health hook finishes in <15 s and prints nothing when healthy; the strengths review page is written
to `~/.ai-context/`; a draft Change Log entry is shown in chat; `git status` clean on the branch.

**Handoff (Joe's gates, outside the goal):** Joe approves the review page (seed data) and the Change Log
entry → push, open the PR, CI green. Must not change: `~/.ai/pools` format, catalog v1
readers (dual-write), any existing pinned headline without its anchor moving with it.

## 13. Open for Joe at approval

1. `~/.ai/apps`: the installer asks which apps you're signed into on this machine (ChatGPT, Gemini, Claude), since app access can't be detected. OK?
2. Nano Banana for people / novel scenes: give versions (Nano Banana 3 vs GPT-Image 2.6?), or leave it as a review-page question?
4. D5 retires the flagship rule for refutation (§7, BEH-34). Confirm that's what you meant.
3. Other users of the public repo inherit your observations by default, or start empty? (Recommend: inherit, labelled `by: Joe`, installer can clear.)

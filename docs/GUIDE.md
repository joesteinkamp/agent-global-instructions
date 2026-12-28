# The full guide

Everything beyond the [README](../README.md) quick start: how the render works,
every skill, hook, and permission layer, and how to customize the wording.

This is the AI harness for design teams — designers, design engineers, and
design managers. It is one harness for all three, engineering tooling
included; `PERSONA` picks which lenses an agent team starts from, and nothing
else in the render depends on it.

## How it works

Three layers — a shared baseline, your personal answers, and the generated
output:

```
template.md       wording + which sections to include     (shared, committed)
      +
team-context.env  a team's shared answer baseline         (optional, committed by a fork)
my-context.env    your answers: name, env, autonomy …     (personal, gitignored — overrides team)
extras.local.md   personal sections spliced in verbatim   (personal, gitignored)
      │
      ▼   ./customize.sh
rendered files    CLAUDE.md / AGENTS.md                   (snapshots — generated)
```

**The rendered files are snapshots — never edit them directly.** A hand edit
to `~/AGENTS.md` is caught and saved on the next install (see "When you've
edited an installed file"), but it doesn't stay where you put it. To change the output, edit
`template.md` (wording, which sections), `my-context.env` (your answers), or
`extras.local.md` (personal sections the shared template can't express — e.g.
machine-specific serving notes; spliced in after the "Output artifacts"
section). Re-run `./customize.sh` and every personal layer survives.

## The parts

Independent parts — use any subset; `./install.sh` wires them all:

1. **Instructions** (model-facing) — a customizable `template.md` rendered into
   per-tool instruction files. *Advice* the assistant should follow.
2. **Skills** — workflow shortcuts for repeatable work: the design-team skills
   (`/critique`, `/figma-parity`, `/handoff`, `/research-synthesis`,
   `/one-on-one`, `/team-digest`) and the engineering ones (`/pr`, `/sync`,
   `/worktrees`, `/grill-me`, `/improve`, `/verify`, `/update-model-routing`),
   plus the vendored `/ux-audit`.
3. **Guardrails & observability** (hooks) — auto-format, block edits to
   generated/sensitive paths, trip on catastrophic shell, log every tool call to
   JSONL, and surface your memory stores at session start. *Enforcement* the
   model can't skip.
4. **Validation & verification** — two complementary passes: a multi-role review
   team for *taste* (`/improve`, "could it be better?") and an evidence-based
   *verification* pass (`/verify`, "is it correct & true to spec?") that runs the
   change, drives it in a browser, and checks it against your project briefs.
   `/verify` runs on the agent's own initiative before material work is handed
   off; `/improve` is explicit-only. One conservative Stop hook mentions them
   after a material code change, but never runs either.
5. **Settings** (per tool) — a client-enforced permissions layer mapped to each
   tool's native model (Claude & Cursor deny rules, Codex sandbox + approval)
   that backs up the guard hooks with rules the model can't bypass.

## What's here

| File | Purpose |
|------|---------|
| `template.md` | Source of truth for the instructions. Wording + `{{vars}}` + toggleable `<!--SECTION:x-->` blocks. |
| `customize.sh` | Asks a handful of questions (or reads `my-context.env`), fills the template, writes the finalized file(s). Also `--scan-mcp`. |
| `my-context.env.example` | Copy to `my-context.env` (gitignored) to save your answers. |
| `team-context.env` | Optional, committed by a team fork — shared answer baseline loaded before `my-context.env` (personal values win key by key). |
| `extras.local.md` | Optional, gitignored — personal Markdown sections spliced verbatim into every render at `{{EXTRAS}}`. |
| `examples/` | Two finished sample renders + the `.env` inputs that reproduce them. |
| `install.sh` / `uninstall.sh` | One-shot installer for every layer, and its clean reverse (configs backed up; instruction files left in place). |
| `skills/` + `install-skills.sh` | The workflow skills (`skills/<name>/SKILL.md`, one portable file each) → `install-skills.sh` symlinks every one into `~/.claude/skills`, `~/.codex/skills`, `~/.cursor/skills`, and `~/.gemini/config/skills`, together with the vendored `ux-audit` (design group). |
| `.agents/skills/` (+ `.claude/skills/` + `.cursor/skills/` symlinks) + `skills-lock.json` + `skills-manifest.json` | Third-party Skills vendored via [`npx skills`](https://skills.sh), project-scoped so they ship with the repo. `.agents/skills/` is the canonical Agent-Skills-standard tree; `.claude/skills/` and `.cursor/skills/` entries are symlinks into it. Currently: `grill-me` / `grill-with-docs` plus their primitives `grilling` and `domain-modeling`, and `ux-audit` (from [joesteinkamp/ux-audit-skill](https://github.com/joesteinkamp/ux-audit-skill); `install-skills.sh` symlinks it globally for Claude/Codex/Cursor/Antigravity). Re-sync with `npx skills update`; the lockfile pins each skill's upstream source + hash — **one file per skill**, which for `ux-audit` is `SKILL.md` out of a 66-file tree. `skills-manifest.json` closes that gap with a hash over each whole tree, recorded and checked by `./verify-skills.sh` (`--update` after a deliberate import, `--list` to see what is vendored); it is the harness's own file and never edits the upstream lockfile. A self-contained `grill-me` is also installed globally (see `skills/grill-me/` below) so `/grill-me` works in any project, not just this repo's checkout. |
| `hooks/` + `install-hooks.sh` | Guardrail + observability hooks → merged into each tool's config (Claude / Codex / Cursor / Antigravity). |
| `*-permissions.snippet.*` + `install-settings.sh` | Per-tool permissions: Claude & Cursor `deny` JSON; Codex `config.toml` sandbox+approval plus actionable native notifications (idempotent, backed up). |
| `audit.sh` | Read back the tool-call audit log — timeline, stats, or live tail. |
| `converge.sh` | Daemon for the `/worktrees` flow: folds parallel agent branches (`ai/*`) into the integration branch as they advance. |
| `playbooks/` | On-demand contracts the rendered instructions point at instead of inlining (`orchestration.md`, `quality-workflows.md`, `web-preview.md`). `customize.sh --global` mirrors each to `~/.ai/<name>.md` when its section is on (and removes it when off), keeping the resident instruction file short — agents load the detail only when the task needs it. |
| `MODEL-ROUTING.md` | The stable routing method: model tiers (T1/T2/T3), the rules for which tier a task needs, independence by model family, and how to pass a model and effort to each CLI. `customize.sh --global` installs it to `~/.ai/model-routing.md` and keeps that machine's generated block (which models this account can reach, their tiers and prices, vendor-by-task picks). The block is written by `/update-model-routing` and never committed; the repo carries only a seed stub. |
| `CHANGELOG.md` | Human-readable decision history of AI-made changes — each entry records what changed, the original ask, why that approach, and what was rejected. Proposed by the assistant at session end, written only after you approve. `customize.sh --global` seeds a copy into `~/.claude/` (seed-only; never overwrites). |
| `.github/workflows/ci.yml` | CI: shellcheck every script + run `test.sh` on push / PR. |
| `test.sh` | Smoke tests: render engine, the `load_env` parser, example reproducibility, and installer/uninstaller smoke tests. |

Rendered output (`AGENTS.md`, `CLAUDE.md`), your `my-context.env`,
`extras.local.md`, `mcp-rules.local`, the generated role ports, and the
`audits/` artifacts are **gitignored** — they're personal or generated;
produce them locally. (`/verify` reports never land in a project tree: they go
to `~/.ai-context/<repo>-verify/`.) Want to see finished output first? Read
[`examples/aggressive-tailscale.md`](../examples/aggressive-tailscale.md)
(aggressive autonomy, Tailscale serving, all sections on) or
[`examples/balanced-local.md`](../examples/balanced-local.md) (balanced
autonomy, local serving, improve + tools + worktrees + orchestration off).

## 1. The instruction set

`customize.sh` asks (or reads from `my-context.env`):

- **Who you are** — name, pronouns, role, timezone, and `PERSONA`: which
  design-team role you work in (`designer`, `design-engineer`, or
  `design-manager`). `ROLE` is free text for the profile line; `PERSONA` picks
  the lenses an agent team starts from — `product-designer`, `ux-researcher`,
  `ui-designer` for a designer; `frontend-engineer`, `ui-designer` for a design
  engineer; `design-manager`, `product-designer`, `ux-researcher` for a design
  manager — with a `refuter` always added. That one line is all it changes, and
  the task can still add or swap lenses. Older values still parse
  (`product-designer` → `designer`, `engineer` → `design-engineer`, `generic` →
  `designer`); an unknown value warns and falls back to `designer`.
- **How you preview/test web & HTML work** — Tailscale, local, or none. The
  HTML-artifact preference stays either way; only the *serving* method changes.

Then it offers the **recommended setup** (every section on, aggressive
autonomy) — press Enter and you're done. Choose "customize" instead to walk
every option:

- **About you** — what you care about; your environment (asked, never assumed).
- **How you like work done** — autonomy posture (aggressive/balanced); whether
  to encourage agent teams (and which roles); subagents for long work. The
  agent-teams section makes a **team the default** for multi-dimension work and
  has the agent derive the roster from the task rather than asking, always
  including a `refuter` lens — because an agent must never be the sole checker
  of its own work. Those roles are installed as real definitions for Claude
  Code, Codex, Cursor and Antigravity by `install-roles.sh`, rendered from one canonical source in `roles/`, so a role
  behaves the same in every tool; the per-tool mechanics live in the on-demand
  playbook `~/.ai/agent-teams.md`. The install also sets
  `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` (seed-only, never overwriting a value
  you set), since Claude Code's team construct is off by default. Both
  postures also render a **Long-running work** section — when a task
  outlives the turn, the agent reaches for the host tool's long-run primitive
  with an explicit done-condition instead of ending with "next steps" — and
  offers the pasteable `/goal` line at kickoff, when a plan is approved or a
  backlog handed over, since a goal offered at handoff arrives after the work
  it was for, and scopes it to the whole approved outcome rather than the next
  phase — choosing
  by stopping rule: `/goal <condition>` for a terminal end state (Claude Code
  and Codex; Cursor is still rolling it out — it runs turns until the condition
  is judged met), `/loop` for a recurring check on a cadence (Claude Code,
  Cursor). The install seeds `~/.claude/loop.md` (bare `/loop`'s default
  maintenance prompt, seed-only) and wires the `autonomy-reminder` SessionStart
  hook.
- **Where your memory lives** — a local file/db store (e.g. a notes folder at
  `~/.ai-memory/`), a notes app over MCP (e.g. Notion, Obsidian), both, or
  generic. Set non-interactively with `MEM_KIND` + `MEM_PATH` / `MEM_TOOL` (or
  override the bullets via `MEM_BLOCK`).
- **Which sections to include** — memory-OS discovery, agent teams,
  parallel worktrees, **orchestrating other AI CLIs** (one session delegating
  headless subtasks to the other installed CLIs — `codex exec`, `agy -p`
  (Antigravity), `claude -p` — for parallel speed and cross-vendor review
  (a model never solely checks its own work). The install records the machine's
  CLI roster at `~/.ai/clis` so sessions read it instead of re-probing, and
  installs the model-routing method to `~/.ai/model-routing.md`, which agents
  consult when picking a delegate's tier, model, and CLI. Each machine fills in
  its own data (what its accounts can reach, tiers, prices) with
  `/update-model-routing`; a re-install refreshes the method and keeps that data.
  `~/.ai/` is the machine-level governance/contract layer; operational exhaust
  (logs, hook state) stays in `~/.ai-logs/`. Delegation is coordinated through
  a shared temporary context dir `~/.ai-context/<repo>-<task-slug>/`; set
  `INC_ORCHESTRATION=n` to opt out),
  **local models as delegates** (machines that serve local models — Ollama,
  llama.cpp's `llama-server`, MLX's `mlx_lm.server`, or a remote box over
  Tailscale — get them wired into the same delegation flow. All of these speak
  one OpenAI-compatible API, so the install probes for running servers
  (Ollama at `:11434`; the llama.cpp/MLX default `:8080`), writes the
  machine's registry to `~/.ai/local-models`
  (`name|backend|base_url|model|tier`, tier `strong`/`light` derived from the
  model's parameter count), and installs the `lm` shim to `~/.local/bin` —
  `lm -p "…"` fronts whichever endpoint matches, `lm list` shows health,
  `lm bench` measures tok/s into the registry. Endpoints the probe can't see
  (custom ports, an MLX Mac on the tailnet) are hand-registered via
  `LOCAL_MODELS` in `my-context.env`. A machine with no local models simply
  gets no registry file and every related instruction no-ops — nothing is ever
  installed or started to create one. Machine-specific quality/speed scores
  land in `~/.ai/model-routing.local.md` via `/update-model-routing`; set
  `INC_LOCAL_MODELS=n` to opt out of the bullets and the layer),
  improve-after-larger-changes, tools & MCP servers, output artifacts,
  **design system & UI** (the project's system wins; where it ships
  `guardrails/`, that registry is the design policy and findings cite ban IDs —
  the section holds no copy of the bans, only the a11y floor that survives a
  project shipping none — **on by default for everyone**; set `INC_DESIGN=n` to
  opt out), project-specific instructions, docs-first, correction capture,
  change log.

## 2. Skills

Portable workflow shortcuts, shipped as **skills only**. `skills/<name>/SKILL.md`
is the single source of truth, written once in a dialect every tool reads, and
`./install-skills.sh [tool ...]` symlinks each one into `~/.claude/skills`,
`~/.codex/skills` (invoked `$<name>`), `~/.cursor/skills`, and
`~/.gemini/config/skills` (Antigravity loads them on demand via progressive
disclosure). Every tool reads
the same file, so there are no ports to drift. Add a skill once as
`skills/<name>/SKILL.md` and every tool picks it up.

There are no slash-command files any more: Cursor also scans `~/.claude/skills`
and `~/.codex/skills`, so a command beside a skill shows the name twice. The
installer removes the command files and copied Codex skills earlier versions
left behind.

| Skill | Does |
|---------|------|
| `/pr` | Tidy gate (format/lint/test, stop if broken) → move off the default branch if that's where the work sits (**it never pushes the default directly**) → **review the change in a separate context** and fix the real problems → stage → commit → push → open the PR/MR → **tend it**: fix CI failures this change caused, reply on review threads it acted on, merge the base in to clear conflicts (never rebases or force-pushes; three pushes per cause at most; a `/loop /pr --watch <n>` carries it past the turn) → **merge only on your explicit go-ahead** (squash, delete branch), then reap the merged local branch and the worktree it lived in. Works with GitHub (`gh`) or GitLab (`glab`). The all-in-one. |
| `/sync` | Fetch + rebase the current branch on the latest default branch, then sweep the worktrees whose branches that fetch just proved merged. |
| `/worktrees` | One worktree per parallel agent (`ai/<agent>`), converged into a single integration tree a lone dev server watches — several models, near-live. Pairs with `converge.sh`. Tears each tree down once its branch is **proven merged**; dirty, unmerged, locked and current trees are reported, never forced. |
| `/grill-me` | A relentless interview to sharpen a plan or design before you build it — asked in rounds rather than one at a time, recommended answers offered, environment facts looked up rather than asked, nothing acted on until we reach a shared understanding. |
| `/improve` | Spin up a multi-role review team on the recent diff (architect, back-end, front-end, +UI/UX) for prioritized improvement opportunities. **Backgrounds by default**: pins a snapshot SHA, reviews it while work continues, lands findings as a notification + durable `findings.md`. |
| `/verify` | Prove the change is correct & true to spec — build/test, drive the route in a headless browser (responsive screenshots, console/a11y gates, visual regression), and check it against the project briefs (PRODUCT/DESIGN/CODE.md). Writes a served HTML report. **Synchronous by default** (it gates handoff); `--bg` defers it behind an explicit done-condition for long runs. |
| `/update-model-routing` | Regenerate this machine's routing data in `~/.ai/model-routing.md`: probe which models each CLI can actually reach, price them from OpenRouter, place each in a tier from web-researched benchmarks, and refresh the vendor-by-task picks. Shows the diff for approval before anything is kept. Runs anywhere; nothing it writes is committed. |
| `/critique` | Design crit on work in progress (a URL, route, screenshot, Figma link, or files). Plain: open feedback — what's working, what to explore — with no pass/fail. `--gate`: a severity-ranked review against whichever of `PRODUCT`/`DESIGN`/`WRITING.md` and `guardrails/` exist, citing ban IDs and naming the briefs that are missing. HTML report. |
| `/figma-parity` | A built screen (URL or route) against its Figma node and the tokens → a drift report on spacing, type, color, states and missing variants. Without Figma it falls back to `DESIGN.md`/`DESIGN.json` tokens and says so. |
| `/handoff` | A prototype (Figma or a URL) → a spec engineers can build from: states, tokens, edge cases, a11y, and open questions for what the design doesn't show. |
| `/research-synthesis` | Notes and transcripts → themes, each backed by evidence (a verbatim quote and its source), with confidence and open questions. Never invents participants or quotes. |
| `/one-on-one` | 1:1 and feedback prep for a named report from connected sources: talking points and specific, evidence-backed feedback. Read only apart from an optional Gmail draft; may publish a private artifact; never sends. |
| `/team-digest` | What shipped, what's blocked and what's next across connected sources for a date range (default: the last 7 days). Read only. |
| `/ux-audit` | *(design group)* UX audit **from a screenshot**. The full [`ux-audit`](https://github.com/joesteinkamp/ux-audit-skill) skill is vendored at `.agents/skills/ux-audit` and symlinked into `~/.claude/skills`, `~/.codex/skills`, `~/.cursor/skills`, and `~/.gemini/config/skills` at install — Claude/Codex/Cursor/Antigravity run the real engine (15 heuristic frameworks, 0–100 scores, annotated screenshots). Writes + serves a self-contained HTML report. |

**Skill groups.** Everything in `skills/` is `core`, always installed —
including the six design-team skills, which install for everyone and do not
depend on `INC_DESIGN`. The
**`design`** group
(`/ux-audit`) installs **by default for everyone** — everyone should design
better; `--no-design` (or `INC_DESIGN=n`) forces it off and prunes any already
installed, so opting out self-heals. The design pack composes with the
external [project-starter-pack](https://github.com/joesteinkamp/project-starter-pack)
(briefs + `DESIGN.json`); the
[ux-audit skill](https://github.com/joesteinkamp/ux-audit-skill) itself is
**vendored in-repo** at `.agents/skills/ux-audit` (pinned in
`skills-lock.json`; re-sync with `npx skills update`) and this repo is its
installer — `install-skills.sh` symlinks it into `~/.claude/skills`,
`~/.codex/skills`, `~/.cursor/skills`, and `~/.gemini/config/skills`.

**Improving the ux-audit skill — one-way sync.** The skill is a **separate
project** developed in its own working checkout of the GitHub repo (e.g.
`~/projects/ux-audit-skill`); that checkout is not part of this harness and
nothing here reads from it. Improvements are made there and **pushed to
GitHub**; this repo then pulls the released state with `npx skills update`
(hash-pinned in `skills-lock.json`). Never edit `.agents/skills/ux-audit/`
in place — it's a synced vendor copy and the next update overwrites it.

## 3. Guardrails & observability (hooks)

One set of scripts serves **Claude Code, Codex, Cursor, and Antigravity** — a
`HOOK_PLATFORM` env var (set by the installer) makes each block in the right
dialect (exit-2 for Claude/Codex, `{"permission":"deny"}` for Cursor,
`{"allow_tool":false,"deny_reason":…}`+exit-0 for Antigravity).
`./install-hooks.sh [claude|codex|cursor|antigravity]` merges them into each
tool's config (idempotent, backs up first). Codex surfaces file edits via
`apply_patch`, so path-guard + auto-format are wired there too; Cursor has no
blocking pre-edit event, so its write-protection comes from the permissions
layer while the hook guards secret *reads*. **Antigravity** has its own hooks
schema and its config path lives under `~/.gemini/antigravity-cli/` for
historical reasons — it's in the **default target set**, installing where
present and skipping gracefully otherwise. Full detail in
[`hooks/README.md`](../hooks/README.md).

| Hook | Fires | Does |
|------|-------|------|
| `guard-paths` | before edits | Block edits to `build/ dist/ .next/ node_modules/ .git/`, `.env*`, lockfiles (resolves `..`/symlinks first). |
| `guard-bash` | before shell | Trip on catastrophic `rm -r` (root/home/parent) and force-pushes. Best-effort tripwire, not a sandbox. |
| `format-edited` | after edits | Auto-format the edited file with the project's Prettier/ESLint. |
| `log-tool` | every tool call | **Observability** — append one JSONL record per tool event (secrets redacted, log is `0600`). |
| `quality-nudge` | turn end | Emit at most one **non-blocking advisory** for a material code diff (default ≥4 files or ≥120 lines). Small, docs-only, and artifact-only diffs stay quiet. The note may mention relevant optional verification/review and the Change Log gate, but cannot auto-run a workflow or continue the turn. Claude + Codex + Cursor (Cursor: `followup_message` on `stop` with `loop_limit:1`). |
| `worktree-reap` | turn end | Remove the worktrees whose branches are **provably merged** — ancestry, or the forge reporting the PR merged (a squash merge fails ancestry and is merged anyway) — then emit one **non-blocking advisory** naming what it reaped and what it left, and why. Nothing is forced: the current, primary, locked, dirty and unmerged trees survive. Rate-limited per repo (`WORKTREE_REAP_MIN_INTERVAL`, default 900s); `WORKTREE_REAP` switches it between `auto`, `advise` and `off`. Also installed as the tool-agnostic CLI `~/.ai/worktree-sweep.sh --sweep [--apply]` — dry run unless `--apply` — which `/sync` and `/worktrees` call. Claude + Codex + Cursor. |
| `load-memory` | session start | Surface your out-of-tool memory stores (the store registered in `~/.ai/memory-os`, plus a project `MEMORY.md`/`memory/`; it never probes for a product's directory) so the agent reads them first. Claude + Codex + Cursor; silent when none exist. |
| `precompact-archive` | before compaction | Archive the raw transcript to `~/.ai-logs/transcripts/` before Claude compacts, plus a `PreCompact` audit record. Claude only; never blocks. |
| `log-session-end` | session end | Append a `SessionEnd` record (with the end reason) to the audit log, closing the trail. Claude only. |
| `autonomy-reminder` | session start | Remind the agent that the tool has two long-run primitives — `/goal <condition>` for a terminal end state, `/loop` for a recurring check — so ongoing work gets one of them with a done-condition instead of a "next steps" handoff. Advisory context only. Wired under both autonomy postures, like the long-autonomy section it reinforces. Claude + Codex + Cursor — every tool with SessionStart context injection (Codex shares Claude's wire shape); Antigravity has none, so the hook exits silently there. |

Read the audit trail with `./audit.sh` (`--stats`, `--follow`, `-n N`). The log
lives at `~/.ai-logs/tool-calls.jsonl` (`$AI_TOOL_LOG`); set `AI_LOG_RESPONSES=0`
to drop tool responses.

### Permissions (client-enforced, per tool)

The guard hooks are a best-effort tripwire. `./install-settings.sh [tool ...]`
adds the **client-enforced** half, mapped to each tool's native model:

- **Claude** — a `permissions` block in `~/.claude/settings.json` whose `deny`
  rules (mirroring `guard-paths` — `.env*`, lockfiles, `build/ dist/
  node_modules/ .git/`) the model can't bypass, plus an `ask` gate (`sudo`).
  Tune via `settings-permissions.snippet.json`.
- **Cursor** — the same `deny` set in `~/.cursor/cli-config.json` (the CLI agent;
  the GUI agent is allowlist-only, so there the read-guard hook is the net).
  Tune via `settings-permissions.cursor.snippet.json`.
- **Antigravity** — a read-only command `allow` list (`git log/show/diff/status`,
  `cat`, `grep`, …) in `~/.gemini/antigravity-cli/settings.json`, so a headless
  `agy -p` reviewer delegate can read a repo; headless mode can't prompt, so
  anything unlisted is auto-denied. Your own rules are kept. Tune via
  `settings-permissions.antigravity.snippet.json`.
- **Codex** — `approval_policy = "on-request"` + `sandbox_mode = "workspace-write"`
  in `~/.codex/config.toml` (a managed, sentinel-delimited block; skipped if you
  already set those keys). Codex's sandbox is directory-scoped, so fine-grained
  path-deny stays with the `guard-paths` hook. The same installer preserves the
  enabled `warp@codex-warp` plugin but disables only its pre-routing
  `PermissionRequest` notifier, which fires even when automatic review approves
  the action. Warp's `Stop` hook continues to announce completed turns; native,
  unfocused-only TUI `approval-requested` notifications cover genuine approval
  waits without duplicating completion alerts. The routing is seeded only when
  the enabled Warp plugin and its exact handler are discoverable in Codex's
  active marketplace checkout; otherwise this compatibility workaround fails
  closed. Explicit existing TUI or hook-state values win. Tune the coarse policy
  via `codex-permissions.snippet.toml`.

Merges are idempotent and backed up; `./uninstall.sh` removes exactly the keys
owned by the installer.

## 4. Validation & verification

Two passes, deliberately different. **`/improve` is opinion** — "could this be
better?" — it reasons about the diff and needs no ground truth. **`/verify` is
evidence** — "is it correct & true to spec?" — it runs the change, drives it, and
diffs it against the design and the briefs, and it can *fail*. They compose:
verify proves it's right, improve asks whether it's good (verify first — no
point polishing a change that doesn't render).

- **`/improve`** spins up parallel subagents — technical architect, back-end,
  front-end, and a UI/UX lens when UI changed — each returning concrete,
  prioritized fixes with `file:line`, then deduped into one summary. It runs
  **in the background by default**: the review is pinned to a snapshot taken at
  invocation (so `file:line` findings can't chase a moving tree), the session
  keeps working, and findings arrive as a completion notification plus a durable
  `findings.md` stamped with the snapshot SHA. Still explicit-only — async
  changes how it runs, not when it's allowed to start.
- **`/verify`** runs a lens stack, each emitting **PASS / FAIL / N/A** with
  evidence: ① builds & runs (detects the project's tooling); ② renders in a headless
  browser (`playwright-cli`) — responsive screenshots, console & network gates,
  axe-core a11y (required on touched routes — report rule ID, impact, selector); ③ visual regression vs the last run or the default branch;
  ④ matches the design system `DESIGN.md` articulates — token usage against the
  articulated structure (`DESIGN.json`, a Figma node via MCP, or an imported
  design system's tokens) and component usage against its component library;
  ⑤ conforms to the briefs (`PRODUCT.md`/`DESIGN.md`/`CODE.md` + guardrails —
  pairs with the [project-starter-pack](https://github.com/joesteinkamp/project-starter-pack));
  ⑥ does what it claimed (re-runs the PR/task acceptance criteria). It writes a
  self-contained `~/.ai-context/<repo>-verify/<slug>-<date>/report.html` — outside
  the tree, so it never blocks a worktree's removal or gets committed — and serves it over your
  preview method — verdict + link inline, findings in the artifact. It stays
  **synchronous by default** — verify is a handoff gate, and a gate that hasn't
  finished can't gate. `/verify --bg` is the escape hatch for long runs:
  snapshot-pinned and materialized in a disposable worktree at that SHA (verify
  runs code, so it grades a real frozen tree, not the moving one), marked by a
  durable `PENDING.md` open-gate file `/pr` refuses to ship past, and tied to
  a done-condition the handoff waits on (deferred, never fire-and-forget),
  booting any server it needs on a port that doesn't collide with the live one.
- **`quality-nudge`** (Stop hook — Claude, Codex, Cursor) emits one advisory after a
  material code diff. It stays silent for small, documentation-only, and
  artifact-only work; never auto-runs either pass; and never blocks or continues
  a turn. On Cursor the advisory is injected via `followup_message` (`loop_limit:1`;
  the script honors `loop_count` so it cannot chain).

## Customize the wording

Edit `template.md` and re-run `customize.sh`.

- **Add an optional block:** wrap it in `<!--SECTION:name-->` …
  `<!--/SECTION:name-->` (one marker per line) and add a matching `keep` toggle
  in `customize.sh`'s `render()`. `test.sh` asserts every section is wired in.
- **Add an inline `{{VAR}}`:** reference it in the template and add its name to
  the `SUBST_VARS` list near the top of `customize.sh` (that one list drives the
  value passthrough and the substitution). Add it to `my-context.env.example`
  too if users should set it.
- **Add a multi-line block var** (like `{{MEMORY_PATHS}}` / `{{MCP_RULES}}` /
  `{{EXTRAS}}`): put the placeholder alone on its own line and handle it with a
  `line == "{{X}}"` branch in `render()`, not `SUBST_VARS`.

Run `./test.sh` after any change.

## The machine-wide layout

`customize.sh --global` (run by `install.sh`) renders **one** file,
`~/AGENTS.md`, and points each tool at it:

- `~/.codex/AGENTS.md` is a **symlink** — Codex only ever reads that file.
- `~/.claude/CLAUDE.md` is a small **real file** containing `@~/AGENTS.md`
  (Claude Code's documented import syntax) — not a symlink, because Claude
  appends `#` memories and `/memory` edits to this file; through a symlink
  those writes would mutate the shared `~/AGENTS.md` and be wiped by the next
  render. Anything you (or Claude) add below the import line survives
  re-renders untouched. Claude Code shows a one-time approval prompt per
  project for the external import — accept it.

It also maintains the `~/.ai/` governance layer: the CLI roster (`clis`), the
local-model registry (`local-models`) + the `~/.local/bin/lm` shim, the
model-routing mirror (`model-routing.md`, plus the machine-local
`model-routing.local.md` that `/update-model-routing` writes for local models),
and the on-demand playbooks (`orchestration.md`, `agent-teams.md`,
`quality-workflows.md`, `web-preview.md`) that the short resident sections point
at.

`install-roles.sh` adds the team-role layer beside it: `roles/<role>.md` is the
canonical definition and lands in `~/.claude/agents/`; `render-roles.sh`
renders a port for each other tool — `~/.codex/agents/<role>.toml`,
`~/.cursor/agents/<role>.md` (with Cursor's `readonly` flag), and
`~/.gemini/config/agents/<role>.md` (with Antigravity's own tool names). The
ports matter — Codex resolves an unknown agent name to its generic built-in
without erroring, so without the `.toml` files every Codex "role" is the same
agent under a different label, and only the Cursor port carries `readonly`. No
port pins a model, so a role runs on whatever the session is running. `uninstall.sh` removes them, backing up any you hand-tuned.

### When you've edited an installed file

The installer keeps a ledger of what it writes, in `~/.ai/install-state/`:
`~/AGENTS.md`, roles, playbooks, `~/.ai/model-routing.md` (outside its
generated block), hook scripts, the Antigravity wrappers,
`~/.ai/worktree-sweep.sh`, `lm`, and the permission rules it adds to each
tool's settings. On a re-install:

- **A file still holding what the installer last wrote,** or any version this
  repo has shipped, is updated quietly. For `~/AGENTS.md`, "shipped" means a
  render of a recent commit with your current personal layers.
- **A file you edited is a question, not an overwrite.** At a terminal, the run
  leaves it alone, finishes, and then asks about every edited file at once:

  ```
  [r] replace with the new version (yours is saved)       ← Enter
  [a] replace, then keep your added lines
  [k] keep yours this time   [p] pin: keep yours, never ask again   [d] show the diff
  [R/A/K] same answer for every remaining file   [x] stop — leave this and the rest as they are
  ```

  `[a]` keeps your added lines in a marked block at the end of a playbook,
  which later installs carry forward. For `~/AGENTS.md` it moves them into
  `extras.local.md`, where every future render includes them. Role files,
  scripts and `model-routing.md` don't offer `[a]`. `[k]` holds until the
  installer ships a newer version of that file, then you're asked again.
- **Nobody at the terminal** (`--yes`, an agent's `!` line, cron): the file is
  replaced after it's saved, unless `INSTALL_ON_CONFLICT=append|keep` in
  `my-context.env` (or `--on-conflict=`) says otherwise. The run's last lines
  name each replaced file with the command that recovers it, and the exit
  code is still 0.
- **Every replaced file is saved** in `~/.ai/install-state/preserved/`,
  together with the version it diverged from and the one that replaced it.
  Saved copies are never rotated away, unlike `*.bak.*` files.
- **A symlinked destination** (say, a role managed by your dotfiles) is never
  written through, and an `lm` that isn't ours is never replaced.
- **A permission rule you deleted stays deleted.** One you added yourself
  survives when the installer retires the same rule.

The commands around it:

| Command | What it does |
|---|---|
| `./install.sh --plan` | Shows what each ledgered file would get (CURRENT, OURS, SHIPPED, CUSTOM, …). Writes nothing. |
| `./install.sh --resolve [<path>…] [--append\|--keep\|--pin\|--replace]` | Re-decides a file an earlier run replaced. No flag asks. |
| `./install.sh --pin <path>` / `--unpin <path>` | The installer never writes a pinned file. |
| `~/.ai/install-state/last-run.json` | What the last run did to each file, with recovery commands. Agents read this instead of the output. |

`INSTALL_AI_CHECK=local` (the `lm` shim) or `INSTALL_AI_CHECK=command` with
`INSTALL_AI_CHECK_CMD` adds an advisory check to an edited Markdown file: it
asks a model whether your added lines are already said by the new version, and
only ever changes which option is recommended. It's off by default; with
`command`, your text goes wherever that command sends it.

`uninstall.sh` reverses the pointers: each gets back the original file the
first install displaced, else its newest backup, or is removed if there's
neither; `~/AGENTS.md` itself is left in place. Ledgered files you edited are
saved to `preserved/` before they're removed, and the state dir stays (it's
your recovery store) unless you pass `--purge`. The `lm` shim is removed
(marker-checked); the regenerable `~/.ai/` metadata stays.

## Notes

- `my-context.env` (and `team-context.env`) are **parsed, not executed** — only
  known `KEY=VALUE` keys are read (no sourcing), so a stray command in them
  can't run. Values may be single/double quoted and span multiple quoted lines.
- **Precedence:** explicit shell environment variables outrank both context
  files (`INC_DESIGN=n ./customize.sh` wins over a file value), and
  `my-context.env` outranks `team-context.env` key by key.
- Renders and config merges are **atomic** (temp file + move) and back up an
  existing file before overwriting (keeping the 5 newest backups).
- The hooks are a **best-effort safety net, not a security boundary** — they see
  a tool's structured input and match heuristically. See `hooks/README.md`.
- Runs on **bash 3.2+**, so macOS' stock `/bin/bash` works. No Homebrew is
  required: when `jq` is missing on macOS Intel (`x86_64`, 10.12+), macOS Apple
  Silicon (`arm64`, 13+; macOS 15+ already ships `/usr/bin/jq`), or Linux
  `x86_64`/`arm64`, `./install.sh`, `./install-hooks.sh`, and
  `./install-settings.sh` download the official SHA-256-verified standalone `jq`
  binary to `~/.local/bin/jq` (asking first interactively; automatic with
  `--yes`). Other platforms/architectures install `jq` manually (the installer
  prints the release URL, and MacPorts instructions on macOS). All hooks and
  CLIs automatically check `~/.local/bin/jq` even when `~/.local/bin` is not on
  `PATH`. Set `AIGI_NO_DOWNLOAD=1` to disable auto-download and print the manual
  `curl` command instead.

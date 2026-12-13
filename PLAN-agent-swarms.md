# Plan — instructions that drive agent swarms

Status: **built, in review** (brainstorm 2026-12-01; built 2026-12-04). Branch `ai/claude-swarms`.

## The ask

Update the global instructions so they better drive agent swarms. Today's model:
a 3–5 lens team, one level deep, the lead synthesizes, one review round, then
check in.

## Decisions so far (Joe, round 1, 2026-12-01)

| Question | Answer |
|---|---|
| What "swarm" means | **Longer unattended runs** + **self-organizing** (agents claim from a shared backlog), not raw agent count or a routine cross-vendor mix |
| Scope | **Rules + playbook + tooling** (a script or skill, not just prose) |
| Cost | **Keep it lean**: fewer, smarter agents; swarm only when the task clearly splits |
| Host | **Claude Code first**; other hosts get a hub-and-spoke fallback |

**Tension to design around:** tooling plus long runs tends toward more agents
and more spend, and "lean" pulls the other way. The tooling has to carry a
budget and a stop condition rather than rely on the prose.

## Brainstorm inputs

- `harness-steward`: host capabilities vs. current rules
- `technical-architect`: coordination architecture
- `ux-researcher`: evidence (internal history + external)
- `refuter`: attacks the shortlist

## Shortlist (draft, pre-refuter)

Full inputs: `/tmp/swarms-brainstorm/{technical-architect,harness-steward}.md`
(the ux-researcher report was returned inline; key points folded in here).

Shape: **one lead, one level deep, depth from sequential waves**: a new
"swarm" rung on the orchestration ladder, not a new system.

| # | Change | Surface | Evidence |
|---|---|---|---|
| S1 | **Budget and stop in the brief**: pool cap, max waves, stop-and-report condition. A run with none stops after one wave. | agent-teams brief schema + template headline | internal: Codex pool lockout, 3 unasked refuter rounds, OpenClaw $1,441 |
| S2 | **Backlog of self-sufficient task files**: `~/.ai-context/<run>/tasks/<id>.md`. Workers write only `agents/<name>.md`. Workers claim through Claude Code's task list; the lead pushes waves elsewhere. No hand-rolled locks or leases. | orchestration playbook | architect; Cursor's flat-lock failure (convention) |
| S3 | **Define "wave"; fold STATE.md and re-check scope at each wave boundary; one refuter round per wave**, not per task | template + playbook | MAST step repetition, Cursor overrun (convention) |
| S4 | **Done = acceptance check passes in integration**, not an agent's claim. `converge.sh` gains an optional test gate. | template + `converge.sh` | C-compiler "near-perfect verifier", BEH-31/32 precedent |
| S5 | **A gate parks one task; the swarm finishes the rest**, and parked asks reach Joe in one batch | template (Gates) | architect; Joe's "ask in rounds" rule |
| S6 | **Every worker leaves a named artifact + Status line; no artifact = failed.** The lead prints a tally line each turn for the `/goal` checker. | template + roles | internal: F1/F2 silent exit-0 failures |
| S7 | **No self-waking or retry-on-failure without a human-set cap** | template (Long-running work) | OpenClaw death spiral |
| S8 | **Count lenses (3–5) separately from concurrent workers; justify a spawn by what is independent**; document host ceilings (20 subagents, 16-agent dynamic workflows) | template + playbook | harness-steward; Anthropic effort scaling |
| S9 | **Enforce with hooks, not prose**: `TaskCompleted`/`SubagentStop` blocking checks for artifact-exists + Status line | `hooks/` + `install-hooks.sh` | harness-steward; repo roadmap thesis (prose vs. code drift) |
| S10 | **`/swarm` skill**: init run dir + brief + backlog + budget, a tally script, wave fold. Lean by default. | `skills/swarm/` | Joe: scope includes tooling |
| S11 | **Fix drift found on the way**: stale Claude Code claims in agent-teams.md, the Codex `sandbox_mode` claim (probe first), the integrator vs "never auto-resolve" contradiction, STATE.md's three homes, a sentence stopping `--bg` sessions from auto-pushing, and an anchor for "one level deep" | playbooks, template, evals | harness-steward + architect |
| S12 | **Host-enforce depth**: `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH=1` and `worktree.baseRef: "head"` via `install-settings.sh` | installer | harness-steward |

**Rejected:** lead-of-leads / recursive planners (can't be built in Claude Code
teams; widens how far approvals get relayed); a shared blackboard every agent
writes; lease/TTL locks; one refuter per worker (brings back extra review
rounds); self-waking workers.

## Open decisions for Joe

1. Integrator agent: may it resolve conflicts in files it owns, or does "never auto-resolve" hold?
2. Swarms for coding CLIs only, or align with the Hermes kanban swarm?
3. Run `./install.sh` now? The installed globals are stale against `a91e36a`.

## Spawn audit (2026-12-01): the first falsifier fired

Script: `/tmp/spawn-audit/audit.py` over `~/.claude/projects/**/*.jsonl`.
That is 60 sessions, Oct to Dec 2026. History before that isn't on this box.

- 19 of the 60 sessions spawned anything. 40 of the 57 spawns were `web-fetch`
  stand-ins, not team spawns.
- **Only 3 of 60 sessions (5%) ran a real team.** They had 5, 5 and 7 spawns.
  The largest parallel fan-out was 4. No error came from any harness cap.
- Model set explicitly on 30% of spawns, even though "Pick each agent's model"
  is a resident rule.
- Codex: no spawn events found across 36 rollouts (low confidence).

**Reading:** the binding problem is **under-spawning**, not the 3–5 ceiling.
That holds even with "Default to a team" resident. Swarm infrastructure built
on top of teams that rarely start would sit idle. Priority shifts toward:
make starting a team or swarm cheap and automatic (S10 as the on-ramp), make
runs safe to leave unattended (S1, S6, S7), and enforce model choice in code
(it is ignored 70% of the time).


## Refuter verdict (2026-12-01): shortlist refuted, revised below

Concrete failures:
- **S9 hooks false-block.** On v2.1.271+ (this host runs 2.1.330) a subagent
  delivers its report through `SubagentHandback`, so `last_assistant_message`
  usually lacks the Status line. Every blocking `SubagentStop` check would loop
  until the 8-continuation cap. `TaskCompleted` input carries no artifact path.
- **S2 self-claim needs Task tools, which are likely off.** Current Opus has
  them off by default (`CLAUDE_CODE_ENABLE_TODO_TOOLS` not set). The last
  `TaskCreate` was 2026-08-16 and `~/.claude/tasks/` holds only empty dirs.
  Teams also need an interactive session and don't survive `/resume`.
- **S3 "one refuter round per wave"** rebuilds #79 (three unasked refuter
  rounds) by design, against `template.md:248`.

Corroborating audit from `~/.ai-logs/tool-calls.jsonl` (510 sessions,
Jun–Dec): 15% spawned any agent, 13 sessions went past 5, and **Workflow tool
calls: 0, ever**.

Missed by the shortlist: **dynamic workflows** are the host's native budgeted
fan-out. They survive `-p` and background runs and are resumable, with
per-agent token use in `/workflows`. That is the "long unattended" substrate,
not teams.

## Revised plan

**Ship in this PR (playbook-first; template touched only by drift fixes and at most one pointer):**

| # | Change | Surface |
|---|---|---|
| R1 | Brief schema gains **Budget** and **Stop when**, kept in the brief file (a goal's own counters reset on resume and the goal clears on exhausted credit) | `playbooks/agent-teams.md` |
| R2 | A short **"Long unattended runs"** section: define *wave*; lead prints a tally line per turn for the `/goal` checker; a gate parks one task while the rest proceed and parked asks go out in one batch; workers never schedule their own wake-ups | `playbooks/orchestration.md` |
| R3 | **Substrate choice:** dynamic workflows for long unattended fan-out (budgeted, resumable, headless-safe, gate-free work only); teams for interactive debate; delegates for a cross-vendor view. Ceilings table (20 subagents, 16 workflow agents, 3–5 lenses as the norm) | `playbooks/agent-teams.md` + `orchestration.md` ladder |
| R4 | **Drift fixes:** auto-granted plan approval; the idle notification now carries the answer; fork/`isolation` launches a subagent; `/rewind`; STATE.md gets one home; "commits" → "commits, pushes" in Gates; a teammate inherits a bypass lead's mode | playbooks + one template word |
| R5 | **Anchor "Delegation goes one level deep"** in evals before anything touches it | `evals/behaviours.md`, `test.sh` |

**Probes (cheap, reversible; run before deciding the rest):**
- P1: are Task tools available with `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` on this model, and do teammates self-claim?
- P2: does Codex honour a per-agent `sandbox_mode` (spawn `refuter` under `workspace-write`, ask it to write)?
- P3: a small dynamic-workflow pilot on a real read-heavy task, measuring tokens, stop behaviour and output quality.
- P4: why teams don't start. Is it the host's "don't spawn unless asked" policy overriding "Default to a team"? Compare spawn rates in sessions where Joe asked for a team explicitly.

**Probe results (2026-12-13):**
- P1: on Opus 5.5 (headless, Claude Code 2.1.330) the task-list tools are off by default and on with `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`, as the docs say. Teammate self-claim is untested: teams don't spawn under `-p`, so it needs an interactive session.
- P2: Codex does **not** honour a role's `sandbox_mode`. A `refuter` (`read-only`) spawned under a `workspace-write` parent wrote a file; its role's reasoning effort did apply (codex-cli 0.162.1).
- P3: blocked. The Workflow tool was absent in headless runs on Opus and Sonnet 5.5, even when allowed by name, so "use a workflow" fell back to 11 parallel Explore subagents (41 s, $1.56, accurate on a 3-file spot check). Interactive `/workflows` is untested.
- P4: the hypothesis isn't supported. In 8 qualifying sessions from the last 90 days, 4 spawned agents, 2 of them with no in-chat request; no transcript showed the host policy blocking a spawn. N is too small to measure a rate, and Bash-launched delegates (codex, agy) weren't counted.
- The playbook now records P1–P3. P4 needed no instruction change.

**Deferred until the probes report:** backlog/self-claim (S2), `/swarm` skill (S10), blocking hooks (S9), `converge.sh` test gate (S4), host depth env var (S12). `worktree.baseRef` is cut.

**Joe decides:**
1. Integrator: resolve conflicts only in files it owns, or keep "never auto-resolve"? (Cursor dropped its integrator as a bottleneck.)
2. Refutation on multi-wave runs: keep "one round, then check in", or allow one per wave on unattended runs?
3. The self-organizing backlog: build it here, or is that the Hermes kanban's job?
4. Run `./install.sh` to bring the installed globals up to date (needed before any pilot)?


## Decisions, round 2 (Joe, 2026-12-04)

| # | Decision | Effect |
|---|---|---|
| 1 | Integrator: **between B and C**: resolve a conflict when both sides are agent commits and the merged result passes the checks with no regression; a human in the mix, or no check that can prove it, stops | New resident rule "Resolve a conflict between agents only when you can prove no regression" (BEH-41); `converge.sh` still only flags, and the resolving agent applies the rule |
| 2 | **Remove "One review round, then check in."** Multiple rounds are fine when the goal is clear | Replace with a rule that keeps a stopping condition: rounds continue while a checkable done-condition exists; with none, one round then check in |
| 3 | **Build the self-organizing backlog here.** "This repo is for all computers in the world" | S2 comes back, built **portable**: plain files + a POSIX-ish shim, no dependence on Claude Code Task tools (likely off on current Opus) or on Hermes |
| 4 | **Run `./install.sh`**: done 2026-12-04 at `02b7668` | 7 files updated, 0 user files replaced (`last-run.json`) |

## The backlog: `swarm` shim (spec)

A shim at the repo root, `swarm`, installed to `~/.local/bin/swarm` the way
`lm` is (marker line, never overwrite a foreign binary, removed by uninstall).
Bash 3.2-compatible (stock macOS), no `jq`, no network.

**The run dir is the existing context dir**, `~/.ai-context/<slug>/`, extended:

```
TASK.md      the brief (lead), now with Budget and Stop when
STATE.md     rolling summary (lead)
tasks/<id>.md   one self-sufficient task per file (lead writes; nobody else)
claims/<id>/    won by an exclusive create of `claim` (bash `set -C`, never an
             external `mkdir`'s exit status); holds `agent` and `token`
results/<id>.md the worker's output (the claiming worker writes it)
done/<id>       marker written by `swarm done` once checks pass
parked/<id>     a gate the task hit: the question for the user
agents/  artifacts/   unchanged from the delegate contract
```

A task file opens with `key: value` header lines, then `---`, then the brief:
`id`, `title`, `deps` (space-separated ids), and `check` (optional; a shell
command that must exit 0 for the task to count as done; run from `--repo`
or the cwd).

| Command | Does | Exit |
|---|---|---|
| `swarm init <slug>` | create the run dir and seed `TASK.md` (Goal, Budget, Stop when, Acceptance) if missing; print the path | 0 |
| `swarm add <id> <title> [--deps "a b"] [--check CMD]` | lead writes `tasks/<id>.md` with a body from stdin | 0; 1 if it exists |
| `swarm claim <agent> [<id>]` | claim the first open task whose deps are all done (or the named one); print its path | 0; 3 nothing claimable, with the reason |
| `swarm done <id> <agent>` | requires the claim is this agent's, `results/<id>.md` is non-empty, and `check` passes; writes `done/<id>` | 0; 5 a check failed |
| `swarm park <id> <agent> <question>` | records the gate; the task and its dependents stop; others continue | 0 |
| `swarm asks` | every parked question, in one batch | 0 |
| `swarm release <id>` | lead frees a stuck claim | 0 |
| `swarm wave` | lead starts a wave; refuses past `Max waves:` in `TASK.md` | 0; 4 budget spent |
| `swarm status` | **one tally line** for the `/goal` checker: `swarm <slug>: N tasks · d done · c claimed · p parked · o open (r runnable, g gated) · wave w/max → <verdict>` (verdict: empty, done, budget spent, waiting on user, stuck, running) | 0 |

**Run dir resolution:** `--run <dir>`, else `$SWARM_RUN`, else the cwd if it has `tasks/`.

**Non-goals:** a cross-machine backlog (a shared network filesystem breaks
exclusive-create atomicity; state it); lease expiry (the lead releases); waking or
scheduling anything; replacing a host's native task list where one works.

**Host fit:** in-tool Claude/Codex/Cursor workers call `swarm claim` themselves
(pull). Headless `agy` can't run it under its allowlist, so the lead claims on
its behalf (push). The Claude permission snippet allows only the subcommands that run no task content; `swarm done` keeps its prompt.

## Review round 2 (2026-12-04): cross-vendor refuter, Gemini 4 Carbon via agy

Verdict: refuted, 9 findings (`~/.ai-context/aigi-swarms-review/agents/refuter.md`).
All but one were accepted: the commit gate vs WIP commits ambiguity predates this change and is left alone.
- Agent provenance: git can't tell the user's commits from an agent's. Fixed with an `Agent:` trailer that integrators check.
- The goal checker can't read `Stop when`. `swarm status` now ends in a verdict, and the goal condition names the verdicts.
- Push flow for `agy`, permission prompts, and checks running out of the guard hooks' sight: protocol rewritten, `swarm done` stays prompted.
- Shim races (wave cap, done vs release, stale results), parser bugs, a hardlink dependency, CRLF headers, cycles: fixed in `swarm` with tests.
- Stale text in `loop.md`, `skills/worktrees`, `skills/improve`, and the `converge.sh` marker leak: fixed.

## Review round 3 (2026-12-04): same reviewer, on the round-2 fixes

Verdict: refuted again, but narrower (`refuter-round3.md`). Round-1 findings 5 and 7 were fixed outright; the rest were partly fixed or regressed.
- **The hand-written provenance check was wrong, reproduced in a scratch repo:** a plain `git log -- <file>` hides a merge the user resolved by hand (`--full-history` shows it), and an `Agent:` line inside a prose paragraph isn't a trailer. Replaced by `swarm provenance <branch>`, tested against real git fixtures, with agents committing via `--trailer`.
- **`budget spent` fired when the final wave started.** It now needs an explicit refusal marker; a brief without `Max waves:` says `→ no budget`.
- **Same-agent and done/release races, plus repeated-flag parsing:** fixed in the shim.
- **agy output path, unattended `swarm done`:** documented. Review rounds are capped by the brief (default 3).
- **Left as pre-existing, not this change:**
  - `agent-teams.md` points at `orchestration.md` even when that playbook is toggled off.
  - `AUTONOMY=balanced` drops the hooks-policy check for `/goal`.
  - A run of blank lines in `examples/balanced-local.md`.

## Falsifier

- The spawn audit shows past sessions almost never spawned or hit the 3–5
  ceiling. Then the problem is under-spawning, not scale: ship S1/S6/S7/S8 and
  defer S2/S10.
- In a pilot, the lead spends more turns folding results than workers spend
  producing them, or two workers duplicate one task despite the backlog.
- The pilot runs past its budget or past a gate without stopping.

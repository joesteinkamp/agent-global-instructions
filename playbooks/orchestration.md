# Orchestration playbook

On-demand contract, installed to `~/.ai/orchestration.md` by `customize.sh
--global`. The resident instructions (`~/AGENTS.md`) point here so the full
contract doesn't sit in every session's context. **Read *One system: choosing
the shape* before the first team of a session, and all of it before the first
delegation or swarm; then follow it for every wave.** The confirmation gates in the resident instructions apply unchanged.

This is the single entry point for distributing work across agents, whichever
side of a vendor boundary they sit on. Start with "choosing the shape" below to
decide *what* to spawn; `~/.ai/agent-teams.md` carries the per-tool mechanics of
spawning in-tool agents, and the rest of this file carries everything specific to
delegates in another CLI.

## One system: choosing the shape

Agent teams and cross-vendor delegates are not two systems. They are two
transports for the same thing — putting more than one lens on a problem — and
choosing between them is a routing decision made per task, not a standing
preference. Roles are the interface either way (next section); the transport is
an implementation detail you pick from the work in front of you.

**Default: an in-tool team.** Spawn same-vendor agents in the current tool for
almost everything multi-dimensional. They start in milliseconds, inherit the
project's instruction files, cost the least per lens, and their results land back
in one thread. Per-tool mechanics live in `~/.ai/agent-teams.md`.

**Escalate to cross-vendor when one model's blind spots are the risk.** Lenses
from a single vendor correlate — they tend to miss the same things and agree for
the same reasons, because they share a prior. Reach for another CLI when the work
trips any of these:

- **Foundational framing.** A first product or project plan — positioning,
  architecture, the stack, the data model, the information architecture, the
  briefs a repo will be built against. There is no code to check yet, evidence is
  thinnest, and every later decision inherits the frame. Lock-in is highest
  exactly when confidence should be lowest, which makes this the cheapest moment
  to buy another vendor's judgment and the most expensive one to skip it.
- **Breadth.** The change is app-wide or cross-cutting: architecture, the data
  model, an auth or routing layer, a dependency swap — anything touching most of
  the codebase rather than a corner of it.
- **Reversibility.** Getting it wrong is expensive to undo — a migration, a
  public API, a released artifact, a security boundary, or a decision the rest of
  the work will be built on.
- **Contested ground.** Competing explanations survive the first pass, or the
  in-tool team converged suspiciously fast on something nobody stress-tested.
- **Refutation that has to count.** A same-model refuter is a real check on the
  *agent* and a weak check on the *model*. When a claim has to survive being
  wrong, the refuter comes from a different vendor: the best other-family T1
  in the refuted kind (`model-pick <kind> --refute <author family>`), per
  `~/.ai/model-routing.md`.

**On a plan, ask for a rival — not a review.** Refutation is the right shape for
a conclusion that already exists; a plan has none to attack yet, and a reviewer
handed someone else's plan tends to improve it rather than question whether it is
the right plan. So send the *same brief* to two or three vendors independently,
before any of them sees the others' work, and diff what comes back. **This is why
the resident rules put the plan in a file**: the brief you send and the drafts
you diff have to be artifacts, and three plans living in three transcripts cannot
be compared at all. Agreement across vendors is the strongest signal you can get
this early; divergence is usually a decision you were making implicitly without
noticing. Reconcile in the
main thread, surface the divergences to the user, and only then let a `refuter`
attack the plan you picked.

**Do both when the work earns it — the compound shape is the normal answer at the
top of that list, not an exotic case.** The in-tool team produces; the outside
vendors attack:

1. Spawn the in-tool team — roles derived from the task, disjoint scopes.
2. Fold their results into `STATE.md`. That summary is the brief the outside
   vendors read, so the cross-vendor wave costs one summary rather than a
   re-explanation of the whole task.
3. Launch cross-vendor delegates against it in the `refuter` role, prompted to
   break the conclusion rather than confirm it.
4. Reconcile in the main thread. Surface disagreements to the user; never
   silently pick a winner.

**Many tasks, or a run that has to outlast the turn: a swarm.** When the work
splits into more independent tasks than a team has lenses — a migration, a
sweep, a backlog of fixes — or has to keep going unattended, don't widen the
team. Write the tasks to a backlog, let a few workers claim them in waves, and
put the run under a goal with a budget. "Swarms" below is the protocol; it is
plain files and one shim, so it works the same in every tool and with workers
from any vendor. Where the host has its own fan-out runtime (Claude Code's
dynamic workflows), that can run a wave's work, gate-free tasks only, since a
headless run has nobody to answer a prompt.

**Cost is why this is a ladder and not a default-everything.** Each rung
multiplies tokens and wall time, and the compound shape adds a context dir, a
summary, and a reconciliation pass on top. The ladder starts below the team: work
that is small, sequential, or concentrated in one file takes no agents at all.

## Roles are the interface

The same role palette applies to both transports, so `refuter` means the same
thing whether it is a subagent in this session or another vendor's CLI. That
shared meaning is the point of keeping roles in files at all.

- **In-tool:** reference the role by name and the host loads it itself, from
  `~/.claude/agents/<role>.md`, `~/.codex/agents/<role>.toml`,
  `~/.cursor/agents/<role>.md`, or `~/.gemini/config/agents/<role>.md`.
- **Cross-vendor: the host cannot do this for you.** `codex exec` has no
  agent-selection flag, and `claude --agents` defines the roster a session may
  spawn — not the role its `-p` turn assumes. **A delegate is a generic agent
  unless you put the role in the prompt**, so pass the definition in:

      role=$(sed '1,/^---$/d' ~/.claude/agents/refuter.md)
      timeout 900 claude -p "…" --append-system-prompt "$role" \
        < /dev/null > "$CTX/agents/refuter.log" 2>&1 &

  For a CLI with no system-prompt flag, put the same body at the top of the
  prompt instead. Name the delegate's output file after the role
  (`agents/refuter.md`) so the context dir records which lens produced which
  finding.

## Delegates & the roster

- **Hand subtasks to the other installed AI CLIs in headless one-shot mode** — e.g. `codex exec "…" --json`, `claude -p "…" --output-format json`, `agy --output-format json -p "…"` (Antigravity, Gemini CLI's successor), or `grok -p "…" --output-format json` (Grok Build, formerly Cursor's CLI; it still answers to `agent`). The installer records the roster at `~/.ai/clis` (bare names, one per line — including the tool you are running as: exclude yourself when delegating) — read that file instead of re-probing every session (fall back to `command -v codex agy claude grok agent …` only if it's missing). Run delegates as background shell jobs so they proceed in parallel — but launch them in the hardened form below, never bare.
- **Launch every delegate in the hardened form.** A bare `claude -p "…" &` is the single most common way a wave dies silently:

      timeout 900 claude -p "…" < /dev/null > "$CTX/agents/<name>.log" 2>&1 &

  Each part earns its place. `timeout` bounds a delegate that will never return on its own — **a starved agent CLI does not exit non-zero, it retries in place until something kills it**, so with no bound the orchestrator waits forever. `< /dev/null` closes stdin, which these CLIs otherwise read as extra prompt input when they are not on a TTY. Redirecting both streams to a file makes the failure legible: stdout alone is lossy, and a backgrounded job's stderr goes nowhere. **`wait` on each job and check its exit status** — 124 is the timeout, and any non-zero means read the log before you trust the wave. A delegate that produced no `agents/<name>.md` is a failure to investigate, never a delegate that had nothing to say. `timeout` is GNU coreutils, which stock macOS lacks; `customize.sh --global` installs a portable one at `~/.local/bin/timeout` where none exists (same 124 on expiry). If `command -v timeout` still fails, use `gtimeout`, never a bare launch.
- **A silent wave is a sandbox problem until proven otherwise.** If delegates hang or return nothing, check the host's sandbox network policy before anything else: Codex's `workspace-write` disables network by default, and every delegate is a network client. `codex exec` prints the answer in its own header — `(network access enabled)` is what you want to see. The installer sets `sandbox_workspace_write = { network_access = true }`; a machine that predates that, or a hand-edited config, silently starves every delegate it launches. Network is not the only starvation, and **two of these exit 0**, so the missing `agents/<name>.md` is the check that catches them. Grep the log for the exact text:
  - `Not inside a trusted directory and --skip-git-repo-check was not specified` — codex refuses a non-repo working dir, which is what every context dir is. Every `codex exec … --cd <ctx-dir>` needs `--skip-git-repo-check`; it is a trust check, not a sandbox bypass.
  - `bwrap: setting up uid map: Permission denied` — the Linux host can't give codex's sandbox a user namespace (on Ubuntu 24.04+, `kernel.apparmor_restrict_unprivileged_userns = 1` and no AppArmor profile lets that `bwrap` create one). Codex starts, every command it runs fails, and it **exits 0**. Drop codex for the session; the host fix is the user's, since it needs `sudo`. The fix verified on 2026-10-10 keeps the system-wide restriction on: install the system `bubblewrap` package, then load an AppArmor profile granting `userns` to `/usr/bin/bwrap`. **Only exempt a root-owned path.** A profile on a binary the user can write (linuxbrew's `bwrap`, anything under `$HOME`) hands the exemption to any process running as that user, which is what the restriction exists to stop. The commands are in `PLAN-cross-vendor-delegates.md` step 3 in the repo. Check it with `bwrap --unshare-user --ro-bind / / true`.
  - `headless mode cannot prompt … so it was auto-denied` — headless `agy` has no allow rule for the command, read or write it tried. `"read_file"` means it read outside the repo and every `--add-dir`: either it was launched outside the repo (run it from the repo, see the launch form under Isolation), or the brief pointed it at a file elsewhere, such as `~/.ai/…` (probe, 2026-10-27: a read of `~/.ai/clis` was denied, a read inside an added dir was not). `"write_file"` means it wrote outside `~/.ai-context/`, or the installer's write rule is missing. `install-settings.sh antigravity` unions a read-only allowlist (`git log/show/diff/status`, `cat`, `grep`, …) into `~/.gemini/antigravity-cli/settings.json`. If that isn't installed, or the delegate needs a command outside it, drop it or use the inline tier below. The error suggests `--dangerously-skip-permissions`; that is a full-bypass flag, never the fix. **Launch agy with `--output-format json`, and the denial is machine-checkable:** the process still exits 0 with `"status":"SUCCESS"`, but the JSON carries a `denied_actions` array (probe, 2026-10-27). The log can open with a plain-text `jetski:` line, so pull out the JSON line first: `grep '^{' "$CTX/agents/<name>.log" | jq -e '(.denied_actions // []) | length == 0'` passes only a clean run. In the inline tier, the answer is the JSON's `response`: `jq -r .response` it into `agents/<name>.md`. **Don't bound agy with `--print-timeout`:** on expiry it also exits 0 with `"status":"SUCCESS"` and an empty `response` (same probe), so it hides a timeout as a success. Keep the outer `timeout`, whose 124 can't be mistaken. **On a denial, resume, don't rerun.** A denied run's conversation survives, with everything it already read. Resume it once, from the same directory with the same flags plus `--conversation <the JSON's conversation_id>`, and a prompt that names what was denied: "Your `<action>` call was denied; finish without it, using only your file-view and file-write tools, and write your report to `<path>`." Probed 2026-10-27: the resumed run finished with no denial and wrote its file. If the resume is denied too, move to the inline tier; never resume a third time. **No setting makes the main agent's denials soft** (same probe): agy treats only subagent denials softly, and handing the work to a subagent still ended the run. `--sandbox` changed nothing on a host whose user namespaces are restricted (the codex `bwrap` case above), and `--mode auto` approves file edits, so neither is the fix.
  - `Authentication required` / `Not logged in` from `grok` (or the old `agent`) — the stored login is missing or stale. `grok whoami` says which; `grok login` is the user's to run (the old Cursor CLI needed `NO_OPEN_BROWSER=1 agent login`, which prints a URL to open anywhere). Drop Grok Build for the session until they do.
  - `permission required: <tool> … was not run, as a headless run cannot ask for approval` — headless `grok` hit a call no allow rule covers. Like agy, **one refusal ends the run**: the JSON says `"is_error": true`, `"subtype": "error"`, `"stopReason": "cancelled"`, and holds only the text written before it. Check `is_error`, not the exit code. A write the OS sandbox refuses is different: the tool returns an error, the model carries on, and the run can still end `success`, so check the output file too.
  - `Sandbox mode is enabled but not available on this system … possibly due to AppArmor configuration` — the old Cursor `agent` CLI's sandbox hit the same Ubuntu user-namespace restriction as codex's `bwrap`. **Grok Build's `--sandbox strict` and `--sandbox workspace` both ran on that same host** (probe, 2026-12-13: reads and writes outside the profile were refused). If a build fails this way again, drop it for the session. **Don't fix it on the host:** a sandbox binary under the user's home is writable by the user, so an AppArmor exemption for it is an exemption for anything running as that user. The installer never touches AppArmor.
  - **`grok` inherits Claude Code's MCP servers.** It loads `~/.claude.json` (and `~/.cursor/mcp.json`), so a delegate can see whatever Claude can, trading and banking servers included; `grok mcp list` shows only grok's own and hides this, while `grok inspect` shows it. `--sandbox strict`/`minimal` hides them (it can't read those files), and `GROK_CLAUDE_MCPS_ENABLED=0 GROK_CURSOR_MCPS_ENABLED=0` turns the import off for one run. Set both env vars on every delegate that doesn't need an MCP.

  **Read `~/.ai/pools` before you pick the wave.** A CLI whose line says `locked` with an `until` date that hasn't passed sits the wave out without being probed. Among the rest, the kind's order decides (`model-pick <kind> --fanout`, which keeps free pools out of a wave), per `~/.ai/model-routing.md`. On a machine where codex is free and agy is unknown, agy is the default other-vendor delegate.
  **Smoke-test before a wave, not after it — and make the probe use the tools the wave needs.** A probe costs seconds; a failed wave costs the whole `timeout`. "Reply ok" proves nothing: on 2026-10-11 agy passed that probe, then died on its first repo read. Run each vendor once, in the exact launch form the wave will use (same flags, same working dir), on a task that **reads one file from the target repo and writes `$CTX/agents/<name>.smoke`**. The vendor passes only if that file exists and holds the line; grep the log for `bwrap:|trusted directory|auto-denied|Named models unavailable|permission required` either way. A missing file or a match means that vendor sits this wave out.
  **Never tell a delegate to both write a file and print its answer.** Give one absolute output path, `$CTX/agents/<name>.md`. A conflicting pair made agy try to `mkdir` the output dir, which was denied. Agy also resolves relative paths against the repo, not its working dir.
- **Budget the pools.** Each vendor bills its own quota, and a free-tier pool can lock out for weeks: on 2026-10-11, one rival draft (240k tokens) and part of a review (84k), both at `xhigh`, exhausted Codex until Nov 4, and it was locked again until Nov 17 when probed on 2026-10-27. Keep free pools out of fan-out: a free pool runs one task its model ranks first at (often the review that decides "done"), never a wave. Rival drafts and extra lenses run at **medium** effort; only the review that decides "done" gets **high**. Point a delegate at the files it needs, not the whole repo, and plan the deciding review before spending a pool on drafts.
- **A lockout outlives the session — write it down.** When a delegate's error names a reset time (codex: `You've hit your usage limit … try again at Nov 17th`), replace that CLI's line in `~/.ai/pools` with `<cli>|<plan>|locked|<YYYY-MM-DD>|<the error, briefly, with no "|">`, keeping the plan field it had. Rewrite only that one line (e.g. `grep -v '^codex|'` into a temp file beside it, append the new line, `mv` it back; create the file if it's missing), so a lock another agent wrote for a different CLI survives and no reader sees a half-written file. Two agents writing in the same instant can still lose one lock; the next one to hit that wall writes it again. Dropping it "for the rest of the session" alone means every new session walks into the same wall first. A plain rate limit with no date isn't a lockout, so don't write one.
- **React to failing delegates.** If one errors at runtime — quota exhausted, auth expired, binary gone — drop it for the rest of the session, redistribute its work across the remaining vendors, note the failure in `STATE.md`, and tell the user. **When no other vendor can use tools, use the inline tier:** paste the brief and the excerpts it needs into the prompt, tell the delegate it has no tools, and capture its stdout to `agents/<name>.md`. It still gets a different vendor's judgment, but the delegate can't read the repo, so it can't cite `file:line` or check a claim against the code. Say that in the report, next to its verdict.
- **Delegate for two reasons.** *Speed:* fan disjoint subtasks out across agents — but prefer the host tool's native subagents for same-vendor fan-out; reach for another CLI when you want a different vendor's judgment or the host has no subagents. *Quality:* **a model must never be the sole checker of its own work** — route review through a different model family (judged by the model, not the CLI: Opus through `agy` is still Opus), prompted to refute ("find what's wrong"), not to confirm. Surface disagreements to the user; don't silently pick a winner.

## Routing

- **Classify the work before picking a model.** Name the hardest decision, its
  tier and why before launching a thread, delegate or wave. Follow “Decide what
  the agent must resolve” in `~/.ai/model-routing.md`. Carry the highest required
  tier and demands through every parallel assignment unless you split out
  simpler phases. Writing a recommendation from conflicting evidence requires
  T1 judgment even when the requested output is a paragraph.
- **Route by strength — advisory.** When picking which model and CLI get a subtask, run `model-pick <kind>` (or read `~/.ai/model-routing.md` where it can't run). It answers four questions in order: what kind of work it is, which tier the task needs, which model is best at that kind and tier, and whether this machine can reach it right now. Repeat its one-line kind → pick → why in your report. Exit 3 means a CLI is logged out: stop and give the user the login command rather than falling back.
- **Say when it's stale.** `model-pick` and the session-start health check warn when the shared routing data is over 30 days old; note it and offer `/update-model-routing`.

## Running longer than a turn

Orchestration and autonomy are the same problem at two time scales. A wave that
outlives the turn needs exactly what a long task needs — a durable objective, a
testable done-condition, and a trail on disk — so reach for the host's own
primitives instead of hand-holding a long job through repeated prompts.

- **The orchestrator gets a long-run primitive too.** Multi-wave work — spawn,
  fold into `STATE.md`, spawn again, reconcile — rarely fits in one turn. Put the
  whole orchestration under a goal with the done-condition stated up front, so
  the waves continue without the user re-prompting between each one. A goal fits
  better than a loop here: waves finish when the work is done, not on a clock,
  and in Claude Code a goal defers its evaluation while background delegates are
  still running instead of firing mid-wave. `/goal` is a user command in every
  tool that has one, so hand the user the line with the condition already
  written rather than reporting that you cannot start it.
- **Bound every delegate; give durable work a goal.** Each launch carries a
  `timeout` (above). A delegate that is genuinely long-lived does not belong in a
  longer timeout — it belongs in its own worktree making WIP commits, under a
  goal rather than a wall-clock budget. A Claude Code delegate takes one inline:
  `claude -p "/goal <condition>"` runs turns until the condition is met, all in
  one invocation — so the objective outlives compaction, though nothing restores
  it if the process dies (restart survival is the interactive `--resume` path).
  Nobody is there to answer a prompt in that shape, so the condition must not
  depend on a gate. It also needs hooks: where Claude Code policy sets
  `allowManagedHooksOnly` or `disableAllHooks`, `/goal` refuses to start, so
  bound the delegate with `timeout` and a WIP-commit trail instead. For other
  vendors, check whether their headless mode accepts a goal before depending
  on it.
- **Prepare a run meant to last hours before it starts.** Settle these at kickoff:
  1. **Usage limits.** This is what stopped the two largest goals on record
     (2026-12-13, each two to three hours in). If you can't read the
     headroom yourself, say it's unknown and ask the user to check (`/usage` in
     Claude Code); never guess it. Assume the run will be cut off: commit WIP, keep
     `STATE.md` current, and save the exact `/goal` line in `TASK.md`. Both of those runs resumed only when the user sent
     a message, one of them 8.5 hours later, so say up front that the run may need
     a "continue" after the reset, or the `/goal` line pasted again if the goal
     was cleared. On resume, run `swarm asks` first, then
     `swarm release` each claimed task whose worker is gone, but never one
     still waiting on an answer: release deletes its question.
  2. **A finish line that covers the work.** Put the whole approved outcome under
     one goal. A goal for one phase ends with that phase.
  3. **A condition that stays reachable.** Don't make "X never happened" part of
     the end state: one slip and the goal can never be met, which is how a
     2026-12-13 goal failed with its build finished. Put prohibitions in the brief
     as rules. On a breach, stop that line of work, report it in the same turn and
     park whatever could repeat it. If it crossed a gate, end the run there.
  4. **Checks.** Break the work into `swarm` tasks, each with a `--check` where a
     command can prove it. Work no command can check gets its own task: the worker
     prepares it, then runs `swarm park` with the review question, and only the
     user's answer completes it. `swarm done` would accept it unreviewed.
     Once the user answers, and between waves so no worker can claim it first, the
     lead writes the answer into the task file and runs `swarm release <id>`. If
     approved, the lead claims that id, moves the approved
     `results/<id>.md.released-*` back to `results/<id>.md`, and runs `swarm done`.
     If changes are wanted, a worker redoes it and parks it for review again.
  5. **Questions and prompts.** List the approvals, logins and decisions the plan
     will reach and ask for them in one round. An answer covers only what it names.
     Park whatever still comes up. Confirm `swarm done` can run unattended:
     in Claude Code that means auto mode (see Swarms).
  6. **The wave budget.** `swarm init` seeds `Max waves: 3`. Tell workers to keep
     claiming until `swarm claim` exits 3, and to stop and report on any other
     failure, so one wave clears many tasks. If the brief sets a pool or token cap,
     also give each worker a task limit per wave, because the lead checks spend
     only between waves. Estimate dependency layers, plus waves for fixes and for
     each expected cut-off; with a task limit, count each layer as its tasks ÷
     (workers × limit), rounded up. Propose that number beside the `/goal` line and start
     under the seeded 3; raise it only once the user agrees.

  Then hand over the goal, bounded by the wave budget, with a turn cap sized to
  the whole run as a backstop:

  ```
  /goal `swarm status` for <run-dir> ends "→ done" and <full check command> exits 0 on the integration branch, both shown in the conversation; or swarm status ends "→ waiting on user", "→ budget spent", "→ stuck" or "→ no budget" and the lead has reported why and the full check's latest result; or the lead has reported a gate breach; or stop after <N> turns
  ```

  Run the full check once nothing is left to claim, whether tasks are done or
  parked. If it fails for a reason other than the parked work, add the fix as a
  task before reporting. With no open task, the wave budget can't end the goal.

  Published "time horizon" figures (METR's, for example) measure how long a task
  takes a skilled person, at a 50% success rate. They are not how long a session
  runs, so never use one as a target or a promise.
- **Background anything that blocks.** A wave of delegates, a test suite, a
  build, a deploy watch: start it in the background and wait on it once rather
  than polling on a sleep. Poll only external state the host cannot notify you
  about, and pace the interval to how fast that state actually changes.
- **A long run survives on files, not the transcript.** `STATE.md` and WIP
  commits are what let any session — or another vendor — resume the wave. Write
  them as you go, not at the end.
- **Nudge the user once when a lever only they can pull would have helped.** Some
  capabilities are theirs to trigger: a billed deep review, a scheduled routine, a
  permission that unblocks a tool. Name it at handoff in one line, say what it
  would have changed about *this* task, and drop it if they pass.

**What each host offers.** Check the tool's own `--help` before depending on a
row — vendors move fast, and a capability worth having is worth re-checking
rather than assuming it is absent because you have not used it here.

| Host | Runs past the turn | Parallel lenses | Also worth reaching for |
|---|---|---|---|
| Claude Code | `/goal <condition>` — turns until an evaluator judges it met, restored on resume, works under `-p` (ungated conditions only, see above); `/goal` alone for status, `/goal clear` to end it · `/loop` for a cadence, self-paced or fixed — a bare `/loop` runs the maintenance prompt from `.claude/loop.md` in the project, else `~/.claude/loop.md` · `/schedule` for cloud routines | agent teams and subagents, roles from `~/.claude/agents/` | background shell jobs for anything slow · plan-before-execute on a broad change · session checkpoints, so a bad turn is cheap to undo · `--append-system-prompt` and `--agents` when driving it headless |
| Codex | `/goal <objective>` — durable across turns and restarts, managed with `/goal edit|pause|resume|clear`; `codex features enable goals` if it is missing | `multi_agent` subagents, roles from `~/.codex/agents/` | `codex exec` for headless one-shots · `unified_exec` for a shell that persists across calls · hooks for guardrails |
| Grok Build (`grok`, formerly Cursor's `agent`) | check the build before promising a `/goal` or `/loop` (Cursor's were a gated rollout; Grok Build's are untested here) | subagents; `grok inspect` lists the roles it loads, which include `~/.claude/agents/` (headless loading untested — inline the role for `grok -p`, or try `--agent <name>`) | `grok -p` for headless one-shots (`--output-format json`, `--max-turns`, `--no-subagents`, `--no-memory`) · `grok cloud` for cloud agents · `grok automations` for declarative scheduled runs · `grok -w` for an isolated worktree · it also reads Claude Code's skills, hooks, permissions and MCP servers |
| Antigravity (`agy`) | check `agy --help`; do not assume one exists | subagents via `invoke_subagent`, roles from `~/.gemini/config/agents/` (project `.agents/agents/` also loads under `-p`) | `agy -p` for headless one-shots; `--output-format json` (or `stream-json`) reports `status` and `denied_actions` |

## Swarms: a backlog that workers claim

The lead writes tasks; workers claim one at a time, do it, and prove it done;
the lead folds results and opens the next wave. The `swarm` shim (installed to
`~/.local/bin/swarm`; `swarm --help` for the full usage) does the bookkeeping
so the protocol doesn't depend on any host's task list.

- **The run dir is the context dir.** `swarm init <slug>` creates
  `~/.ai-context/<slug>/` with `TASK.md` (the brief, including **Budget** and
  **Stop when**), `STATE.md`, and `tasks/ claims/ results/ done/ parked/`
  beside the usual `agents/ artifacts/`. Pass `--run <dir>` on every call (a
  `SWARM_RUN=… swarm …` prefix also works, but defeats permission rules that
  match the command's start), so every worker resolves the same dir.
- **Every task file stands alone.** `swarm add <id> <title> [--deps "a b"]
  [--check CMD]` takes the brief on stdin. A worker that reads only that file
  and `TASK.md` must be able to do the task: the goal, the files it owns, what
  done looks like. `check` is a command that exits 0 only when the task is
  really done — a test, a lint, a grep — and it is what makes "done" a fact
  rather than a claim. Only the lead writes `tasks/`, and every dependency must
  already exist when a task is added, so the graph can't hold a cycle. A check
  is the lead's own code: `swarm done` runs it inside the shim, where the guard
  hooks can't see it, so never put a command in one you wouldn't run yourself.
  That is also why `swarm done` keeps its permission prompt.
- **Claiming is atomic, not negotiated.** `swarm claim <agent>` takes the first
  open task whose dependencies are done and prints its path; two workers can't
  both win it, and a worker holds one claim at a time. A worker writes only
  `results/<id>.md` for its task, then runs `swarm done <id> <agent>`, which
  refuses an empty result or a failing check. In a swarm that file is the
  delegate's output, so it stands in for `agents/<name>.md`. Give each
  concurrent worker its own name (`w1`, `w2`, `agy-1`), never a bare CLI name,
  since a name holds one claim at a time. Every commit a worker makes uses
  `git commit --trailer "Agent: <name>"`: written any other way, git may not
  read it as a trailer (see the conflict rule below).
  Claims work on one machine's local filesystem; a backlog shared over a network
  mount is not supported.
- **Pull where the worker can run a command, push where it can't.** In-tool
  workers in Claude Code, Codex and Cursor call `swarm claim` themselves.
  Headless `agy` can't under its allowlist, so the lead runs `swarm claim`,
  `swarm done` and `swarm park` on its behalf, names the task file in its
  prompt, and gives it `results/<id>.md` as its one output path, in the headless
  rules below in place of `agents/<name>.md`. It can't write the repo or commit,
  so give it read-only tasks only.
- **Unattended, `swarm done` needs an approver.** It stays behind a permission
  prompt because it runs the task's check. In Claude Code, run an unattended
  swarm in auto mode. Having the lead run each check itself (as a plain shell
  command the guard hooks can see) and call `swarm done` from the main thread
  still prompts outside auto mode, and a worker can't claim again until its task
  is completed, so it clears one task per wave.
- **A wave is one round of spawning.** The lead runs `swarm wave` (it refuses
  once `Max waves:` in the brief is spent, and no task can be claimed before the
  first one), spawns workers, waits for all of
  them, folds every result into `STATE.md`, then decides whether the next wave
  is needed. Re-check scope at each boundary: a wave that produced nothing new
  is a stop condition, not a reason to try harder.
- **Print the tally every turn, and let its verdict end the goal.** `swarm
  status` prints one line ending in a verdict: `→ running`, `→ done`,
  `→ waiting on user` (nothing runnable; every remaining task waits on a parked
  question), `→ budget spent` (the lead's `swarm wave` was refused at the cap),
  `→ stuck` (a dependency that can't resolve), `→ no budget` (the brief has no
  `Max waves:` line), or `→ empty`. Put it in your reply each turn. A goal's checker reads only the
  conversation and never opens `TASK.md`, so write the stop conditions into the
  goal itself, against that verdict: the `/goal` line in "Prepare a run
  meant to last hours" does this, and also requires the full check's latest result. Without the second half, a run that
  stops correctly reads to the checker as a run that isn't finished.
- **`Max waves:` is the only cap the shim enforces.** A pool or token cap in the
  brief is the lead's to watch: check spend at each wave boundary and stop
  there.
- **A gate parks one task; the swarm keeps going.** A worker that reaches a
  confirmation gate stops that task with `swarm park <id> <agent> "<question>"`
  and moves on; its dependents wait, everything else proceeds. The lead brings
  every parked question to the user in one batch (`swarm asks`) and never
  answers one itself. Parking loosens no gate — it only stops one gate from
  idling the whole run.
- **Workers never schedule their own wake-ups.** No cron, no `/loop`, no
  background respawn from inside a worker. The lead's goal is the only thing
  that keeps the run going; a stuck claim is the lead's to `swarm release`.
- **Review follows the resident rule.** Rounds continue while the brief's
  done-condition is checkable and a round still finds defects inside it, up to
  `Max review rounds:` in the brief. Review rounds don't consume waves, so the
  lead counts them. A run with no checkable done-condition gets one round, then
  the lead checks in.
- **A merge conflict between two workers is the integrator's, under the
  resident rule.** Check provenance with `swarm provenance <branch>` from the
  integration tree, before starting the merge. It finds the conflicting files,
  reads every commit on both sides that touches them (with `--full-history`, so
  a merge the user resolved by hand isn't simplified away), and checks for
  uncommitted edits in this tree and in the branch's worktree. Exit 0 means
  agents only. Resolve only then, and only if the merged result passes the run's
  checks with nothing that passed on either side now failing; name the checks in
  the merge commit and give it the trailer too. Anything else is the user's:
  park it like any other gate.
- **Done means checked in integration.** A task's `check` passing in the
  worker's tree is necessary, not sufficient: the run is done when the checks
  pass on the integrated result and `swarm status` ends `→ done`.

## Local models (behind `lm`)

- **Local models are roster delegates too.** If `~/.ai/local-models` exists (one endpoint per line: `name|backend|base_url|model|tier[|tok/s]` — Ollama, llama.cpp, MLX, or a remote box, all speaking the same OpenAI-compatible API), the `lm` shim runs them: `lm -p "…"` (`--model`/`--tier` to pick; `lm list` for health). If the file or shim is absent, this machine has no local models — skip silently, and never install or start one to get some.
- **Route local by tier.** On the routing file's tier scale `strong` counts as T2 and `light` as T3. `light` models take only cheap mechanical fan-out and privacy-sensitive content that shouldn't leave the machine; `strong` models may also serve as an extra review lens or synthesis pass. Machine-specific scores live in `~/.ai/model-routing.local.md` (written by `/update-model-routing`) — consult it alongside the main table. Either tier: never the sole checker of anything.
- **Local delegates are one-shot text only.** No agentic editing — hand them read-only work (summarize, classify, draft, or an extra refute lens — never the refutation that counts, which is T1) and have their output land in the context dir like any read-only delegate; they never get a worktree. A down endpoint is a failing delegate: drop it, redistribute to cloud vendors, tell the user.

## The shared context dir

- **One level only.** Delegates never spawn further delegates. If your prompt points you at an existing `~/.ai-context/` dir, you *are* the delegate: read the brief, do your piece, write your file, stop.
- **Centralized temporary context is the contract.** (A single one-shot delegation — e.g. one cross-vendor review — may skip the `TASK.md`/`STATE.md` ceremony, but still gets the dir: every delegate writes its full output to a file there, because stdout alone is lossy.) Before the first delegation, create a shared context dir — `~/.ai-context/<repo>-<task-slug>/` — write `TASK.md` (goal, constraints, key repo paths, acceptance criteria) and seed an empty `STATE.md`. Every delegate prompt must name that dir, open with "read `TASK.md` and `STATE.md` first," and close with "write your full results to `agents/<your-name>.md`."
- **Layout & ownership:** `TASK.md` (the brief) · `STATE.md` (rolling summary — done, decided, remaining) · `agents/<name>.md` (one per delegate) · `artifacts/` (reports, patches, JSON from read-only delegates). **One writer per file:** the orchestrator owns `TASK.md`/`STATE.md`; each delegate writes only its own file. Fold results into `STATE.md` after each wave so later delegates inherit everything learned so far.
- **stdout is a status line; files are the record.** Delegate output can truncate or interleave — durable detail belongs in the context dir. Grant sandboxed delegates write access to it the way their tool expects: `--add-dir` (Claude, Codex), the installed `write_file(~/.ai-context)` allow rule plus `--add-dir` (Antigravity — `--add-dir` alone does not grant writes), `--include-directories` (legacy Gemini CLI).
- **Temporary means temporary.** The dir is scoped to one task: never commit it, don't treat it as memory (durable facts go to the memory store), and tell the user where it is — or clean it up — when the task ends. Its `STATE.md` is the orchestrator's working summary for this machine. The resident rule's committed progress notes are a different thing: what a fresh session on another machine needs to resume lives in WIP commits and a notes file in the repo, not here.

## Isolation & sandboxing

- **Delegates that edit files never share a working tree.** Editing delegates follow the parallel-worktree conventions — one sibling worktree per agent (`../<repo>-<agent>`, branch `ai/<agent>`) — and their work integrates via those branches (WIP commits on `ai/*` branches are part of that flow, not gated sends). Read-only delegates (research, review) may share the main tree.
- **Sandbox, don't bypass — and scope the writes.** Run each delegate in its tool's sandboxed autonomous mode with write access limited to what it owns: an editing delegate gets its worktree + the context dir; a reviewer gets the context dir as its **only** writable root — simplest is to run it with the context dir as its workspace (e.g. `codex exec --skip-git-repo-check --sandbox workspace-write --cd <ctx-dir>`) so the repo stays read-only to it. Two vendors need more than that, both found by smoke test on 2026-10-10:
  - **`agy`:** launched **from the repo**: `cd <repo> && agy --model <slug> --add-dir <ctx-dir> --disable-slash-commands --output-format json -p "…"`, with `-p` last, then check the log's `denied_actions` (see the auto-denied gotcha above). **Add every directory outside the repo that the brief names**, one `--add-dir <dir>` each (read-only, since writes still need an allow rule), or cut the reference from the brief. A read outside the repo and the added dirs is denied, and one denial ends the run. Run in the default mode, **never `--mode accept-edits`**: that mode let agy write a file into the repo (probe, 2026-10-12). In default mode, agy can read the repo, and it writes only where an allow rule lets it. The installer's `write_file(<$HOME>/.ai-context)` rule (from `install-settings.sh antigravity`) is what lets it write its report, and a write into the repo is still denied. Each of those was verified by probe on 2026-10-12.
    - **Pass the working directory in the prompt.** Agy may still start shell commands in the context dir, where `git log` fails with `fatal: not a git repository`.
    - **Open the prompt with its headless rules.** A **single** denied call discards agy's **entire** output, and the process still exits 0, and Gemini Flash wanders off-task, e.g. into `find`, which isn't allowlisted. So put this at the top of every agy prompt: "Read files with your file-view tool only. The only shell commands you may run are git log/show/diff/status/blame/ls-files, ls, cat, head, tail, wc, grep: no cd, pipes, redirection, find, mkdir, or sed. Write only with your file-write tool, only to `<ctx-dir>/agents/<name>.md`." (For a swarm task, that path is `<ctx-dir>/results/<id>.md` instead.)
    - **`--disable-slash-commands`:** without it, pasted text containing `/goal` was expanded as a slash command (2026-10-11).
  - **Grok Build (`grok`, formerly Cursor's `agent`):** a reviewer runs **from the context dir**, with the OS sandbox doing the scoping:
    `cd <ctx-dir> && GROK_CLAUDE_MCPS_ENABLED=0 GROK_CURSOR_MCPS_ENABLED=0 grok -p "…" --output-format json --model <slug> --cwd <ctx-dir> --sandbox workspace --permission-mode dontAsk --allow "Write(<ctx-dir>/**)" --allow "Edit(<ctx-dir>/**)" --disallowed-tools run_terminal_cmd,Shell,Execute,Await --no-subagents --no-memory --max-turns 40 < /dev/null`.
    `workspace` reads everywhere and writes only the working dir, so the repo stays read-only. **It also reads secrets** (`~/.ssh`, `~/.grok/auth.json`), which is safe here only because this form allows no web tool. A delegate that needs the web runs under `strict` instead, with its inputs copied into the working dir, plus `--allow WebSearch --allow WebFetch --deny "Read($HOME/.grok/**)" --deny "Grep($HOME/.grok/**)"`: `strict` still reads `~/.grok`, and a fetched URL can carry what was read (probe, 2026-12-14). **Don't pass `--add-dir <repo>`:** under a sandbox profile it refuses to start unless it can write that dir. Verified 2026-12-13: in this form it read the repo, wrote its file in the context dir, and a write into the repo was refused by the sandbox. An editing delegate uses the same form with its worktree as `--cwd`. Under `strict` it can read only the working dir, which suits a job whose inputs are already copied there. **Pass `--model` explicitly**, using the slug the *Model tiers* table gives; `grok models` lists what the account can run (grok-4.7 alone on a free plan, 2026-12-13), and **grok-4.7 has no effort levels**, so `--reasoning-effort` is ignored with a warning. The JSON is pretty-printed over many lines and stderr opens with `Hooks loaded with N errors`, so parse from the first `{` of stdout (`sed -n '/^{/,$p' log | jq …`), not the last line. The answer is `.result`. Then check `.is_error` (see the refusal gotcha above). Never launch a delegate with full-bypass flags (`--dangerously-skip-permissions`, `--dangerously-bypass-approvals-and-sandbox`, `--yolo`) unless the user explicitly says so.
- **The user's gates still apply.** Delegates inherit every confirmation gate from the resident instructions (external sends, spending, destructive actions); never delegate an action you'd need the user's approval to take yourself.

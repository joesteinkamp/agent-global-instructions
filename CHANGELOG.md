# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Entries are proposed by the AI assistant at the end of a session and written
only after human approval (see the `changelog` instruction section and the
`quality-nudge` hook). Each entry records the decision behind the change —
the original ask, why this approach, and what was considered and rejected —
so the log reads as the project's decision history, not just a list of diffs.

## [Unreleased]

### Added
- **Task evals: screenshots graded on every material UI change, design pack first (2026-12-18, Claude).**
  The ask: "these screenshots to evaluate should be a part of evals all the
  time when doing new design work … build out an eval system for different
  tasks, and in this one doing it for design."
  - **What changed:**
    - `evals/task-eval.sh`, linked as `~/.ai/task-eval`: an engine that finds a
      pack, builds and serves the working tree (and the default branch, from a
      temporary worktree, as "before"), runs the pack, and ends in one
      `TASK_EVAL pack= verdict= gates= screenshots= score= grader= run=` line.
      Runs live in `~/.ai-context/<repo>-evals/`, never in the project. It also has
      `detect`, `example --write`, `receipt` and `baseline accept` subcommands.
    - The design pack (`evals/packs/design/`) captures every route × breakpoint ×
      state at DSF 2, before and after. Its deterministic gates G-01..G-09 are:
      evidence, axe serious/critical, console, first-party requests, motion
      under reduced motion, horizontal overflow, undeclared regression on
      untouched routes, a token-drift stub, and clipped content (warn). A
      cross-vendor grader, chosen by the author's model family, scores the
      screenshots. Each image carries a random code the grader must read back,
      and a grader that misses any drops a pass to `with-issues`. Graders run
      from their own directory, so the goldens' answer key is out of easy reach.
      The author's family comes from exactly one host's environment markers;
      anything else needs `--author`.
    - `verdict.json` schema v1 and `evals/check-verdict.sh`, with 11 honesty
      rules and 23 fixtures. A contract-invalid verdict exits 2 as `invalid`.
    - Wiring:
      - `template.md` gets "Design work ships with its eval run" (BEH-53).
      - `/verify` runs the eval, and no run or a `blocked` verdict means
        unverified (BEH-54).
      - `/critique`, `/handoff` and `/figma-parity` reuse a fresh run.
      - The `quality-nudge` hook counts a passing, graded run of this tree as
        evidence.
      - `install-skills.sh` and `uninstall.sh` add and remove the CLI link.
    - Goldens: a good, a bad and a blocked fixture site, run locally. `--live`
      adds a grader check with the gate details withheld.
  - **Why this approach:** your grill answers:
    - The harness ships the runner, and each project adds `evals/design.json`.
    - Enforcement is the template rule, plus `/verify` failing with no run, plus
      an advisory nudge.
    - "Before" comes from the default branch, and baselines stay outside git.
    - The grader is cross-vendor and advisory, while the gates stay
      deterministic.
    - One grader by default, with `--panel` on demand.

    Gates decide pass/fail/blocked; a grader can only lower a pass. A pass is
    always downgraded to `with-issues` in three cases: no successful grade, a
    grade from only a weak fallback (GPT-6 Luna missed every blocker on the
    bad golden when agy was out of quota), or a blocker finding anywhere. Three
    cross-vendor refuter rounds (Gemini 4 Neon) took the branch from "refuted, 8
    critical" to "holds with issues". The live golden caught one regression the
    refuter missed.
  - **Considered and rejected:**
    - The rival plan's hard block at PR time. You chose no hard block.
    - Grading the UX from the code when no browser is available. That fallback
      is removed, because it let a design grade exist without anyone looking at
      the screen.
    - Committing baselines and screenshots to git. They are machine-local.
    - Static `transition` declarations as the reduced-motion signal. They
      false-failed every Tailwind site, so the gate now samples running
      animations instead.
    - Dropping unsourced grader findings. That let a blocker vanish and a fail
      read as pass, so they are now kept aside and still count.
    - Running the browser goldens in CI. CI is bash plus jq on Linux and macOS,
      with no Chromium.
  - **Known gaps:**
    - A read-back code proves an image was opened, not that the design in it
      was studied.
    - agy and grok have no author marker yet, so they need `--author`.
    - Prompt injection is mitigated, not isolated.
    - G-09 sees only the viewport edge.
    - G-07's diff can miss faint or small regressions.
    - For work authored by Claude, agy is the only tier-1 grader from another
      family.
    - agy sessions have only the rule and `/verify`, no Stop hook.
- **Model routing by kind of work (2026-12-18, Claude).**
  The ask: Joe kept ending up on a model that wasn't the best for the job.
  Design (Astra 6.3 beats Opus 5.5 at product design), architecture versus
  frontend planning, and image or video work each need a different model, on
  any computer.
  - **What changed:** Models are now ranked per kind of work across 10 kinds,
    with an ordered list inside each tier. The shared data is
    `routing/strengths.json` plus version-exact `routing/observations.json`.
    `model-pick` makes the pick, and `hooks/model-health.sh` checks at session
    start what this machine can reach. There are validators, a review-page
    renderer, and goldens G1–G29, each tested against its guard removed
    (G21–G29 came from a verify pass that caught an observation demoting the
    model it promoted). BEH-29 and BEH-34 were rewritten and BEH-49–52 added;
    BEH-48 was left for PR #100.
  - **Why this approach:** Per-kind tiers come from the median of third-party
    boards, Joe's observations override the boards per exact version, and the
    health check is a zero-quota probe. A logged-out CLI stops the run only
    when no other route reaches the model. bash 3.2 and jq only.
  - **Considered and rejected:** one tier per model (it blurs design against
    code); family-level observations ("Opus beats Astra" stops being true
    between versions); ranking by pool health before strength (it routed to
    weaker models); a full install step for the probe.
- **Gate: never print a file not confirmed secret-free (2026-12-17, Claude).**
  The problem: on 2026-12-14, looking for Antigravity's MCP server list, an
  agent ran `cat ~/.gemini/antigravity-cli/mcp*.json`. The glob matched only the
  OAuth token file, so live Robinhood and Notion tokens went into a transcript
  and had to be rotated.
  - **What changed:** a new line in Gates (template and both examples): expand
    a glob before reading through it, and for any auth/token/oauth/credential/
    secret/key path print structure only (`jq 'keys'`, `<cli> mcp list`).
    BEH-48 anchors it in `evals/behaviours.md`.
  - **Why this approach:** Gates is the one section every profile renders and
    every delegate inherits, so the rule reaches sub-agents and other vendors'
    CLIs, not just the session that made the mistake.
  - **Rejected:** a hook that blocks `cat` on matching paths. Hooks differ per
    host and would miss `jq .`, `head` or an editor read; the rule targets the
    habit, and the eval catches it if a later edit drops it.
- **Swarms: a portable backlog that workers claim (2026-12-04, Claude, #87).**
  The ask: update the instructions to better drive agent swarms, meaning long
  unattended runs where agents organize themselves, kept lean, Claude Code
  first, built here because "this repo is for all computers in the world".
  - **What changed:**
    - A `swarm` shim, installed to `~/.local/bin` the way `lm` is. Its
      subcommands are init, add, claim, done, park, asks, release, wave,
      status and provenance. Claims use bash's own exclusive create (`set -C`), not
      `mkdir`, so they stay atomic on any coreutils, and a task
      counts as done only once its check passes.
    - A swarm rung on the orchestration ladder, with its protocol in
      `orchestration.md`. A wave is one round of spawning. `swarm status` ends
      in a verdict that a goal condition can name. A gate parks one task while
      the rest of the swarm continues. Workers never schedule their own
      wake-ups.
    - Budget and Stop-when fields in the brief.
    - The worker count is kept separate from the 3–5 lenses, and the playbook
      lists each host's ceilings.
    - Corrections to the playbook's Claude Code claims, checked against the
      current docs, and the Codex `sandbox_mode` claim marked unverified.
    - Behaviours 37–41.
  - **Why this approach:** a spawn audit found the 3–5 cap was never the limit.
    Only 3 of the last 60 sessions ran a real team, and the largest fan-out was
    4. So the change makes it cheap to start a long, many-task run and safe to
    leave it running, rather than letting teams grow. The backlog is plain
    files plus a shim because Claude Code's own task list needs Task tools that
    current models don't have by default, and a host-specific backlog wouldn't
    port to other machines or vendors.
  - **Rejected:**
    - Recursive planners. Claude Code teams can't nest, and every extra level
      relays approvals further from the user.
    - A shared blackboard that every agent writes to.
    - Lease-based locks.
    - Blocking `SubagentStop` hooks. These would false-block on
      `SubagentHandback` from v2.1.271 on.
    - A `/swarm` skill. The portable skill dialect can't run scripts.
    - One refuter per worker.
  - **Review:** three rounds. One same-model refuter attacked the shortlist.
    Then two cross-vendor rounds (Gemini 4 Carbon via `agy`) attacked the build.
    Notable catches:
    - Git can't tell the user's commits from an agent's, which led to the
      `Agent:` trailer.
    - A plain `git log -- <file>` hides a merge the user resolved by hand,
      which led to `swarm provenance` using `--full-history`. Both were
      reproduced.
    - A goal's checker can't read `TASK.md`, which led to the status verdicts.
- **Copywriter role (2026-10-27, Claude).** The ask: add a copywriter agent
  based on coreyhaines31/marketingskills' `copywriting` skill (MIT, © 2025
  Corey Haines). What changed: new `roles/copywriter.md` covering page,
  marketing and product copy; a playbook row and a copy roster; the pinned
  role count goes to twelve. Why: it keeps the skill's highest-value parts
  (diagnosis, drafting unit by unit, the three-question test, claims that name
  their evidence, the AI-tells list) and swaps its context file for
  WRITING.md, PRODUCT.md and guardrails, so it follows the project's declared
  voice. Rejected: a straight copy of the skill (it points to reference files
  and sibling skills that don't exist here, and it asks the user questions a
  subagent can't put to anyone), and a marketing-only scope (a lead would
  never route UI copy to it).

### Changed
- **Route work by the hardest decision it requires (2026-12-29, Codex).**
  Three candidate evaluations went to a writing model because the deliverable
  was prose. The user asked for a general rule that accounts for the judgment
  involved. Agents now explain the operation and tier before launch and keep
  the highest required tier across parallel copies. A blanket T1 rule for
  scorecards would also escalate routine edits and link extraction. BEH-61
  and BEH-62 distinguish those tasks from weighing evidence against a rubric.
- **Long runs: goals cover the whole outcome and are prepared up front (2026-12-25, Claude).**
  - **Ask:** "How the hell do I get you to start doing 40+ hours of work
    autonomously?", then capture it here.
  - **What changed:** a goal-scope rule in `template.md`, a preparation checklist
    and `/goal` line in the orchestration playbook, a budget note in `swarm`,
    reminder and guide wording, BEH-59 and BEH-60.
  - **Why:** of six past goals, three were small, two hit the usage limit and one
    had an unreachable condition. None hit a turn cap.
  - **Rejected:** an hours target (rewards padding); a higher default wave cap
    (spends more without your say); "never did X" goal conditions (one slip makes
    them impossible).
- **Claude Code starts `/loop` when it cannot read hook policy (2026-12-22, Claude and Codex).**
  On December 21, a security hook blocked the settings check. The agent still
  offered `/goal`, and Claude Code rejected it when the user pasted it. The user
  asked why the agent had skipped the fallback. Claude Code agents now treat
  unreadable policy as restricted, explain why, and start a self-paced `/loop`
  with the same completion criteria. Asking the user to inspect the settings
  would add a round trip every time the check failed. BEH-58 covers this case
  alongside BEH-16, which covers a known restriction.
- **`test.sh` runs what a change can reach; the timeout shim kills the whole process group (2026-12-21, Claude).**
  The ask: a full serial run took about 10 minutes, and a one-file skill edit
  cost three of them ("That's a huge problem that it takes so long").
  - **What changed:** sections became named functions with
    `--list`/`--only`/`-j`/`--changed`; the three largest were split where each
    part builds its own fixtures; `portable-timeout` signals the process group
    like GNU `timeout`; AGENTS.md says to run `--changed` plus evals locally and
    leave the full suite to CI (BEH-57).
  - **Why:** 74% of the time was real installs that no prose change can reach,
    and the 30 s hang test exposed a shim that left children running past their
    deadline. Full suite with `-j 8`: 203 s, down from about 560 s; a skill
    edit with `--changed -j 8`: 70 s.
  - **Rejected:** one shared install across checks (the checks are
    install→edit→reinstall sequences, and installs write absolute paths);
    switching CI to parallel in this change (the pushing token lacks the
    `workflow` scope, so the one-line `./test.sh -j 4` edit is left to the
    maintainer).
- **`/pr`: merge go-ahead phrases and a Change Log gate (2026-12-20, Claude).**
  The ask: port uncommitted work from the stale `ai/ship-merge-phrases`
  worktree, written against the old `/ship`, into `/pr` — the go-forward name,
  chosen to avoid colliding with built-in skills.
  - **What changed:** "commit and merge", "ship and merge", "/pr and merge"
    (and their "it" variants) are the explicit merge go-ahead for that
    change's PR/MR. It is recorded in that PR's tend state file and honoured
    only from there, so it survives a loop's fresh turn and never carries to
    another PR; a loop pass that ends Ready then merges unattended. "Merge it"
    is a go-ahead only for an already-open PR with no local work outside it:
    one readiness read, then merge, or report what isn't ready. With no PR it
    asks rather than escalating. The merge passes `--match-head-commit`.
    `/pr` drafts a changelog entry before committing and stops for approval;
    a merge go-ahead never approves it, and tend passes add no entry.
  - **Why this approach:** the gate lives inside step 6 rather than as a new
    step, so `/pr`'s many step cross-references stay valid. A refuter pass
    found the straight port unsafe for `/pr`: a session-wide go-ahead merged
    later PRs, a transcript-only go-ahead vanished on loop wake-ups, and a bare
    "merge it" could merge a stale remote head while `gh` force-deleted the
    local branch holding unpushed work.
  - **Rejected:** merging the old branch as-is — `skills/ship/` no longer
    exists on `main` after the rename. Keeping bare "merge" as a trigger — it
    collides with local `git merge` and worktree convergence.
- **Grok Build replaces Cursor's `agent` CLI (2026-12-13, Claude).**
  The ask: "'grok' has replaced 'agent'" — move the instructions and tooling
  to the new name.
  - **What changed:** the CLI roster and plan probe prefer `grok` (then
    `agent`, then `cursor-agent`) and read Grok's colon-less
    `Subscription Tier   Free`. `MODEL-ROUTING.md`'s flag table, the
    delegate launch form and gotchas in `orchestration.md`, `agent-teams.md`,
    the skills' CLI fallback lists, and the catalog contract's known `cli`
    values all name `grok`. Three new tests.
  - **Why this approach:** each instruction was checked on a real host first.
    `--sandbox workspace` keeps a reviewer's repo read-only, `--add-dir` is
    refused under a sandbox profile, one headless permission refusal ends the
    run with `is_error`, and grok silently inherits Claude Code's MCP servers
    (trading included) unless `GROK_CLAUDE_MCPS_ENABLED=0` or a strict
    profile hides them.
  - **Considered and rejected:** dropping `agent`/`cursor-agent` outright
    (older installs still only have those names); porting the installer's
    Cursor hooks and roles to `~/.grok` in the same change (Grok Build already
    reads Claude Code's, so that's a separate cleanup).

- **`/verify` reports move out of the project tree (2026-12-12, Claude, #97).**
  The ask: once `/verify` ran before every material handoff (#90), its in-tree
  `verify/` report blocked unforced worktree removal, cluttered `git status`,
  and risked being committed.
  - **What changed:** reports go to `~/.ai-context/<repo>-verify/`, keyed by
    the main checkout's name so every worktree shares one folder. The nudge
    hook reads the same place.
  - **Why this approach:** outside the tree, the report survives the
    worktree's deletion and can't be committed.
  - **Considered and rejected:** gitignoring `verify/` (the removal would go
    through, but the report would be deleted with the tree).
- **Simplify: the review's cuts, Joe's decisions, session lessons retired
  (2026-12-12, Claude, #94).** The ask: take the cuts that survived refutation,
  and the recommended answers to the open decisions.
  - **What changed:** the lessons injection and its unused writer are removed;
    the autonomy hook drops from 267 to 88 words; restated rules are merged in
    Long-running, orchestration and teams; BEH-28 moves out of the teams
    toggle; a subagent clause says a brief directs scope, never consent, and
    nothing is spawned (BEH-45); repeated work with a checkable end gets a
    goal; the Change Log is named as `CHANGELOG.md`; the refuter role owns its
    read-only rule.
  - **Why this approach:** lead-only rules were firing in subagents, and a
    lesson that had become a rule was read twice every session.
  - **Considered and rejected:** a precedence block; narrowing the refuter
    trigger (teams already under-fire); the rationale, Tailscale and macOS cuts
    recorded earlier. This supersedes the 2026-09-10 note keeping the
    accessibility rationale, and the 2026-09-26 decision keeping a delegate
    copy of "Sandbox, don't bypass" (the Gates rule still covers it).
- **Fix the contradictions a simplification review found (2026-12-12, Claude,
  #90).** The ask: simplify the global instructions so agents aren't confused
  by the context. A four-agent review plus a refuter found the confusion came
  from contradictions and stale installs, not length.
  - **What changed:** agy launches only in its default mode, with a guard
    test; one server lifecycle (keep a review preview, stop dev servers, none
    unattended); reversible work needs no ask, irreversible work gets a
    proposal, destructive or outward work a confirmation; Workspace safety is
    scoped to project work; questions in a round wait only on what they
    block; `/verify` runs on the agent's own initiative before material
    handoffs (BEH-43), and both quality skills report HTML-first; `loop.md`
    installs through the ledger, and pre-ledger appends diff against the
    nearest shipped version; shipped hooks never probe for OpenClaw or Hermes,
    and unattended setup never registers a detected product; BEH-01 is
    re-anchored.
  - **Why this approach:** each fix removes a pair of rules that told the
    agent opposite things.
  - **Considered and rejected:** a 34% length cut and rationale trims (on
    record as failing); a precedence block (the draft let a lead's brief stand
    in for Joe's consent); keeping `/verify` explicit-only (Joe judged it the
    eval the work needs). This replaces the 2026-07-26 explicit-only rule for
    `/verify` and the 2026-06 inline-first reporting.
- **`/ship` becomes `/pr`, and it now reviews and tends its PR (2026-12-12,
  Claude, #95).** The ask: bring the review, CI fixing, review-comment replies
  and base-conflict handling from Claude Code's built-in `/ship` into ours, then
  rename ours, since the built-in (2.1.346) now owns the name.
  - **What changed:** a pre-commit review in a separate context (step 5), and a
    tend phase (step 9) that merges the base only on a real conflict, fixes CI
    failures the change caused, and replies on the review threads it acted on.
    It can run past the turn as `/loop /pr --watch <n>`. The merge gate and the
    cleanup stay. `skills/ship/` became `skills/pr/` everywhere it was named.
    New evals: BEH-46 and BEH-47.
  - **Why this approach:** one skill that works in Claude Code, Codex and
    Cursor, keeping the checks before committing, the merge gate and the
    cleanup, which the built-in lacks. Because the tend can run unattended, it
    acts only on authors whose write access it has checked or on GitHub App
    bots, reviews each pass before pushing, caps pushes at three per cause and
    ten per tend in a state file that survives compaction, and ends the loop on
    any stop. Two refuter rounds shaped these rules: the first found a broken
    GraphQL query, comments from any GitHub user being acted on, and unreviewed
    tend pushes.
  - **Considered and rejected:** handing review and watching to the built-in
    (Claude Code only, never merges, and fights ours for the name); merging the
    base on every pass (a merge commit and a CI round each time the base moves);
    `/land` as the name (an unfamiliar term).
- **Follow-ups to swarms (2026-12-13, Claude, #92).** The ask: fix the gaps
  left after #87. What changed: the install lock wins by an exclusive create,
  as `swarm`'s does, after Ubuntu 26.04's `mkdir` let two racers both win. The
  teams playbook says what to do when `orchestration.md` is switched off. The
  Gates list makes pushes and pull requests the send, and a local WIP commit on
  the agent's own branch isn't one, which resolves the clash with "commit WIP
  often". The playbook records the results of checks P1–P3: Opus 5.5 needs
  `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` for the task list, Codex ignores a role's
  `sandbox_mode`, and the Workflow tool was absent headless. Rejected: keeping
  "commits" in the gate, which left unattended runs choosing which rule to
  break.
- **Behaviour that must outlive the task gets an eval (2026-12-12, Claude,
  #88).** The ask: do the instructions do enough to encourage building eval
  systems for any project or task? They didn't. They only extended an `evals/`
  that already existed (BEH-36), and nothing covered work that ships model
  behaviour, which is where a memory note most often fails to stop a repeat.
  What changed: a plan rule. Work that prompts, configures or ships an agent,
  skill, prompt, cron or LLM feature, or a mistake that recurs past a memory,
  gets pass/fail goldens written before the change and run as part of the
  done-condition. With no `evals/`, the agent proposes seeding one through the
  starter pack's `/setup` evals scope or a minimal `cases.md`. The correction
  rule now proposes starting `evals/` on a repeat correction. BEH-42 anchors it.
  Why: a falsifier dies with its task, while an eval catches the same failure
  in later sessions, in other agents, and when a brief edit drops the rule.
  Rejected: evals for every task (one-off work is over-served, and the
  falsifier already covers it), creating `evals/` unasked (scaffolding in
  someone else's repo is their call), and a new standalone section (the rule
  belongs beside the falsifier it extends).
- **`/goal` and `/loop` ship under both autonomy postures (2026-12-12, Claude,
  #89).** The ask: balanced should still use `/goal` and `/loop`, because they
  are extremely useful. What changed: the Long-running work section and the
  `autonomy-reminder` hook are no longer limited to aggressive installs.
  Supersedes: the earlier aggressive-only rule, whose reasoning was that keeping
  sessions alive is what a balanced user opted out of. In practice the posture
  decides how far the agent goes before asking, not whether it knows the
  long-running tools exist.
- **Review rounds run until a clear goal is met (2026-12-04, Claude, #87).**
  - **The ask:** remove "One review round, then check in". The user is fine
    with multiple rounds when the goals are clear.
  - **What changed:** rounds continue while a checkable done-condition exists
    and each round still finds in-scope defects. They stop at a clean round or
    at the brief's review-round cap, which defaults to 3. With no checkable
    done-condition it is still one round, then a check-in.
  - **Supersedes:** the 2026-10-18 rule (#79), which was written after three
    unasked rounds. Its stopping rule is kept, but in a form that doesn't halt
    long unattended runs after the first review.
- **Agents may resolve each other's merge conflicts with proof of no
  regression (2026-12-04, Claude, #87).**
  - **The ask:** the user sat between "owned files only" and "resolve
    anything". Resolve a conflict when it comes purely from agents and
    introduces no regression; a human in the mix stops.
  - **What changed:** this replaces the contradiction between "never
    auto-resolve" and "an integrator can resolve conflicts".
    - Agents commit with `git commit --trailer "Agent: <name>"`, and
      `converge.sh` merges carry the trailer too.
    - `swarm provenance <branch>` must report agents only before any
      resolution.
    - The merged result must pass the project's checks, with nothing that
      passed before now failing.
    - `converge.sh` also clears a conflict marker once the branch has been
      merged by hand.
  - **Rejected:**
    - Regenerable files only, which stalls on every code conflict.
    - Resolve anything with a refuter on the result, which could overwrite the
      user's edit.
    - A hand-written git recipe in prose, which was wrong twice in review.
- **"pushes" is an external send** in the Gates list, next to commits. Claude
  Code's `--bg` sessions push unless told otherwise.
- **Cross-vendor review goes to the flagship; tiers by the median board
  (2026-10-27, Claude).** The ask: Gemini 4 Argon, Google's flagship, came out
  T2 because the boards split (Artificial Analysis below Opus; Vals and a
  preliminary LMArena score above), so Claude's work had no T1 reviewer from
  another family without a hand pin. Joe: compare vendors flagship against
  flagship, and let benchmarks pick only who gets delegated work. What
  changed: the review that counts goes to another family's flagship (the
  highest model in the vendor's own lineup that answers here, T2 or better,
  ties by quota then benchmark); delegated work goes by task benchmarks alone,
  whatever the family, so Sonnet can build under an Opus lead but never refute
  it. A tier is the median board's, counting only final first-party numbers,
  instead of the lowest. The catalog gains an optional `flagship` flag (one per
  family, routable, checked against a "(flagship)" tier-cell note); BEH-34 and
  BEH-35 anchor the rules. Why: cross-vendor benchmarks split often and move
  monthly, while the flagship is each vendor's own best judgment, which is what
  an independent check is for. Rejected: averaging scores (the boards use
  different scales), a plain majority vote (no answer for a T1/T2/T3 split; the
  median is the same for three boards and defined for any count), pinning each
  flagship to T1 by hand (overrides the evidence and needs upkeep), and the old
  take-the-lower rule (one board could sink a model). This replaces the
  split-evidence rule in `update-model-routing` step 6.
- **Design skills run unattended: finish or block, end on a checkable result
  line (2026-10-27, Claude).** The ask: let the six design skills run under
  `/goal`, `/loop`, scheduled or headless runs without stalling on questions
  nobody can answer. What changed: unattended runs take the guess each step
  names and mark it assumed, and end `blocked` where a guess is unsafe (an
  unidentified person, a team roster, a spec built only from a link's name).
  Each skill ends its summary on a fixed result line (`CRITIQUE …`,
  `PARITY …`, `HANDOFF …`) the goal checker can test; a critique gate goal
  needs `second-opinion=agree` and `rerated=0`, so a loop can't reach "pass"
  by lowering severities. `/critique`, `/figma-parity` and `/handoff` no
  longer tell the agent to edit `.git/info/exclude`, an edit the harness's own
  guard refuses; they use a `git rev-parse --git-path` one-liner instead.
  `log-tool.sh` now also logs `PostToolUseFailure` and `PermissionDenied`.
  Unattended runs start no preview server. Why: the goal checker reads only
  the conversation, and verdicts in prose ("pass with issues" contains "pass")
  can't be tested. A cross-vendor refuter (Gemini 3.8 Flash via agy, because
  Codex was out of quota) pointed out that a guessed roster would sweep in
  vendors and candidates, so the roster case blocks instead of guessing.
  Rejected: goals that wait on the designer's decisions (design-vs-token rows,
  handoff open questions); those are counted but never part of done. The
  PR's behaviours were renumbered to BEH-30–33 because main had already
  landed BEH-29.
- **Same-tier routing ranks pools by quota before benchmark; `~/.ai/pools`
  records plans and lockouts (2026-10-27, Claude).** The ask: agy was never
  used as the other vendor, though Codex and Cursor are free plans on this
  machine. What changed: `MODEL-ROUTING.md` ranks same-tier candidates paid/api
  > unknown > free > locked, ahead of the generated table's order; the
  installer writes `~/.ai/pools` from signals that cost no quota (the codex
  login's plan claim, `agent about`) and keeps unexpired locks; delegates and
  `/update-model-routing` record lockouts with their reset date; agy launches
  with JSON output and is checked for `denied_actions`, and a denied run is
  resumed once with `--conversation` rather than rerun; the catalog gains
  optional `plan`/`lockedUntil`. Why: GPT-5.6 Terra edged Gemini 3.8 Flash at
  the same tier, so codex stayed first choice while locked for weeks, and each
  session found the lockout again; a denied agy run exits 0 as SUCCESS and
  loses everything it read. Rejected: free above unknown (agy can't report its
  plan, so a free codex would still win); per-session lockouts only (the cause
  of the repeats); `--print-timeout` (a timeout also reports SUCCESS);
  `--sandbox`, `--mode auto` and a subagent hand-off as denial fixes (probed:
  none helped, and auto approves file edits). Open: whether api pools, which
  bill per token, should rank first.
- **Tests never read a checkout's personal permission layer (2026-10-23,
  Claude).** The ask: merge the personal permission layer. What changed:
  `AIGI_LOCAL_PERMS` sets where `install-settings.sh` and `uninstall.sh` find
  `settings-permissions.local.json`; `test.sh` points it at nothing, and three
  tests pin the layer (left out of test installs, merged and recorded beside
  the shared rules, stripped without touching them). Why: with the file
  present, 4 settings tests failed, because test installs merged the personal
  rule too. Rejected: reusing `AIGI_NO_USER_ENV`, which `test.sh` turns off
  partway through for the env-parser tests.
- **Foreign entries, skill conflicts, published model catalog (2026-10-21,
  Claude).** The ask: other tools on the machine read the harness's routing and
  share its hook and skill folders, with nothing pinning that they coexist.
  What changed: tests pin that hook entries the harness didn't write survive
  install, re-install and uninstall (Codex, Cursor, Antigravity); a foreign
  folder at a harness skill name is now a visible `conflict:` line, listed in
  the summary and in `last-run.json`; new `contracts/` holds a model catalog v1
  schema, a bash + jq checker (bidirectional parity with the markdown, prices
  included, naming any effort list the table leaves to a placeholder; size
  limits; a fixture inventory that covers hidden files and rejects
  symlinks) and fictional fixtures; `update-model-routing` stages
  `~/.ai/model-catalog.next.json` and publishes it on approval. Why: other
  tools can read routing without scraping a markdown table, and the harness
  stays unaware of who consumes it. Rejected: product-specific detection;
  generating the markdown from JSON (a bigger change than needed).
- **Disjoint scope covers outputs, not just inputs (2026-10-20, Claude).** The
  ask: user requested the addition. What changed: the "Give every agent a
  disjoint scope" rule now says each agent writes its scratch files, builds and
  screenshots under its own name, and only the lead writes the deliverable.
  Why: splitting up the input files alone still lets parallel agents overwrite
  each other's outputs. Added to the existing bullet rather than a new headline,
  so no pinned test strings changed. Rejected: a separate bullet with its own
  headline, which would have meant a new pinned string for little gain.
- **One review round, then check in (2026-10-19, Claude, #79).** The ask: a
  joe-bot build ran three refuter rounds unasked. What changed: a rule to stop
  after the first round and report what's left and what another round would
  cost. Why: hardening nobody asked for is scope growth. Rejected: capping
  rounds by count alone (the point is to report and ask).
- **The harness for design teams (2026-10-18, Claude, #78).** The ask: stop
  being agnostic of who the user is, and make this a harness for designers,
  design engineers and design managers. What changed: six core skills
  (`/critique` with a `--gate` mode, `/figma-parity`, `/handoff`,
  `/research-synthesis`, `/one-on-one`, `/team-digest`); `PERSONA` revived as
  designer/design-engineer/design-manager, changing only a new "Start from your
  role's lenses" bullet; a `design-manager` role; a README/GUIDE pitch for design
  teams; BEH-19 to BEH-27. Why: one harness for everyone keeps a single render
  to maintain, and the role picks the starting lenses rather than different
  instructions. Rejected: per-role renders (three copies would drift); gating
  the skills behind the design group; a per-persona roster subset (the Codex
  rival plan) that would stop deriving roles from the task; folding critique and
  design review into ux-audit. Supersedes the 2026-07-17 "Design is on for
  everyone" decision that left `PERSONA` doing nothing.
- **A lead below T1 escalates judgment; spawns pick a model by tier
  (2026-10-15, Claude).** The ask: model routing never visibly fired, and there
  were no errors. Every in-tool spawn inherited the lead's model. Routing never
  asked whether the lead itself was at the tier the task needed. And the Cursor
  CLI launch form hard-coded `--model auto` on a team plan that reaches named
  models. So a Sonnet lead ran everything, planning included, at its own tier.
  What changed: a *When the lead is below the tier* section in
  `MODEL-ROUTING.md` (look up your own tier; escalate judgment via advisor →
  T1 subagent → T1 delegate; delegate down, not sideways); a teams bullet in
  `template.md` that counts as the standing per-spawn model request; a
  plan-aware `agent` launch form in `playbooks/orchestration.md`;
  `advisorModel: opus` seeded only when unset (reversed by uninstall); pinned
  tiers that survive `/update-model-routing`; and BEH-17 and BEH-18. Why: this is
  Claude Code's `/advisor` pattern, a cheaper executor with T1 at the judgment
  points, made to work on every host rather than only Claude Code. Rejected:
  making escalation a hard rule (kept advisory, like the rest of routing);
  judging tier by running effort (Sonnet pinned to T2 instead); always
  shelling out for non-default models in Cursor (try the native model
  parameter first).
- **Install ledger, phases 2–3: decide about an edit, don't only save it
  (2026-10-18, Claude, #75).** The ask was to finish the plan so it works
  properly. What changed: every installed file now goes through the ledger
  (`~/AGENTS.md`, the pointer files, hook scripts, model-routing outside its
  generated block, and old commands). When you run the installer yourself, it
  asks about every edited file once, at the end (replace / append / keep /
  pin), and Enter means replace. Unattended, it saves your version and then
  replaces it, unless `--on-conflict` says otherwise. Added `--plan`,
  `--resolve`, `--pin` and `last-run.json`, which records the recovery command
  for each file. Appended lines to `~/AGENTS.md` move into `extras.local.md`.
  A global render uses the saved layers when the checkout lacks one. Uninstall
  reads the ledger, and settings track which rules the installer added. Why
  this approach: a question in the middle of the run blocks unattended runs,
  so the questions come in one pass at the end, and that pass gives the same
  result as an unattended run. Considered and rejected: editing appended lines
  into `~/AGENTS.md` (the next render would erase them); appending to roles and
  scripts (they have no safe merge point); and putting the JSON/TOML merges in
  `--plan` (out of scope, E3). Review: the same-model refuter's six bugs were
  fixed, and 3 of Antigravity's 8 findings were fixed. Codex was out of quota.
- **Install ledger, phase 1: stop silently overwriting edited files
  (2026-10-16, Claude, #75).** The ask: keep people's customizations in the
  files `install.sh` writes, and tell which existing files are safe to replace
  — written by this installer, or already shipped by this project — from ones
  someone actually edited. What changed: a ledger (`lib/preserve.sh`, stored in
  `~/.ai/install-state/`) records exactly what the installer last wrote. Roles
  for all four tools, the `~/.ai/` playbooks, `worktree-sweep.sh`, `lm` and the
  Antigravity hook wrappers now go through it. An edited file is copied to
  `preserved/` before it is replaced (never rotated away), an older version
  this repo shipped updates quietly, a symlink is never written through, and
  another tool's `lm` is left alone. Also added: `install.sh --unlock`, a "When
  you've edited an installed file" section in `docs/GUIDE.md`, and a
  non-blocking macOS (bash 3.2) CI job. Why this approach: comparing an
  installed file only to the new render can't tell an old version of ours from
  a person's edit. A record of what we last wrote can, and the git history of
  each source (re-rendering role ports at their last 30 commits, measured at
  4.3 s) covers machines installed before the ledger existed. Considered and
  rejected: backing up on every overwrite (it would keep every old playbook
  forever, and edits would be buried among them), and a lock without a separate
  reap mutex (a race test showed two installs holding it at once in 6 of 20
  runs; the shipped lock had 0 of 20). The plan's later phases — prompts,
  merge/keep/pin, `--plan`/`--resolve`, `~/AGENTS.md` routing into
  `extras.local.md`, and uninstall reading the ledger — are in
  `PLAN-install-preservation.md` and not yet built.
- **Workflows ship as skills only (2026-10-14, Claude).** The ask: `/ship`,
  `/sync` and the rest showed twice in Cursor and the agent CLI. Cursor reads
  `~/.claude/skills` and `~/.codex/skills` as well as its own, so it listed the
  `~/.cursor/commands/` file beside the Codex skill port. What changed:
  `skills/<name>/SKILL.md` is now the single source, in one dialect every tool
  reads, and `install-skills.sh` (replacing `install-commands.sh`) symlinks it
  into all three tools. The migration removes the legacy command files, their
  `.bak.*` backups, and the copied Codex ports. Considered and rejected: a
  separate Claude variant keeping `` !`cmd` `` injection and `allowed-tools` —
  it could drift, and Cursor could pick it up and show unrun injection lines.
  `commands/` and `render-commands.sh` are removed rather than kept for
  compatibility.
- **Make Antigravity and Cursor delegates work headless (2026-10-12,
  Claude, #74).** The ask: in a cross-vendor plan wave on 2026-10-11, Antigravity
  returned nothing three times and Cursor was never usable, and Joe wanted
  both fixed, with Antigravity able to write its own report. What changed:
  - Antigravity now launches from the repo with `--add-dir <ctx>`, in its
    default mode, with `--disable-slash-commands`. Every prompt opens with the
    exact tools and commands it may use.
  - `install-settings.sh antigravity` adds one write rule,
    `write_file($HOME/.ai-context)`, filled in with the real `$HOME` at
    install time and removed the same way by `uninstall.sh`.
  - Cursor always gets `--model auto`.
  - The playbook's smoke test must read a repo file and write the output
    file. Delegates get one output path, never "write and also print", and
    effort is budgeted per vendor pool.
  - Cursor's `auto` model counts as an extra voice, never the deciding review.

  Why: probes on 2026-10-12 found the real causes. Antigravity can read only
  inside its workspace. Its default mode denies writes outside `/tmp` unless
  an allow rule permits them. One denied call discards its whole output while
  it still exits 0. Cursor's default model (`claude-opus-5-5` in
  `cli-config.json`) is refused on the free plan. Each new form was verified:
  the delegate reads the repo and writes its report, and a write into the repo
  is denied. Considered and rejected:
  - `--mode accept-edits`, the playbook's previous Antigravity form, which let
    Antigravity write into the repo.
  - `--dangerously-skip-permissions`, a full bypass.
  - Changing Cursor's default model in `cli-config.json`, which is the user's
    interactive setting.
  - A `read_file` allow rule. That was the first diagnosis, and it was wrong:
    the cause was the workspace boundary.

  Still open: Cursor's free plan and Codex's quota both ran out on usage
  limits, which no configuration fixes.
- **Fall back to `/loop` when Claude Code policy blocks `/goal` (2026-10-11,
  Claude, #73).** The ask: Joe noticed `/goal` was never used. #71 fixed when
  the offer is made, but on his machine any offered line would still fail.
  What changed: agents check Claude Code's managed settings before offering
  `/goal`. Under `allowManagedHooksOnly` or `disableAllHooks` they start a
  self-paced `/loop` with the same done-condition instead. The orchestration
  playbook drops headless `claude -p "/goal"` delegates under that policy,
  `install-hooks.sh` warns that the Claude hooks it installs are ignored,
  BEH-16 was added, and BEH-15's "never typed" claim was corrected. Why: the
  2.1.287 binary shows `/goal` is a session-scoped Stop hook that refuses to
  start under a hooks-restricting policy. That matches the refusal Joe got on
  2026-10-08. Considered and rejected: dropping `/goal` for Claude Code
  entirely, which would penalize machines without the policy; and relying on
  the autonomy reminder to carry the fallback, since the same policy blocks
  that hook.
- **Offer the `/goal` line at kickoff, not at handoff (2026-10-11, Claude,
  #71).** The ask: Joe noticed `/goal` was never being used. The transcripts
  confirmed it: no `/goal` line was proposed in 58 Claude Code sessions or any
  Codex session. What changed: Long-running work gains a kickoff trigger. A
  pre-filled `/goal` line now comes when a plan is approved, a backlog is
  handed over, or multi-step work has a checkable end, and in place of a
  "want me to…?" question on reversible work. The example done-condition no
  longer waits on the merge gate. The hook, GUIDE, BEH-15 and `test.sh` were
  updated to match. Why this approach: the old trigger ("work outlives the
  turn") almost never fires once "Finish the whole task" applies, and every
  place it offered a goal came after the work was done. A goal only helps if
  it's offered before the work starts. Considered and rejected: loosening
  "Finish the whole task" (it would cost autonomy everywhere to fix one rule);
  asking upfront every time whether a goal is wanted (it adds the extra
  round-trips Joe has said he doesn't want).
- **The review that counts falls back to the best cross-family model when no
  T1 one is reachable (2026-10-10, Claude).** The ask: the first
  `/update-model-routing` run on Joe's machine found that Claude Opus 5.5 is
  the only reachable T1 model, so the floor (deciding review is T1 *and* from
  another family) can't be met for Claude-authored work. What changed:
  `MODEL-ROUTING.md` says to use the strongest reachable model from another
  family at its highest effort, and to tell the user the check was below T1.
  Why this approach: Joe chose "do the best it can". Independence is the
  property the floor exists for, so it's what is kept. Considered and rejected:
  a same-family T1 review (Opus reviewing Opus isn't independent); blocking
  until a T1 is reachable (it stalls unattended runs); buying Fable credits or
  a GPT-6 Sol plan (spending money; left to Joe).
- **Only root-owned binaries get an AppArmor user-namespace exemption
  (2026-10-10, Claude, #69).** The ask: make Cursor's `--sandbox enabled` work
  on this Ubuntu box. What changed: the playbook now says to grant AppArmor
  `userns` only to root-owned binaries (`/usr/bin/bwrap` for codex). Cursor's
  CLI sandbox is closed as won't-fix on the host, and no install needs an
  AppArmor change. Why this approach: the CLI's sandbox binary lives under
  `~/.local/share`. An exemption there extends to anything running as the user,
  which defeats the restriction, and all it buys is enforced read-only for one
  optional delegate. The same reasoning flagged the linuxbrew half of this
  box's codex profile. Considered and rejected: a per-binary profile for
  `cursorsandbox` (drafted, never applied); turning off
  `apparmor_restrict_unprivileged_userns` system-wide; Cursor's
  `cursor-sandbox-apparmor` package, which targets the desktop app's path, not
  the CLI's.
- **Model routing picks a model tier, not just a vendor (2026-10-10, Claude,
  #67).** The ask: send cheap work to cheap models across all four CLIs,
  without a hand-maintained table that goes stale. What changed:
  `MODEL-ROUTING.md` holds a committed stable method (T1/T2/T3, six ordered
  task-to-tier questions, model-family independence, pool and quota rules,
  per-CLI model/effort flags) and a marked generated block that
  `/update-model-routing` fills per machine. That block records which models
  the account can reach, their tiers and OpenRouter prices, and the
  vendor-by-task picks. `customize.sh` keeps the block on reinstall. Why this
  approach: it's all routing, so it stays in one file, and the data is
  machine-local because reachability depends on the account (Cursor's free plan
  lists Opus and Sol but runs only `auto`). Independence is judged by model
  family because Opus is reachable through three CLIs. Considered and
  rejected: a separate tier file ("it's all model routing"); hand-researched
  prices (OpenRouter showed them wrong the same day); a CLI-by-tier grid (it
  gave Gemini 3.7 Flash two tiers); an Artificial Analysis key (web search
  chosen instead); and, from Gemini's rival draft, trusting model listings and
  preferring Cursor's flat pool. Known gap: no eval anchors the new rules yet.
- **Gave every role an unattended-run contract and fixed the refuter's
  contradiction (2026-10-10, Claude, #65).** The ask: review each role so it
  can be used reliably as an agent, including from cron jobs, with less text for
  every vendor's models to read. What changed:
  - All ten roles have an **Unattended runs** hard rule. It tells them to state
    the reading they took, finish without asking, and stop at the global gates.
    Each Return now opens with a **Status** line (done, partial, or blocked).
    `test.sh` enforces both.
  - refuter: removed a stale "Default to refuted" rule that contradicted its
    reminder and verdict bands (left over from f661852). It may now run
    non-mutating commands, and it gains `WebSearch`.
  - ux-researcher gains `WebSearch`. Research it finds published counts as
    convention, not evidence about this product's users.
  - technical-architect: "keep the existing shape" counts as a rejected
    alternative.
  - backend-engineer gains three rules: migration rollback, input validation,
    and no secrets in code or logs.
  - The original eight roles were tightened from 4,419 to 4,177 words.
  - `playbooks/orchestration.md` now strips the whole frontmatter before a role
    goes into another vendor's prompt. The old `sed` deleted only line 1.

  Why: a role spawned with no lead had no rule for scope or gates, and returned
  nothing a script could read. Considered and rejected:
  - Injecting a shared preamble at render time. Roles pasted into another
    vendor's prompt have to stand alone.
  - Adding "installs" as a gate. It is stricter than the global gates and would
    block any cron job that has to install dependencies to run its tests.

  A refuter pass caught four regressions in the first draft, which were
  reverted: the architect contradicting its own reminder, the refuter losing
  "Do not soften", and evidence floors loosened in ui-designer and
  ux-researcher. Known gap: no role has been run against a real vendor CLI, and
  the tests pin only headlines.
- **Documented the agy and Cursor reviewer forms the smoke tests proved
  (2026-10-10, Claude, #62).** The ask: make the cross-vendor delegates
  actually run (plan steps 4–5). What changed: the documented agy form now adds
  the repo as a workspace and names the working directory in the prompt;
  Cursor gets a reviewer form that makes the context dir its workspace and only
  adds the repo, plus a corrected diagnosis (stale login) and a new failure
  entry for its AppArmor-blocked sandbox. Why: the agy form that only added the
  context dir ran `git log` outside the repo, and Cursor with the repo as its
  workspace wrote stray files into the primary checkout. Considered and
  rejected: `cd`/`git -C` in agy prompts, which its allowlist doesn't cover;
  and Cursor's `--sandbox enabled`, which fails on this host. Known gap: on
  hosts where Cursor's sandbox can't start, nothing enforces read-only for it.
- **Gave headless agy a read-only allowlist (2026-10-08, Claude, #60).** The
  ask: plan steps 4–5, so cross-vendor delegates work. What changed:
  `install-settings.sh antigravity` adds a read-only command allowlist to
  `~/.gemini/antigravity-cli/settings.json`, keeping the user's own rules, and
  `uninstall.sh` takes back only its own entries. A new `test.sh` case covers
  both. The playbook now lists Cursor's headless auth failure, and the GUIDE
  describes the allowlist. Why: headless `agy -p` can't prompt, so every shell
  command without an allow rule was auto-denied and a reviewer delegate
  returned nothing. Considered and rejected: `--dangerously-skip-permissions`,
  which is a full bypass; including `rg`, `sed` and `find`, since each has a
  flag that runs a program or writes; and a `regex:` deny for `git --output`,
  because the docs don't make its matching clear enough to rely on untested.
  Known gap: `git log|show|diff --output=<file>` can still write a file.
- **Made the documented cross-vendor delegate forms run (2026-10-05,
  Claude, #57).** The ask: fix the cross-vendor team members after every
  delegate failed in one session. What changed: `--skip-git-repo-check` added
  to every documented `codex exec --cd` form (the orchestration playbook,
  `/verify`, `/improve`), pinned by a `test.sh` assertion; the playbook's
  silent-wave bullet now names each failure by its exact text (two of them exit
  0), adds a pre-wave smoke test, and documents the inline-context tier with
  its grounding cost; `PLAN-cross-vendor-delegates.md` records the diagnosis.
  Why this approach: the documented codex form could never run, because a
  context dir is never a git repo, and codex refuses a non-repo working dir.
  Considered and rejected: the `--dangerously-skip-permissions` that agy's own
  error message suggests (a full bypass); disabling the system-wide
  user-namespace restriction (widens risk for every process). Not done: the
  host fixes for codex (`bwrap` / user namespaces) and agy (a read-only
  headless allowlist), which are gated.
- **Put `/sync` on a small fix instead of a script extraction (2026-10-05,
  Claude, #56).** The ask: make `/sync` as token-efficient as possible after
  #55 grew it from 198 to 1,205 words. What changed: the description went from
  32 to 16 words, and the `` !`git worktree list` `` injection was dropped (572
  of 627 injected bytes). Why: one `/sync` run in 268 logged sessions, so the
  extra cost was about 6.5k tokens over 16 weeks, mostly from the description
  that loads in every session; building the script was estimated at
  250k–500k tokens. Considered and rejected: moving the logic into an
  installed `sync.sh` (planned in `PLAN-sync-script-extraction.md`, then
  stopped by its own usage check and a cross-vendor refuter). Reopen it if
  usage rises once #55 is installed; usage so far was measured against the
  pre-#55 command.
- **Taught `/sync` it may be standing in a worktree (2026-10-02, Claude,
  #55).** The ask: `/sync` should know when it is in a worktree, sync back to
  the local branch, and offer to clean up the tree and branch; then a closing
  nudge about syncing the remote. What changed: worktree detection via git-dir
  vs git-common-dir; a fold-back toward the primary checkout driven by `git
  -C`; a gated teardown with a verified step order; a remote nudge offering
  `--force-with-lease` when the rebase left the branch diverged, bundled into
  the same single ask as the teardown question. Why this approach: the closing
  sweep marks the current tree `CURRENT` and never reaps it, so the tree you
  ran `/sync` from could never be cleaned up by the command itself; and
  `/sync` fetches but never pushes, so its own rebase left the branch diverged
  with nothing pointing at the cause. Considered and rejected: auto-merging
  unlanded commits into the integration tree (routes unreviewed work around
  `/ship`); having the sweep reap its own caller (removing the tree you stand
  in kills the shell's cwd — confirmed on git 2.43, which deletes rather than
  refuses); and pushing as part of the sync (an external send, and
  force-pushing a branch another agent may share is what the gate exists for).
  Not done: the new steps shipped unanchored in `evals/behaviours.md`. Known
  cost: grew the command 198 → 1,205 words. The script extraction planned to
  undo that was stopped by its own usage check; #56 trimmed the description
  and one injection instead.
- **Reverted the `extras.local.md` Tailscale trim — finding 9 (2026-09-27, Joe +
  Claude).** What changed: the bind-`0.0.0.0` and verify-200 rules are back in
  the personal layer, reworded by Joe, and stay there; rendered globals 5,555 →
  5,604 words. The ask: finding 9 of the 2026-09-20 instruction-bloat review
  removed those two rules from `extras.local.md` as duplicates of the generic
  statement in the artifacts section of `template.md` ("Start a webserver on
  `0.0.0.0` (never `127.0.0.1`), verify it returns 200"). Joe restored them the
  following day and confirmed they stay. Why this approach: the duplication is
  deliberate. The template's version is a generic instruction; the personal-layer
  version carries the *reason* — "the whole difference between a server I can
  open and one that looks broken from every device I own" — and sits in the
  section an agent reads when it is about to hand over a URL. A rule that exists
  only in generic form, two hundred lines away from the moment it applies, is not
  the same rule. This is the same class of exception already on the record for the
  accessibility floor (2026-09-10) and `playwright-cli` residency (2026-08-17):
  duplication kept on purpose because the second copy fires at the moment of use.
  What this supersedes: finding 9 as shipped in the two-entries-below change.
  What changed the call is that the removal was reverted in practice within a day
  — the strongest evidence available that the copy was load-bearing, and the only
  one of the seven shipped findings to be undone. It sharpens the lesson the two
  entries below already record: textual duplication is a weak proxy for removable
  text, and *proximity to the moment of action* is a reason to keep a copy that
  word-counting cannot see. Considered and rejected: re-applying the trim quietly
  once the reverted state was noticed, which would have treated a deliberate
  human edit as drift; and leaving the reversal unrecorded, which would leave the
  next reader of this log believing finding 9 still stands.
- **Hoisted the confirmation gates into one canonical, ungated block
  (2026-09-26, Claude).** The ask: finding 5 of the 2026-09-20 instruction-bloat
  review, deferred when the other findings shipped (entry below) and picked up
  after Joe asked for the reasoning behind it in full. What changed: a new
  ungated `### Gates — stop and ask` block above both autonomy posture variants,
  listing the five gates plus the no-bypass-flags rule and stating the invariant
  once — *nothing about the shape of the work loosens a gate*, not a loop
  iteration, a goal turn, an agent or a delegate. The four restatement sites
  (the two posture-variant precedence bullets, the loops-and-goals bullet, the
  teams bullet and the delegates bullet) now reference it and keep only what is
  genuinely local: the goal-specific cost of asking mid-goal, one-level-deep
  delegation, and sandbox-don't-bypass. `BEH-14` anchors the invariant; six
  `test.sh` assertions cover the block under both postures. Rendered
  instructions 5,405 → 5,386 words. Why this approach: the gates were stated at
  eight sites and enumerated nowhere, and the one enumeration sat inside
  `<!--SECTION:autonomy-aggressive-->`, so it rendered under a single posture —
  and it **had already drifted** from its balanced twin, one listing "external
  sends (email/posts/commits)" and the other just "external sends". That is the
  same drift class the entry below fixed for two byte-identical variant bullets,
  here on the most important bullet in the file. Every other site phrased the
  rule as "X doesn't loosen a gate", which reads as a qualifier on X rather than
  as a statement of what the gates are, so the set could only be assembled by
  having read all of them. The block is placed *before* the posture variants so
  a skimming reader meets the brake before the accelerator, and it is ungated so
  no render can lose it. The eval closes a matching asymmetry: `BEH-07` anchored
  "Finish the whole task" — the accelerator — while nothing anchored the brake,
  and exactly one `test.sh` substring sat anywhere in gate text, so a
  consolidation that kept the list and dropped the invariant would have passed
  every existing check. Considered and rejected: leaving it as-is, which was the
  call three days earlier. The argument against consolidating still stands and is
  recorded here because it may yet prove right — a cross-reference is weaker than
  a restatement for a reader who skims one section, and this is the one place
  where "don't duplicate" and "make it findable" genuinely conflict. It was
  resolved toward consolidation on the grounds that eight scattered copies
  already fails the skim test, which is a judgement rather than a measurement,
  since nothing here measures gate compliance. **Falsifier:** an agent violating
  a gate in a section that used to restate it inline means the restatements were
  load-bearing and should return. Worth recording alongside: at −19 words this
  was the third finding running to come in far under its projection (~90), for
  the same reason as the others — textual duplication is a weak proxy for
  removable text in a policy file, and roughly four fifths of what three
  independent passes measured as duplication turned out to be a gate, a
  moment-of-action rule, or documented scar tissue.
- **Stopped loading the instruction set twice, and routed what the playbooks
  already own (2026-09-26, Claude).** The ask: Joe asked how large the
  instructions had grown — *"It's likely bloated at this point and I want to
  keep it as clean as possible."* A three-lens audit (duplication across
  hooks/playbooks/installers, a rule-by-rule pass, and a refuter told to break
  the bloat thesis) found the largest recoverable cost was not prose. The repo
  root carried an untracked `AGENTS.md`/`CLAUDE.md` render, so every session here
  loaded the whole set twice — once via `~/AGENTS.md`, once as project
  instructions — in the repo whose own rule reads *"Global = me; project =
  this codebase. Don't duplicate global rules into it."* What changed:
  `write_project()` targeted `$DIR`, the script's own directory, so `--project`
  could never write into a project at all; it now targets `$PWD`, refuses a
  directory holding both `template.md` and `customize.sh`, and backs up an
  existing project `AGENTS.md` instead of clobbering it. The repo ships committed
  project instructions instead — `AGENTS.md` with what is true only here
  (`template.md` is the only editable surface, regenerate `examples/` after any
  change, what `test.sh` pins and why green CI is not proof a cut was safe, which
  trees are generated), and `CLAUDE.md` as a pointer at it rather than a second
  copy. Separately, the per-host `/goal` and `/loop` management syntax moved into
  `playbooks/orchestration.md`'s host table (which gained Claude Code's status
  and `clear` verbs, Codex's `edit|pause|resume|clear`, Cursor's no-status
  behaviour and the `.claude/loop.md` distinction); the sole-checker and
  one-level-deep rules are each stated once instead of three times; the
  `/verify`-`/improve` panel mechanics defer to their playbook; and the two
  bullets that were byte-identical in both autonomy variants are hoisted out of
  them into one ungated copy. `install-hooks.sh` wired Claude Code's SessionStart
  as `startup|resume|clear|compact`, omitting the documented `fork` matcher, so a
  forked session started with neither the memory context nor the autonomy
  reminder. Rendered instructions 5,545 → 5,405 words. Why this approach: the
  2026-07-26 decision below — extract mechanics into `playbooks/`, keep every
  gate — is the only intervention this repo has evidence *worked*, so it was
  re-applied to the sections that have tripled since rather than inventing a new
  principle. Every routed fact was added to the playbook **before** the template
  lost it, and the surviving fallback clause deliberately names no path, so
  `INC_ORCHESTRATION=n` leaves a usable rule instead of stripping both the
  pointer and the facts — the toggle-safety trap recorded in the 2026-09-19
  entry. Hoisting the shared autonomy bullets rather than deleting one copy keeps
  both postures rendering both bullets, which is what the 2026-09-04 handoff
  entry requires, while removing the drift class. Considered and rejected: a 34%
  cut to ~3,600 words, proposed by the rule-by-rule pass. The refuter demolished
  it by experiment — replacing the 985-word *Long-running work* section with a
  93-word version passes 227/227 `test.sh` and 12/12 evals, because five
  substring assertions are its only guard. Ten recorded failures trace to rules
  being *too terse* and none to length; the two largest additions (`4595cc3`
  +477 workspace safety, `60f07df` +362 agent teams, 15% of the file) have no
  changelog entry at all, so a changelog-driven cut list would rank pure scar
  tissue as unmotivated and cut it hardest. This entry supersedes nothing: the
  2026-07-26 call stands, and the new information that justifies acting again is
  the double load and the pointer drift, not any evidence that length hurts
  compliance — `evals/PLAN.md:31` states outright that no instrument here
  measures that. Also rejected, by Joe: consolidating the scattered confirmation
  gates into one canonical block, trimming ~500 words of rationale prose,
  removing the resident macOS `playwright-cli` anecdote, and leaning on
  `load-memory.sh` for the Memory section — the last correctly, since
  SessionStart hooks never reach subagents. The implementation's own finding is
  worth recording: of the duplication three passes measured textually, roughly
  four fifths turned out to be a confirmation gate, a moment-of-action rule, or
  documented scar tissue, which is why the prose saving came to 140 words rather
  than the ~650 projected.
- **Ask in rounds, never one question at a time (2026-09-20, Claude Opus 5).**
  The ask: importing the refreshed `grilling` skill (entry below) put the
  vendored skill and the rendered instructions in direct contradiction — the
  skill had moved upstream to frontier **rounds**, `template.md` still said *"one
  question at a time"*. Joe resolved it toward rounds: *"Ask multiple in one go
  to enable more autonomous time."* What changed: the `/grill-me` bullet in
  `template.md` drops the cadence clause and a new bullet states the rule — every
  question whose prerequisites are settled goes in one numbered round with
  recommended answers; only a question whose *wording* depends on an answer still
  open is held back; use the host's native multi-question prompt where it has
  one. `commands/grill-me.md` is rewritten around the same design-tree/frontier
  vocabulary the vendored skill uses, so the command and the skill now describe
  one mechanism rather than two. The `/grill-me` rows in `commands/README.md` and
  `docs/GUIDE.md` follow, and the two `examples/*.md` snapshots are regenerated.
  Guarded by `BEH-12` plus a positive and a negative assertion in `test.sh`, so
  the superseded wording cannot quietly return. Why this approach: the stated
  reason is the one the old rule missed. One-at-a-time was written to avoid
  bewildering the reader, but the cost it ignores is that every extra round is a
  point where unattended work stops dead until Joe happens to look — so
  serialising questions is what destroys autonomy, not what protects it. Adopting
  upstream's frontier model rather than inventing a batching rule also keeps the
  two surfaces converged, which is the actual failure this entry exists to fix.
  It is consistent with the `proposals` section's existing *"One ask per
  message — bundle them into a single list I can answer in one pass"*; the rule is
  stated in full in the ungated plan section rather than cross-referenced,
  because `INC_PROPOSALS=n` would otherwise strip the only statement of it.
  Considered and rejected: pinning `grilling` at the old version, which trades a
  contradiction for a permanently stale dependency and strands every future fix;
  hand-editing the vendored copy back to one-at-a-time, which the next `npx
  skills update` silently overwrites; and raising it upstream first, which is
  still worth doing but leaves the repo shipping a contradiction while the
  discussion runs.
- **Refresh the five vendored skill trees from upstream (2026-09-19, Claude Opus
  5).** The ask: Joe asked whether this machine had the latest instruction set
  installed. Everything rendered from `main` was current byte-for-byte, but the
  vendored `ux-audit` tree was behind its own source repo
  (`joesteinkamp/ux-audit-skill`, merged PR #3), and the four `mattpocock/skills`
  trees had moved too. What changed: `npx skills update` refreshed all five trees
  — `ux-audit` gains a `scripts/setup.sh` venv bootstrap so a fresh clone can run
  its own scripts, a `data_fidelity` axis split out from `stage`, a
  `meta.candidate_stats` funnel count, `score_evidence` traceability, and a
  `path_to_excellent` verification backlog with a post-fix projection capped at
  89 while the backlog is non-empty; `grilling` switches from one-question-at-a-
  time to frontier **rounds**; `grill-me` and `grill-with-docs` now name the
  Skill tool instead of a slash command; `domain-modeling` rewrites its
  description and drops em-dashes. `skills-lock.json` (the upstream tool's) and
  `skills-manifest.json` (this repo's whole-tree hashes, re-recorded with
  `./verify-skills.sh --update`) both move. Why this approach: the skills are
  developed in their own repositories and imported here, so `npx skills update`
  plus a manifest re-record is the supported path, and the vendored copy is never
  hand-edited — an edit here would be silently overwritten by the next update and
  would strand the fix out of the source repo where every other consumer reads
  it. `./render-commands.sh` regenerated the Codex and Cursor ports and produced
  no diff, confirming the ports are thin enough that a skill bump does not
  ripple. Considered and rejected: pinning `ux-audit` and taking only the
  `mattpocock` trees, which would have left the one skill Joe actively develops
  as the stalest thing in the repo; and installing the refreshed tree directly
  from the working branch, which was tried and reverted — `install-commands.sh`
  symlinks skills into whichever checkout it runs from, so installing from a
  throwaway worktree pointed `~/.claude`, `~/.codex` and `~/.cursor` at a
  directory that was about to be deleted. The skill only becomes durably
  installed once this lands on `main` and the installer is re-run from the
  primary checkout. The one conflict this import surfaced — upstream `grilling`
  asking a whole round of questions at once against the rendered instructions'
  "one question at a time" — is resolved in favour of rounds by the entry above,
  rather than by forking the vendored copy.
- **Teach `/goal` and `/loop` as two primitives, chosen by stopping rule
  (2026-09-19, Claude Opus 5).** The ask: Joe said Claude Code has `/goal` too,
  that it is the better primitive to reach for than `/loop`, that both should be
  nudged for the right cases, and asked to settle what Cursor actually has. What
  changed: the `long-autonomy` template section no longer assigns one primitive
  per tool. It now splits them by *stopping rule* — `/goal <condition>` takes
  turns until the condition is judged met, `/loop [interval] <prompt>` re-runs on
  a cadence, and the tell for a loop is the word *every* — states per-tool syntax
  and availability (`/goal clear` in Claude Code, `/goal edit|pause|resume|clear`
  in Codex, objective-only in Cursor where it is still a gated rollout), says how
  to write a condition each tool's checker can actually verify (Claude Code's
  evaluator reads only the transcript and runs nothing; Cursor's audits the real
  working tree and has no turn budget), and warns that asking at a gate inside a
  goal merely ends the turn and starts another — so an unattended or headless
  goal must never depend on one. Crucially it tells the agent to *propose* a
  goal, pre-filled and ready to paste, because `/goal` is a user command in all
  three tools and no agent can invoke it. `playbooks/orchestration.md` gains the
  same split in its per-host table plus the Cloud Agent and worktree rows for
  Cursor; `~/.claude/loop.md` now offers a goal when the work turns out to have a
  terminal end state. Both SessionStart hooks — `autonomy-reminder` and
  `load-memory` — are now wired for Codex alongside Claude and Cursor.

  Why this approach: the previous model was wrong on two of four rows. Claude
  Code has had `/goal` (verified in its docs, and in the installed binary's
  `goal_set` / `tengu_goal_restored_on_resume` / `goal-command-nudge` strings),
  and Cursor has both — `/loop` as a bundled skill, which is why it never
  appeared in the slash-command reference the earlier note checked, and `/goal`
  since its 2026-08-26 CLI release. Organising by stopping rule survives vendor
  drift better than a per-tool list, and it matches the line Cursor's own skill
  file draws: *"'Every' describes recurring work and belongs to `/loop`, not
  `/goal`."* The same audit killed a third false claim — that Codex has no
  SessionStart hook. Codex 0.144.1 ships `session_start` with Claude Code's exact
  `{hookSpecificOutput:{hookEventName,additionalContext}}` contract, so the one
  tool where `/goal` is stable and on by default was the only one never reminded
  it existed; both hooks now share that branch, and Antigravity is the only
  platform that stays silent.

  Rejected: a blanket "prefer `/goal` everywhere" — a refuter pass showed it
  would aim the agent at the one primitive it cannot invoke, reproducing the
  dead-end handoff the section exists to prevent, and would carry Claude Code's
  transcript-only evaluator rule into Cursor, where transcript-only evidence is
  explicitly rejected. Keeping `/goal` as Codex-only: contradicted by the docs
  and by the installed binaries. Folding the per-tool facts into
  `playbooks/orchestration.md` alone to avoid stating them twice: the template's
  pointer to that playbook sits inside `<!--SECTION:cross-tool-orchestration-->`,
  so `INC_ORCHESTRATION=n` would strip the pointer and leave an agent with
  neither the map nor the facts — the duplication is a known drift risk kept
  deliberately, not an oversight.

- **Close out the roadmap: `design-craft` stops at M2 (2026-09-14, Claude Opus
  5).** The ask: Joe said he did not want `design-diagram` — *"I don't need that
  skill. I don't get it."* — and asked to wrap the remaining work up. What
  changed: `docs/ROADMAP.md`'s Plan 3 section records what shipped (M0's gate and
  frozen contracts, M1's shape spec, template, trigger ledger and `check_shape.py`,
  M2's `lib/fixtures.py`) and why it stopped; sequence rows 9 and 12 are marked
  **stopped** rather than left looking pending, row 8 **shipped**, and the status
  paragraph is rewritten as a close-out. The corresponding record was written into
  `design-craft` itself, so the plan and the repo agree. Why this approach: a
  stopped phase left looking pending is how a later session picks up work nobody
  wants, which is the same drift this roadmap exists to fight, one level up. The
  reason is kept rather than just the status, because it generalises: the gap
  `design-diagram` existed to fill — a diagram falling through to whatever the
  model reached for — was substantially closed by **a rule instead of a skill**,
  Plan 1 phase 7's artifact policy. A rule costs nothing to maintain; a skill costs
  a corpus, a validator, fixtures and a gate, and that trade is now written down to
  be checked before any future phase proposes a skill. The owner's call also
  matched the design plan's own §7, which had concluded from the evidence that the
  layer warranted *a spec and two skills, not five*; the honest read is now a spec
  and one skill, `ux-audit`, which already existed. Considered and rejected:
  deleting the M3–M6 plans, which would have destroyed the record of a decision
  and left no starting point if a second skill is ever wanted; and leaving the rows
  open on the theory that someone might still build them, which is how a backlog
  becomes a lie.
- **State an artifact policy for diagrams (2026-09-10, Claude Opus 5).** Roadmap
  Plan 1 phase 7. The ask: the Output artifacts section covered self-contained
  HTML and Markdown and stopped, so diagrams fell through to whatever the model
  reached for. What changed: a bullet saying when a diagram earns its place — a
  mechanism, relationship or flow that prose makes the reader hold in their head —
  and what it must be: inline SVG or mermaid inside the artifact, never a raster or
  generated picture, labels as selectable text, legible in both themes; plus an
  extension of the no-invented-specifics rule to shapes. `evals/BEH-10` anchors
  it. Why this approach: a diagram is a claim about how something works, so the
  same truthfulness rules apply — a box added to balance a composition is a false
  claim that happens to be drawn, which is why the rule sits with the specifics
  rule rather than with formatting. Considered and rejected: naming particular
  diagram libraries, which dates fast and this repo cannot verify; and the
  phase's own suggestion to put the fabricated-fact rule beside the Change Log
  honesty rules — it had already shipped in the prose section, which governs
  replies, PR bodies, commits, changelog entries and report artifacts at once, a
  better home than one section's neighbourhood.

- **Give the `refuter` a scoring rubric, placed pre-emit (2026-09-10, Claude Opus
  5).** Roadmap Plan 1 phase 4. The ask: the refuter is the role the "never the
  sole checker of its own work" rule leans on, and it had no scoring instrument,
  so its output varied run to run and two runs on the same claim could not be
  compared. What changed: five weighted axes — grounding, scope match, failure
  case, assumption load, reproducibility — scored 0/1/2 with written anchors per
  level; four verdict bands; and a threshold that is an action rather than a note,
  since below `holds` a claim does not enter a handoff as settled.
  `playbooks/quality-workflows.md` places the refuter **pre-emit**, and states
  that spawning one is not starting a quality workflow, so it never needs the
  user's ask and cannot be reported as a `/verify` result. `evals/BEH-09` anchors
  it. Why this approach: coarse 0/1/2 levels with anchors reproduce across runs
  where a 0–100 judgement does not, and score compression is named as a
  calibration failure rather than tolerated. `Scope match` at 2 is required for
  `holds` because that encodes this session's most expensive error — a cause
  verified on Linux and asserted for macOS. The band wins over the math, so an
  unverifiable load-bearing claim reads `unverified` however the weights fall.
  The rubric is inline in the role rather than a referenced file because the Codex
  dialect is a single TOML string with no way to reference one; `test.sh` asserts
  both dialects carry it. Considered and rejected: a 0–100 score, which invites
  the compression the rubric now forbids; and running the refuter inside
  `/verify` or `/improve`, which would have made an adversarial check depend on
  the user asking for a review.

- **Verify vendored skill trees; supersede the lock-schema plan (2026-09-10,
  Claude Opus 5).** The ask: `design-craft`'s D1 was decided as
  import-when-ready, which makes an import the moment integrity matters, and
  nothing checked it. What changed: `verify-skills.sh` plus `skills-manifest.json`
  record and check a manifest hash per vendored tree over every file's path and
  content, with `--update` to re-record after a deliberate import and `--list` to
  show what is vendored; wired into CI and `test.sh`. Why this approach: checked
  rather than assumed, `skills-lock.json` turned out to be `npx skills`' lockfile
  rather than a format this repo owns, no script here reads it, and it pins one
  `skillPath` per skill — for `ux-audit` that is `SKILL.md` while the tree is 66
  files, so 65 were pinned by nothing. Mode bits are excluded from the hash
  because git records only the executable bit and umask varies, sorting is
  `LC_ALL=C` so a tree hashes identically on any machine, and a missing
  `sha256sum` is a loud exit rather than a silent skip. Considered and rejected:
  roadmap Plan 1 phase 6 as written — teaching the upstream lockfile about
  directories, which is a third party's schema and whose three listed scripts do
  not read the lock at all; and editing that lockfile ourselves, which would
  fight the tool that owns it instead of sitting beside it.

- **Route design policy to the project's guardrails, and have the reviewers read
  them (2026-09-10, Claude Opus 5).** Roadmap Plan 1 phases 2 and 3, shipped
  together as two halves of one problem. The ask: the starter pack writes a design
  anti-pattern registry into a project, this repo's own design reviewers never
  opened it, and `template.md` kept its own copy of several of the same rules.
  What changed: the duplication was identified against the registry rather than
  guessed — raw hex (`DES-03`), type scale (`DES-10`), reduced-motion (`DES-22`),
  target size (`UX-07`) — and "stay on the scales" was removed and its ground
  routed; `/improve` gained the brief-discovery line `/verify` already had plus a
  registry probe, and its panel now reads the project's bans before any rubric;
  the three design roles each name the prefix they own, phrased per role.
  `evals/BEH-08` anchors the routing rule. Why this approach: the project's copy
  is the one with a detector attached, so it is the copy that should be cited. The
  accessibility floor was deliberately kept **because** it partly duplicates
  `DES-22` and `UX-07` — a project shipping no `guardrails/` would otherwise get
  no accessibility rule at all. Considered and rejected: deduplicating
  mechanically, which would have deleted that floor and made every project without
  a starter pack worse.

- **Add `evals/`: behaviour anchors, and the fork the live half turns on
  (2026-09-06, Claude Opus 5).** Roadmap Plan 1 phase 5. The ask: `test.sh` tests
  the installer and nothing tested whether the instructions in `template.md` still
  cause anything, while those instructions were edited six times in one session.
  What changed: `evals/behaviours.md` names each behaviour the instructions exist
  to produce, the text it depends on and where the behaviour came from;
  `evals/run.sh` fails by behaviour, quoting why it exists, and runs in CI with no
  model, no network and no spend. An entry may point at a role or playbook with
  `file:` when the rule lives outside the render. Why this approach: five of the
  first seven behaviours came from corrections made in session, which is the loop
  the removed rating survey never closed — a correction becomes a rule, and the
  rule gets an anchor that fails when someone edits it away. Prose is the source
  and `run.sh` parses it directly, because at this size a generated registry would
  be ceremony; `PLAN.md` records when to switch. Considered and rejected: building
  the live model-graded half now — this repo's CI has no secrets or network, so
  the real question is who pays and when, and a grader written before the cases are
  real would fit the grader rather than the behaviour.

- **Add the prose section: claims name their evidence (2026-09-06, Claude Opus
  5).** Roadmap Plan 1 phase 1. The ask: fifteen sections governed what the agent
  does and none governed the words it produces — replies, PR bodies, commit
  messages, Change Log entries, and the reports `/verify` and `/improve` emit.
  What changed: a new `<!--SECTION:prose-->` gated behind `INC_PROSE`, covering
  claims that name how they were established, checking the system rather than a
  description of it, never inventing a specific to fill a slot, findings never
  trimmed for brevity, hedges that carry real uncertainty surviving, and
  corrections made in place without ceremony. Why this approach: the phase
  originally said to mine the session rating survey, which had 22 dismissals out
  of 23 records, so the evidence base used instead was the four corrections the
  owner made during the session — and every one was the same class of error, a
  claim stated with more confidence than its evidence supported. None concerned
  length, tone or structure, so the section governs truthfulness rather than
  style. The two rules the roadmap requires be protected survive verbatim and
  `test.sh` asserts each by name. Considered and rejected: writing a style section,
  which the evidence did not support; and restating the proposals section, which
  governs a message's shape where this governs its words.
- **Remove the session rating survey; keep the lesson store it fed
  (2026-09-06, Claude Opus 5).** The ask: Joe said the session rating survey was
  useless. What changed: `hooks/scorecard.sh`, `hooks/scorecard-enqueue.sh` and
  `hooks/scorecard-survey.sh` deleted, along with their Claude and Cursor wiring
  in `install-hooks.sh`, six assertions in `test.sh`, and their descriptions in
  `hooks/README.md`, `docs/GUIDE.md` and `README.md`; the memoryOS lesson store
  kept, now written from corrections the user makes in-session rather than by a
  survey; `docs/ROADMAP.md` Plan 1 phases 1 and 5 corrected, both having named
  the survey's history as their evidence base. Why this approach: six weeks
  produced 23 records, 22 of them `dismissed:true` and one completed — a 4%
  response rate is an instrument that asks rather than one that collects, and
  the single lesson it did yield was already spent, having become the "scale
  verification to the artifact" rule. Corrections are more specific than a
  rating, cost the user nothing extra, and were already happening. The removal
  also surfaced a hidden problem: two roadmap phases named that history as their
  raw material, so both were quietly blocked on a well with one drop in it, and
  nobody would have found out until sitting down to write the prose section.
  Migration is handled rather than left to rot — the three names go into
  `RETIRED_HOOK_SCRIPTS` so an update prunes the wiring and the stale scripts
  from a machine that already installed them, and into `uninstall.sh`'s
  `HOOK_NAMES`, which derives from `hooks/*.sh` and would otherwise no longer
  know they exist. Considered and rejected: improving the survey's timing or
  brevity, which assumes the format was salvageable when the owner's verdict was
  that it is not; removing the lesson store along with it, when the store is the
  half that works and is read at every session start; and deleting every match
  for "scorecard", which would have mangled `commands/verify.md` — its
  "scorecard" is `/verify`'s own grade report, an unrelated sense of the word.
- **Teach agents the host's full autonomy surface, and plan before running
  (2026-09-04, Claude Opus 5).** The ask: Joe asked that agents use the most
  useful tools each vendor offers so they run more autonomously, and nudge him
  toward capabilities he isn't using; then that they do more initial planning,
  with the `grill-me` command as the way in. What changed: `template.md` gains
  an autonomy-surface bullet, a gated pointer to the per-tool map, a nudge rule
  bounded to one per handoff, a definition of *handoff* at first use in both
  autonomy variants, and a new "Plan before you run" block placed outside both
  autonomy sections so it applies under either posture;
  `playbooks/orchestration.md` gains "Running longer than a turn" with a
  per-host capability table, and states why the rival-draft pattern depends on
  the plan being a file. Why this approach: naming only `/loop` and `/goal` left
  the rest of each vendor's unattended-execution surface unused, and an agent
  assumes absent what it has not used before. Autonomy does not end when an
  agent runs out of capability — it ends when it hits a question nobody
  answered, so front-loading questions is what buys unattended runtime, and that
  is what ties planning to autonomy rather than trading against it. The planning
  trigger reuses the existing foundational-framing condition instead of
  inventing new vocabulary, and the block states outright that applying it to
  ordinary tasks is the failure mode, because a planning gate that fires on
  small fixes gets switched off within a week. The plan-is-a-file rule is
  load-bearing for the rival-draft pattern committed earlier: three plans living
  in three transcripts cannot be diffed. *handoff* was defined because seven
  rules depended on it — including the hard gate "don't call work done, hand it
  off, or ship while a verify is pending" — and reading it as "every turn"
  rather than "the end of a task" would have made the nudge rule fire
  constantly and the verify gate block mid-task work. The falsifier rule was
  earned in the same session: a cross-CLI delegation failure was misdiagnosed as
  an Ubuntu bubblewrap problem, and stating the constraint "any root cause must
  also explain macOS" up front would have killed that hypothesis immediately
  rather than after a system-level recommendation. Considered and rejected:
  naming Codex `browser_use` and `computer_use`, which are task tools and would
  contradict the existing `playwright-cli` rule; naming `/code-review ultra`, a
  billed, Claude-specific command that does not belong in a portable template;
  asserting an Antigravity long-run primitive that could not be verified, so
  that row of the table says to check `agy --help` instead; a general "restate
  the task before acting" rule, as ceremony on top of existing
  assumption-reporting; and making plan-mode a hard gate on broad changes, too
  blunt next to a trigger-based rule.
- **Give each `test.sh` run its own scratch directory
  (2026-09-03, Claude Opus 5).** The ask: concurrent runs of the suite produced
  spurious example-reproducibility failures that vanished on retry and pointed
  at nothing. What changed: four fixed paths (`/tmp/aigi_test.out`, `.err`,
  `/tmp/aigi_ex.out`, `/tmp/aigi_pwned`) replaced with a per-run `mktemp -d`
  directory removed by an `EXIT` trap; the code-injection canary's path is now
  written with a single-quoted `printf` format so it reaches the fixture
  unexpanded. Why this approach: the paths were shared state between runs in
  *different* checkouts, which is the realistic case here — parallel agents each
  work in their own worktree, and this was hit with another agent running the
  suite from a sibling worktree during the orchestration work. The canary needed
  the `printf` because its line sits inside a quoted heredoc: substituting the
  path any other way fires the `$(touch …)` while writing the fixture instead of
  while parsing it, silently inverting what the test proves. Verified with two
  independent checkouts running concurrently, both reporting 168 passed.
  Considered and rejected: redirecting the `render-commands` and
  `install-commands` tests away from the repo's real `commands/` port
  directories, which would also make same-checkout concurrency safe — those
  tests exist to verify the real render against the real output paths, so the
  limitation is documented instead and concurrent suites run from separate
  checkouts.
- **Unify agent teams and cross-vendor delegates into one orchestration system
  (2026-09-03, Claude Opus 5).** The ask: Joe asked for a single orchestration
  and delegation system that intelligently designates in-tool subagents,
  cross-vendor agents, or both — prompted by confirming that
  `playbooks/orchestration.md` never defined agent roles during delegation, and
  extended to cover initial product and project plans. What changed:
  `playbooks/orchestration.md` becomes the single entry point and gains "One
  system: choosing the shape" — an in-tool team is the default, escalating to
  cross-vendor on foundational framing (a first product or project plan),
  breadth (app-wide or architectural), reversibility, contested explanations, or
  refutation that has to count, with the compound shape (in-tool team produces,
  outside vendors attack a `STATE.md` summary, main thread reconciles)
  documented as the normal answer for the largest work. A second new section,
  "Roles are the interface", closes the delegation gap; a third pattern, "on a
  plan, ask for a rival — not a review", covers the planning case.
  `playbooks/agent-teams.md`'s "Which construct, and when" now defers to that
  ladder instead of presenting three rival constructs, and `template.md` gains a
  resident ladder bullet gated behind `INC_ORCHESTRATION`; examples re-rendered.
  Why this approach: the two constructs were already one idea — more lenses on a
  problem — split across two playbooks with no router between them, and roles
  were the natural shared interface. Making them one closed a real defect: the
  playbook routed purely by vendor strength, so a cross-vendor delegate was a
  generic agent and the `refuter` role went unused at exactly the point the
  "never the sole checker of its own work" rule is enforced across vendors.
  Neither CLI can select a role by name across the boundary (`codex exec` has no
  agent-selection flag; `claude --agents` defines a spawnable roster, not the
  role the `-p` turn assumes), so the role definition is passed in via
  `--append-system-prompt`. Routing on concrete triggers rather than judgment
  keeps the decision checkable, cost is named explicitly so the ladder does not
  read as permission to parallelize everything, and gating the resident bullet
  keeps cross-vendor advice off machines with no second CLI. Considered and
  rejected: putting the router in `agent-teams.md` — the shape has to be chosen
  before you know which playbook applies; leaving the two playbooks independent
  with cross-references, which is the status quo that produced the gap; making
  cross-vendor the default, which most work does not need and every rung of
  which multiplies tokens and wall time; and folding initial plans under the
  reversibility trigger, which would have routed them to refutation — the wrong
  shape for work that has no conclusion to attack yet, where independent rival
  drafts diffed against each other are what surface the implicit decisions.
- **Fix cross-CLI orchestration: the sandbox starved every delegate
  (2026-09-03, Claude Opus 5).** The ask: on a fully-installed machine, Codex
  tried to orchestrate Claude and Cursor and the delegates never responded —
  on macOS and Linux alike — and separately, only Codex ever attempted
  orchestration at all. What changed: `codex-permissions.snippet.toml` now
  ships `sandbox_workspace_write = { network_access = true }`;
  `playbooks/orchestration.md` requires a hardened delegate launch
  (`timeout … < /dev/null > "$CTX/agents/<name>.log" 2>&1`, then `wait` and
  check the exit status) and names a starved sandbox as the first thing to
  check when a wave returns nothing; `template.md`'s agent-teams section now
  states the team default as an explicit standing request rather than a
  preference; examples re-rendered. Why this approach: `sandbox_mode =
  "workspace-write"` — which this installer sets — disables network for every
  sandboxed command on every platform, and a network-starved agent CLI does
  not exit non-zero, it retries in place until something kills it (reproduced:
  `claude -p` returned nothing and ran until a 90s timeout, versus 11s with
  network). Headless `codex exec` runs at `approval=never`, so the
  per-command escalation path cannot recover it either. The installer was
  forbidding the cross-CLI delegation its own orchestration playbook mandates,
  which is why the failure survived a correct install. The inline-table TOML
  form is deliberate: a `[sandbox_workspace_write]` section would swallow any
  bare top-level key following the managed block in a user's config. The
  template change addresses a separate cause found in the same session —
  Claude Code carries a server-delivered policy (`tengu_heron_brook`, cached
  in `~/.claude.json`) not to spawn agents unless the user requested it, which
  outranks the rendered instructions and is why only Codex, which carries no
  such policy, ever tried. Considered and rejected: an OS-level fix
  (`kernel.apparmor_restrict_unprivileged_userns=0`) — this was first
  misdiagnosed as Ubuntu 24.04 blocking bubblewrap; that defect is real on the
  Linux box and does break Codex's sandbox there, but it is Linux-only and
  cannot explain the macOS failure, so it was the wrong root cause and is
  tracked separately. Also rejected: `--sandbox danger-full-access` for
  delegates, which bypasses the sandbox rather than fixing it; deleting the
  cached `tengu_heron_brook` value, which is refetched from the server (the
  file was rewritten five times in thirty-five minutes); and a
  `UserPromptSubmit` hook to restate the standing request every turn, which
  the permission classifier blocked as harness self-modification — Claude
  Code's supported `--append-system-prompt` flag reaches the same tier without
  a hook.
- **Port prompt-rigor mechanics from `intent-hq/intent`'s specialist set, and
  make the product designer a writer (2026-09-03, Claude Opus 5).** The ask:
  review Intent's built-in agent roster against ours and recommend, then apply
  what's worth taking. What changed: every role in `roles/` split into Hard
  rules and Guidance; each `Return:` line replaced by a named field list with
  mandatory `file:line` citation; read-only roles given a `Do not report` list
  and a confidence floor (inverted for the `refuter`, deliberately); a
  `reminder:` frontmatter key restated at the top and bottom of each body and
  verified by `render-roles.sh`; a role source contract asserted in `test.sh`;
  `product-designer` given `Edit`/`Write` plus the ownership rule; a new
  `harness-steward` role; a task-brief schema in `playbooks/agent-teams.md`; a
  new `Proposals, asks, and decisions` section in `template.md` behind
  `INC_PROPOSALS`. Why this approach:
  Intent's role files are better written than ours but decompose by workflow
  stage and assume their daemon's runtime, so we kept our discipline-lens axis
  and took only the mechanics that survive being portable. The reminder rides
  inside `developer_instructions` rather than a new TOML key because Codex
  documents no reminder field and an unknown key fails silently into the
  generic agent — the exact failure the role layer exists to prevent.
  `product-designer`'s `sandbox: read-only` (from #29) was wrong: four of the
  five read-only roles critique an artifact someone else authored, but a
  product designer authors one, and returning a flow as text forces the lead to
  re-type the deliverable. Considered and rejected: adopting Intent's roster
  wholesale, which loses the `refuter` — their nine specialists carry no
  adversarial lens at all — along with the four lenses their pipeline assumes
  are already answered; a spawnable `coordinator`, which is a second lead and
  only works by spawning agents, breaking one-level-deep delegation, so its
  spec schema went into the playbook instead; a spawnable `chief-of-staff`,
  whose value is output-shape rules that belong in `template.md` plus a
  tooling-subject agent that became `harness-steward`; their grep-the-codebase
  design-system discovery, which reopens the settled decision that `DESIGN.md`
  is the articulation point, so the `ui-designer` now hard-rules against
  inferring a system when one is declared; and their harness-versioning
  machinery, overkill for a file installer — the golden-test half is what we
  took. A `security-reviewer` adapted from their `vulnerability-scanner`
  remains open.
- **Make Codex approval notifications actionable
  (2026-08-25, Codex + Claude Opus 5).** The ask: suppress Warp notifications
  for permission requests that Codex automatically approves, without disabling
  `warp@codex-warp` or hiding genuine approval waits. What changed:
  `install-settings.sh` now preserves Warp's completion notifier, disables only
  its premature pre-routing `PermissionRequest` handler, and seeds native,
  unfocused-only `approval-requested` notifications. The installer resolves the
  handler from Codex's active Warp marketplace manifest, preserves explicit
  settings and sibling hook state, fails closed when discovery or native
  approval coverage is ambiguous, and marks owned keys for precise uninstall;
  tests and documentation cover the behavior. Why this approach: Warp's hook
  fires before approval routing, while the native event is the appropriate
  surface for approvals that actually reach the user; keeping Warp's `Stop`
  hook also avoids losing completion alerts. Considered and rejected: disabling
  Warp entirely; enabling native `agent-turn-complete`, which would duplicate
  Warp's completion toast; hard-coding hook indices or trust hashes; resolving
  from stale versioned caches; patching Warp's installed files; and static TOML
  insertion, which risks duplicate tables and overwriting user configuration.
- **Gitignored-only changes no longer earn a Change Log entry
  (2026-08-18, Claude Opus 5).** The ask: Joe wanted the instruction set to
  stop proposing changelog entries for work that only touched gitignored
  files, since those are local, temporary artifacts. What changed: one bullet
  in `template.md`'s `changelog` section scoping the log to tracked files, and
  telling the agent to log only the tracked part of a mixed change; the
  committed examples re-rendered. Why this approach: the rule is a scoping
  clause on an existing gate, so it belongs as a bullet inside the section it
  qualifies rather than a new section — and putting it in `template.md` means
  every render (global, project, examples) inherits it. Considered and
  rejected: teaching `hooks/quality-nudge.sh` to skip ignored files —
  unnecessary, it already counts via `git diff HEAD` plus `ls-files --others
  --exclude-standard`, so ignored paths never reach the thresholds; and
  wording it as "untracked files" — too broad, a new tracked-to-be file is
  real work that should be logged.
- **Closing the browser is now a resident rule, not playbook trivia
  (2026-08-17, Claude Opus 5).** The ask: on Joe's Mac, `playwright-cli` left
  a headless instance running that made Chrome unusable — a session found
  alive after three days. Mechanism (from that machine's diagnosis):
  `playwright-cli` drives the real `Google Chrome.app` binary, whose headless
  instance registers with LaunchServices under `bundleID="com.google.Chrome"`;
  macOS permits one instance per bundle ID, so clicking Chrome in the Dock
  *activates* the headless process instead of launching a browser, and
  `--no-startup-window` means no window ever appears. Chrome looks broken
  until it is force-quit. What changed: a full section in
  `playbooks/web-preview.md` (macOS + Linux diagnosis, "not a profile lock",
  "`list` is not proof", "`kill-all` leaves browsers behind", the `$TMPDIR`
  sweep, and `close-all` — which is in `--help` but was missing from the
  original notes); a resident one-liner in `template.md`; and a closing step
  in `/verify`, the heaviest browser driver we ship. Why this approach: the
  playbook is loaded on demand, so a rule that only lived there would be read
  *after* the browser was already open — but the failure damages the user's
  own machine and outlives the session, so the "always close" half has to be
  resident while the diagnostic detail stays on demand. Considered and
  rejected: (a) playbook-only, for the reason above; (b) a hook or wrapper
  that reaps sessions automatically — the leak is cross-tool (any CLI can
  drive `playwright-cli`) and a reaper cannot tell a live session's browser
  from an abandoned one, which is exactly the mistake made while
  investigating this: five `@playwright/mcp` processes on the Linux box were
  first read as orphans and were in fact MCP servers of still-running Claude
  sessions. Only the stale `$TMPDIR` dirs were genuinely leaked. Note: the
  "`playwright-cli list` reports `(no browsers)` while sessions are alive"
  claim rests on the macOS diagnosis; the attempt to corroborate it on Linux
  was that same false positive.
- **/ship never pushes the default branch directly (2026-08-13, Claude).** The
  ask: Joe asked whether `/ship` / `$ship` always create a PR/MR before
  merging — merges already did (the only merge path is `gh pr merge` /
  `glab mr merge` behind a confirmation gate), but shipping *from* the default
  branch committed and pushed straight to it with no PR, conflicting with the
  no-default-branch-edits rule (#22). What changed: the default-branch check
  moved ahead of commit/push as a new step 3 — work found on the default is
  moved to an `ai/<slug>` feature branch (uncommitted changes and any unpushed
  local commits ride along; local default reset to `origin/<default>`), so
  every ship lands as a PR/MR; stale `/ship` rows in the commands README and
  GUIDE (which still claimed auto-merge) refreshed. Why this approach:
  branching before the commit exists means the default branch never even
  receives the commit locally, and the rest of the flow needs no changes.
  Considered and rejected: refusing to ship from the default and telling the
  user to branch manually — safe but leaves mechanical work the command can do
  itself, against the repo's bias-to-action stance.
- **Remove the unintentionally committed Gemini command ports
  (2026-08-13, Claude).** The ask: a PR merge surfaced commit `64c083d`,
  which had landed 8 hand-authored `commands/gemini/*.toml` ports directly on
  `main` — no PR, no changelog entry; Joe confirmed it was unintentional.
  What changed: `commands/gemini/` deleted and gitignored alongside the other
  per-tool port dirs. Why this approach: Gemini is retired (Antigravity
  replaced it) and `render-commands.sh` has no gemini support, so the files
  were dead weight nothing generates or consumes; the gitignore guard makes
  the mistake unrepeatable rather than just reverted. Considered and
  rejected: keeping the ports and adding gemini support to
  `render-commands.sh` — it would revive a retired integration the installer
  deliberately no longer targets.
- **Changelog entries now require a date + authoring-model stamp
  (2026-08-12, Claude).** The ask: Joe asked whether the changelog
  instructions require timestamping entries — they didn't, even though every
  entry in this repo's own CHANGELOG.md already carries a
  `(2026-08-01, Claude)` style stamp by convention. What changed: a new
  bullet in the template's `changelog` section requiring the stamp and
  resolving the date against the user's timezone; examples re-rendered. Why
  this approach: codifying the emergent convention in the one section that
  defines entry format keeps it portable — a fresh session on any machine now
  produces dated, attributed entries without having seen this repo's log.
  Considered and rejected: leaving it as convention-by-example — only works
  in repos whose changelog already models the format.
- **Add a no-editing-on-the-default-branch rule to both autonomy variants
  (2026-08-01, Claude).** The ask: Joe noticed the globals only encourage
  worktrees in the multi-agent context ("Parallel AI models on one repo"), so
  solo sessions could legitimately edit `main` directly. What changed: a new
  bullet in both `autonomy-aggressive` and `autonomy-balanced` — "Never edit on
  the default branch. Create a feature branch (or a worktree) before changing
  files — even when working solo" — with examples re-rendered. Why this
  approach: placing it inside both variants keeps each variant self-contained
  and guarantees the rule renders under any configuration. Considered and
  rejected: adding it only to the `parallel-worktrees` section — it wouldn't
  cover solo work and disappears entirely when that section is toggled off.
- **`/verify` checks token and component usage against the design system
  `DESIGN.md` articulates (2026-07-31, Claude).** The ask: Joe wanted `/verify`
  to go beyond `DESIGN.json`/Figma — verify token structure pulled from an
  imported design system, and check that touched UI adheres to the project's
  component library (imported or built locally). What changed: the Design &
  accessibility dimension now reads `DESIGN.md` as the articulation of the
  system and verifies **Token usage** and **Component usage** as named
  sub-checks (hand-rolled duplicates of provided components are drift, same as
  off-scale values); a **Missing articulation** sub-check prompts the user when
  `DESIGN.md` is absent or silent on tokens/components, offering to draft the
  section from the code; the template's "Build to the system" bullet states the
  matching build-time contract; GUIDE lens ④ and the commands README refreshed;
  ports and examples re-rendered. Why this approach: one declaration point
  keeps the check deterministic and portable — the command grades against what
  the project says its system is, not what a heuristic guesses, and a missing
  declaration becomes a visible gap instead of a silent skip. Considered and
  rejected: auto-detecting design systems via config probes and `package.json`
  greps (first draft) — Joe rejected it; detection logic doesn't belong in the
  command when `DESIGN.md` should articulate the system.
- **Scale artifact verification to the artifact — no Playwright/axe on simple
  read-only artifacts (2026-07-28, Claude).** The ask: Joe reported agents were
  over-verifying simple internal HTML reports and comparisons with full
  Playwright/axe runs, and brought suggested carve-out wording from another
  agent. What changed: a new bullet in the template's Output artifacts section
  ("Scale verification to the artifact" — lightweight structural checks for
  read-only artifacts; full browser verification only on request, real
  interaction complexity, or product UI changes) plus a matching **Scope** note
  in `playbooks/web-preview.md`, since that playbook is what agents read right
  before driving a browser and previously implied Playwright for all "UI work".
  Examples re-rendered to match. Why this approach: the blanket
  "playwright-cli, never curl-only" rule had no lower bound; a carve-out at the
  point of the rule (and in the playbook) fixes the over-checking without
  weakening verification for real product UI. Considered and rejected: the
  suggesting agent's verbatim wording — restyled to the template's bold-lead
  bullet convention, same meaning.

### Fixed
- **Install and hooks work on Intel Macs without Homebrew (2026-12-25, Gemini).**
  The ask: installation failed on Intel Macs because Homebrew no longer supports
  them with pre-built bottles.
  - **What changed:**
    - Added `lib/ensure-jq.sh` to locate or download the official `jqlang/jq`
      standalone binary into `~/.local/bin/jq` (macOS `x86_64` 10.12+:
      `jq-1.6`/`1.7.1`/`1.8.2` by OS version; macOS `arm64` 13+: `jq-1.7.1`/
      `1.8.2`; Linux `x86_64`/`arm64`: `jq-1.8.2`) with pinned SHA-256
      verification, quarantine clearing on macOS, `--version` smoke test,
      atomic move, and `~/.ai/install-state/jq.sha256` ownership stamp.
    - Wired `aigi_ensure_jq` into `install.sh`, `install-hooks.sh`, and
      `install-settings.sh` (interactive prompt, automatic with `--yes`,
      `AIGI_NO_DOWNLOAD=1` prints manual `curl` + SHA-256 and MacPorts hints
      on macOS instead of `brew`). `install.sh --plan` runs without `jq` or
      writes and reports `AIGI_NO_DOWNLOAD=1` / unsupported platforms.
    - Updated `uninstall.sh` to find `~/.local/bin/jq`, remove its
      SHA-256-matched copy only on full uninstall (leaving foreign binaries
      alone), and allow `--purge` afterwards without `jq` when no owned hooks
      or permission rules remain.
    - Added a `~/.local/bin/jq` `PATH` fallback (`-f` and `-x`) to all 11
      hooks, `customize.sh`, `model-pick`, `lm`, `audit.sh`, `verify-skills.sh`,
      validators, evals, and `test.sh`, so GUI-launched hosts that omit
      `~/.local/bin` still run guards and CLIs.
    - Guarded all `jq -e` call sites with `[ -n ... ]` / `[ -s ... ]` so
      `jq 1.6` exiting `0` on empty input cannot cause false positives (notably
      the GitLab merge proof in `hooks/worktree-reap.sh`, JSON validators, and
      `lib/preserve.sh`).
    - Replaced the few bare `mktemp` calls with explicit templates, updated
      `README.md` and `docs/GUIDE.md`, and added `t_standalone_jq_bootstrap`
      (35 assertions) in `test.sh`.
  - **Why this approach:** macOS only started shipping `/usr/bin/jq` in macOS
    15 Sequoia, and Homebrew stopped building Intel macOS bottles in
    September 2026 (Tier 3 unsupported). Auto-pruning only happens when a
    working, non-aliased `jq` exists in a standard system directory
    (`AIGI_SYSTEM_JQ_DIRS`, default `/usr/bin:/bin`) that is on `PATH`, so
    GUI-launched hooks never lose their `jq` after a terminal install.
  - **Considered and rejected:** recommending `brew install jq` (fails/builds
    from source on Intel Macs); blindly trusting `~/.local/bin/jq` or `PATH`
    `jq` without checking `-f` / `--version`; auto-pruning for terminal-only
    directories like `/opt/local/bin` or symlink aliases.
- **quality-nudge stays fast with thousands of new files (2026-12-17, Claude).**
  The problem: the turn-end hook started several processes per untracked file,
  so a large uncommitted batch could hold a turn for minutes.
  - **What changed:** path matching uses bash builtins; line counts and
    checksums run in batches through `xargs`. Above `QUALITY_MAX_UNTRACKED`
    (500) untracked code files it doesn't read them. It fingerprints names,
    sizes and mtimes instead and still treats the batch as material. The
    Claude Code wiring gets a 30s timeout, matching Codex. New test covers both
    sides of the cap.
  - **Why this approach:** the nudge is advisory, so an exact line count on a
    huge batch isn't worth a stalled turn; any batch that big is material anyway.
  - **Rejected:** skipping untracked files entirely, which would hide new
    code from the nudge.
- **Delegate launches and the worktree reaper work on stock macOS
  (2026-10-11, Claude).** The ask: `/update-model-routing` probes failed on
  Joe's Mac with `timeout: command not found`. What changed: a new
  `portable-timeout` (perl, GNU-compatible for the subset the harness uses:
  exit 124 on expiry, status and stdin pass through, KILL 10s after an ignored
  TERM). `customize.sh --global` installs it at `~/.local/bin/timeout` only
  when no `timeout` is on PATH, removes it once a real one appears, and never
  touches a foreign file there. `worktree-reap` resolves `timeout`, `gtimeout`,
  or the shim by path. The playbook and `/update-model-routing` say so in one
  line each. Why this approach: macOS ships neither `timeout` nor `gtimeout`,
  so the playbook's hardened launch form (`timeout 900 …`) exited 127 before
  any delegate started. The reaper also silently skipped forge proof, so
  squash-merged worktrees were never reaped. That second bug is why the
  "squash merge whose forge head SHA matches" test always failed on macOS. A
  shim keeps every documented command and pinned string as it was. Considered
  and rejected: rewriting the docs to `gtimeout` (absent without Homebrew
  coreutils, and wrong on Linux); a perl one-liner in every example (harder to
  read, and it exits 142 rather than 124, which breaks the documented exit
  check); having the installer `brew install coreutils` (installs software
  without asking, and only helps where Homebrew exists).
- **SessionEnd hooks no longer lose a 1.5-second shutdown race
  (2026-08-17, Claude Opus 5).** The ask: Joe hit a recurring machine error,
  `SessionEnd hook [env HOOK_PLATFORM=claude ".../scorecard-enqueue.sh"]
  failed: Hook cancelled`. Root cause, read out of the Claude Code 2.1.234
  binary rather than inferred: shutdown aborts the whole SessionEnd batch on
  `AbortSignal.timeout(max(1500ms, min(largest declared SessionEnd hook
  timeout, 60s)))`, and an `ABORT_ERR` surfaces as "Hook cancelled". The
  Claude block in `install-hooks.sh` was the only one declaring no `timeout`
  (Codex/Cursor already used 30), so both SessionEnd hooks — seven `jq`
  spawns plus a ~60ms shell-snapshot source each — had to finish inside 1.5s
  of a shutdown already awaiting other teardown, on a 2-core box running
  several AI CLIs. Intermittent by construction. What changed: `timeout: 10`
  on both SessionEnd hooks (widening the batch window to 10s), plus two
  robustness fixes in `scorecard-enqueue.sh` — the materiality scan now reads
  only the audit log's last 8MB (`AI_SCORECARD_SCAN_BYTES`, 0 = full file),
  and the pending marker lands via an atomic rename. A regression test asserts
  every Claude SessionEnd hook declares a timeout. Why this approach: the hook
  was never slow — it measured ~0.1s before and after, so optimizing it would
  have narrowed the race without closing it; only the declared timeout changes
  the deadline itself. The scan bound matters independently: the log was
  already 39MB and grows without limit, so a full-file grep inside a shutdown
  deadline degrades every month (verified the bounded scan returns an
  identical count, 75 = 75, on the real log). The atomic write closes the
  failure the abort could still cause — a truncated marker that every later
  SessionStart would fail to parse. Considered and rejected: (a) moving the
  materiality gate to the SessionStart survey hook so the shutdown path does
  no work at all — architecturally cleaner, but it changes two hooks and the
  marker schema for a window that is now 10s; (b) collapsing three `jq` parses
  into one line-oriented read — actually written, then reverted, because it
  desyncs if `cwd` contains a newline and the saved spawns were unmeasurable.
- **Cursor permission merge and the macOS scorecard loop
  (2026-08-13, Claude Opus 5).** The ask: Joe asked to install the latest
  instructions on this machine; `./install.sh --yes` failed the Cursor settings
  step, and the test suite showed 5 pre-existing failures. What changed:
  (a) `merge_perms_json`'s retired-rules default `"${4:-{\}}"` kept the
  backslash literally, so `jq --argjson gone` rejected `{\}` as invalid JSON —
  every Cursor install had silently skipped its deny layer since the
  retired-rules parameter was added, while Claude passed `$4` explicitly and
  never hit it; the default now sits on its own line. (b) `scorecard.sh` and
  `memory-os.sh` called `flock` unguarded, which stock macOS lacks —
  `scorecard.sh record` died at exit 127, so no rating was stored and no lesson
  reached the memoryOS, making the advertised session-scorecard feedback loop a
  no-op on every Mac. Both now use the `command -v flock` guard `log-tool.sh`
  already carried. Why this approach: `log-tool.sh` had solved the flock
  portability problem in-repo already, so mirroring its idiom keeps one pattern
  instead of two; the shell-default fix is the minimal change that keeps the
  same call signature. Considered and rejected: requiring `flock` via
  `brew install util-linux` — pushes a dependency onto every macOS user for
  best-effort append locking the log layer already treats as optional; and
  quoting the default as `'{}'` inline, which reads as working but repeats the
  same brace-escaping trap the next editor would hit.
- **Finish the permission-rule cleanup: drop the redundant `./` read rules and
  prune retired rules from existing installs (2026-07-28, Claude).** The ask:
  Joe reported his global Claude settings had needed hand-fixing, with a defect
  report naming two installer bugs. Issue 1 (dead `Write(...)` rules causing
  startup warnings) was already fixed — see the earlier "Remove redundant
  `Write(...)` deny rules" entry below. Issue 2 was not:
  `settings-permissions.snippet.json` emitted both `Read(./.env)` and
  `Read(**/.env)` (same for `.env.*`), where the docs confirm bare filenames
  follow gitignore semantics and match at any depth — `Read(.env)` and
  `Read(**/.env)` are equivalent — so the `./` form is fully subsumed. Removed
  both, and rewrote the snippet's `_comment` into an explicit generation rule:
  only `Read`/`Edit` are matched for files, `Edit(...)` covers Edit + Write +
  NotebookEdit (so never emit `Write(...)`/`NotebookEdit(...)`/`Glob(...)`),
  one rule per pattern, and the cwd-relative anchoring is *intended* for a
  user-level file — a `//**/` prefix would extend the block to the whole
  filesystem.

  Why this approach: the deeper problem was that dropping a rule from a snippet
  doesn't clean existing installs. `uninstall.sh` subtracts exactly what the
  snippet holds *today*, so a retired rule orphans in `~/.claude/settings.json`
  forever — which is precisely why the earlier `Write(...)` fix had to be
  hand-applied to the live file. Added `CLAUDE_RETIRED_PERMS` to
  `install-settings.sh` (the 15 dead `Write(...)` rules plus the 2 `./` dupes),
  subtracted before the union so a re-run heals an old install, mirroring
  `remove_commands_dir`'s retired-command-names pattern. Three regression tests
  pin all of it: no `Write`/`NotebookEdit`/`Glob` rules in the snippet, no
  `./` + `**/` pairs, and retired rules actually pruned from a pre-existing
  file. Deny rules 17 → 15, functional coverage unchanged; verified with a
  clean `claude --debug -p` run (zero warnings) and 144/144 tests.

  Considered and rejected: removing the rules from the snippet only (leaves
  every existing install carrying the orphans, repeating the manual-fix cycle
  that prompted this report); converting the `Write(...)` rules to `Edit(...)`
  rather than deleting them (the `Edit(...)` twins already exist — conversion
  would just recreate duplicates); rewriting the relative patterns to `//**/`
  (over-broadens a user-level rule from "the current project" to every
  directory on the machine — explicitly called out as a non-fix); dropping the
  `Edit(.env)` rules as redundant with the `Read` deny (true on v2.1.208+, but
  keeping them is harmless, clearer about intent, and works on older
  versions); applying the same dedup to
  `settings-permissions.cursor.snippet.json` (a different engine whose matcher
  the Claude Code docs don't govern, and whose `Write(...)` rules have no
  `Edit(...)` counterparts — converting blind would risk dropping real
  protection; left for a separate pass against Cursor's own docs).

### Added
- **Installed the team roles for Cursor and Antigravity (2026-10-10, Claude).**
  The ask: make sure the lead in every tool can find and use the roles, and use
  Claude Code's per-agent fields. What changed: `render-roles.sh` now renders a
  Cursor port (`readonly` for read-only roles) and an Antigravity port (its own
  tool names; an unmapped tool fails the render), and
  `install-roles.sh`/`uninstall.sh` install and remove them. The team playbook
  gains a per-role "spawn when…" table, names `security-reviewer` and
  `qa-engineer` in the review roster, and states how read-only each tool really
  is. The docs that said Cursor and Antigravity have no role format, or
  described only two formats, are corrected. Why: both tools now load agent
  files and delegate by description, and Cursor would otherwise load our Claude
  and Codex copies without its `readonly` flag. Considered and rejected: a
  Claude Code read-only Bash guard wired as a frontmatter hook. A security
  review found common bypasses and fail-open paths, and teammates don't run
  frontmatter hooks, so it was dropped; the playbook now says Claude Code
  doesn't enforce read-only for roles with Bash. Also rejected:
  `isolation: worktree` for the writing roles, because teammates ignore it, it
  conflicts with the one-dev-server rule, and it needed a global
  `worktree.baseRef` change. Also rejected: `permissionMode: plan`, which is
  ignored while the lead runs in auto mode.
- **Add `security-reviewer` and `qa-engineer` roles (2026-10-10, Claude).**
  The ask: fill roster gaps the repo already pointed at. The "review a diff"
  roster in the team playbook called for security and test lenses that had no
  role, and an earlier entry left `security-reviewer` open. Why this shape:
  `security-reviewer` is read-only, with a confidence floor like the other
  reporting roles. It needs a traced source-to-sink path for each finding and
  describes the type of weakness rather than an exploit. `qa-engineer` can
  write, but only to tests: it reports product bugs instead of fixing them, and
  a new test must fail before it passes. The role list in the instructions is
  built from `roles/*.md`, so only the example renders changed. Rejected for
  now: an `integrator` role, which conflicts with the "never auto-resolve merge
  conflicts" rule until its scope is settled; and data and infra roles, to be
  added when a task needs them.
- **Encourage long autonomy: /loop and /goal as first-class primitives
  (2026-07-25, Claude).** Added a `long-autonomy` template section (rendered
  only under the aggressive posture) that teaches every tool its own long-run
  primitive — `/loop` in Claude Code and Cursor's `agent`, `/goal <objective>`
  in Codex — behind four rules: offer *or start* the loop when work outlives
  the turn, write a testable done-condition first, confirmation gates apply
  unchanged inside every iteration, and leave a file trail (WIP commits,
  `STATE.md`) so a fresh session can resume. `customize.sh --global` now seeds
  `~/.claude/loop.md` (bare `/loop`'s default maintenance prompt: continue
  unfinished work → tend the PR → converge `ai/*` worktrees → otherwise report
  "nothing to do"; seed-only, never overwritten), and a new `autonomy-reminder`
  SessionStart hook (Claude + Cursor) injects a one-paragraph advisory that
  `/loop` exists — wired only when the new `customize.sh --autonomy` query
  resolves to aggressive, and pruned on re-install if the posture flips to
  balanced.

  Original ask: plan how this harness can encourage longer autonomy — sessions
  ended with "next steps" lists instead of staying alive on ongoing work; use
  `/loop` for claude and agent, `/goal` for codex.

  Why this approach: prose in the one rendered `~/AGENTS.md` reaches all four
  tools at once; gating on the existing aggressive/balanced posture reuses a
  toggle that already means "keep going without me" instead of adding a new
  interview question; and the hook mirrors `load-memory`'s advisory contract —
  it reminds, never auto-starts anything, so the established "hooks never
  auto-continue" stance holds.

  Rejected: a Stop-hook "keep going" nudge (would invert the anti-auto-continue
  contract `quality-nudge` deliberately enforces); writing `[features]
  goals = true` into `~/.codex/config.toml` (duplicate-table risk could corrupt
  a user config, and goals is default-on since codex 0.133 — the prose instead
  suggests `codex features enable goals` when `/goal` is missing); shipping an
  external while-loop wrapper for Cursor (its `/loop` is treated as native per
  Joe, though current Cursor docs don't list it — revisit if a session reports
  it unknown).

- **Local models as first-class delegates (2026-07-24, Claude).** Added a
  machine-local registry (`~/.ai/local-models`, written by
  `customize.sh --global`: probes a running Ollama at `:11434` and the
  llama.cpp/MLX default `:8080`, plus hand-registered `LOCAL_MODELS` lines in
  `my-context.env` for custom ports and remote tailnet boxes) and an `lm` shim
  (installed to `~/.local/bin`; `-p` one-shot completion, `list` health,
  `bench` measured tok/s) so any machine serving local models — Ollama,
  llama.cpp, MLX, or a remote box — gets them wired into cross-tool
  delegation, the `/improve` and `/verify` review lenses, and routing
  (`/update-model-routing` now scores registered models into a machine-local
  `~/.ai/model-routing.local.md`). Registry entries carry a `strong`/`light`
  capability tier (derived from parameter count) that gates what work they
  receive; machines without local models get no registry file and every
  related instruction no-ops — nothing is ever installed or started to create
  one.

  Original ask: make the orchestration instructions and skills in this
  installer work with local models however they're installed per machine —
  explicitly **not** a setup of any one box.

  Why this approach: all three runtimes expose the same OpenAI-compatible
  HTTP API, so the harness integrates one contract (registry + shim) rather
  than three runtimes; install method stops mattering because everything
  resolves to a URL in the registry. Machine-specific truths (tiers, measured
  tok/s, benchmark scores for whatever happens to be pulled) live in
  machine-local files, keeping the committed template and routing table
  portable.

  Rejected: per-runtime integration (3× the surface, breaks on install-method
  variance); putting local models directly in the `~/.ai/clis` roster as bare
  entries (different invocation and failure contract would pollute the
  pure-names roster — instead `lm` joins the roster as one delegate);
  scoring local models in the committed `MODEL-ROUTING.md` (machine-specific
  results don't belong in a shared file — it gets only a generic pointer
  note).

### Changed
- **Slim the resident instructions ~31% by extracting workflow mechanics into
  on-demand playbooks (2026-07-26, Claude).** New `playbooks/` directory —
  `orchestration.md` (full cross-tool delegation contract), `quality-workflows.md`
  (`/improve` panel + background-snapshot mechanics, `/verify --bg`, the advisory
  skip marker), `web-preview.md` (`playwright-cli` flows, the Vite/Astro
  unknown-Host 403) — mirrored to `~/.ai/<name>.md` by `customize.sh --global`
  (same cmp-guarded pattern as `MODEL-ROUTING.md`; removed, not left stale,
  when a playbook's section is toggled off). The template's orchestration,
  verify/improve, and artifacts sections now keep only always-relevant policy —
  confirmation gates, the sole-checker rule, the "you *are* the delegate"
  trigger, never-bypass-flags — plus a read-this-first pointer at the playbook.
  Rendered `~/AGENTS.md` drops from 144 lines / ~3,100 words to 127 / ~2,100.

  Original ask: Joe asked whether the 144-line render was too long, given the
  "cut your CLAUDE.md by 80%" discourse.

  Why this approach: the real cost of a long instruction file is attention
  dilution, not tokens — and the fat was mid-task mechanics resident on every
  turn. Moving mechanics behind pointers keeps every gate always-loaded while
  detail loads only when actually delegating, reviewing, or serving.

  Rejected: chasing an 80% cut (this file is behavioral policy, not `/init`
  bloat — compressing that far would delete gates); relying on the
  improve/verify skills alone to carry the mechanics (other tools read the
  rendered instructions without those skills installed, so the playbooks keep
  the contract tool-agnostic).

- **Verify-pass hardening of the async quality contracts (2026-07-26,
  Claude).** A cross-vendor `/verify` of the async-quality-passes commit
  (Antigravity D, Cursor C, own grade B−) confirmed three contract holes,
  fixed here: `/verify --bg` claimed to grade a pinned snapshot but ran
  whatever tree it was in — it now materializes the SHA in a disposable
  worktree (`git worktree add --detach`, untracked copies re-applied, removed
  after grading) and branches explicitly on the `--bg` flag; the deferred gate
  was honor-system — a durable `PENDING.md` marker (goal, SNAP,
  done-condition) now survives session death and `/ship` checks it (new step
  0); and the `/improve` snapshot recipe mis-landed `diff.patch` in the repo
  CWD, ignored untracked-only WIP (where `$SNAP` falls back to a HEAD that
  never contained the change), and never named an authoritative artifact —
  all specified now, with the frozen evidence declared to win over both
  `$SNAP` and the live tree. `commands/README.md` descriptions refreshed;
  template/GUIDE aligned to the same contract.

  Refuted and not acted on: delegate claims that the diff "missed the
  generated ports" (they are gitignored renders by design, regenerated on
  every install) and that verify prose inside `SECTION:improve` breaks
  parsing (the section's established "When to verify & improve" shape,
  covered by the section-wiring test). Codex could not grade — usage quota
  exhausted until 2026-08-11 — so the second opinion ran on two vendors.

  Rejected: enforcing the open gate via a hook (prose + the `/ship` step-0
  check keeps enforcement in the same layer as the rest of the contract).

- **`/improve` backgrounds by default; `/verify` gains `--bg`
  (2026-07-26, Claude).** `/improve` now runs its review panel as one
  background task pinned to a snapshot taken at invocation (`git stash
  create`, else `HEAD`, plus the frozen `diff.patch` and untracked copies in
  the context dir), returning control immediately and landing findings as a
  completion notification plus a durable
  `~/.ai-context/<repo>-improve/findings.md` stamped with the snapshot SHA —
  with staleness flags for files that changed since. Explicit-only invocation
  is unchanged (backgrounding changes *how it runs*, never *when it may
  start*), and hosts without background tasks (the Codex port) degrade to
  inline. `/verify` is now explicitly **synchronous by default** — it's a
  handoff gate, and a gate that hasn't finished can't gate — with a new
  `--bg` deferred mode: snapshot-pinned the same way, tied to an explicit
  done-condition ("done when this verify reports its grade") that handoff
  waits on, and forbidden from colliding with the live dev server. Template
  `improve` section, `docs/GUIDE.md`, the codex/cursor ports, and the
  `aggressive-tailscale` example render updated to match.

  Original ask: Joe asked whether hook-style background correction could run
  without blocking work linearly; discussion converged on making the quality
  passes themselves async where that's sound.

  Why this approach: the two commands differ in kind — `/improve` is advisory
  and read-only, so blocking the session is pure cost, while `/verify`'s
  whole value is blocking "done." Snapshot pinning solves the moving-target
  problem (findings' `file:line` referencing code that no longer exists once
  the main thread keeps editing); durable findings files survive the session
  ending before the notification is read.

  Rejected: backgrounding both symmetrically (an async verify is a report you
  might ignore — it either breaks the gate or saves nothing); fire-and-forget
  `--bg` for verify (deferred-with-done-condition keeps the handoff honest);
  hook-triggered auto-runs of either pass (would violate the explicit-only
  rule the `quality-nudge` contract enforces).

- **Model routing refresh — hard coding & long-context now split at the top
  (2026-07-24, Claude).** Re-researched all 7 categories against current
  public benchmarks. Two real changes, driven by GPT-5.6 Sol's independent
  Terminal-Bench 2.1 and MRCR v2 entries landing since the 2026-07-21 seed:
  **Hard coding & refactoring** moves from clean claude-then-codex to a
  genuine **#1 tie** — tbench.ai's native-harness board still favors Claude
  Fable 5 (83.8%), but vals.ai's neutral-harness board now has GPT-5.6 Sol
  ahead (85.77%), and the two disagree. **Long-context analysis** softens
  similarly — Sol's new MRCR score is a near-tie with Claude Opus 4.6 at true
  1M-token depth, though Claude still leads at shallower depths. The other
  five categories (code review, deep research, planning, UI/frontend, cheap
  fan-out) were re-verified and are unchanged, with minor citation refreshes
  (e.g. a new Martian Code Review Bench noted as ranking products, not
  vendors, so it doesn't resolve that category's tie). Also trimmed the file
  from 101 to 90 lines to honor its own stated "~90 lines" budget, a gap an
  earlier review had flagged. Mirrored to `~/.ai/model-routing.md`.

  Why this approach: research was fanned out to 7 parallel subagents (one per
  category) per the command's own instructions, each independently
  re-verifying primary sources rather than trusting the prior seed — this
  caught both real changes and confirmed the other five hadn't silently
  drifted. Rejected: nothing — this is the routine refresh workflow the
  command exists for.

### Added
- **Session scorecard survey + memoryOS registry (2026-07-24, Claude).** A
  human-feedback loop that evaluates each session and feeds lessons into the
  next one: `hooks/scorecard-enqueue.sh` (SessionEnd, Claude) queues a pending
  marker for non-trivial sessions (≥`AI_SCORECARD_MIN_EVENTS`=20 audit
  records, never `resume` ends, never already-rated sessions);
  `hooks/scorecard-survey.sh` (SessionStart, Claude + Cursor) offers a
  3-question survey — rate the last session 1–5, why, what to do differently;
  `hooks/scorecard.sh` (agent-run CLI, not event-wired) records answers to
  `<log-dir>/scorecards/scorecards.jsonl` (`stats`/`pending`/`dismiss`) and
  appends the lesson to the machine's memoryOS; `load-memory.sh` now injects
  the most recent lessons (`AI_LESSONS_INJECT`=8) at every SessionStart —
  that injection is what closes the loop. Where lessons land is a new
  machine-wide registry, `~/.ai/memory-os`, written by `setup-memory-os.sh`
  (new `install.sh` layer): detects Hermes (`~/.hermes/memories/LESSONS.md`),
  supports markdown/Obsidian dirs and a Notion local-mirror mode, falls back
  to `~/.ai-memory/`. Suite 106 → 114; docs rows in hooks/README, GUIDE §3,
  README bullet.

  The ask: Joe wanted a component that scorecards each AI agent session and
  feeds results back into memoryOS to improve the next session — with an
  easy-to-dismiss survey and no ask more than 2 hours after the session ends.
  Why this approach: SessionEnd hooks cannot prompt (the platform ignores
  their output and the session is over), so the ask is deferred to the next
  SessionStart in the same cwd — which after `/clear` appears immediately, so
  it *feels* end-of-session; the user is the evaluator, making the signal
  direct and the cost zero (no LLM calls, no cron, no background jobs).
  Dismissal is deliberately frictionless: one word (or just starting real
  work) dismisses, markers self-expire after `AI_SCORECARD_TTL`=7200s, an
  ignored survey stops after `AI_SCORECARD_MAX_OFFERS`=2, and
  `AI_SCORECARD=0` kills the loop. Lessons go to a project-owned `LESSONS.md`
  inside the chosen store — never appended into a store's own curated files
  (e.g. Hermes `memories/MEMORY.md`) — to respect one-writer-per-file and
  Hermes' lock conventions. Rejected: the first design's cross-vendor
  headless LLM graders with a rubric plus a daily cron sweep and a
  `/scorecard` command (Joe cut it: costly, and a basic human rating with
  "why" questions is more informative for training); surveying via a
  terminal prompt at SessionEnd (unsupported — would fight the TUI for the
  tty); writing lessons straight into Hermes `MEMORY.md` (clutters a curated
  personal-facts store and races its writer).
- **Gemini CLI support removed entirely (2026-07-24, Claude).** No more
  opt-in: `WIRE_GEMINI` is gone, and `gemini` is no longer accepted by any
  install script (`install.sh`/`install-commands.sh`/`install-hooks.sh`/
  `install-settings.sh` now error on it as an unknown target).
  `render-commands.sh` no longer generates a gemini command port;
  `policies/gemini-guardrails.toml` is deleted. `uninstall.sh gemini` is kept
  as a **legacy-cleanup-only** target — since the generated port it used to
  diff against no longer exists, it now identifies our own artifacts by their
  GENERATED marker instead, so machines with a pre-retirement install still
  have a clean removal path. Scrubbed gemini mentions from README/GUIDE/
  hooks-README/commands-README/command templates/examples/hook-script
  comments; corrected two stale doc claims found in the process (Antigravity
  described as opt-in when it's the default; Cursor described as lacking
  skill support). test.sh: removed ~15 gemini-specific assertions, added one
  covering the legacy-cleanup path. Suite 108 → 106.

  The ask: Joe asked to remove Gemini completely now that Antigravity has
  replaced it, rather than continue carrying it as an opt-in escape hatch.
  Why this approach: a legacy-cleanup-only uninstall target costs nothing to
  keep and prevents stranding any pre-existing install with no
  repo-provided removal path — that's teardown tooling, not gemini
  "support." Rejected: keeping `WIRE_GEMINI` as a permanent opt-in (exactly
  the interim state the prior entry set up, which Joe is now closing out);
  dropping the uninstall cleanup path too (would leave earlier installs with
  orphaned artifacts and no fix). Supersedes the 2026-07-23 "Gemini fully
  retired from the global render and delegate roster" entry (removes the
  `WIRE_GEMINI=y` escape hatch it introduced) and completes the retirement
  started in the 2026-07-22 "Default install targets: Antigravity replaces
  the legacy Gemini CLI" entry (gemini is no longer an installable target at
  all, only a legacy-cleanup one).

### Fixed
- **Remove redundant `Write(...)` deny rules from the Claude permissions
  snippet.** `settings-permissions.snippet.json` listed both an `Edit(...)`
  and a `Write(...)` deny rule for every protected path (`.env`, `build/`,
  `dist/`, `.next/`, `out/`, `coverage/`, `node_modules/`, `.git/`) — 9
  duplicate pairs. The original ask: Joe reported "a lot of errors when
  claude loads." Root cause: Claude Code's permission engine only matches
  file writes against `Edit(path)` rules (they cover Write/Edit/MultiEdit/
  NotebookEdit collectively) and doesn't recognize `Write(...)` as its own
  matchable rule type, so each redundant rule printed a "not matched by file
  permission checks" warning on every startup — installed via
  `install-settings.sh`, which unions this snippet into
  `~/.claude/settings.json`. Removed the 9 `Write(...)` lines, keeping only
  `Edit(...)`; verified with a clean `claude --debug -p` run (zero warnings)
  after applying the same fix to the live `~/.claude/settings.json`. Why this
  approach: delete the dead rules rather than suppress the warning, since the
  `Edit(...)` rules already fully cover the intended protection — no
  functional loss. Considered and rejected: none — this was a
  straightforward dead-code removal once the warning pointed at the exact
  redundant lines. The separate Cursor snippet
  (`settings-permissions.cursor.snippet.json`) only ever used `Write(...)`
  rules with no `Edit(...)` counterpart, so it isn't affected and was left
  alone.

### Added
- **Benchmark-informed model routing + the `~/.ai/` governance layer
  (2026-07-21, Claude).** New `MODEL-ROUTING.md` — an advisory, per-task-type
  ranking of the installed AI CLIs (7 categories, every claim cited with
  source + retrieval date), seeded from live benchmark research and mirrored
  to `~/.ai/model-routing.md` at install. Two new orchestration bullets tell
  agents to consult it (reference, not law) and to flag staleness past ~2
  months. New `/update-model-routing` command re-researches and rewrites it
  behind a show-the-diff approval gate. The machine-level layout also
  changed: `~/.ai/` is now the governance/contract layer — the CLI roster
  moved from `~/.ai-logs/ai-clis` to `~/.ai/clis` (installer removes the
  legacy file; old renders fall back to `command -v`) — while logs and hook
  state stay in `~/.ai-logs/`. The ask: orchestration should reference the
  latest public tests on which models perform best at which tasks, as
  governance for model-per-task delegation. Why this approach: on-demand
  refresh command (fits the repo's manual-update ethos; no cron infra),
  repo-committed table + machine-local mirror (volatile data stays out of
  the rendered instructions; updates don't force a re-render), advisory-only
  strictness (Joe's call — availability, cost, and observed results outrank
  benchmarks). The `~/.ai/` split was Joe's architecture call mid-review:
  `~/.ai-logs` had drifted into a grab-bag, and contract data agents are
  instructed to read shouldn't live under a "logs" name. Rejected: scheduled
  auto-refresh (new infrastructure, weaker human oversight), live benchmark
  lookup at delegation time (slow, token-heavy, non-deterministic), baking
  the table into `template.md` (bloats every session and couples benchmark
  churn to re-renders), keeping everything in `~/.ai-logs/` (the misnaming
  this change exists to fix). Supersedes the roster-location decision in the
  2026-07-20 cross-tool orchestration entry. Examples and GUIDE regenerated;
  suite 107 green.
- **Cross-tool orchestration: one session can delegate to the machine's other
  AI CLIs (2026-07-20, Claude).** New `cross-tool-orchestration` template
  section (toggle `INC_ORCHESTRATION`, on by default) teaching any host tool
  to hand subtasks to the other installed CLIs headless (`codex exec`,
  `agy -p`, `claude -p`, `agent -p`) — for parallel speed and for
  cross-vendor review, since a model must never be the sole checker of its
  own work. Delegation is coordinated through a shared temp context dir
  (`~/.ai-context/<repo>-<task-slug>/`: `TASK.md` / `STATE.md` /
  `agents/<name>.md`), with one-writer-per-file ownership, sandboxed
  never-bypass execution, one-level-only delegation, and all confirmation
  gates inherited. `customize.sh --global` now also records the installed-CLI
  roster at `~/.ai-logs/ai-clis` so sessions read a file instead of
  re-probing. `/improve` and `/verify` gained a cross-vendor pass that
  spreads review lenses / second-opinion grading across the other vendors,
  reading their full findings from the context dir rather than stdout.
  Examples and GUIDE regenerated; suite 104 → 107.

### Changed
- **Gemini fully retired from the global render and delegate roster
  (2026-07-23, Claude).** `customize.sh --global` no longer wires the
  `~/.gemini/GEMINI.md` pointer and no longer includes `gemini` in the
  `~/.ai/clis` roster probe; both return with `WIRE_GEMINI=y`. On this
  machine the installed gemini layers (commands, hooks, guardrails,
  pointer) were stripped via `uninstall.sh gemini`. The ask: follow-through
  on the 2026-07-22 default-target swap — Joe confirmed Antigravity has
  replaced the Gemini CLI, so its layers and roster entry should go, not
  just the install default. Why this approach: an env toggle keeps the
  template usable on machines still running the legacy CLI while making
  retirement the default; the roster probe and pointer share one switch so
  "legacy gemini support" is a single knob. Rejected: deleting gemini
  support outright (breaks template users on the old CLI) and
  auto-detecting the binary (it's still installed here, so detection can't
  express "installed but retired"). Extends the 2026-07-22 entry. Suite
  107 → 108.
- **Default install targets: Antigravity replaces the legacy Gemini CLI
  (2026-07-22, Claude).** `install.sh`, `install-commands.sh`,
  `install-hooks.sh`, `install-settings.sh`, and `uninstall.sh` now default
  to `claude codex cursor antigravity`; gemini remains a supported target
  you must name explicitly. Tests that relied on the old default now
  exercise the gemini port explicitly. The ask: Joe corrected a default
  install that wired layers for gemini — "it's not gemini anymore, it's
  agy." Why this approach: the scripts already supported `antigravity` as a
  named target, so swapping the default changes only the no-args path while
  leaving every layer's behavior intact. Rejected: auto-detecting installed
  binaries (both `gemini` and `agy` exist on this box, so detection would
  still include the retired tool) and removing gemini support entirely
  (kept as explicit opt-in for machines still on the legacy CLI).
  Supersedes the implicit gemini-by-default target set carried since the
  original installer. Suite 107 green.
- **Changelog entries now record decision history, not just diffs
  (2026-07-21, Claude).** Joe asked that the changelog nudge and writer
  capture the original decision and its rationale so the log explains how
  the project evolved. The `changelog` template section now requires each
  entry to record what changed, the original ask, why this approach, and
  rejected alternatives — and supersessions must name the decision they
  replace; the `quality-nudge` advisory echoes the same expectation. Chose
  to encode this in the existing section + advisory sentence rather than a
  new hook or entry template file, keeping the one-advisory-per-diff design
  intact. Also fixed CHANGELOG.md's stale `changelog-nudge` reference
  (retired hook; it's `quality-nudge` now). Examples, root renders, and
  `~/AGENTS.md` re-rendered; suite green.
- **`/ship` no longer auto-merges (2026-07-20, Claude).** The feature-branch
  path went straight from `gh pr create` to `gh pr merge --squash` in one
  shot. It now opens the PR/MR, hands over the URL, and stops to ask before
  merging — an explicit confirmation gate (invoking `/ship` is not merge
  approval). Ports re-rendered and reinstalled for all four tools.
- **Verify/improve are now nudge-only (2026-07-20, Claude).** The "When to
  verify & improve" template section no longer tells agents to auto-run
  `/verify`/`/improve` on large asks or ask about mid-size ones — models were
  running full review passes on trivial changes (Codex especially). The Stop
  hooks (`verify-nudge`/`improve-nudge`) are now the sole trigger, with their
  existing size/UI thresholds; explicit user requests still work at any size.
  Also removed the Design section's standalone "run `/verify` before handoff"
  (a second auto-run trigger) and updated the installer prompt wording.
  Examples re-rendered.
- **`/ux-audit` merged with its skill; this repo is now the installer
  (2026-07-19, Claude).** Vendored
  [joesteinkamp/ux-audit-skill](https://github.com/joesteinkamp/ux-audit-skill)
  at `.agents/skills/ux-audit` (pinned in `skills-lock.json`, re-sync via
  `npx skills update`). New opt-in `skill-backed: true` frontmatter:
  `install-commands.sh` symlinks the real skill into `~/.claude/skills` +
  `~/.codex/skills` instead of the wrapper command — one `/ux-audit`, no
  duplicate menu entry; Cursor/Gemini keep the wrapper's inline fallback.
  Uninstall removes the links; retired names `audit`/`critique` now self-heal
  on other machines (pruned **with a backup**, since a user could own an
  identically-named command). Fixed a write-through-symlink clobber found
  during the work and the SC2043 shellcheck warning that had CI red since the
  `/critique` removal. A post-change multi-role review then hardened the
  mechanism: dangling skill links of ours (skill renamed/dropped upstream) are
  now pruned by both install and uninstall, the "is this symlink ours" safety
  predicate is a single shared helper (`is_our_skill_link`, prefix-matched) in
  both scripts, and the `commands/README.md` wording was corrected to match
  the opt-in (not name-matched) design. Suite 100 → 104, including new
  data-safety regression tests (user-owned skill dirs/links never touched,
  vendored source never clobbered). Documented the one-way sync: the skill is
  developed in its own checkout of the GitHub repo and flows GitHub → here via
  `npx skills update`; the vendored copy is never edited in place.

### Added
- **`/grill-me` promoted to a globally-installed command (2026-07-19, Claude).** Previously only worked as a project-scoped Skill inside this repo's own checkout (`.agents/skills/grill-me`, vendored via `npx skills`). Added `commands/grill-me.md` — a self-contained canonical command (inlines the `grilling` interview instructions rather than delegating to the `grilling` skill, since the per-tool render pipeline has no cross-skill invocation) — so `/grill-me` (`$grill-me` on Codex) now installs and works in any project via `render-commands.sh` + `install-commands.sh`, same as `/ship`/`/improve`. Documented in `commands/README.md`, `README.md`'s "What you get", and `docs/GUIDE.md`. The vendored project-scoped Skill is left in place (still `npx skills`-synced, still used by `grill-with-docs`) — note this means the interview wording now has two copies that could drift if upstream updates the vendored one.

### Changed
- **Rename `/audit` → `/ux-audit` (2026-07-19, Claude).** Clearer name for the
  screenshot UX audit command; design group is now `/ux-audit`. Docs,
  `install-commands.sh` comments, and `test.sh` updated; ports re-rendered and
  reinstalled across all four tools. Note: in Claude Code the name now matches
  the `ux-audit` skill the command delegates to — intentional overlap.

### Removed
- **`/critique` (2026-07-19, Claude).** Dropped the pre-pixel critique command
  (`commands/critique.md`) and its generated ports (Codex skill, Cursor,
  Gemini) plus the installed copies in all four tools' global dirs. The design
  command group is now just `/audit`. Updated docs (`README.md`,
  `commands/README.md`, `docs/GUIDE.md`), `install-commands.sh` comments,
  `.gitignore` (`/critiques/` entry), and `test.sh` (design-group counts 2→1,
  prune-safety test now uses `audit.md`). Reason: per Joe's request — command
  removed from the harness.

### Added
- **Personal layers that survive every render (2026-07-17/18, Claude).**
  `extras.local.md` (gitignored) is spliced verbatim into every render at a new
  `{{EXTRAS}}` placeholder — personal sections the shared template can't
  express (e.g. machine-specific serving notes) no longer live as hand-edits
  in rendered output. A committed `team-context.env` loads before
  `my-context.env` (personal values win key by key) as a team fork's shared
  answer baseline. Explicit shell env vars now outrank both context files.
- **Recommended-setup quick path.** The interactive interview asks a handful
  of identity/preview questions, then one "use the recommended setup?" prompt
  (Enter accepts); "customize" drops into the full question-by-question flow.
- Tests for the extras splice, env-var precedence, skills-tree parity, the
  global-pointer layout (including render-failure and uninstall-restore
  paths) — suite grew 92 → 97.

### Changed
- **Global install collapsed to one rendered `~/AGENTS.md` + per-tool
  pointers.** `~/.codex/AGENTS.md` and `~/.gemini/GEMINI.md` are symlinks;
  `~/.claude/CLAUDE.md` is a real pointer file holding `@~/AGENTS.md` (Claude
  Code's documented import) so `#` memories and Claude-only additions
  accumulate below the import instead of mutating the shared file. A failed
  render never touches the pointers, and `uninstall.sh` restores each pointer
  from its newest backup (or removes it). Verified against Claude Code,
  Gemini CLI, and Codex docs.
- **Design is on for everyone.** The "Design system & UI" section and the
  design command group (`/audit`, `/critique`) now default on regardless of
  persona (`INC_DESIGN=n` / `--no-design` opts out); `PERSONA` is accepted for
  back-compat but no longer changes any default.
- **`.claude/skills/` deduped to symlinks** into the canonical
  `.agents/skills/` tree; CI asserts the links.
- **Generated command ports untracked.** `commands/{codex,cursor,gemini}/` are
  gitignored and re-rendered on every install (and before uninstall), so a
  command change is a one-file diff.
- **README split into a short pitch + `docs/GUIDE.md`**, with a promoted team
  onboarding story; quick start now leads with `my-context.env` (the
  interactive interview doesn't persist answers) and lists the `jq`
  prerequisite. Examples re-rendered with the design section.

### Removed
- `sync.sh` and `sync-global.sh` — with the template as single source of truth
  plus the extras layer and pointer layout, there is nothing left to hand-sync.

### Added
- **Ask-aware triggering for `/verify` and `/improve`, with consume-once skip
  markers.** Rewrote `template.md`'s improve section (now **"When to verify &
  improve"**) so the decision keys off the *ask*, not just the resulting diff:
  large/greenfield asks (setup, a new feature, a big refactor) **auto-run** both
  `/verify` and `/improve` and hand back a ready-to-apply plan; applying changes
  I already approved **skips** them (re-running loops); mid-size iteration
  **asks up front**; trivial does neither. The `improve-nudge` / `verify-nudge`
  Stop hooks stay as the diff-size backstop and now honor a consume-once skip
  file in `$AI_NUDGE_STATE` — `.nudge-skip-{improve,verify}.<key>` — so applying
  an already-reviewed change doesn't re-nag. Documented `verify-nudge` in the
  hooks README (previously undocumented) plus the skip protocol; updated the
  `customize.sh` section prompt; added hook tests.
- **Vendored `grill-me` / `grill-with-docs` Skills across all 4 tools.** Installed
  [mattpocock/skills.sh](https://skills.sh)'s `grill-me` and `grill-with-docs`
  (pre-build "grilling" interviews that stress-test a plan one question at a
  time) plus their required primitives `grilling` and `domain-modeling` via
  `npx skills`, project-scoped so they ship with the repo: `.claude/skills/`
  for Claude Code, and the shared Agent-Skills-standard `.agents/skills/` for
  Codex, Cursor, and Gemini CLI — 4-way parity, matching the existing
  `commands/` convention. `grill-me` is stateless (nothing persists past the
  conversation); `grill-with-docs` runs the same interview but writes durable
  ADRs and a glossary via `domain-modeling`. One `skills-lock.json` pins each
  skill's upstream source path + content hash; re-sync anytime with
  `npx skills update` from the repo root. Documented in README's "What's
  here" table.

### Changed
- **Reshape `/verify` into a product-grade evaluation.** It was a binary
  PASS/FAIL/N/A evidence gate on the diff; now it grades the work as a product
  increment — establishes the session's goal as the yardstick, keeps the
  build/run/browser evidence as the floor, then grades A–F across goal fit,
  experience quality, design/a11y, and product fit, and reconciles divergence
  from the briefs as *intentional evolution* (docs to update) vs *drift*
  (regression) so it never fails against stale docs.
- **`/verify` and `/improve` report inline and prepare to act.** Both were
  report-only; they now turn findings into a prioritized, ready-to-apply plan
  and apply on my go-ahead (nothing edited until I approve). Both report inline
  by default, with the self-contained HTML report offered on request (verify
  was previously artifact-mandatory). Re-rendered the Codex/Cursor/Gemini ports
  and updated `commands/README.md`.
- **Fold `/tidy` into `/ship`'s pre-commit gate.** Added a tidy step (format →
  lint → test, stop if broken) as step 2 of `/ship`, so the lint/test gate runs
  automatically before every commit instead of requiring a separate `/tidy`
  invocation to remember. Re-rendered the Codex/Cursor/Gemini ports and updated
  `commands/README.md`'s `/ship` description to match. Motivated by a review of
  which of the 10 slash commands actually need to be memorized vs. run
  automatically — `/verify` and `/improve` already self-trigger via Stop-hook
  nudges; `/tidy` was the one gap.
- Clarify the prompt for the "improve after larger changes" section in [customize.sh](file:///home/jsteinka/projects/agent-global-instructions/customize.sh) by rewriting it to "Include 'auto run improve command after larger changes' section?".
- In [customize.sh](file:///home/jsteinka/projects/agent-global-instructions/customize.sh): Clarified other section prompts by adding descriptive/explanatory details for "design system & UI", "project-specific instructions", "documentation first", "when I say you did wrong", and "change log".

### Fixed
- **Completed the Codex slash-commands → Skills migration.** Codex doesn't
  support custom slash commands like Claude Code does — only Skills (a
  directory per skill: `SKILL.md`, invoked `$<name>`). Finished the in-progress
  port: `render-commands.sh` generates `commands/codex/<name>/SKILL.md`,
  `install-commands.sh`/`uninstall.sh` install/remove them at
  `~/.codex/skills/<name>/`, and the `verify`/`improve` nudge hooks point at
  `$verify`/`$improve`. Fixed a `.gitignore` bug where unanchored `verify/` and
  `handoff/` patterns (meant for local generated review-artifact dirs) were
  silently excluding the new `commands/codex/verify/` and
  `commands/codex/handoff/` skill directories from git — anchored those
  patterns (and `ports/`) to the repo root. A follow-up review then found the
  new directory-based install/uninstall logic had reused file-oriented
  cleanup code that didn't fully account for directories: retired/renamed
  skills never got uninstalled (self-heals now, mirroring how the other three
  tools prune `RETIRED` names); the repo-side prune loop did an unguarded
  `rm -rf` on any non-generated directory dropped under `commands/codex/`
  (now gated on the `GENERATED` marker); uninstall/prune left an empty skill
  directory behind (now `rmdir`'d); and a skill description containing a
  `"` would have silently corrupted the generated YAML frontmatter (now
  escaped, matching the existing Gemini/TOML handling). 89 tests still pass;
  +1 assertion locks in the empty-dir cleanup.

- **/audit portable fallback + design-group prune hardening.** `/audit` now runs
  an inline heuristic audit (Nielsen, Gestalt, WCAG 2.2 AA, Fitts/Hick/Miller,
  dark patterns; view-the-image guard so a vision-less tool stops instead of
  guessing) on tools without skill support — it was effectively dead on
  Codex/Cursor/Gemini, whose ports delegated to the Claude-only `ux-audit`
  skill. A persona-resolver *error* on `install-commands.sh`'s auto path now
  warns and leaves installed design commands in place instead of silently
  pruning them (a real "n" still prunes); prune/reinstall messages point at the
  hand-edit backups they create, so a persona toggle can't silently orphan your
  edits. +4 tests locking in prune-safety, the auto-resolve path, gemini `.toml`
  gating, and `install.sh` flag forwarding (89 total).

### Added
- **Design command pack (persona-gated group).** A command opts into a group via
  a `group:` frontmatter key; the new **`design`** group installs only when your
  persona / `INC_DESIGN` wants it (`install-commands.sh --design` / `--no-design`,
  auto-resolved via `customize.sh --design-group`) and prunes when turned off, so
  switching personas self-heals. Ships three gap commands that *compose with, not
  duplicate,* the external `project-starter-pack` (briefs + `DESIGN.json`) and
  `ux-audit` (screenshot audits): **`/handoff`** (developer handoff — states,
  tokens, a11y, acceptance), **`/critique`** (pre-pixel heuristic review of a
  flow/spec/idea), **`/flow`** (user-flow / journey-map artifact); moved `/audit`
  into the group. Ports are still generated for every command — the group only
  gates what's installed, keeping engineers' set clean.
- **Persona-aware, design-leaning harness (P0 #1–#4).** New `PERSONA` preset
  (`product-designer` / `engineer` / `generic`, default `generic`) that seeds an
  optional, toggleable **"Design system & UI"** instruction section
  (`INC_DESIGN`, off by default; an explicit `y`/`n` always overrides the
  persona). Filled the previously-empty `/improve` **UI/UX lens** with a concrete
  heuristics rubric (Nielsen, WCAG 2.2 AA, Gestalt, Fitts/Hick, design-system
  consistency, responsive + reduced-motion). Defined the `DESIGN.json` **token
  contract** that `/verify`'s "matches the design" lens reads (its canonical
  source is the external `project-starter-pack`); added a `prefers-reduced-motion`
  a11y gate to `/verify` and made its responsive matrix honor `DESIGN.json`
  breakpoints. The
  general substrate stays neutral for engineers; it leans product-designer only
  when opted in.
- **Real Antigravity hook support** (opt-in target). Antigravity is a *separate*
  tool from the Gemini CLI — it reads its own `~/.gemini/antigravity-cli/hooks.json`,
  which the previous `antigravity` alias (writing the Gemini CLI's
  `~/.gemini/settings.json`) never reached. `./install-hooks.sh antigravity` now
  wires the real thing, verified against the `agy` binary (proto + embedded docs;
  `agy` loads our generated `hooks.json` — "loaded 4 named hooks"):
  - New `HOOK_PLATFORM=antigravity` block dialect — stdout
    `{"allow_tool":false,"deny_reason":…}` with **exit 0** (a non-zero exit is a
    hook *failure*, not a block).
  - `guard-bash`/`guard-paths`/`format-edited`/`log-tool` read the Antigravity
    input shape (`toolCall.args.CommandLine` / `.TargetFile`).
  - Installer writes top-level **named hooks** with tool-name matchers
    (`run_command`; `write_to_file|replace_file_content|multi_replace_file_content`)
    and drops `*.ag.sh` wrappers that set `HOOK_PLATFORM` (agy invokes hooks by
    absolute path). Idempotent; `uninstall.sh antigravity` strips exactly the
    `aigi-*` named hooks, preserving user hooks. Opt-in — not in the default set;
    skips gracefully if `~/.gemini/antigravity-cli` is absent.
  - `install-commands.sh`/`install-settings.sh` no longer alias `antigravity` to
    the Gemini CLI — they skip it with a note (Antigravity has its own command &
    `permissions.allow/deny` models).
  - Caveat: schema and hook-script output are verified, but live deny-firing must
    be confirmed in an interactive `agy` session (print mode bypasses the
    interactive hook path). See `hooks/README.md`.

### Fixed
- Commands now install on Codex/Cursor/Gemini on macOS. `render-commands.sh`
  deleted the committed ports *before* regenerating, and the bare `mktemp` in
  `emit()` errors on macOS (BSD requires a template) — so the render aborted with
  the port dirs already emptied and zero commands installed (Claude survived; it
  installs from the never-deleted top-level `commands/*.md`). `emit()` now uses a
  same-dir `mktemp` template (atomic + BSD-valid), render **generates-then-prunes**
  (a failed render can no longer empty the dirs), and `install-commands.sh`
  **aborts** on render failure instead of installing from a half-rendered dir.
- The same macOS-breaking bare `mktemp` is fixed across `install-hooks.sh`,
  `install-settings.sh`, `uninstall.sh`, and `test.sh` (8 call sites) — the
  hooks/settings/uninstall layers would otherwise fail the same way on macOS.
- `install-settings.sh` codex block is idempotent again — it grew one blank line
  (and wrote a fresh backup) on every re-run.
- `hooks/guard-bash.sh` matches per command **segment**: `rm -rf dist && cd /`
  is no longer misread as `rm … /`, while wrapped catastrophic deletes
  (`sudo rm -rf /`, `/usr/bin/rm -rf /`) are still blocked. Force-push detection
  is per-segment too (a chained `tar -xf …` no longer false-trips), and a
  `+refspec`/`-f` force is caught even alongside `--force-with-lease`.
- `hooks/guard-paths.sh` stops blocking committed `.env.example`/`.template`
  samples and now guards `NotebookEdit` (`notebook_path`); `format-edited.sh` too.
- `hooks/log-tool.sh` redaction covers `sk_live_`/`sk_test_`, `Authorization:
  Basic`, Slack/Google/GitHub-PAT tokens, and PEM private keys (PEM masked before
  the key/value rule so its marker survives); appends under `flock` to avoid
  interleaved records; `basic` matcher tightened so ordinary prose is not masked.
- `audit.sh` tolerates a malformed/interleaved log line instead of aborting, and
  `-n` as the final argument no longer crashes under `set -e`.
- `customize.sh` registers render temps so the cleanup trap fires, and skips
  rewriting an unchanged file. Dropped the dead `TS_IP` var (prompted but never
  rendered).
- `uninstall.sh` gained `--project` (reverses project command installs) and
  clears Cursor's leftover `{"version":1}`. Installers skip backing up a config
  they just seeded empty.
- `sync-global.sh` writes via atomic temp+rename. `converge.sh` can fold
  remote-only `ai/*` (`CONVERGE_REMOTE`) and its conflict markers are gitignored.

### Changed
- `test.sh` asserts every `SUBST_VAR` is referenced in `template.md` (the gap
  that hid the dead `TS_IP`) and adds guard-bash regression tests for the
  catastrophic-rm / force-push behavior. README corrected: command ports are
  committed (not gitignored), and `jq` is for the hook/settings installers (not
  the MCP scanner).

### Added
- Change Log workflow: `changelog-nudge` Stop hook + a `changelog` section in
  `template.md` (`INC_CHANGELOG`). At session end the agent proposes a Change Log
  entry and requires human approval before writing it.
- Session-lifecycle hooks: `precompact-archive` (archives the raw transcript
  before context compaction) and `log-session-end` (writes a `SessionEnd`
  record); both Claude-only, surfaced via `audit.sh`.

### Changed
- `install-hooks.sh` wires the new Stop/PreCompact/SessionEnd hooks; `customize.sh`,
  `my-context.env.example`, and the examples updated for the new section.
- `/verify` lenses sharpened: lens 2 marks Playwright/axe **N/A** when they can't
  be installed instead of faking a result; lens 3 names a concrete pixel-diff tool
  (`toHaveScreenshot`/`pixelmatch`/ImageMagick `compare`); the report slug is
  pinned to `YYYY-MM-DD`. The `verify-nudge` hook no longer trips on doc-only
  (`.md`) edits. Per-tool ports regenerated from the canonical command.
- `customize.sh --global` seeds `CHANGELOG.md` into `~/.claude/` (seed-only —
  never overwrites an existing global changelog, so entries accumulate).

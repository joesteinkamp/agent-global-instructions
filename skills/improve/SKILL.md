---
name: improve
description: "Run a multi-role review team in the background against a pinned snapshot of recent changes to find improvement opportunities"
---

Changed files: run `git --no-pager diff --stat HEAD 2>/dev/null`
Untracked: run `git --no-pager status --porcelain 2>/dev/null | grep '^??' || true`
Recent commits: run `git --no-pager log --oneline -5 2>/dev/null`
Project briefs: run `ls PRODUCT.md DESIGN.md DESIGN.json CODE.md WRITING.md guardrails 2>/dev/null || true`
Guardrail registry: run `test -f guardrails/registry.json && echo "guardrails/registry.json — cite bans by ID" || echo "none — use the panel's own rubric"`
Other AI CLIs installed: run `cat "$HOME/.ai/clis" 2>/dev/null || command -v codex agy claude grok agent cursor-agent 2>/dev/null | sed 's|.*/||'`
Local models registered: run `cat "$HOME/.ai/local-models" 2>/dev/null || true`

Run a **multi-role improvement review** on the recent changes (working tree vs HEAD, plus the last few commits if the tree is clean). Use any focus supplied in the user request.

**Background by default.** This review is advisory and read-only — it must not block the session while
the panel runs. Invocation still requires my explicit ask (backgrounding changes *how it runs*, never
*when it may start*). Run it like this:

- **Pin a snapshot first.** The main thread keeps editing while the review runs, so the panel must judge
  a frozen target, not a moving one. At invocation: `ctx=~/.ai-context/<repo>-improve; mkdir -p "$ctx"/agents`,
  then capture `SNAP=$(git stash create || true); SNAP=${SNAP:-$(git rev-parse HEAD)}` and write the frozen
  evidence into the context dir — `git --no-pager diff HEAD > "$ctx"/diff.patch`, plus every untracked file
  from `git status --porcelain` (the `??` lines) mirrored under `"$ctx"/untracked/` with paths preserved
  (`git stash create` doesn't capture those — and when the WIP is *only* untracked files it returns nothing,
  so `$SNAP` falls back to a HEAD that never contained them). **The frozen evidence is authoritative:**
  lenses review `diff.patch` + `untracked/`, not the live tree, and where `$SNAP` and the frozen files
  disagree, the frozen files win — `$SNAP` is the stamp. Every `file:line` in the findings refers to that
  frozen state; stamp the report with `$SNAP`.
- **Detach the whole review.** Run steps 1–4 below inside one background task (in Claude Code / Cursor:
  a background subagent) so control returns to me immediately — say so in one line, with the snapshot SHA
  and where findings will land. If the host has no background tasks (e.g. the Codex port), run inline as
  before and say that instead.
- **Findings are durable, not just chat.** The background review writes its deduped, prioritized findings
  to `~/.ai-context/<repo>-improve/findings.md` (stamped with `$SNAP`) before finishing, so a fresh
  session — or another tool — inherits them even if this one ends first. When the completion notification
  arrives, deliver steps 5–6 inline as usual, and **flag staleness**: list any finding whose file changed
  between `$SNAP` and the current tree.

1. Scope the changes and decide whether they touch UI.
2. Spin up the review team **in parallel** — one subagent per lens (Task/Agent tool).
   **Leave these subagents unnamed.** This review collects what each lens returns, and where agent
   teams are enabled a *named* subagent launches as a teammate instead — its answer arrives later as an
   idle notification, not as the tool's result, so a named lens returns nothing to collect here. Unnamed
   subagents return their results normally whether or not teams are on. The lenses:
   - **Technical architect** — structure, coupling, boundaries, risk, missing abstractions.
   - **Back-end engineer** — correctness, data handling, error paths, performance.
   - **Front-end engineer** — component design, state, accessibility, UX edge cases.
   - **The project's own bans come first.** Where the discovery above found `guardrails/`, every lens
     reads it before applying any rubric below, and **flags findings by ban ID** (`DES-03`, `WRT-11`,
     `UX-07`) rather than restating the rule in its own words. The project's registry is the policy;
     the rubrics here are the floor for a project that ships none. Where a ban and a rubric line
     cover the same ground, cite the ban — it is the one with a detector attached.
   - **UI/UX** — *only if UI changed* — judge visual & interaction quality against a concrete rubric, not vibes:
     - **Nielsen's 10 heuristics** — status visibility, match to the real world, user control/undo, consistency & standards, error prevention, recognition over recall, flexibility, minimalist design, error recovery, help.
     - **Accessibility (WCAG 2.2 AA)** — contrast, visible focus, labels/roles, and adequate target size.
     - **Visual hierarchy & copy** — Gestalt grouping, alignment, scannability, and clear copy/microcopy; is the primary action obvious?
     - **Fitts's / Hick's law** — target size & distance for key actions; choice load kept low.
     - **Design-system consistency** — stays on the type/spacing/color scales and existing tokens/components; no one-off values. Where the project ships `guardrails/`, this is `DES-03`/`DES-10` and their siblings — cite those IDs instead.
     - **Responsive & motion** — holds up at mobile/tablet/desktop; animation honors `prefers-reduced-motion`.
   Give each only the diff + the relevant files. Ask each for concrete, prioritized **improvement opportunities** (not praise), each with `file:line` and a suggested change.
3. **Cross-vendor check — a model must not be the sole checker of its own work.** The changes under review were likely authored by the model running this command. The probe above lists every installed AI CLI; excluding the one you are running as, **spread the review lenses across all of the others — more independent vendors is better**, with at least one lens cross-vendor. Run each headless, with writes scoped to a context dir it reports into (the repo stays read-only to it): `mkdir -p ~/.ai-context/<repo>-improve/agents`, then e.g. `codex exec "…" --skip-git-repo-check --sandbox workspace-write --cd ~/.ai-context/<repo>-improve` or `cd <repo> && agy --add-dir ~/.ai-context/<repo>-improve --disable-slash-commands --output-format json -p "…"` in agy's default mode — never `--mode accept-edits`, which lets it write into the repo — with the headless rules from `~/.ai/orchestration.md` (Isolation & sandboxing) opening the prompt and the repo named as its working directory. Give it the same diff + files, ask it to **refute** the work (not confirm it), and have it write full findings to `agents/<vendor>.md` — read that file, not just stdout, which can truncate. Attribute its findings in the summary; if no other vendor is installed, say so.
   **Local models:** if the local-models probe above lists a `strong`-tier entry, add it as one more independent lens — `lm -p "…" --tier strong` with the same diff, prompted to refute; its findings go to `agents/lm.md` (pipe the output there yourself — `lm` is one-shot text, it writes no files). `light`-tier models don't join review panels, and a local model is never the only cross-check.
4. Collect findings, **dedupe**, group by theme, sort by impact.
5. Write the findings as a self-contained HTML report first: top opportunities first (where + why + suggested fix), real bugs called out separately. Attended, serve it per my preview method and hand me the link (or its path, if I don't preview over a server); unattended, give the path and start no server. In chat, give the top three findings in a line each and the link.
6. **Prepare to act.** Turn the findings into a prioritized, ready-to-apply plan — each item with `file:line`, the concrete change, and its expected impact — ordered so I can approve all or cherry-pick. This is still a review pass: **don't edit anything yet.** Then ask which items to apply and, on my go-ahead, make exactly those changes (nothing more).

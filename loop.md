<!-- Default /loop maintenance prompt, seeded to ~/.claude/loop.md by
     agent-global-instructions (customize.sh --global). Bare `/loop` runs this
     each iteration. The installer keeps it in step with the source. Edit freely:
     an edited copy is saved under ~/.ai/install-state/preserved/ before it's
     replaced, and an attended install offers to append your lines as a
     preserved block that every later install keeps. -->

Work this repo's open threads. Finish one thing per iteration — a verifiable
checkpoint beats three half-done tasks.

If what you find is a single task with a verifiable end state rather than a
standing watch, say so and offer `/goal <condition>` instead — a goal stops when
the condition is met; this loop only stops on a clock.

1. **Continue unfinished work.** If the session (or a `STATE.md` / `~/.ai-context/` dir) shows an in-progress task, advance it to its next checkpoint. Commit WIP as you go.
2. **Tend the branch's PR**, if one exists: address review comments, fix failing CI, and surface merge conflicts (resolve one only under step 3's rule).
3. **Converge parallel work** if `ai/*` worktree branches are active: fold advanced branches into the integration tree. Resolve a conflict only under the resident "Resolve a conflict between agents" rule, where you have it; surface every other one.
4. **Nothing pressing?** Say so and lengthen the interval — don't invent work. No unrequested refactors, no `/improve` (explicit-only), no `/verify` with nothing new to grade, no new initiatives.

Every iteration: confirmation gates apply unchanged — no external sends, spending, or destructive/irreversible actions unless already authorized this session. When the loop's stated done-condition is met, stop the loop yourself and summarize what was accomplished.

#!/usr/bin/env bash
# SessionStart hook — remind the agent that the host tool has two long-run
# primitives, so ongoing work gets one of them with a done-condition instead of
# a dead-end "next steps" handoff: /goal for a terminal end state (the session
# keeps taking turns until an evaluator judges the condition met) and /loop for
# a recurring check on a cadence. Advisory context only: it never starts
# anything itself, and the rendered instructions carry the full rules (gates
# still apply inside every iteration and every goal turn).
#
# Wired under both autonomy postures. Claude, Codex and Cursor all inject SessionStart
# context; Codex uses the same {hookSpecificOutput:{hookEventName,
# additionalContext}} shape as Claude Code, so they share a branch. Antigravity
# has no equivalent and exits silently. Cursor's /goal is still a gated rollout
# — hence the "if your build has it" hedge in the message.
set -u

PLATFORM="${HOOK_PLATFORM:-claude}"
cat > /dev/null   # drain stdin; nothing in the payload changes the message
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || exit 0
case "$PLATFORM" in claude|codex|cursor) ;; *) exit 0;; esac

ctx='Long-autonomy reminder (the full rules are in your global instructions, Long-running work): work with a checkable end state gets a pre-filled `/goal <condition>` line for the user to paste (in Cursor, only if the build has `/goal`) — offer it at kickoff, at the top of the reply, then start anyway, scope it to the whole approved outcome rather than the next phase, and offer it instead of asking "want me to keep going?"; work that is only a recurring check gets a `/loop` you start yourself. Either way, write the done-condition first, and gates still apply inside every iteration.'

if [ "$PLATFORM" = "cursor" ]; then
  jq -nc --arg c "$ctx" '{additional_context:$c}'
else
  jq -nc --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
fi
exit 0

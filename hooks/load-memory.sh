#!/usr/bin/env bash
# SessionStart hook — surface the memory stores that live OUTSIDE the tool so the
# agent reads them before anything personal. Claude Code already auto-loads its
# own project memory (~/.claude/projects/<project>/memory/MEMORY.md); this hook
# points at the cross-tool stores it otherwise wouldn't know about: the store
# the user registered with setup-memory-os.sh (~/.ai/memory-os), and a
# project-level MEMORY.md / memory/ dir.
#
# It never guesses at products by probing for their directories: a user who
# doesn't run a given memory tool must never be told to read one, and a tool
# they stopped using must not keep being injected. Only registered stores and
# project files that actually exist are mentioned. If none are found, it stays
# silent. Never blocks (always exits 0). Wired for the tools whose SessionStart
# can inject context: Claude and Codex (hookSpecificOutput.additionalContext —
# the same wire shape, so they share a branch) and Cursor (additional_context).
# Antigravity has no equivalent — no-op there.
set -u

PLATFORM="${HOOK_PLATFORM:-claude}"
input="$(cat)"
command -v jq >/dev/null 2>&1 || exit 0

# Claude, Codex and Cursor support SessionStart context injection; Codex uses
# Claude's shape. Antigravity has no SessionStart event.
case "$PLATFORM" in claude|codex|cursor) ;; *) exit 0;; esac

cwd="$(printf '%s' "$input" | jq -r '.cwd // .workspace_roots[0]? // empty' 2>/dev/null)"; [ -z "$cwd" ] && cwd="$PWD"

found=""
add() { found="$found
$1"; }

# Project-level memory in the working directory.
if [ -f "$cwd/MEMORY.md" ]; then
  add "- **Project memory** at \`$cwd/MEMORY.md\` — project-specific facts and decisions."
fi
if [ -d "$cwd/memory" ]; then
  add "- **Project memory dir** at \`$cwd/memory/\` — read \`MEMORY.md\` there as the index."
fi

# The registered memory store (setup-memory-os.sh writes ~/.ai/memory-os), and
# its session lessons. Injecting the most recent lessons is what closes the
# feedback loop: what the user corrected in past sessions reaches the next one.
lib="$(cd "$(dirname "$0")" && pwd)/memory-os.sh"
if [ -f "$lib" ]; then
  # shellcheck source=hooks/memory-os.sh
  . "$lib" 2>/dev/null || true
  if command -v memoryos_load >/dev/null 2>&1; then
    memoryos_load 2>/dev/null || true
    if [ -n "${MEMORYOS_REGISTERED:-}" ] && [ -d "${MEMORYOS_PATH:-}" ]; then
      case "$MEMORYOS_TYPE" in
        hermes) add "- **Memory store (Hermes)** at \`$MEMORYOS_PATH\` — read \`SOUL.md\` (identity/values), \`memories/USER.md\` + \`memories/MEMORY.md\` (curated facts), \`rulebook.md\` (operating protocol), and any per-agent \`profiles/<name>/\` store.";;
        *)      add "- **Memory store ($MEMORYOS_TYPE)** at \`$MEMORYOS_PATH\` — read its index (\`MEMORY.md\`, else the newest notes) before anything personal.";;
      esac
    fi
    if [ -n "${MEMORYOS_LESSONS:-}" ] && [ -s "$MEMORYOS_LESSONS" ]; then
      recent="$(grep '^- ' "$MEMORYOS_LESSONS" 2>/dev/null | tail -n "${AI_LESSONS_INJECT:-8}")"
      if [ -n "$recent" ]; then
        add "- **Session lessons** at \`$MEMORYOS_LESSONS\` — corrections from past sessions; apply these:
$recent"
      fi
    fi
  fi
fi

[ -z "$found" ] && exit 0

ctx="Memory stores detected on this machine. Before any personal task, read the relevant one — it reflects who the user is and prior decisions, so you don't re-ask. Different systems keep different files; prefer the one for the system you're running as.
$found
- **Write durable facts back** to the right file (and say where)."

if [ "$PLATFORM" = "cursor" ]; then
  jq -nc --arg c "$ctx" '{additional_context:$c}'
else
  jq -nc --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
fi
exit 0

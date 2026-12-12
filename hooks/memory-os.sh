#!/usr/bin/env bash
# Sourced library (not an event hook) — resolves where this machine's "memoryOS"
# lives and appends session-survey lessons to it. The registry is a small
# KEY=VALUE file at ~/.ai/memory-os written by setup-memory-os.sh; when absent,
# it falls back to a plain markdown store
# at ~/.ai-memory. Lessons always land in a file WE own (LESSONS.md) — never
# appended into a store's own curated files (e.g. Hermes memories/MEMORY.md),
# so its writer/lock conventions are left alone.
#
# Exposes after memoryos_load:
#   MEMORYOS_TYPE     hermes | markdown | obsidian | notion
#   MEMORYOS_PATH     store root
#   MEMORYOS_LESSONS  the lessons file lessons append to / are read from
#   MEMORYOS_REGISTERED  1 when the registry named the store, empty on the fallback
#
# Override the registry path with AI_MEMORYOS_CONFIG (tests do).

# shellcheck disable=SC2034  # MEMORYOS_REGISTERED is an output the sourcing hook reads
memoryos_load() {
  MEMORYOS_TYPE=""; MEMORYOS_PATH=""; MEMORYOS_LESSONS=""; MEMORYOS_REGISTERED=""
  local cfg="${AI_MEMORYOS_CONFIG:-$HOME/.ai/memory-os}"
  if [ -f "$cfg" ]; then
    MEMORYOS_TYPE="$(sed -n 's/^MEMORYOS_TYPE=//p' "$cfg" | head -1)"
    MEMORYOS_PATH="$(sed -n 's/^MEMORYOS_PATH=//p' "$cfg" | head -1)"
  fi
  # No registry: a plain markdown store under ~/.ai-memory, created only if a
  # lesson is ever appended. Never probe for a product's directory here — only
  # setup-memory-os.sh, with a person answering, names a product's store
  # (unattended, it registers the plain markdown default).
  MEMORYOS_REGISTERED=1
  if [ -z "$MEMORYOS_TYPE" ] || [ -z "$MEMORYOS_PATH" ]; then
    MEMORYOS_REGISTERED=""
    MEMORYOS_TYPE="markdown"; MEMORYOS_PATH="$HOME/.ai-memory"
  fi
  case "$MEMORYOS_PATH" in "~/"*) MEMORYOS_PATH="$HOME/${MEMORYOS_PATH#\~/}";; esac
  case "$MEMORYOS_TYPE" in
    hermes) MEMORYOS_LESSONS="$MEMORYOS_PATH/memories/LESSONS.md";;
    *)      MEMORYOS_LESSONS="$MEMORYOS_PATH/LESSONS.md";;
  esac
  return 0
}

# memoryos_append_lesson <text> [meta]  — one line per lesson, newest last, so
# readers can `tail` the most recent. Appends under flock for parallel agents
# where it exists — stock macOS lacks it, so fall back to a plain append.
memoryos_append_lesson() {
  local text="${1:-}" meta="${2:-}"
  [ -n "$text" ] || return 0
  memoryos_load
  mkdir -p "$(dirname "$MEMORYOS_LESSONS")" 2>/dev/null || return 0
  if [ ! -f "$MEMORYOS_LESSONS" ]; then
    printf '# Session lessons\n\nWritten by agent-global-instructions when the user corrects the agent.\nOne line per lesson; newest last. Safe to curate by hand — only ever appended.\n\n' \
      > "$MEMORYOS_LESSONS" 2>/dev/null || return 0
  fi
  if command -v flock >/dev/null 2>&1; then
    {
      flock 9 2>/dev/null
      printf -- '- %s · %s — %s\n' "$(date +%F)" "${meta:-session survey}" "$text" >&9
    } 9>>"$MEMORYOS_LESSONS" 2>/dev/null || true
  else
    printf -- '- %s · %s — %s\n' "$(date +%F)" "${meta:-session survey}" "$text" \
      >> "$MEMORYOS_LESSONS" 2>/dev/null || true
  fi
  return 0
}

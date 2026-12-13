#!/usr/bin/env bash
# Sourced library (not an event hook) — resolves this machine's memory store
# from the registry at ~/.ai/memory-os (written by setup-memory-os.sh); with no
# registry it reports the plain markdown default at ~/.ai-memory, unregistered.
# load-memory.sh names a registered store at SessionStart.
#
# Exposes after memoryos_load:
#   MEMORYOS_TYPE     hermes | markdown | obsidian | notion
#   MEMORYOS_PATH     store root
#   MEMORYOS_REGISTERED  1 when the registry named the store, empty on the fallback
#
# Override the registry path with AI_MEMORYOS_CONFIG (tests do).

# shellcheck disable=SC2034  # MEMORYOS_REGISTERED is an output the sourcing hook reads
memoryos_load() {
  MEMORYOS_TYPE=""; MEMORYOS_PATH=""; MEMORYOS_REGISTERED=""
  local cfg="${AI_MEMORYOS_CONFIG:-$HOME/.ai/memory-os}"
  if [ -f "$cfg" ]; then
    MEMORYOS_TYPE="$(sed -n 's/^MEMORYOS_TYPE=//p' "$cfg" | head -1)"
    MEMORYOS_PATH="$(sed -n 's/^MEMORYOS_PATH=//p' "$cfg" | head -1)"
  fi
  # No registry: the plain markdown default, marked unregistered so nothing is
  # injected for it. Never probe for a product's directory here — only
  # setup-memory-os.sh, with a person answering, names a product's store
  # (unattended, it registers the plain markdown default).
  MEMORYOS_REGISTERED=1
  if [ -z "$MEMORYOS_TYPE" ] || [ -z "$MEMORYOS_PATH" ]; then
    MEMORYOS_REGISTERED=""
    MEMORYOS_TYPE="markdown"; MEMORYOS_PATH="$HOME/.ai-memory"
  fi
  case "$MEMORYOS_PATH" in "~/"*) MEMORYOS_PATH="$HOME/${MEMORYOS_PATH#\~/}";; esac
  return 0
}

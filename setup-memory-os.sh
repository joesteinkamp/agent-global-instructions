#!/usr/bin/env bash
# Write the memoryOS registry — ~/.ai/memory-os — naming the memory store agents
# read before anything personal, and where session lessons land, on THIS machine. Lessons are captured from corrections the user makes
# in-session; load-memory.sh reads them back at SessionStart. (A rating survey
# used to write them and was removed on 2026-09-06 — see hooks/README.md.) Lessons always go to a LESSONS.md this project owns; a
# store's own curated files (e.g. Hermes memories/MEMORY.md) are never touched.
#
#   ./setup-memory-os.sh            # detect, confirm interactively
#   ./setup-memory-os.sh --yes      # no prompt: a plain markdown store at ~/.ai-memory
#                                   # (never a product it merely detected — nobody
#                                   # is there to confirm that it's theirs)
#   ./setup-memory-os.sh --force    # reconfigure even if the registry exists
#
# Types: hermes (~/.hermes → memories/LESSONS.md) · markdown (any dir) ·
#        obsidian (a vault is a markdown dir) · notion (keeps a local markdown
#        mirror; an interactive agent syncs it to Notion via MCP — headless
#        shells can't authenticate to Notion).
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=hooks/memory-os.sh
. "$DIR/hooks/memory-os.sh"

CFG="${AI_MEMORYOS_CONFIG:-$HOME/.ai/memory-os}"
yes=""; force=""
for a in "$@"; do
  case "$a" in
    --yes|-y) yes=1;;
    --force)  force=1;;
    *) echo "usage: setup-memory-os.sh [--yes] [--force]" >&2; exit 1;;
  esac
done

if [ -f "$CFG" ] && [ -z "$force" ]; then
  memoryos_load
  echo "memoryOS already configured: $MEMORYOS_TYPE at $MEMORYOS_PATH (lessons: $MEMORYOS_LESSONS)"
  echo "Re-run with --force to change it."
  exit 0
fi

# Unattended (--yes, or no terminal): the neutral default. A detected product
# is only ever offered to a person who can say whether it's theirs — a leftover
# ~/.hermes from a tool someone tried once must not become the store every
# session is told to read.
type="markdown"; path="$HOME/.ai-memory"
if [ -z "$yes" ] && [ -t 0 ]; then
  det=""; [ -d "$HOME/.hermes" ] && det=1
  echo "Which memory store should agents read before anything personal (session lessons land there too)?"
  echo "  1) markdown — a plain directory (default ~/.ai-memory)"
  echo "  2) obsidian — a vault directory"
  echo "  3) notion — local markdown mirror; agent syncs via Notion MCP"
  if [ -n "$det" ]; then echo "  4) hermes at ~/.hermes  (found on this machine)"; fi
  printf 'Choice [1]: '
  read -r choice || choice=""
  case "${choice:-1}" in
    1|"") printf 'Directory [~/.ai-memory]: '; read -r p || p=""; path="${p:-$HOME/.ai-memory}";;
    2) type="obsidian"; printf 'Vault path: '; read -r p || p=""
       [ -n "$p" ] || { echo "obsidian needs a vault path" >&2; exit 1; };  path="$p";;
    3) type="notion";   printf 'Local mirror dir [~/.ai-memory]: '; read -r p || p=""; path="${p:-$HOME/.ai-memory}";;
    4) [ -n "$det" ] || { echo "unknown choice: $choice" >&2; exit 1; }; type="hermes"; path="$HOME/.hermes";;
    *) echo "unknown choice: $choice" >&2; exit 1;;
  esac
fi
case "$path" in "~/"*) path="$HOME/${path#\~/}";; esac

mkdir -p "$(dirname "$CFG")"
{
  echo "# memoryOS registry — the memory store agents read, and where session lessons land."
  echo "# Written by agent-global-instructions/setup-memory-os.sh; edit or re-run --force to change."
  echo "# MEMORYOS_TYPE: hermes | markdown | obsidian | notion"
  echo "MEMORYOS_TYPE=$type"
  echo "MEMORYOS_PATH=$path"
} > "$CFG"
chmod 600 "$CFG" 2>/dev/null || true

memoryos_load
echo "memoryOS registry -> $CFG ($MEMORYOS_TYPE at $MEMORYOS_PATH)"
echo "Lessons will land in $MEMORYOS_LESSONS and be read back at session start."

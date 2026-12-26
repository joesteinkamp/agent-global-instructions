#!/usr/bin/env bash
# Install the guardrail hooks into one or more AI tools. Each tool gets the
# hook scripts copied into its own dir and its config merged (idempotent, with a
# timestamped backup). The same scripts serve all tools — HOOK_PLATFORM (set in
# the wired command) selects the right output dialect. Security guards block;
# the quality Stop hook is advisory only.
#
#   ./install-hooks.sh             # all detected tools
#   ./install-hooks.sh claude      # just Claude Code
#   ./install-hooks.sh codex cursor
#
# Tools: claude (~/.claude/settings.json) · codex (~/.codex/hooks.json) ·
#        cursor (~/.cursor/hooks.json) ·
#        antigravity (~/.gemini/antigravity-cli/hooks.json — its own hooks
#        schema; the path lives under ~/.gemini/ for historical reasons but
#        Antigravity is a separate tool from the retired Gemini CLI)
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$DIR/hooks"
# shellcheck source=lib/preserve.sh
. "$DIR/lib/preserve.sh"
# shellcheck source=lib/ensure-jq.sh
. "$DIR/lib/ensure-jq.sh"
if pv_planning; then
  aigi_jq_find || true
else
  aigi_ensure_jq || exit 1
fi

# Single source of truth for the hook scripts. Drives the copy loop AND the jq
# idempotency filter, so they can't drift. HOOK_RE matches /<our-script>.sh
# (anchored on the dir slash so it won't match an unrelated user hook that just
# mentions the bare name; not end-anchored since wired commands end in .sh").
# memory-os is not an event hook: memory-os.sh is a sourced lib, installed beside
# the hooks that use it.
HOOK_SCRIPTS=(guard-paths guard-bash format-edited log-tool quality-nudge worktree-reap load-memory precompact-archive log-session-end memory-os autonomy-reminder model-health)
# Keep retired names in the matcher so an update removes what a previous install
# left behind: the three aggressive legacy Stop entries, and the session rating
# survey (removed 2026-09-06 — 22 of its 23 records were dismissals). Listing
# them here is what prunes both the wiring and the stale script from a machine
# that already has them.
RETIRED_HOOK_SCRIPTS=(improve-nudge verify-nudge changelog-nudge scorecard scorecard-enqueue scorecard-survey)
ALL_HOOK_SCRIPTS=("${HOOK_SCRIPTS[@]}" "${RETIRED_HOOK_SCRIPTS[@]}")
# Pattern segment starts with / and groups name alternatives; callers add
# the literal hooks directory and pathname token boundaries.
HOOK_RE="/($(IFS='|'; echo "${ALL_HOOK_SCRIPTS[*]}"))\\.sh"

# Clean up any temp file left behind if jq fails or we're interrupted.
TMPFILES=()
trap '[ ${#TMPFILES[@]} -gt 0 ] && rm -f "${TMPFILES[@]}" || true' EXIT

# Back up a file to a collision-free name, keeping only the 5 newest backups.
backup_file() {  # $1 = file to back up — uses the same .bak. suffix as the other scripts
  # Skip a file we just seeded empty this run (nothing to preserve) so first
  # installs don't litter a *.bak of `{}` / `{"version":1}`.
  case "$(tr -d ' \n\t' < "$1" 2>/dev/null)" in ''|'{}'|'{"version":1}') return 0;; esac
  cp "$1" "$(mktemp "$1.bak.XXXXXX")"
  local n=0 b
  while IFS= read -r b; do n=$((n+1)); if [ "$n" -gt 5 ]; then rm -f -- "$b"; fi; done \
    < <(ls -1t -- "$1".bak.* 2>/dev/null)
  return 0   # prune's last test is usually false; don't let the fn return 1 under set -e
}

copy_scripts() {  # $1 = hooks dir
  pv_planning || mkdir -p "$1"
  local s
  for s in "${HOOK_SCRIPTS[@]}"; do
    # Through the ledger: a hook script you edited is saved (and, attended,
    # asked about at the end of the run) instead of a rotating .bak.*.
    pv_write hook-script "$SRC/$s.sh" "$1/$s.sh" "hooks/$s.sh" || return 1
    case "$PV_ACTION" in created|updated|replaced-custom) chmod +x "$1/$s.sh";; esac
  done
  for s in "${RETIRED_HOOK_SCRIPTS[@]}"; do
    [ -f "$1/$s.sh" ] || continue
    pv_delete "$1/$s.sh" "retired hook script" "hooks/$s.sh" hook-script || continue
    [ "$PV_ACTION" = removed ] && echo "  removed retired $s.sh"
  done
}

# Merge a hooks object ($2) into a JSON settings file ($1), replacing any of our
# previously-installed entries so re-runs don't duplicate.
merge_json() {  # $1 = settings file, $2 = hooks object json
  local f="$1" add="$2" tmp
  # Scope names to this tool directory; escape regex metacharacters literally.
  local owned_pat
  owned_pat="$(jq -nr --arg dir "$(dirname "$f")/hooks" --arg names "$HOOK_RE" \
    '$dir | explode | map(. as $c | if ([92,46,94,36,124,63,42,43,40,41,91,93,123,125] | index($c)) != null then [92,$c] else [$c] end) | flatten | implode | . as $escaped | ([34,39] | implode) as $quotes | "(^|[[:space:]" + $quotes + "])" + $escaped + $names + "($|[[:space:]" + $quotes + "])"')"
  [ -f "$f" ] || echo '{}' > "$f"
  tmp="$(mktemp "$(dirname "$f")/.aigi.XXXXXX")"; TMPFILES+=("$tmp")  # same-dir: atomic mv + valid BSD template
  jq --argjson add "$add" --arg pat "$owned_pat" '
    .hooks = (.hooks // {})
    # Remove only our handlers, preserving third-party commands and matcher
    # metadata even when they share a Claude/Codex nested group with ours.
    # Flat Cursor entries are removed individually. Drop a nested group only
    # after its last handler is removed, so reinstall cannot erase e.g. metrics.
    | .hooks |= with_entries(.value |= map(
        if has("hooks") then
          if ((.hooks // []) | any((.command // "") | test($pat))) then
            .hooks = (.hooks | map(select(
              ((.command // "") | test($pat)) | not
            )))
            | select((.hooks | length) > 0)
          else . end
        else
          select(((.command // "") | test($pat)) | not)
        end
      ))
    | .hooks |= with_entries(select((.value | length) > 0))
    | reduce ($add | to_entries[]) as $e (.;
        .hooks[$e.key] = ((.hooks[$e.key] // []) + $e.value))
  ' "$f" > "$tmp" || { echo "  merge failed for $f (left unchanged)" >&2; return 1; }
  if cmp -s "$tmp" "$f"; then return 0; fi          # no change: no write, no backup
  backup_file "$f"; mv "$tmp" "$f"
}

cmd() { printf 'env HOOK_PLATFORM=%s "%s/%s.sh"' "$1" "$2" "$3"; }  # platform, hookdir, script

# The SessionStart autonomy-reminder (offer /goal or /loop for ongoing work,
# whichever the stopping rule calls for) wires under both autonomy postures,
# matching the template's long-autonomy section, which ships under both too.
WIRE_AR=true

# The SessionEnd `timeout: 10` is load-bearing, not decoration. Claude Code
# aborts the whole SessionEnd batch on a signal built from
# `max(1500ms, min(largest declared SessionEnd hook timeout, 60s))` — so with no
# timeout declared, both hooks plus their jq subprocesses must finish inside
# **1.5 seconds** of a shutdown that is already awaiting other teardown work. On
# a loaded or few-core box that window is routinely missed, and the abort
# surfaces to the user as `SessionEnd hook [...] failed: Hook cancelled`.
# Declaring 10s widens the batch window to 10s; the hooks still finish in ~0.2s.
# Claude Code's documented SessionStart matchers are startup|resume|clear|
# compact|fork. `fork` was missing, so a forked session started with neither
# the memory context nor the autonomy reminder. Codex's matcher vocabulary is
# not documented as including fork, so its list below is deliberately left at
# startup|resume.
install_claude() {
  local hd="$HOME/.claude/hooks" sf="$HOME/.claude/settings.json"
  copy_scripts "$hd"
  pv_planning && return 0   # --plan: only the ledgered files are classified
  merge_json "$sf" "$(jq -n --arg gp "$(cmd claude "$hd" guard-paths)" --arg gb "$(cmd claude "$hd" guard-bash)" --arg fm "$(cmd claude "$hd" format-edited)" --arg lg "$(cmd claude "$hd" log-tool)" --arg qn "$(cmd claude "$hd" quality-nudge)" --arg wr "$(cmd claude "$hd" worktree-reap)" --arg lm "$(cmd claude "$hd" load-memory)" --arg pc "$(cmd claude "$hd" precompact-archive)" --arg se "$(cmd claude "$hd" log-session-end)" --arg ar "$(cmd claude "$hd" autonomy-reminder)" --arg mh "$(cmd claude "$hd" model-health)" --argjson arw "$WIRE_AR" '{
    SessionStart: ([
      {matcher:"startup|resume|clear|compact|fork", hooks:[{type:"command",command:$lm}]}
    ] + (if $arw then [{matcher:"startup|resume|clear|compact|fork", hooks:[{type:"command",command:$ar}]}] else [] end)
      + [{matcher:"startup|resume", hooks:[{type:"command",command:$mh,timeout:20}]}]),
    PreToolUse: [
      {matcher:"*", hooks:[{type:"command",command:$lg}]},
      {matcher:"Edit|Write|MultiEdit|NotebookEdit", hooks:[{type:"command",command:$gp}]},
      {matcher:"Bash", hooks:[{type:"command",command:$gb}]}
    ],
    PostToolUse: [
      {matcher:"*", hooks:[{type:"command",command:$lg}]},
      {matcher:"Edit|Write|MultiEdit", hooks:[{type:"command",command:$fm}]}
    ],
    PostToolUseFailure: [ {matcher:"*", hooks:[{type:"command",command:$lg}]} ],
    PermissionDenied: [ {matcher:"*", hooks:[{type:"command",command:$lg}]} ],
    PreCompact: [ {matcher:"manual|auto", hooks:[{type:"command",command:$pc}]} ],
    Stop: [
      {hooks:[{type:"command",command:$qn,timeout:30}]},
      {hooks:[{type:"command",command:$wr,timeout:60}]}
    ],
    SessionEnd: [
      {matcher:"clear|logout|prompt_input_exit|resume|other", hooks:[{type:"command",command:$se,timeout:10}]}
    ]
  }')"
  echo "  claude  -> $sf (memory-load, model-health, log incl. failures and denials, auto-format, guard paths, guard bash, advisory quality-nudge, worktree-reap, precompact-archive, session-end$([ "$WIRE_AR" = true ] && echo ", autonomy reminder"))"
  claude_hooks_restricted && echo "  claude: WARNING — managed policy sets allowManagedHooksOnly or disableAllHooks, so Claude Code ignores every hook above (guards included) and refuses /goal; agents fall back to /loop" >&2
  return 0
}

# Claude Code ignores user hooks when policy (managed settings) sets
# allowManagedHooksOnly or disableAllHooks — and /goal, which is a session Stop
# hook underneath, refuses to start ("/goal can't run while hooks are
# restricted"). The install still succeeds; this only makes the dead wiring
# visible instead of silent. AIGI_CLAUDE_POLICY_DIR overrides the location for
# tests.
claude_hooks_restricted() {
  local d="${AIGI_CLAUDE_POLICY_DIR:-}" f
  if [ -z "$d" ]; then
    case "$(uname -s)" in
      Darwin) d="/Library/Application Support/ClaudeCode" ;;
      *)      d="/etc/claude-code" ;;
    esac
  fi
  for f in "$d/managed-settings.json" "$d"/managed-settings.d/*.json; do
    [ -f "$f" ] || continue
    [ -s "$f" ] && jq -e '.allowManagedHooksOnly == true or .disableAllHooks == true' "$f" >/dev/null 2>&1 && return 0
  done
  return 1
}

install_codex() {
  local hd="$HOME/.codex/hooks" sf="$HOME/.codex/hooks.json"
  copy_scripts "$hd"
  pv_planning && return 0   # --plan: only the ledgered files are classified
  # Codex's hooks.json uses the same PascalCase event keys and the same
  # {hookSpecificOutput:{hookEventName,additionalContext}} stdout contract as
  # Claude Code, SessionStart included — so both SessionStart hooks wire here
  # too: the memory loader, and (under either posture) the autonomy
  # reminder, which matters most in Codex since /goal is stable and on by
  # default there.
  # Codex now surfaces file edits to hooks via the apply_patch tool (matched as
  # apply_patch, with Write/Edit aliases), so path-guard + auto-format wire up
  # alongside the shell guard and logging. guard-paths/format-edited extract the
  # edited paths from the apply_patch envelope (tool_input.command).
  # Audit logging observes events; it must not delay tools. Keep policy guards
  # and edit formatting synchronous, and leave third-party handlers unchanged.
  merge_json "$sf" "$(jq -n \
    --arg gp "$(cmd codex "$hd" guard-paths)" \
    --arg gb "$(cmd codex "$hd" guard-bash)" \
    --arg fm "$(cmd codex "$hd" format-edited)" \
    --arg lg "$(cmd codex "$hd" log-tool)" \
    --arg qn "$(cmd codex "$hd" quality-nudge)" \
    --arg wr "$(cmd codex "$hd" worktree-reap)" \
    --arg lm "$(cmd codex "$hd" load-memory)" \
    --arg ar "$(cmd codex "$hd" autonomy-reminder)" \
    --arg mh "$(cmd codex "$hd" model-health)" \
    --argjson arw "$WIRE_AR" '{
    SessionStart: ([
      {matcher:"startup|resume", hooks:[{type:"command",command:$lm}]}
    ] + (if $arw then [{matcher:"startup|resume", hooks:[{type:"command",command:$ar}]}] else [] end)
      + [{matcher:"startup|resume", hooks:[{type:"command",command:$mh,timeout:20}]}]),
    PreToolUse: [
      {matcher:".*", hooks:[{type:"command",command:$lg,timeout:30,async:true}]},
      {matcher:"apply_patch|Edit|Write", hooks:[{type:"command",command:$gp,timeout:30}]},
      {matcher:"Bash", hooks:[{type:"command",command:$gb,timeout:30}]}
    ],
    PostToolUse: [
      {matcher:".*", hooks:[{type:"command",command:$lg,timeout:30,async:true}]},
      {matcher:"apply_patch|Edit|Write", hooks:[{type:"command",command:$fm,timeout:30}]}
    ],
    Stop: [
      {hooks:[{type:"command",command:$qn,timeout:30}]},
      {hooks:[{type:"command",command:$wr,timeout:60}]}
    ]
  }')"
  echo "  codex   -> $sf (memory-load, model-health, log, guard paths, guard bash, auto-format, advisory quality-nudge, worktree-reap$([ "$WIRE_AR" = true ] && echo ", autonomy reminder"))"
}

install_cursor() {
  local hd="$HOME/.cursor/hooks" sf="$HOME/.cursor/hooks.json"
  copy_scripts "$hd"
  pv_planning && return 0   # --plan: only the ledgered files are classified
  # Cursor's hooks.json needs a top-level "version": 1 and uses flat
  # { "command": ... } entries (no per-entry "hooks" array). merge_json only
  # touches .hooks, so set version separately first (idempotent, no backup —
  # merge_json backs up before it changes .hooks). Cursor has no blocking
  # pre-edit event (only afterFileEdit, which can't block), so guard-paths is
  # wired to beforeReadFile (blocks reading secrets) + afterFileEdit (best-effort
  # warn); hard write-blocking lives in the native permissions layer.
  [ -f "$sf" ] || echo '{}' > "$sf"
  local vtmp; vtmp="$(mktemp "$(dirname "$sf")/.aigi.XXXXXX")"; TMPFILES+=("$vtmp")
  jq '.version = 1' "$sf" > "$vtmp" && { cmp -s "$vtmp" "$sf" || mv "$vtmp" "$sf"; }
  # beforeReadFile uses GUARD_SECRETS_ONLY so it blocks reading .env* only — not
  # build/deps/lockfiles, which agents legitimately read. Hard write-protection
  # for those lives in the permissions layer (afterFileEdit can't veto a write).
  local gpr; gpr="$(printf 'env HOOK_PLATFORM=cursor GUARD_SECRETS_ONLY=1 "%s/guard-paths.sh"' "$hd")"
  merge_json "$sf" "$(jq -n \
    --arg gp "$(cmd cursor "$hd" guard-paths)" \
    --arg gpr "$gpr" \
    --arg gb "$(cmd cursor "$hd" guard-bash)" \
    --arg fm "$(cmd cursor "$hd" format-edited)" \
    --arg lg "$(cmd cursor "$hd" log-tool)" \
    --arg lm "$(cmd cursor "$hd" load-memory)" \
    --arg qn "$(cmd cursor "$hd" quality-nudge)" \
    --arg wr "$(cmd cursor "$hd" worktree-reap)" \
    --arg ar "$(cmd cursor "$hd" autonomy-reminder)" \
    --arg mh "$(cmd cursor "$hd" model-health)" \
    --argjson arw "$WIRE_AR" '{
    sessionStart: ([ {command:$lm} ] + (if $arw then [{command:$ar}] else [] end) + [{command:$mh}]),
    beforeShellExecution: [ {command:$lg}, {command:$gb} ],
    beforeReadFile: [ {command:$gpr} ],
    afterFileEdit: [ {command:$lg}, {command:$gp}, {command:$fm} ],
    stop: [ {command:$qn, loop_limit:1}, {command:$wr, loop_limit:1} ]
  }')"
  echo "  cursor  -> $sf (memory-load, model-health, log, guard-bash, guard-read-paths, format, advisory quality-nudge, worktree-reap$([ "$WIRE_AR" = true ] && echo ", autonomy reminder"); write-block via permissions)"
}

# Antigravity reads its own ~/.gemini/antigravity-cli/
# hooks.json with a different schema: top-level named hooks, PreToolUse/PostToolUse
# events, tool-name matchers (run_command, write_to_file|replace_file_content|…),
# stdin under toolCall.args, and a stdout deny of {"allow_tool":false,"deny_reason":…}
# with exit 0 (verified against the agy binary). agy invokes the hook by absolute
# path, so we wire tiny wrappers that set HOOK_PLATFORM=antigravity.
install_antigravity() {
  local base="$HOME/.gemini/antigravity-cli" hd="$HOME/.gemini/antigravity-cli/hooks"
  local hj="$base/hooks.json"
  [ -d "$base" ] || { echo "  antigravity: ~/.gemini/antigravity-cli not found — is the Antigravity CLI (agy) installed? (skipped)"; return 0; }
  copy_scripts "$hd"
  local s
  for s in guard-bash guard-paths log-tool format-edited; do
    # Resolve the real script via $0's dir at runtime — never embed $hd/$HOME into
    # the wrapper's quoted exec line (a HOME with a space or quote would otherwise
    # break the path or inject). Only the fixed hook name is interpolated.
    # Rendered to a temp file, then installed through the ledger, so a wrapper
    # someone edited is saved before it's replaced (it used to be overwritten).
    local wt; wt="$(mktemp "${TMPDIR:-/tmp}/aigi_wrap.XXXXXX")"; TMPFILES+=("$wt")
    printf '#!/usr/bin/env bash\nexport HOOK_PLATFORM=antigravity\nexec "$(dirname "$0")/%s.sh"\n' "$s" > "$wt"
    pv_write hook-wrapper "$wt" "$hd/$s.ag.sh" || return 1
    case "$PV_ACTION" in created|updated|replaced-custom) chmod +x "$hd/$s.ag.sh";; esac
  done
  pv_planning && return 0   # --plan: only the ledgered files are classified
  [ -f "$hj" ] || echo '{}' > "$hj"
  local add tmp
  add="$(jq -n \
    --arg gb "$hd/guard-bash.ag.sh" --arg gp "$hd/guard-paths.ag.sh" \
    --arg lg "$hd/log-tool.ag.sh"  --arg fm "$hd/format-edited.ag.sh" '{
    "aigi-log": {
      PreToolUse:  [ {matcher:"*", hooks:[{type:"command",command:$lg,timeout:30}]} ],
      PostToolUse: [ {matcher:"*", hooks:[{type:"command",command:$lg,timeout:30}]} ]
    },
    "aigi-guard-bash":  { PreToolUse:  [ {matcher:"run_command", hooks:[{type:"command",command:$gb,timeout:30}]} ] },
    "aigi-guard-paths": { PreToolUse:  [ {matcher:"write_to_file|replace_file_content|multi_replace_file_content", hooks:[{type:"command",command:$gp,timeout:30}]} ] },
    "aigi-format":      { PostToolUse: [ {matcher:"write_to_file|replace_file_content|multi_replace_file_content", hooks:[{type:"command",command:$fm,timeout:30}]} ] }
  }')"
  tmp="$(mktemp "$(dirname "$hj")/.aigi.XXXXXX")"; TMPFILES+=("$tmp")
  # Named hooks live at the top level; drop any prior aigi-* first so re-runs never
  # duplicate, then merge ours back (preserving the user's own named hooks).
  jq --argjson add "$add" '
    (to_entries | map(select(.key | startswith("aigi-") | not)) | from_entries) + $add
  ' "$hj" > "$tmp" || { echo "  merge failed for $hj (left unchanged)" >&2; return 1; }
  if cmp -s "$tmp" "$hj"; then echo "  antigravity -> $hj (already current)"; return 0; fi
  backup_file "$hj"; mv "$tmp" "$hj"
  echo "  antigravity -> $hj (log, guard paths, guard bash, format via ~/.gemini/antigravity-cli/hooks/)"
}

# worktree-reap.sh is dual-mode: the Stop hook above, and a sweep CLI. Install a
# second copy at the tool-agnostic path the commands call (/worktrees, /sync,
# /pr) so one source of truth serves both — no tool's hooks dir is on the
# path a command can rely on. Not per-tool: it is installed once per run.
install_sweep_cli() {
  local dest="$HOME/.ai/worktree-sweep.sh"
  pv_planning || mkdir -p "$HOME/.ai" 2>/dev/null || true
  # Through the ledger: an edited copy is saved before it's replaced.
  if pv_write sweep-cli "$SRC/worktree-reap.sh" "$dest" hooks/worktree-reap.sh 2>&1; then
    case "$PV_ACTION" in
      current) echo "  ok ~/.ai/worktree-sweep.sh (up to date)";;
      skipped-symlink) ;;
      created|updated|replaced-custom) chmod +x "$dest" 2>/dev/null || true
         echo "  wrote ~/.ai/worktree-sweep.sh (tool-agnostic worktree sweep CLI)";;
    esac
  else
    echo "  (could not write ~/.ai/worktree-sweep.sh — sweep CLI skipped)" >&2
  fi
  return 0
}

# model-health.sh is dual-mode too: the SessionStart hook above, and the CLI
# model-pick and agents call (--refresh, --deny) on hosts without that hook
# (Antigravity) or with hooks restricted. Installed once per run, like the sweep CLI.
install_health_cli() {
  local dest="$HOME/.ai/model-health.sh"
  pv_planning || mkdir -p "$HOME/.ai" 2>/dev/null || true
  if pv_write health-cli "$SRC/model-health.sh" "$dest" hooks/model-health.sh 2>&1; then
    case "$PV_ACTION" in
      current) echo "  ok ~/.ai/model-health.sh (up to date)";;
      skipped-symlink) ;;
      created|updated|replaced-custom) chmod +x "$dest" 2>/dev/null || true
         echo "  wrote ~/.ai/model-health.sh (model health check CLI)";;
    esac
  else
    echo "  (could not write ~/.ai/model-health.sh — health CLI skipped)" >&2
  fi
  return 0
}

targets=("$@"); [ ${#targets[@]} -eq 0 ] && targets=(claude codex cursor antigravity)
# Guard each install so a single tool's merge failure (bad jq, missing file)
# doesn't abort the whole run under `set -e` — the others still install.
for t in "${targets[@]}"; do
  case "$t" in
    claude)      install_claude      || echo "  claude: skipped (error above)" >&2;;
    codex)       install_codex       || echo "  codex: skipped (error above)" >&2;;
    cursor)      install_cursor      || echo "  cursor: skipped (error above)" >&2;;
    antigravity) install_antigravity || echo "  antigravity: skipped (error above)" >&2;;
    *) echo "  unknown target: $t (use: claude codex cursor antigravity)" >&2;;
  esac
done
install_sweep_cli
install_health_cli
# Run on its own (not under install.sh): ask about anything parked, report.
pv_finish
echo "Done. Backups saved next to each settings file."

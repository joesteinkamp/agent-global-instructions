#!/usr/bin/env bash
# Observability — append one JSONL record per tool event to an audit log, so a
# long unattended run can be reviewed afterward. Wired to the before- and after-
# tool events of every tool, and in Claude Code also to PostToolUseFailure (a
# tool that errored or was aborted) and PermissionDenied (an auto-mode denial),
# so a stall can be told apart from an error. A deny rule or a declined prompt
# fires neither: those show only as a PreToolUse with no matching record after
# it. Never blocks: always exits 0.
#
# Log path: $AI_TOOL_LOG (default ~/.ai-logs/tool-calls.jsonl). Cross-tool: the
# `tool` field comes from HOOK_PLATFORM (claude|codex|cursor|antigravity).
#
# Secrets: tool input/response can contain credentials, tokens, .env contents,
# and MCP responses (email, account data). This log is a durable sink, so:
#   - it is created 0600 in a 0700 dir (umask 077 + explicit chmod),
#   - common secret shapes are redacted before writing,
#   - set AI_LOG_RESPONSES=0 to drop tool_response entirely (input is usually
#     enough for an audit trail and is lower-risk).
# Redaction is best-effort pattern matching, not a guarantee — treat the log as
# sensitive regardless.
set -u
umask 077

LOG="${AI_TOOL_LOG:-$HOME/.ai-logs/tool-calls.jsonl}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || exit 0
chmod 700 "$(dirname "$LOG")" 2>/dev/null || true
[ -e "$LOG" ] || : > "$LOG" 2>/dev/null || true
chmod 600 "$LOG" 2>/dev/null || true
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || exit 0

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
platform="${HOOK_PLATFORM:-claude}"
log_resp="${AI_LOG_RESPONSES:-1}"

# Read the hook payload from stdin and build a compact, truncated, redacted record.
out="$(jq -c --arg tool "$platform" --arg ts "$ts" --arg logresp "$log_resp" '
  # mask common secret shapes in a string (best-effort)
  def redact:
    # PEM first — before the key/value rule below, whose value match would
    # otherwise stop at the space in "BEGIN PRIVATE KEY" and chop the marker,
    # leaving the base64 body exposed.
    gsub("-----BEGIN[A-Z ]*PRIVATE KEY-----[\\s\\S]*?-----END[A-Z ]*PRIVATE KEY-----"; "-----BEGIN PRIVATE KEY----- *** -----END PRIVATE KEY-----")
    | gsub("(?i)bearer\\s+[A-Za-z0-9._\\-]+"; "bearer ***")
    # `basic` + a base64-ish blob of 16+ chars — long enough that ordinary prose
    # (basic authentication, basic configuration) stays unmasked.
    | gsub("(?i)basic\\s+[A-Za-z0-9+/=]{16,}={0,2}"; "basic ***")
    | gsub("(?i)(?<k>authorization|api[_-]?key|secret|password|passwd|token|access[_-]?key|client[_-]?secret|refresh[_-]?token|private[_-]?key)(?<s>\"?\\s*[:=]\\s*\"?)[^\\s\"'"'"',;]+"; "\(.k)\(.s)***")
    | gsub("(?i)(?<sch>postgres|postgresql|mysql|mongodb|redis|amqp)://[^:@/\\s]+:[^@/\\s]+@"; "\(.sch)://***:***@")
    | gsub("AKIA[0-9A-Z]{16}"; "AKIA****************")
    | gsub("AIza[0-9A-Za-z_\\-]{20,}"; "AIza***")
    | gsub("(?<p>gh[pousr]_)[A-Za-z0-9]{20,}"; "\(.p)***")
    | gsub("github_pat_[A-Za-z0-9_]{20,}"; "github_pat_***")
    | gsub("xox[baprs]-[A-Za-z0-9-]{10,}"; "xox-***")
    | gsub("sk-[A-Za-z0-9]{20,}"; "sk-***")
    | gsub("sk_(live|test)_[A-Za-z0-9]{10,}"; "sk_***");
  {
    ts: $ts,
    tool: $tool,
    session: (.session_id // .sessionId // .conversation_id // null),
    cwd: (.cwd // null),
    event: (.hook_event_name // .hookEventName // null),
    tool_name: (.tool_name // .toolName // .toolCall.name // null),
    tool_use_id: (.tool_use_id // .toolUseId // null),
    input: ((.tool_input // .toolInput // .toolCall.args //
             (if (.command != null or .file_path != null)
              then {command: .command, file_path: .file_path} else null end))
            | if . == null then null else tojson end),
    response: (if $logresp == "0" then null else ((.tool_response // .toolResponse) | if . == null then null else tojson end) end),
    error: (.error // null),
    interrupted: (if has("is_interrupt") then .is_interrupt else null end),
    reason: (.reason // null)
  }
  | .input    |= (if . == null then null else (.[0:2000] | redact) end)
  | .response |= (if . == null then null else (.[0:2000] | redact) end)
  | .error    |= (if . == null then null else (tostring | .[0:2000] | redact) end)
  | .reason   |= (if . == null then null else (tostring | .[0:500] | redact) end)
  | with_entries(select(.key as $k | (["error","interrupted","reason"] | index($k)) == null or .value != null))
' 2>/dev/null)"
[ -n "$out" ] || exit 0

# Append under an exclusive lock so parallel agents (the normal mode here) can't
# interleave two records into one corrupt line. flock is on Linux and most
# distros; stock macOS lacks it, so fall back to a plain append (best-effort,
# in keeping with the rest of this log).
if command -v flock >/dev/null 2>&1; then
  { flock 9 2>/dev/null; printf '%s\n' "$out" >&9; } 9>>"$LOG" 2>/dev/null
else
  printf '%s\n' "$out" >> "$LOG" 2>/dev/null
fi

exit 0

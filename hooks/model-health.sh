#!/usr/bin/env bash
# Model health — which AI CLIs are logged in, on what plan, with how much quota
# left, whether this machine has a display, and which API keys are present.
# Part of agent-global-instructions (MODEL-ROUTING.md, "Reach and health").
#
# Two modes, like worktree-reap.sh:
#   SessionStart hook (HOOK_PLATFORM set): refresh the cache if it is older than
#     24 h, then say something ONLY when the user can fix it (a logged-out CLI,
#     routing data older than 30 days). Silent otherwise; never blocks.
#   CLI, installed at ~/.ai/model-health.sh:
#     --refresh          probe now, ignoring the 24 h cache
#     --quiet            print nothing
#     --status           print the cached JSON
#     --deny <cli> <model> <reason>   record a plan refusal (model-pick skips it)
#     --clear-denials    forget recorded refusals (the reach refresh does this)
#
# Signals cost no model call and no quota: `claude auth status`, `codex login
# status` + the plan claim in ~/.codex/auth.json, `grok about`, `agy usage`.
# They run in parallel, each bounded by a timeout; a hang or an unreadable
# answer is "unknown", never "logged-out". AIGI_NO_PROBE=1 skips every probe.
# API keys are recorded as present/absent only; values are never read out.
# Writes ~/.ai/model-health.json atomically. agy's per-pool quota stays in that
# file and never becomes a whole-CLI lock in ~/.ai/pools.
set -u

AI_DIR="${AIGI_AI_DIR:-$HOME/.ai}"
HF="$AI_DIR/model-health.json"
TTL=86400
PROBE_TIMEOUT="${AIGI_PROBE_TIMEOUT:-8}"
PLATFORM="${HOOK_PLATFORM:-}"

if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || exit 0
mkdir -p "$AI_DIR" 2>/dev/null || true

now() { date +%s; }
iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

write_json() { # atomic replace of the health file from stdin
  local tmp
  tmp="$(mktemp "$AI_DIR/.model-health.XXXXXX" 2>/dev/null)" || return 1
  if cat > "$tmp" && [ -s "$tmp" ] && jq -e . "$tmp" >/dev/null 2>&1; then mv -f "$tmp" "$HF"; else rm -f "$tmp"; return 1; fi
}
cached() { if [ -s "$HF" ] && jq -e . "$HF" >/dev/null 2>&1; then cat "$HF"; else echo '{}'; fi; }

tmo() { # run with a timeout, wherever timeout lives
  local t
  if [ "${AIGI_SHELL_TIMEOUT:-0}" != 1 ]; then
    for t in timeout gtimeout "$HOME/.local/bin/timeout"; do
      if command -v "$t" >/dev/null 2>&1; then "$t" "$PROBE_TIMEOUT" "$@"; return; fi
    done
  fi
  # No timeout binary (stock macOS before install): run the command as its own
  # process group and kill the whole group at the deadline, exit 124 like timeout.
  ( set -m
    "$@" & pid=$!
    ( sleep "$PROBE_TIMEOUT"; kill -TERM -- -"$pid" 2>/dev/null ) >/dev/null 2>&1 &
    w=$!
    wait "$pid"; rc=$?
    kill "$w" 2>/dev/null
    [ "$rc" -ge 128 ] && rc=124
    exit "$rc" )
}

display_present() {
  case "${AIGI_HEADLESS:-}" in 1) echo false; return;; 0) echo true; return;; esac
  if [ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ]; then echo false; return; fi
  case "$(uname -s 2>/dev/null)" in
    Darwin) [ "$(launchctl managername 2>/dev/null)" = Aqua ] && echo true || echo false;;
    MINGW*|MSYS*|CYGWIN*) echo true;;
    *) [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && echo true || echo false;;
  esac
}

# One probe per CLI, each writing a small JSON object to $out/<cli>.json.
# A CLI may print "logged out" and exit non-zero, so read the output first and
# treat only a timeout (124+) as unknown.
probe_claude() {
  local o rc; o="$(tmo claude auth status </dev/null 2>/dev/null)"; rc=$?
  [ "$rc" -ge 124 ] && { echo '{"status":"unknown"}'; return; }
  printf '%s' "$o" | jq -c 'if .loggedIn == true then {status:"ok"} elif .loggedIn == false then {status:"logged-out"} else {status:"unknown"} end' 2>/dev/null \
    || echo '{"status":"unknown"}'
}
probe_codex() {
  local o plan="unknown"
  o="$(tmo codex login status </dev/null 2>&1)"
  if [ -f "$HOME/.codex/auth.json" ]; then
    plan="$(jq -r 'if (.OPENAI_API_KEY // "") != "" then "api"
                   else (.tokens.id_token // "" | split(".")[1] // "" | gsub("-";"+") | gsub("_";"/")
                         | (. + ("===" | .[0:((4 - (length % 4)) % 4)])) | @base64d | fromjson? // {}
                         | .["https://api.openai.com/auth"].chatgpt_plan_type // "unknown"
                         | if . == "free" then "free" elif . == "unknown" then "unknown" else "paid" end) end' \
      "$HOME/.codex/auth.json" 2>/dev/null || echo unknown)"
  fi
  case "$o" in
    *"Logged in"*) jq -nc --arg p "$plan" '{status:"ok", plan:$p}';;
    *"Not logged in"*|*"not logged in"*) jq -nc --arg p "$plan" '{status:"logged-out", plan:$p}';;
    *) jq -nc --arg p "$plan" '{status:"unknown", plan:$p}';;
  esac
}
probe_grok() {
  local o tier
  local rc; o="$(tmo grok about </dev/null 2>&1)"; rc=$?
  [ "$rc" -ge 124 ] && { echo '{"status":"unknown"}'; return; }
  case "$o" in *"not logged in"*|*"Not logged in"*|*"Please log in"*|*"grok login"*) echo '{"status":"logged-out"}'; return;; esac
  [ "$rc" -ne 0 ] && { echo '{"status":"unknown"}'; return; }
  tier="$(printf '%s\n' "$o" | sed -n 's/^Subscription Tier[[:space:]]*//p' | head -1)"
  case "$tier" in
    "") echo '{"status":"unknown"}';;
    Free|free) echo '{"status":"ok","plan":"free"}';;
    *) echo '{"status":"ok","plan":"paid"}';;
  esac
}
probe_agy() {
  local o rc
  o="$(tmo agy usage </dev/null 2>&1)"; rc=$?
  [ "$rc" -ge 124 ] && { echo '{"status":"unknown"}'; return; }
  case "$o" in *"not logged in"*|*"Not logged in"*|*"agy login"*|*"Please sign in"*) echo '{"status":"logged-out"}'; return;; esac
  [ "$rc" -ne 0 ] && { echo '{"status":"unknown"}'; return; }
  # Lines: "<Pool name>\t<Window> Limit Remaining\t<NN>%\t<ISO reset>". Keep each
  # pool's tightest window: the lowest remaining, with that window's reset.
  printf '%s\n' "$o" | jq -R -s -c '
    [ split("\n")[] | split("\t") | select(length >= 4)
      | {pool: (if (.[0] | test("Gemini"; "i")) then "gemini" elif (.[0] | test("Claude|GPT"; "i")) then "claude-gpt" else (.[0] | ascii_downcase | gsub("[^a-z0-9]+"; "-")) end),
         remaining: (.[2] | gsub("[^0-9]"; "") | tonumber? // null), resetsAt: .[3]} | select(.remaining != null) ]
    | if length == 0 then {status: "unknown"}
      else {status: "ok", pools: (group_by(.pool) | map(min_by(.remaining)) | map({key: .pool, value: {remaining, resetsAt}}) | from_entries)} end' 2>/dev/null \
    || echo '{"status":"unknown"}'
}
login_cmd() { case "$1" in claude) echo "claude auth login";; codex) echo "codex login";; grok) echo "grok login";; agy) echo "agy login";; *) echo "$1 login";; esac; }

refresh() {
  local out roster c
  out="$(mktemp -d "${TMPDIR:-/tmp}/aigi-health.XXXXXX")" || return 1
  roster=""
  if [ -f "$AI_DIR/clis" ]; then roster="$(grep -E '^[a-z0-9-]+$' "$AI_DIR/clis" 2>/dev/null)"; fi
  [ -n "$roster" ] || roster="$(for c in claude codex grok agy; do command -v "$c" >/dev/null 2>&1 && echo "$c"; done)"
  for c in $roster; do
    if [ "${AIGI_NO_PROBE:-0}" = 1 ]; then echo '{"status":"unknown"}' > "$out/$c.json"; continue; fi
    if ! command -v "$c" >/dev/null 2>&1; then echo '{"status":"missing"}' > "$out/$c.json"; continue; fi
    case "$c" in
      claude) probe_claude > "$out/$c.json" &;;
      codex)  probe_codex  > "$out/$c.json" &;;
      grok)   probe_grok   > "$out/$c.json" &;;
      agy)    probe_agy    > "$out/$c.json" &;;
      *)      echo '{"status":"unknown"}' > "$out/$c.json";;
    esac
  done
  wait
  local clis='{}' f name
  for f in "$out"/*.json; do
    [ -f "$f" ] || continue
    name="$(basename "$f" .json)"
    clis="$(jq -c --arg n "$name" --arg l "$(login_cmd "$name")" --slurpfile v "$f" \
      '. + {($n): (($v[0] // {status:"unknown"}) + {login: $l})}' <<<"$clis" 2>/dev/null || echo "$clis")"
  done
  rm -rf "$out"
  # API keys named in the routing data, plus the usual ones: presence only.
  local keys k present='{}'
  keys="$( { [ -f "$AI_DIR/routing/strengths.json" ] && jq -r '.models[].apiKeyEnv // empty' "$AI_DIR/routing/strengths.json" 2>/dev/null; \
             printf '%s\n' OPENAI_API_KEY ANTHROPIC_API_KEY GEMINI_API_KEY XAI_API_KEY; } | sort -u)"
  for k in $keys; do
    case "$k" in *[!A-Z0-9_]*) continue;; esac
    if [ -n "$(printenv "$k" 2>/dev/null | head -c 1)" ]; then present="$(jq -c --arg k "$k" '. + {($k): true}' <<<"$present")"
    else present="$(jq -c --arg k "$k" '. + {($k): false}' <<<"$present")"; fi
  done
  local denials
  denials="$(cached | jq -c '.denials // []')"
  jq -n --argjson clis "$clis" --argjson keys "$present" --argjson d "$denials" \
    --arg at "$(iso)" --argjson ep "$(now)" --argjson disp "$(display_present)" \
    '{schemaVersion: 1, checkedAt: $at, checkedAtEpoch: $ep, display: $disp, clis: $clis, apiKeys: $keys, denials: $d}' | write_json
}

fresh() { local ep; ep="$(cached | jq -r '.checkedAtEpoch // 0')"; [ $(( $(now) - ${ep:-0} )) -lt "$TTL" ]; }

# ---- CLI mode -------------------------------------------------------------
if [ -z "$PLATFORM" ]; then
  quiet=false force=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --refresh) force=true; shift;;
      --quiet) quiet=true; shift;;
      --status) cached | jq .; exit 0;;
      --deny)
        [ $# -ge 4 ] || { echo "usage: model-health.sh --deny <cli> <model> <reason>" >&2; exit 2; }
        cached | jq --arg c "$2" --arg m "$3" --arg r "$4" --arg at "$(date +%Y-%m-%d)" \
          '.denials = ((.denials // []) | map(select(.cli != $c or .model != $m)) + [{cli:$c, model:$m, reason:$r, at:$at}])' | write_json
        exit $?;;
      --clear-denials) cached | jq '.denials = []' | write_json; exit $?;;
      -h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
      *) echo "model-health.sh: unknown option $1" >&2; exit 2;;
    esac
  done
  if $force || ! fresh; then refresh || { $quiet || echo "model-health.sh: could not write $HF" >&2; exit 1; }; fi
  $quiet || cached | jq -r '.clis | to_entries[] | "\(.key): \(.value.status)\(if .value.plan then " (" + .value.plan + ")" else "" end)\(if .value.status == "logged-out" then " — run: " + .value.login else "" end)"'
  exit 0
fi

# ---- Hook mode ------------------------------------------------------------
cat >/dev/null 2>&1 || true
case "$PLATFORM" in claude|codex|cursor) ;; *) exit 0;; esac
fresh || refresh || exit 0
msg="$(cached | jq -r '[.clis | to_entries[] | select(.value.status == "logged-out") | "\(.key) is logged out: run `\(.value.login)`"] | join("; ")')"
if [ -f "$AI_DIR/routing/strengths.json" ]; then
  gen="$(jq -r '.generatedAt // empty' "$AI_DIR/routing/strengths.json" 2>/dev/null)"
  if [ -n "$gen" ]; then
    days="$(jq -nr --arg g "$gen" '((now - ($g + "T00:00:00Z" | fromdateiso8601)) / 86400) | floor' 2>/dev/null || echo 0)"
    [ "${days:-0}" -gt 30 ] && msg="${msg:+$msg; }model routing data is $days days old: run /update-model-routing"
  fi
fi
[ -z "$msg" ] && exit 0
ctx="Model health: $msg. A delegation that needs a logged-out CLI stops instead of falling back (model-pick exits 3); tell the user the command."
if [ "$PLATFORM" = cursor ]; then
  jq -nc --arg c "$ctx" '{additional_context:$c}'
else
  jq -nc --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
fi
exit 0

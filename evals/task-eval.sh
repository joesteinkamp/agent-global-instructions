#!/usr/bin/env bash
# task-eval.sh — run a task-type eval pack against the current project.
#
#   task-eval run      [--pack design] [--config evals/design.json] [--base <url>]
#                      [--before default|none|<url>] [--goal "<text>"] [--out <dir>]
#                      [--author anthropic|google|openai|xai] [--gates-only] [--panel]
#   task-eval detect   # prints the pack the current diff calls for ("design"), or nothing
#   task-eval example  [--pack design] [--write]   # prints a starter config; --write saves a
#                      draft to ~/.ai-context/<repo>-evals/<pack>.json (outside the tree) and prints its path
#   task-eval receipt  [--pack design]   # exit 0 when a passing run covers the current tree
#   task-eval baseline accept <run dir>  # promote a run's "after" capture to the approved baseline
#
# Installed as ~/.ai/task-eval (a shim that execs this file in the checkout).
# Packs live in evals/packs/<name>/. The engine only finds the pack, prepares
# serving and the "before" side, and calls the pack's scripts. A new pack must not
# need an engine change.
#
# Design pack in one line: screenshots for every route × breakpoint × state, before
# and after, then deterministic gates. Writes to ~/.ai-context/<repo>-evals/runs/<id>/
# and never into the project. The last stdout line is the TASK_EVAL result line.
# Exit: 0 pass or with-issues, 1 fail, 2 usage/setup error or a contract-invalid verdict,
# 3 blocked. A graded run with no successful cross-vendor grade is with-issues; a
# --gates-only run can pass its gates but is never a receipt.
set -uo pipefail
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi

# Portable realpath (macOS before 12.3 has no readlink -f).
realpath_() { python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }
SELF="$(realpath_ "${BASH_SOURCE[0]}")"
ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"
PACKS="$ROOT/evals/packs"
AXE_VERSION="4.10.2"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/task-eval"
# What counts as UI: the same two patterns (and overrides) as hooks/quality-nudge.sh,
# so the hook and `task-eval detect` never disagree. test.sh pins them equal.
ui_re="${QUALITY_UI_RE:-\.(tsx?|jsx?|vue|svelte|astro|css|s[ac]ss|less|html?)$|(^|/)(components?|pages|routes|views|layouts|app|ui|styles?)/|(^|/)DESIGN\.json$}"
exclude_re="${QUALITY_EXCLUDE_RE:-(^|/)(docs?|documentation|audits?|artifacts?|verify|screenshots?|reports?|api)/|(^|/)(README|CHANGELOG|CONTRIBUTING|CODE_OF_CONDUCT|SECURITY)(\.[^/]*)?$|\.(md|markdown|mdown|rst|txt|png|jpe?g|gif|webp|pdf)$}"

die() { echo "task-eval: $*" >&2; exit 2; }
need() { [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"; }
# sha256 that works on stock macOS (shasum) as well as GNU (sha256sum).
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }
# timeout(1) is GNU; macOS has gtimeout with coreutils, or nothing.
tmo() { local s="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"
  elif [ -x "$HOME/.local/bin/timeout" ]; then "$HOME/.local/bin/timeout" "$s" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$s" "$@"
  else echo "task-eval: no timeout(1) found; running $1 unbounded" >&2; "$@"; fi; }

repo_root() { git rev-parse --show-toplevel 2>/dev/null; }
repo_name() {
  local d; d="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { basename "$PWD"; return; }
  basename "${d%/.git}"
}
ctx_dir() { echo "$HOME/.ai-context/$(repo_name)-evals"; }

default_branch() {
  local b; b="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "$b"; return; }
  for b in main master; do git rev-parse --verify --quiet "$b" >/dev/null && { echo "$b"; return; }; done
  return 1
}

# The fingerprint a receipt is matched against: HEAD, the working-tree diff, and every
# untracked file's name *and contents* (a rewritten new file must not keep a receipt fresh).
# Empty output means "no fingerprint", and a receipt never matches an empty one.
fingerprint() {
  git rev-parse HEAD >/dev/null 2>&1 || return 0
  local f out top
  top="$(git rev-parse --show-toplevel)"
  # From the repo root, so a run from a subdirectory sees every untracked file.
  out="$( cd "$top" && { git rev-parse HEAD; git diff HEAD
           git ls-files --others --exclude-standard -z | while IFS= read -r -d '' f; do
             printf '%s\n' "$f"; [ -f "$f" ] && sha256 < "$f"; done; } 2>/dev/null | sha256 | cut -c1-16)"
  case "$out" in [0-9a-f]*) echo "$out" ;; esac
}

ui_changed() {   # UI-looking files changed vs the default branch, plus uncommitted ones
  local base; base="$(default_branch)" || base=HEAD
  { git diff --name-only "$(git merge-base HEAD "$base" 2>/dev/null || echo HEAD)" 2>/dev/null
    git diff --name-only HEAD 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sort -u | grep -Ev "$exclude_re" | grep -E "$ui_re"
}

ensure_axe() {
  local f="$CACHE/node_modules/axe-core/axe.min.js"
  if [ ! -f "$f" ]; then
    mkdir -p "$CACHE"
    npm install --silent --no-audit --no-fund --prefix "$CACHE" "axe-core@$AXE_VERSION" >/dev/null 2>&1 \
      || { echo "task-eval: could not install axe-core $AXE_VERSION; G-02 cannot run, so the run will be blocked" >&2; return 0; }
  fi
  export TASK_EVAL_AXE="$f"
}

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }

# serve <dir> <config> → prints the base URL. It runs inside $(…), a subshell, so the
# server PID is appended to $RUN/server.pids, which cleanup() reads.
# These are measurement servers (127.0.0.1, a free port, stopped on exit), not the
# preview server the dev-server rule is about.
serve() {
  local dir="$1" cfg="$2" port static cmd ready pid
  static="$(jq -r '.serve.static // empty' "$cfg")"
  cmd="$(jq -r '.serve.command // empty' "$cfg")"
  port="$(free_port)"
  if [ -n "$static" ]; then
    [ -d "$dir/$static" ] || { echo "task-eval: serve.static dir $static not found in $dir" >&2; return 1; }
    ( cd "$dir/$static" && exec python3 -m http.server "$port" --bind 127.0.0.1 ) >/dev/null 2>&1 &
  elif [ -n "$cmd" ]; then
    ( cd "$dir" && PORT="$port" exec bash -c "${cmd//\{port\}/$port}" ) >"$RUN/serve-$(basename "$dir").log" 2>&1 &
  else
    echo "task-eval: the config has no serve.static or serve.command; pass --base <url>" >&2; return 1
  fi
  pid="$!"; echo "$pid" >> "$RUN/server.pids"
  ready="$(jq -r '.serve.ready // "/"' "$cfg")"
  for _ in $(seq 1 "$(jq -r '.serve.timeoutSec // 60' "$cfg")"); do
    # -f: a 404/500 while the server is still compiling is not "ready".
    curl -sf -o /dev/null --max-time 2 "http://127.0.0.1:$port$ready" && { echo "http://127.0.0.1:$port"; return 0; }
    kill -0 "$pid" 2>/dev/null || { echo "task-eval: the server in $dir exited before answering (see $RUN/serve-$(basename "$dir").log)" >&2; return 1; }
    sleep 1
  done
  echo "task-eval: server in $dir did not answer on :$port within the timeout" >&2; return 1
}

# Kill a process and every descendant (npm → sh → node dev servers are three deep).
kill_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
  kill "$1" 2>/dev/null
}
WT=""; WT_PARENT=""
cleanup() {
  local p
  if [ -n "${RUN:-}" ] && [ -s "$RUN/server.pids" ]; then
    while IFS= read -r p; do [ -n "$p" ] && kill_tree "$p"; done < "$RUN/server.pids"
    rm -f "$RUN/server.pids"; sleep 1
  fi
  if [ -n "$WT" ]; then git worktree remove --force "$WT" >/dev/null 2>&1 || echo "task-eval: could not remove the before worktree $WT" >&2; fi
  [ -n "$WT_PARENT" ] && rmdir "$WT_PARENT" 2>/dev/null
  return 0
}

# ---- the cross-vendor grader (advisory) -------------------------------------
# Routing by the author's model family. A grader is never the author's family.
# Override with TASK_EVAL_GRADER="cli:model" (and TASK_EVAL_PANEL for the second).
# The family is the *model's*, not the CLI's: Opus reached through agy is still Anthropic.
family_of() {   # $1 cli, $2 model
  case "$(echo "${2:-}" | tr '[:upper:]' '[:lower:]')" in
    *claude*|*opus*|*sonnet*|*haiku*|*fable*) echo Anthropic; return ;;
    *gemini*|*gemma*) echo Google; return ;;
    *gpt*|o[0-9]*|*codex*) echo OpenAI; return ;;
    *grok*) echo xAI; return ;;
  esac
  case "$1" in agy) echo Google ;; codex) echo OpenAI ;; claude) echo Anthropic ;; grok) echo xAI ;; *) echo unknown ;; esac
}
# A CLI locked out in ~/.ai/pools is skipped until its reset date passes.
pool_locked() {
  local line; line="$(grep "^$1|" "$HOME/.ai/pools" 2>/dev/null | tail -1)" || return 1
  [ "$(echo "$line" | cut -d'|' -f3)" = locked ] || return 1
  local until; until="$(echo "$line" | cut -d'|' -f4)"
  [ -z "$until" ] || [ "$(date +%Y-%m-%d)" \< "$until" ] || [ "$(date +%Y-%m-%d)" = "$until" ]
}
graders_for() {   # $1 author family (lowercase) → "cli:model" lines, primary first
  case "$1" in
    anthropic) echo "agy:gemini-4-carbon-high"; echo "codex:gpt-6-luna" ;;
    google)    echo "claude:opus"; echo "codex:gpt-6-luna" ;;
    openai|xai) echo "agy:gemini-4-carbon-high"; echo "claude:opus" ;;
  esac
}
# Normalised to anthropic|google|openai|xai; a model or CLI name maps to its family, so
# "--author claude" can't sneak a Claude grader past the same-family check.
norm_family() {
  case "$(echo "$1" | tr '[:upper:]' '[:lower:]')" in
    anthropic|claude*|opus*|sonnet*|haiku*|fable*) echo anthropic ;;
    google|gemini*|agy|antigravity) echo google ;;
    openai|gpt*|codex*|o[0-9]*) echo openai ;;
    xai|grok*) echo xai ;;
    *) return 1 ;;
  esac
}
# Host markers, probed 2026-12-18: Claude Code sets CLAUDECODE; codex sets CODEX_THREAD_ID
# and CODEX_SESSION_ID (agy's headless mode denies the shell a probe needs, and grok was at its usage limit: both need --author). They are inherited, so codex launched from Claude Code carries
# both: exactly one family's marker decides, more than one is ambiguous (pass --author).
detect_family() {
  local found=""
  [ -n "${CLAUDECODE:-}" ] && found="$found anthropic"
  { [ -n "${CODEX_THREAD_ID:-}" ] || [ -n "${CODEX_SESSION_ID:-}" ]; } && found="$found openai"
  # shellcheck disable=SC2086  # deliberate word split of a space-separated list
  set -- $found
  [ $# -eq 1 ] && { echo "$1"; return 0; }
  [ $# -gt 1 ] && echo "task-eval: this shell carries markers for several hosts ($found ); pass --author" >&2
  return 1
}
author_family() {
  local a="${1:-${TASK_EVAL_AUTHOR:-}}"
  [ -z "$a" ] && a="$(detect_family)"
  [ -n "$a" ] || return 1
  norm_family "$a" || { echo "task-eval: unknown author family '$a' (use anthropic|google|openai|xai)" >&2; return 1; }
}

# parse_agy_log <log> → first line none|error|denied|ok, then the response or error text.
# agy prints one JSON object, maybe pretty-printed, maybe after a plain-text line, so it
# is found by decoding, not by line. test.sh calls this directly.
parse_agy_log() {
  python3 -c 'import json,sys
t=open(sys.argv[1]).read(); d=json.JSONDecoder(); hit=None
for i,c in enumerate(t):
    if c != "{": continue
    try: o,_=d.raw_decode(t[i:])
    except Exception: continue
    if isinstance(o,dict) and "response" in o: hit=o
if hit is None: print("none"); sys.exit()
if hit.get("status") == "ERROR" and not hit.get("response"): print("error"); print(str(hit.get("error") or "unknown error")[:200]); sys.exit()
print("denied" if hit.get("denied_actions") else "ok"); print(hit.get("response") or "")' "$1"
}

# mark_weak_grade <verdict.json>: when every grader that ran is a weak fallback
# (TASK_EVAL_WEAK_GRADERS, a model regex), a pass drops to with-issues with a note.
mark_weak_grade() {
  local v="$1" t
  [ -s "$v" ] && jq -e --arg weak "${TASK_EVAL_WEAK_GRADERS:-gpt-6-luna|luna|hydrogen|haiku}" \
     '(.graders | length) > 0 and ([.graders[] | select(.model | test($weak; "i") | not)] | length == 0)' "$v" >/dev/null || return 0
  echo "task-eval: only a weak fallback grader ran; re-grade when the primary is back" >&2
  t="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"
  jq '.graderNote = ([.graderNote // empty, "graded only by a fallback model below T1; re-run when the primary grader is available"] | join("; ")) | if .verdict == "pass" then .verdict = "with-issues" else . end' "$v" > "$t" && mv "$t" "$v"
}

# after_source <top> <config>: "tree" when the served output is this tree, or why not.
# A gitignored serve.static dir with no serve.build may be stale output from before the
# edit, so that run is not a receipt (F-04 for the common static setup).
after_source() {
  local top="$1" cfg="$2" static build
  static="$(jq -r '.serve.static // empty' "$cfg")"; build="$(jq -r '.serve.build // empty' "$cfg")"
  if [ -n "$static" ] && [ -z "$build" ] && git -C "$top" check-ignore -q "$static" 2>/dev/null; then
    echo "unbuilt tree ($static is gitignored and the config sets no serve.build)"; return
  fi
  echo tree
}

# mark_verified <verdict.json> <n>: records how many image codes the last grader read
# back. Fewer than it was shown means it skimmed: a pass drops to with-issues.
mark_verified() {
  local v="$1" n="$2" t; t="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"
  jq --argjson n "$n" '
    .graders[-1].imagesVerified = $n
    | if $n < (.graders[-1].imagesShown // 0) then
        .graderNote = ([.graderNote // empty, "\(.graders[-1].cli) read \($n) of \(.graders[-1].imagesShown) image codes, so it did not look at every screenshot"] | join("; "))
        | (if .verdict == "pass" then .verdict = "with-issues" else . end)
      else . end' "$v" > "$t" && mv "$t" "$v"
}

# merge_grade <verdict.json> <grade json> <cli> <model> <authorFamily> <shown> <total>
# Refs are normalised (an image path or "<id> (diff)" becomes the id), never dropped:
# a finding whose ref still can't be tied to evidence moves to unsourcedFindings, and a
# blocker there still counts. "critical" is folded into "blocker". test.sh calls this
# directly, so the merge is covered without a live grader.
merge_grade() {
  local v="$1" json="$2" cli="$3" model="$4" author="$5" shown="$6" total="$7" tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"
  jq --argjson g "$json" --arg cli "$cli" --arg model "$model" --arg fam "$(family_of "$cli" "$model")" --arg author "$author" \
     --argjson shown "$shown" --argjson total "$total" '
    ([.evidence.screenshots[] | .id, (.id + "~diff")] + [.gates.results[] | .id]) as $refs
    | ([.evidence.screenshots[] | {key: .file, value: .id}, {key: (.id + ".png"), value: .id},
         (select(.diff) | {key: .diff.file, value: (.id + "~diff")}, {key: (.id + "~diff.png"), value: (.id + "~diff")})] | from_entries) as $byfile
    | def norm: (tostring | sub("^\\s+|\\s+$"; "")) as $r
        | if ($refs | index($r)) then $r
          elif ($r | test(" ?\\(diff\\)$")) then ($r | sub(" ?\\(diff\\)$"; "") + "~diff")
          else ([$byfile | to_entries[] | select(. as $e | $r | endswith($e.key))] | sort_by(-(.key | length)) | first | .value) // $r end;
      def sev: (tostring | ascii_downcase) as $x | if $x == "critical" then "blocker" elif (["blocker","high","medium","low"] | index($x)) then $x else "medium" end;
    [ ($g.findings // [])[] | .severity = ((.severity // "medium") | sev) | .evidence.ref = ((.evidence.ref // "") | norm) ] as $all
    | [ $all[] | select(.evidence.ref as $r | ($refs | index($r)) != null or ($r | test("^[^ :]+:[0-9]+$"))) ] as $kept
    | [ $all[] | select(.evidence.ref as $r | ($refs | index($r)) == null and ($r | test("^[^ :]+:[0-9]+$") | not)) ] as $loose
    | .graders += [{cli: $cli, model: $model, family: $fam, authorFamily: $author, sawScreenshots: true,
                    imagesShown: $shown, imagesTotal: $total,
                    verdict: (($g.verdict // "with-issues") | if IN("pass","with-issues","fail") then . else "with-issues" end),
                    overallScore: ($g.overallScore // null),
                    dimensions: ($g.dimensions // {}), findings: $kept, unsourcedFindings: $loose}]
    | .graderStatus = "ran"
    | if .verdict == "pass" and (
          ([.graders[] | (.findings + (.unsourcedFindings // []))[] | select(.severity == "blocker")] | length) > 0
          or ([.graders[] | select(.verdict == "fail")] | length) > 0)
      then .verdict = "with-issues" else . end
  ' "$v" > "$tmp" && mv "$tmp" "$v" || { rm -f "$tmp"; echo "task-eval: could not merge the $cli grade into $v" >&2; return 1; }
}

# grade <run> <pack> <cli:model> <authorFamily>: runs one grader, appends to verdict.json
grade() {
  local run="$1" pack="$2" spec="$3" author="$4" cli model word dir prompt raw json imgs=() lines="" id f total shown
  cli="${spec%%:*}"; model="${spec#*:}"
  command -v "$cli" >/dev/null || { echo "task-eval: grader $cli not installed" >&2; return 1; }
  pool_locked "$cli" && { echo "task-eval: grader $cli is locked out in ~/.ai/pools; skipping" >&2; return 1; }
  dir="$run/grader-$cli"; mkdir -p "$dir"
  # The canary: an image holding a random word. A grader that can't repeat it never
  # looked at the images, and its grade is discarded.
  word="CANARY-$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')"
  node "$PACKS/$pack/canary.mjs" "$word" "$dir/canary.png" >/dev/null 2>&1 || { echo "task-eval: could not render the canary" >&2; return 1; }
  # Every touched "after" shot first, then diffs, up to TASK_EVAL_MAX_IMAGES (default 40).
  # What was left out is recorded on the grade (imagesShown/imagesTotal), never hidden.
  local max="${TASK_EVAL_MAX_IMAGES:-40}" list
  list="$(jq -r '[.evidence.screenshots[] | select(.touched and .error == null)] as $t
                 | ($t[] | [.id, .file] | @tsv), ($t[] | select(.diff) | [.id + "~diff", .diff.file] | @tsv)' "$run/verdict.json")"
  total="$(printf '%s' "$list" | grep -c . || true)"
  # Images are copied into the grader's own dir, and that dir (not the run dir, whose
  # verdict.json and capture.json spell out every gate result) is all it's given.
  # Each copy gets its own random code in a strip above the image; the grader must read
  # every code back, so the verdict can say how many images it really looked at.
  mkdir -p "$dir/img"; : > "$dir/stamp.tsv"; : > "$dir/codes.tsv"
  local code used=" "
  while IFS=$'\t' read -r id f; do
    [ -n "$id" ] && [ -f "$run/$f" ] || continue
    code="$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')"
    case "$used" in *" $code "*) code="$code$RANDOM" ;; esac; used="$used$code "
    printf '%s\t%s\t%s\n' "$run/$f" "$dir/img/$id.png" "$code" >> "$dir/stamp.tsv"
    printf '%s\t%s\n' "$id" "$code" >> "$dir/codes.tsv"
    lines+="- $id: $dir/img/$id.png"$'\n'; imgs+=("$dir/img/$id.png")
  done < <(printf '%s\n' "$list" | head -"$max")
  shown="${#imgs[@]}"
  node "$PACKS/$pack/stamp.mjs" "$dir/stamp.tsv" >/dev/null 2>&1 || { echo "task-eval: could not stamp the grader's images" >&2; return 1; }
  lines+="- canary: $dir/canary.png"$'\n'; imgs+=("$dir/canary.png")
  local design="none" gates
  # The grader works in its own dir: the design brief is copied in, so nothing in the
  # repo (the goldens' expected.json, the run's verdict.json) is in its reach.
  [ -f "$TOP/DESIGN.md" ] && cp "$TOP/DESIGN.md" "$dir/DESIGN.md" && design="$dir/DESIGN.md (read it)"
  # Gate details quote the page (console text, selectors): page-controlled text. They go
  # inside a fenced data block, and TASK_EVAL_BLIND_GATES=1 leaves them out entirely (the
  # live golden uses it, so the grader can't learn the planted defects from text).
  if [ "${TASK_EVAL_BLIND_GATES:-0}" = 1 ]; then gates="(withheld for this run: judge from the images alone)"
  else gates="$(jq -r '.gates.results[] | "- \(.id) \(.name): \(.status) — \(.detail | gsub("[\u0000-\u001f`]"; " ") | gsub("<<<|>>>"; " "))"' "$run/verdict.json")"; fi
  # One pass over the template, so a {{...}} inside the goal or a gate detail is never expanded.
  prompt="$(GOAL="$(jq -r '.goal // "not stated" | gsub("<<<|>>>"; " ")' "$run/verdict.json")" DESIGN_MD="$design" GATES="$gates" IMAGES="$lines" \
            python3 -c 'import os,re,sys; t=sys.stdin.read()
print(re.sub(r"\{\{(GOAL|DESIGN_MD|GATES|IMAGES)\}\}", lambda m: os.environ[m.group(1)], t))' < "$PACKS/$pack/grade.md")"
  case "$cli" in
    agy)
      ( cd "$dir" && tmo 900 agy --model "$model" --disable-slash-commands --output-format json \
          -p "Read files with your file-view tool only. Run no shell commands and write no files. Your working directory is $dir.

$prompt" ) > "$dir/log" 2>"$dir/stderr" < /dev/null
      # agy prints one JSON object, maybe pretty-printed, maybe after a plain-text line.
      # Find it by decoding, not by line. No object means it crashed or timed out; one with
      # denied_actions means it tried what the read-only brief ruled out: discard either.
      local agyout; agyout="$(parse_agy_log "$dir/log")"
      case "$(printf '%s\n' "$agyout" | head -1)" in
        none) echo "task-eval: grader $spec printed no result (crash or timeout; see $dir/log)" >&2; return 1 ;;
        error) echo "task-eval: grader $spec errored: $(printf '%s\n' "$agyout" | sed -n 2p)" >&2; return 1 ;;
        denied) echo "task-eval: grader $spec attempted denied actions (see $dir/log); its grade is discarded" >&2; return 1 ;;
      esac
      raw="$(printf '%s\n' "$agyout" | tail -n +2)" ;;
    codex)
      ( cd "$dir" && tmo 900 codex exec --skip-git-repo-check --sandbox read-only -m "$model" \
          --output-last-message "$dir/last.txt" "$prompt" -i "${imgs[@]}" ) > "$dir/log" 2>&1 < /dev/null
      raw="$(cat "$dir/last.txt" 2>/dev/null)" ;;
    claude)
      ( cd "$dir" && tmo 900 claude -p --model "$model" --allowedTools Read -- "$prompt" ) > "$dir/log" 2>"$dir/stderr" < /dev/null
      raw="$(cat "$dir/log")" ;;
    *) echo "task-eval: no dispatch for grader $cli" >&2; return 1 ;;
  esac
  json="$(printf '%s' "$raw" | python3 -c 'import sys,json
t=sys.stdin.read(); d=json.JSONDecoder(); best=None
for i,c in enumerate(t):
    if c != "{": continue
    try: o,_=d.raw_decode(t[i:])
    except Exception: continue
    if isinstance(o,dict) and "canary" in o: best=o
if best is None: sys.exit(1)
print(json.dumps(best))')" || { echo "task-eval: grader $spec returned no JSON (see $dir/log)" >&2; return 1; }
  printf '%s' "$json" > "$dir/grade.json"
  # The random digits are the secret; a grader that drops the "CANARY-" label still read it.
  if [ "$(jq -r '.canary // "" | tostring' <<<"$json" | tr -cd '0-9')" != "$(printf '%s' "$word" | tr -cd '0-9')" ]; then
    echo "task-eval: grader $spec failed the canary (it did not look at the images); its grade is discarded" >&2; return 1
  fi
  merge_grade "$run/verdict.json" "$json" "$cli" "$model" "$author" "$shown" "$total" || return 1
  # How many image codes it read back correctly.
  local verified
  verified="$(jq -r --rawfile codes "$dir/codes.tsv" '
    ($codes | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: .[1]}) | from_entries) as $want
    | (.seen // {}) as $seen
    | [$want | to_entries[] | select((($seen[.key] // "") | tostring | gsub("[^0-9]"; "")) == .value)] | length' <<<"$json" 2>/dev/null || echo 0)"
  mark_verified "$run/verdict.json" "$verified"
}

result_line() {
  jq -r --arg run "$1" '
    ([.gates.results[] | select(.hard)]) as $h
    | "TASK_EVAL pack=\(.pack) verdict=\(.verdict) gates=\([$h[] | select(.status != "fail")] | length)/\($h | length) screenshots=\([.evidence.screenshots[] | select(.error == null)] | length) score=\(if (.graders | length) > 0 then ([.graders[] | "\(.overallScore // "?")/100"] | join(",")) else "none" end) grader=\(if (.graders | length) > 0 then ([.graders[] | "\(.cli):\(.model)"] | join(",")) else .graderStatus end) run=\($run)"' "$1/verdict.json"
}

cmd_detect() { ui_changed >/dev/null && echo design; return 0; }

cmd_receipt() {
  local pack="design" latest fp
  [ "${1:-}" = "--pack" ] && { need --pack "${2:-}"; pack="$2"; }
  # Run ids start with a timestamp, so the last one in sort order is the newest.
  latest="$(find "$(ctx_dir)/runs" -mindepth 1 -maxdepth 1 -type d -name "*-$pack" 2>/dev/null | sort | tail -1)"
  [ -n "$latest" ] && [ -f "$latest/verdict.json" ] || { echo "no $pack eval run for $(repo_name)"; return 1; }
  fp="$(fingerprint)"
  [ -n "$fp" ] || { echo "no fingerprint for this tree (not a git repo?), so no receipt can match"; return 1; }
  local v g src
  v="$(jq -r .verdict "$latest/verdict.json")"; g="$(jq -r .graderStatus "$latest/verdict.json")"
  src="$(jq -r '.repo.afterSource // "tree"' "$latest/verdict.json")"
  [ "$(jq -r '.repo.fingerprint // empty' "$latest/verdict.json")" = "$fp" ] || { echo "stale: $latest was run against a different tree"; return 1; }
  [ "$src" = tree ] || { echo "not a receipt: $latest captured $src, not this tree"; return 1; }
  "$ROOT/evals/check-verdict.sh" "$latest/verdict.json" >/dev/null || { echo "not a receipt: $latest failed its contract"; return 1; }
  case "$v" in
    pass|with-issues)
      [ "$g" = not-run ] && { echo "not a receipt: $latest was a --gates-only run (no cross-vendor grade)"; return 1; }
      echo "fresh: $latest ($v, grader $g)"; return 0 ;;
    *) echo "current but $v: $latest — fix and re-run before handing off"; return 1 ;;
  esac
}

cmd_baseline() {
  [ "${1:-}" = "accept" ] && [ -n "${2:-}" ] || die "usage: task-eval baseline accept <run dir>"
  local run="$2" dst pack v
  [ -f "$run/after/capture.json" ] || die "$run has no after/capture.json"
  "$ROOT/evals/check-verdict.sh" "$run/verdict.json" >/dev/null || die "$run/verdict.json is missing or fails its contract"
  pack="$(jq -r '.pack // empty' "$run/verdict.json")"; v="$(jq -r .verdict "$run/verdict.json")"
  case "$pack" in ""|*/*|.*) die "$run/verdict.json names no usable pack" ;; esac
  case "$v" in pass|with-issues) ;; *) die "won't promote a $v run to the baseline" ;; esac
  dst="$(ctx_dir)/baselines/$pack"
  rm -rf "$dst.new"; mkdir -p "$(dirname "$dst")"; cp -R "$run/after" "$dst.new"
  rm -rf "$dst"; mv "$dst.new" "$dst"
  echo "baseline: $dst"
}

cmd_run() {
  local pack="design" cfg="" base="" before="default" goal="" out="" author="" gates_only=0 panel=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --pack) need --pack "${2:-}"; pack="$2"; shift 2 ;;
      --config) need --config "${2:-}"; cfg="$2"; shift 2 ;;
      --base) need --base "${2:-}"; base="$2"; shift 2 ;;
      --before) need --before "${2:-}"; before="$2"; shift 2 ;;
      --goal) need --goal "${2:-}"; goal="$2"; shift 2 ;;
      --out) need --out "${2:-}"; out="$2"; shift 2 ;;
      --author) need --author "${2:-}"; author="$2"; shift 2 ;;
      --gates-only) gates_only=1; shift ;;
      --panel) panel=1; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -d "$PACKS/$pack" ] || die "no pack named $pack (have: $(for d in "$PACKS"/*/; do d="${d%/}"; printf '%s ' "${d##*/}"; done))"
  local top; top="$(repo_root || pwd)"; TOP="$top"
  # The project's committed config wins; a draft outside the tree (written by /verify while
  # the project has none, so nothing lands in git status) is the fallback.
  if [ -z "$cfg" ]; then
    cfg="$top/evals/$pack.json"; [ -f "$cfg" ] || cfg="$(ctx_dir)/$pack.json"
  fi
  [ -f "$cfg" ] || die "no config at $top/evals/$pack.json or $(ctx_dir)/$pack.json — write a draft with: ~/.ai/task-eval example --write"
  cfg="$(realpath_ "$cfg")"
  command -v node >/dev/null && command -v jq >/dev/null || die "needs node and jq"
  export NODE_PATH="${NODE_PATH:-$(npm root -g 2>/dev/null)}"

  # The pid keeps two runs started in the same second apart; the id still sorts by time.
  RUN="${out:-$(ctx_dir)/runs/$(date +%Y%m%d-%H%M%S)-$$-$pack}"
  mkdir -p "$RUN"
  trap cleanup EXIT
  ensure_axe

  # after: the working tree as it is now, built first when the config says how, so a
  # stale dist/ is never captured and stamped with this tree's fingerprint.
  local after_src="tree" bcmd; bcmd="$(jq -r '.serve.build // empty' "$cfg")"
  if [ -z "$base" ]; then
    if [ -n "$bcmd" ]; then
      ( cd "$top" && bash -c "$bcmd" ) >"$RUN/build-after.log" 2>&1 || die "serve.build failed in $top (see $RUN/build-after.log)"
    fi
    after_src="$(after_source "$top" "$cfg")"
    [ "$after_src" = tree ] || echo "task-eval: $after_src: this run may show stale output and won't be a receipt; add \"build\" to serve" >&2
    base="$(serve "$top" "$cfg")" || exit 2
  else
    after_src="external url $base"
  fi
  node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$base" --out "$RUN" --label after || die "after capture crashed"

  # before: an approved baseline wins, then the default branch, unless told otherwise
  local before_src="none" bl; bl="$(ctx_dir)/baselines/$pack"
  if [ "$before" = "default" ] && [ -f "$bl/capture.json" ]; then
    cp -R "$bl" "$RUN/before"; before_src="approved baseline ($bl)"
  elif [ "$before" = "default" ]; then
    local db; db="$(default_branch)" || db=""
    if [ -n "$db" ] && git rev-parse --git-dir >/dev/null 2>&1; then
      WT_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/task-eval-before.XXXXXX")"; WT="$WT_PARENT/tree"
      [ "$(git rev-parse "$db")" = "$(git rev-parse HEAD)" ] && echo "task-eval: HEAD is the default branch ($db), so 'before' is the last commit and only uncommitted changes show as change" >&2
      if git worktree add --detach "$WT" "$db" >/dev/null 2>&1; then
        # A dev server needs dependencies the clean tree doesn't have; borrow the current ones.
        [ -d "$top/node_modules" ] && [ ! -e "$WT/node_modules" ] && ln -s "$top/node_modules" "$WT/node_modules"
        local bbase
        if [ -n "$bcmd" ] && ! ( cd "$WT" && bash -c "$bcmd" ) >"$RUN/build-before.log" 2>&1; then
          echo "task-eval: serve.build failed on $db (see $RUN/build-before.log); no 'before' capture" >&2; before_src="failed: build on $db"
        elif bbase="$(serve "$WT" "$cfg")"; then
          if node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$bbase" --out "$RUN" --label before; then before_src="default branch ($db @ $(git rev-parse --short "$db"))"
          else before_src="failed: capture on $db"; fi
        else before_src="failed: serve on $db"; fi
      else WT=""; before_src="failed: worktree for $db"; fi
    fi
  elif [ "$before" != "none" ]; then
    node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$before" --out "$RUN" --label before && before_src="$before"
  fi

  jq -n --arg name "$(repo_name)" --arg sha "$(git rev-parse --short HEAD 2>/dev/null)" --arg fp "$(fingerprint)" \
        --arg src "$before_src" --arg asrc "$after_src" --arg goal "$goal" \
        '{repo: {name: $name, sha: $sha, fingerprint: $fp, afterSource: $asrc}, beforeSource: $src, goal: (if $goal == "" then null else $goal end)}' > "$RUN/meta.json"
  # gates.mjs exits by verdict; the verdict itself is read back from verdict.json below.
  node "$PACKS/$pack/gates.mjs" --config "$cfg" --run "$RUN" --meta "$RUN/meta.json" >/dev/null || true
  [ -f "$RUN/verdict.json" ] || die "the $pack pack wrote no verdict.json"

  # Grade only work that got past the gates' evidence check; a blocked run has nothing to look at.
  if [ "$gates_only" = 0 ] && [ -f "$PACKS/$pack/grade.md" ] && [ "$(jq -r .verdict "$RUN/verdict.json")" != blocked ]; then
    local fam specs spec ok=0 want=1 why=""
    [ "$panel" = 1 ] && want=2
    if fam="$(author_family "$author")"; then
      specs="$( { [ -n "${TASK_EVAL_GRADER:-}" ] && echo "$TASK_EVAL_GRADER" && echo "${TASK_EVAL_PANEL:-}"; } || graders_for "$fam")"
      [ -n "$specs" ] || why="no grader is routed for author family $fam (use anthropic|google|openai|xai)"
      # Try each in order until enough graders succeed: a missing or failing primary falls
      # through to the next one instead of ending grading.
      while IFS= read -r spec; do
        [ -n "$spec" ] || continue
        [ "$ok" -ge "$want" ] && break
        [ "$(family_of "${spec%%:*}" "${spec#*:}" | tr '[:upper:]' '[:lower:]')" = "$fam" ] && { echo "task-eval: skipping $spec, same family as the author" >&2; continue; }
        grade "$RUN" "$pack" "$spec" "$(echo "${fam:0:1}" | tr '[:lower:]' '[:upper:]')${fam:1}" && ok=$((ok+1))
      done <<<"$specs"
      [ "$ok" -gt 0 ] || why="${why:-every grader failed or was skipped (see stderr above)}"
    else
      why="author model family unknown; pass --author anthropic|google|openai|xai"
    fi
    # A fallback model below T1 grades, but can miss what the primary would catch (GPT-6
    # Luna failed the live golden: no blocker on the bad page). A pass it alone graded
    # drops to with-issues and says to re-grade. TASK_EVAL_WEAK_GRADERS is a model regex.
    [ "$ok" -gt 0 ] && mark_weak_grade "$RUN/verdict.json"
    # Grading is advisory, but an ungraded run never reads as a clean pass: it drops to
    # with-issues and says why, so the TASK_EVAL line and the receipt both show it.
    if [ "$ok" = 0 ]; then
      echo "task-eval: no cross-vendor grade: $why" >&2
      local t; t="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"
      jq --arg why "$why" '.graderStatus = "failed" | .graderNote = $why | if .verdict == "pass" then .verdict = "with-issues" else . end' "$RUN/verdict.json" > "$t" && mv "$t" "$RUN/verdict.json"
    fi
  fi
  local invalid=0
  if ! "$ROOT/evals/check-verdict.sh" "$RUN/verdict.json" >"$RUN/contract.txt" 2>&1; then
    invalid=1; echo "task-eval: verdict.json failed its contract:" >&2; cat "$RUN/contract.txt" >&2
  fi
  node "$PACKS/$pack/report.mjs" --run "$RUN" >/dev/null || echo "task-eval: report.mjs failed" >&2
  echo "report: $RUN/report.html"
  # A contract-invalid verdict is never reported as its claimed verdict.
  if [ "$invalid" = 1 ]; then
    # Mark it on disk too, so the hook and receipt never read the claimed verdict.
    local t; t="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"
    jq --rawfile c "$RUN/contract.txt" '.contractErrors = ($c | split("\n") | map(select(length > 0)))' "$RUN/verdict.json" > "$t" 2>/dev/null && mv "$t" "$RUN/verdict.json" || rm -f "$t"
    { result_line "$RUN" 2>/dev/null || echo "TASK_EVAL pack=$pack verdict=x run=$RUN"; } | sed 's/ verdict=[^ ]* / verdict=invalid /'; return 2
  fi
  result_line "$RUN"
  case "$(jq -r .verdict "$RUN/verdict.json")" in pass|with-issues) return 0 ;; blocked) return 3 ;; *) return 1 ;; esac
}

case "${1:-}" in
  run) shift; cmd_run "$@" ;;
  detect) shift; cmd_detect "$@" ;;
  example) shift; p="design"; w=0
    while [ $# -gt 0 ]; do case "$1" in --pack) need --pack "${2:-}"; p="$2"; shift 2 ;; --write) w=1; shift ;; *) die "unknown option $1" ;; esac; done
    [ -f "$PACKS/$p/config.example.json" ] || die "no example for pack $p"
    if [ "$w" = 1 ]; then
      # A draft outside the project tree, which run falls back to; never overwrites.
      d="$(ctx_dir)/$p.json"; [ -e "$d" ] && die "$d already exists; edit it"
      mkdir -p "$(ctx_dir)" && cp "$PACKS/$p/config.example.json" "$d" && echo "$d"
    else cat "$PACKS/$p/config.example.json"; fi ;;
  receipt) shift; cmd_receipt "$@" ;;
  baseline) shift; cmd_baseline "$@" ;;
  -h|--help|"") sed -n '2,/^set -uo/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command $1" ;;
esac

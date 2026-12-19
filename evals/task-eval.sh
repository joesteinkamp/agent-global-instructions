#!/usr/bin/env bash
# task-eval.sh — run a task-type eval pack against the current project.
#
#   task-eval run      [--pack design] [--config evals/design.json] [--base <url>]
#                      [--before default|none|<url>] [--goal "<text>"] [--out <dir>]
#                      [--author anthropic|google|openai|xai] [--gates-only] [--panel]
#   task-eval detect   # prints the pack the current diff calls for ("design"), or nothing
#   task-eval example  [--pack design]   # prints a starter config for evals/<pack>.json
#   task-eval receipt  [--pack design]   # exit 0 when a run covers the current tree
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
# Exit: 0 pass, 1 fail, 2 usage/setup error, 3 blocked.
set -uo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"
PACKS="$ROOT/evals/packs"
AXE_VERSION="4.10.2"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/task-eval"
UI_RE='\.(css|scss|sass|less|html|htm|vue|svelte|astro|jsx|tsx|mdx)$|(^|/)(components|pages|app|routes|views|layouts|styles|ui)/'

die() { echo "task-eval: $*" >&2; exit 2; }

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

# The fingerprint a receipt is matched against: HEAD plus the working-tree diff.
fingerprint() {
  { git rev-parse HEAD 2>/dev/null; git diff HEAD 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sha256sum | cut -c1-16
}

ui_changed() {   # UI-looking files changed vs the default branch, plus uncommitted ones
  local base; base="$(default_branch)" || base=HEAD
  { git diff --name-only "$(git merge-base HEAD "$base" 2>/dev/null || echo HEAD)" 2>/dev/null
    git diff --name-only HEAD 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sort -u | grep -E "$UI_RE"
}

ensure_axe() {
  local f="$CACHE/node_modules/axe-core/axe.min.js"
  if [ ! -f "$f" ]; then
    mkdir -p "$CACHE"
    npm install --silent --no-audit --no-fund --prefix "$CACHE" "axe-core@$AXE_VERSION" >/dev/null 2>&1 \
      || { echo "task-eval: could not install axe-core $AXE_VERSION; G-02 will warn" >&2; return 0; }
  fi
  export TASK_EVAL_AXE="$f"
}

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }

# serve <dir> <config> → prints the base URL; the server PID lands in $SERVE_PIDS.
SERVE_PIDS=()
serve() {
  local dir="$1" cfg="$2" port static cmd ready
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
  SERVE_PIDS+=("$!")
  ready="$(jq -r '.serve.ready // "/"' "$cfg")"
  for _ in $(seq 1 "$(jq -r '.serve.timeoutSec // 60' "$cfg")"); do
    curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$port$ready" && { echo "http://127.0.0.1:$port"; return 0; }
    sleep 1
  done
  echo "task-eval: server in $dir did not answer on :$port within the timeout" >&2; return 1
}

WT=""
cleanup() {
  local p
  for p in "${SERVE_PIDS[@]}"; do pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; done
  [ -n "$WT" ] && git worktree remove --force "$WT" >/dev/null 2>&1
  return 0
}

# ---- the cross-vendor grader (advisory) -------------------------------------
# Routing by the author's model family. A grader is never the author's family.
# Override with TASK_EVAL_GRADER="cli:model" (and TASK_EVAL_PANEL for the second).
family_of() { case "$1" in agy) echo Google ;; codex) echo OpenAI ;; claude) echo Anthropic ;; grok) echo xAI ;; *) echo unknown ;; esac; }
graders_for() {   # $1 author family (lowercase) → "cli:model" lines, primary first
  case "$1" in
    anthropic) echo "agy:gemini-4-carbon-high"; echo "codex:gpt-6-luna" ;;
    google)    echo "claude:opus"; echo "codex:gpt-6-luna" ;;
    openai|xai) echo "agy:gemini-4-carbon-high"; echo "claude:opus" ;;
  esac
}
author_family() {
  [ -n "${1:-}" ] && { echo "$1" | tr '[:upper:]' '[:lower:]'; return; }
  [ -n "${TASK_EVAL_AUTHOR:-}" ] && { echo "$TASK_EVAL_AUTHOR" | tr '[:upper:]' '[:lower:]'; return; }
  [ -n "${CLAUDECODE:-}" ] && { echo anthropic; return; }
  return 1
}

# grade <run> <pack> <cli:model> <authorFamily>: runs one grader, appends to verdict.json
grade() {
  local run="$1" pack="$2" spec="$3" author="$4" cli model word dir prompt raw json imgs=() lines="" id f
  cli="${spec%%:*}"; model="${spec#*:}"
  command -v "$cli" >/dev/null || { echo "task-eval: grader $cli not installed" >&2; return 1; }
  dir="$run/grader-$cli"; mkdir -p "$dir"
  # The canary: an image holding a random word. A grader that can't repeat it never
  # looked at the images, and its grade is discarded.
  word="CANARY-$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')"
  node "$PACKS/$pack/canary.mjs" "$word" "$dir/canary.png" >/dev/null 2>&1 || { echo "task-eval: could not render the canary" >&2; return 1; }
  while IFS=$'\t' read -r id f; do
    [ -f "$run/$f" ] || continue
    lines+="- $id: $run/$f"$'\n'; imgs+=("$run/$f")
  done < <(jq -r '.evidence.screenshots[] | select(.touched and .error == null) | ([.id, .file] | @tsv), (if .diff then ([.id + " (diff)", .diff.file] | @tsv) else empty end)' "$run/verdict.json" | head -16)
  lines+="- canary: $dir/canary.png"$'\n'; imgs+=("$dir/canary.png")
  local design="none"; [ -f "$TOP/DESIGN.md" ] && design="$TOP/DESIGN.md (read it)"
  prompt="$(GOAL="$(jq -r '.goal // "not stated"' "$run/verdict.json")" DESIGN_MD="$design" \
            GATES="$(jq -r '.gates.results[] | "- \(.id) \(.name): \(.status) — \(.detail)"' "$run/verdict.json")" IMAGES="$lines" \
            python3 -c 'import os,sys; t=sys.stdin.read()
for k in ("GOAL","DESIGN_MD","GATES","IMAGES"): t=t.replace("{{"+k+"}}", os.environ[k])
print(t)' < "$PACKS/$pack/grade.md")"
  case "$cli" in
    agy)
      ( cd "$TOP" && timeout 900 agy --model "$model" --add-dir "$run" --disable-slash-commands --output-format json \
          -p "Read files with your file-view tool only. Run no shell commands and write no files. Your working directory is $TOP.

$prompt" ) > "$dir/log" 2>&1
      raw="$(grep '^{' "$dir/log" | tail -1 | jq -r '.response // empty')" ;;
    codex)
      ( cd "$run" && timeout 900 codex exec --skip-git-repo-check --sandbox read-only -m "$model" \
          --output-last-message "$dir/last.txt" "$prompt" -i "${imgs[@]}" ) > "$dir/log" 2>&1 < /dev/null
      raw="$(cat "$dir/last.txt" 2>/dev/null)" ;;
    claude)
      ( cd "$run" && timeout 900 claude -p --model "$model" --allowedTools Read -- "$prompt" ) > "$dir/log" 2>&1 < /dev/null
      raw="$(cat "$dir/log")" ;;
    *) echo "task-eval: no dispatch for grader $cli" >&2; return 1 ;;
  esac
  json="$(printf '%s' "$raw" | python3 -c 'import sys,json,re
t=sys.stdin.read(); m=re.search(r"\{.*\}", t, re.S)
try: print(json.dumps(json.loads(m.group(0))))
except Exception: sys.exit(1)')" || { echo "task-eval: grader $spec returned no JSON (see $dir/log)" >&2; return 1; }
  printf '%s' "$json" > "$dir/grade.json"
  if [ "$(jq -r '.canary // ""' <<<"$json")" != "$word" ]; then
    echo "task-eval: grader $spec failed the canary (it did not look at the images); its grade is discarded" >&2; return 1
  fi
  local tmp; tmp="$(mktemp)"
  jq --argjson g "$json" --arg cli "$cli" --arg model "$model" --arg fam "$(family_of "$cli")" --arg author "$author" '
    ([.evidence.screenshots[] | .id, (.id + " (diff)")] + [.gates.results[] | .id]) as $refs
    | ($g.findings // []) as $all
    | [ $all[] | select(((.evidence.ref // "") | tostring) as $r | ($refs | index($r)) != null or ($r | test("^[^ :]+:[0-9]+$"))) ] as $kept
    | .graders += [{cli: $cli, model: $model, family: $fam, authorFamily: $author, sawScreenshots: true,
                    verdict: ($g.verdict // "with-issues"), overallScore: ($g.overallScore // null),
                    dimensions: ($g.dimensions // {}), findings: $kept, droppedUnsourced: (($all | length) - ($kept | length))}]
    | .graderStatus = "ran"
    | if .verdict == "pass" and ([.graders[].findings[] | select(.severity == "blocker")] | length) > 0 then .verdict = "with-issues" else . end
  ' "$run/verdict.json" > "$tmp" && mv "$tmp" "$run/verdict.json"
}

result_line() {
  jq -r --arg run "$1" '
    ([.gates.results[] | select(.hard)]) as $h
    | "TASK_EVAL pack=\(.pack) verdict=\(.verdict) gates=\([$h[] | select(.status == "pass")] | length)/\($h | length) screenshots=\([.evidence.screenshots[] | select(.error == null)] | length) score=\(if (.graders | length) > 0 then "\(.graders[0].overallScore // "?")/100" else "none" end) grader=\(if (.graders | length) > 0 then ([.graders[] | "\(.cli):\(.model)"] | join(",")) else .graderStatus end) run=\($run)"' "$1/verdict.json"
}

cmd_detect() { ui_changed >/dev/null && echo design; return 0; }

cmd_receipt() {
  local pack="design" latest fp
  [ "${1:-}" = "--pack" ] && pack="$2"
  # Run ids start with a timestamp, so the last one in sort order is the newest.
  latest="$(find "$(ctx_dir)/runs" -mindepth 1 -maxdepth 1 -type d -name "*-$pack" 2>/dev/null | sort | tail -1)"
  [ -n "$latest" ] && [ -f "$latest/verdict.json" ] || { echo "no $pack eval run for $(repo_name)"; return 1; }
  fp="$(fingerprint)"
  if [ "$(jq -r '.repo.fingerprint // empty' "$latest/verdict.json")" = "$fp" ]; then
    echo "fresh: $latest ($(jq -r .verdict "$latest/verdict.json"))"; return 0
  fi
  echo "stale: $latest was run against a different tree"; return 1
}

cmd_baseline() {
  [ "${1:-}" = "accept" ] && [ -n "${2:-}" ] || die "usage: task-eval baseline accept <run dir>"
  local run="$2" dst; dst="$(ctx_dir)/baselines/$(jq -r .pack "$run/verdict.json")"
  [ -f "$run/after/capture.json" ] || die "$run has no after/capture.json"
  rm -rf "$dst.new"; mkdir -p "$(dirname "$dst")"; cp -R "$run/after" "$dst.new"
  rm -rf "$dst"; mv "$dst.new" "$dst"
  echo "baseline: $dst"
}

cmd_run() {
  local pack="design" cfg="" base="" before="default" goal="" out="" author="" gates_only=0 panel=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --pack) pack="$2"; shift 2 ;;
      --config) cfg="$2"; shift 2 ;;
      --base) base="$2"; shift 2 ;;
      --before) before="$2"; shift 2 ;;
      --goal) goal="$2"; shift 2 ;;
      --out) out="$2"; shift 2 ;;
      --author) author="$2"; shift 2 ;;
      --gates-only) gates_only=1; shift ;;
      --panel) panel=1; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -d "$PACKS/$pack" ] || die "no pack named $pack (have: $(for d in "$PACKS"/*/; do d="${d%/}"; printf '%s ' "${d##*/}"; done))"
  local top; top="$(repo_root || pwd)"; TOP="$top"
  cfg="${cfg:-$top/evals/$pack.json}"
  [ -f "$cfg" ] || die "no config at $cfg — copy $PACKS/$pack/config.example.json there and list your routes"
  cfg="$(readlink -f "$cfg")"
  command -v node >/dev/null && command -v jq >/dev/null || die "needs node and jq"
  export NODE_PATH="${NODE_PATH:-$(npm root -g 2>/dev/null)}"

  RUN="${out:-$(ctx_dir)/runs/$(date +%Y%m%d-%H%M%S)-$pack}"
  mkdir -p "$RUN"
  trap cleanup EXIT
  ensure_axe

  # after: the working tree as it is now
  if [ -z "$base" ]; then base="$(serve "$top" "$cfg")" || exit 2; fi
  node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$base" --out "$RUN" --label after || die "after capture crashed"

  # before: an approved baseline wins, then the default branch, unless told otherwise
  local before_src="none" bl; bl="$(ctx_dir)/baselines/$pack"
  if [ "$before" = "default" ] && [ -f "$bl/capture.json" ]; then
    cp -R "$bl" "$RUN/before"; before_src="approved baseline ($bl)"
  elif [ "$before" = "default" ]; then
    local db; db="$(default_branch)" || db=""
    if [ -n "$db" ] && git rev-parse --git-dir >/dev/null 2>&1; then
      WT="$(mktemp -d "${TMPDIR:-/tmp}/task-eval-before.XXXXXX")"; rmdir "$WT"
      if git worktree add --detach "$WT" "$db" >/dev/null 2>&1; then
        # A dev server needs dependencies the clean tree doesn't have; borrow the current ones.
        [ -d "$top/node_modules" ] && [ ! -e "$WT/node_modules" ] && ln -s "$top/node_modules" "$WT/node_modules"
        local bcmd; bcmd="$(jq -r '.serve.build // empty' "$cfg")"
        [ -n "$bcmd" ] && ( cd "$WT" && bash -c "$bcmd" ) >"$RUN/build-before.log" 2>&1
        local bbase
        if bbase="$(serve "$WT" "$cfg")"; then
          node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$bbase" --out "$RUN" --label before && before_src="default branch ($db @ $(git rev-parse --short "$db"))"
        fi
      else WT=""; fi
    fi
  elif [ "$before" != "none" ]; then
    node "$PACKS/$pack/capture.mjs" --config "$cfg" --base "$before" --out "$RUN" --label before && before_src="$before"
  fi

  jq -n --arg name "$(repo_name)" --arg sha "$(git rev-parse --short HEAD 2>/dev/null)" --arg fp "$(fingerprint)" \
        --arg src "$before_src" --arg goal "$goal" \
        '{repo: {name: $name, sha: $sha, fingerprint: $fp}, beforeSource: $src, goal: (if $goal == "" then null else $goal end)}' > "$RUN/meta.json"
  # gates.mjs exits by verdict; the verdict itself is read back from verdict.json below.
  node "$PACKS/$pack/gates.mjs" --config "$cfg" --run "$RUN" --meta "$RUN/meta.json" >/dev/null || true
  [ -f "$RUN/verdict.json" ] || die "the $pack pack wrote no verdict.json"

  # Grade only work that got past the gates' evidence check; a blocked run has nothing to look at.
  if [ "$gates_only" = 0 ] && [ -f "$PACKS/$pack/grade.md" ] && [ "$(jq -r .verdict "$RUN/verdict.json")" != blocked ]; then
    local fam specs spec n=0
    if fam="$(author_family "$author")"; then
      specs="$( { [ -n "${TASK_EVAL_GRADER:-}" ] && echo "$TASK_EVAL_GRADER" && echo "${TASK_EVAL_PANEL:-}"; } || graders_for "$fam")"
      while IFS= read -r spec; do
        [ -n "$spec" ] || continue
        n=$((n+1)); [ "$n" -gt 1 ] && [ "$panel" = 0 ] && break
        [ "$(family_of "${spec%%:*}" | tr '[:upper:]' '[:lower:]')" = "$fam" ] && { echo "task-eval: skipping $spec, same family as the author" >&2; continue; }
        grade "$RUN" "$pack" "$spec" "$(echo "${fam:0:1}" | tr '[:lower:]' '[:upper:]')${fam:1}" || true
      done <<<"$specs"
      [ "$(jq -r .graderStatus "$RUN/verdict.json")" = ran ] || { local t; t="$(mktemp)"; jq '.graderStatus = "failed"' "$RUN/verdict.json" > "$t" && mv "$t" "$RUN/verdict.json"; }
    else
      echo "task-eval: author model family unknown; pass --author to get a cross-vendor grade" >&2
    fi
  fi
  "$ROOT/evals/check-verdict.sh" "$RUN/verdict.json" >/dev/null || { echo "task-eval: verdict.json failed its contract:" >&2; "$ROOT/evals/check-verdict.sh" "$RUN/verdict.json" >&2; }
  node "$PACKS/$pack/report.mjs" --run "$RUN" >/dev/null
  echo "report: $RUN/report.html"
  result_line "$RUN"
  case "$(jq -r .verdict "$RUN/verdict.json")" in pass|with-issues) return 0 ;; blocked) return 3 ;; *) return 1 ;; esac
}

case "${1:-}" in
  run) shift; cmd_run "$@" ;;
  detect) shift; cmd_detect "$@" ;;
  example) shift; p="design"; [ "${1:-}" = "--pack" ] && p="$2"; cat "$PACKS/$p/config.example.json" || die "no example for pack $p" ;;
  receipt) shift; cmd_receipt "$@" ;;
  baseline) shift; cmd_baseline "$@" ;;
  -h|--help|"") sed -n '2,20p' "$SELF" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command $1" ;;
esac

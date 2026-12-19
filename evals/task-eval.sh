#!/usr/bin/env bash
# task-eval.sh — run a task-type eval pack against the current project.
#
#   task-eval run      [--pack design] [--config evals/design.json] [--base <url>]
#                      [--before default|none|<url>] [--goal "<text>"] [--out <dir>]
#   task-eval detect   # prints the pack the current diff calls for ("design"), or nothing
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
  local pack="design" cfg="" base="" before="default" goal="" out=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --pack) pack="$2"; shift 2 ;;
      --config) cfg="$2"; shift 2 ;;
      --base) base="$2"; shift 2 ;;
      --before) before="$2"; shift 2 ;;
      --goal) goal="$2"; shift 2 ;;
      --out) out="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -d "$PACKS/$pack" ] || die "no pack named $pack (have: $(for d in "$PACKS"/*/; do d="${d%/}"; printf '%s ' "${d##*/}"; done))"
  local top; top="$(repo_root || pwd)"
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
  local rc=0 line
  line="$(node "$PACKS/$pack/gates.mjs" --config "$cfg" --run "$RUN" --meta "$RUN/meta.json")" || rc=$?
  node "$PACKS/$pack/report.mjs" --run "$RUN" >/dev/null
  echo "report: $RUN/report.html"
  echo "$line"
  return "$rc"
}

case "${1:-}" in
  run) shift; cmd_run "$@" ;;
  detect) shift; cmd_detect "$@" ;;
  receipt) shift; cmd_receipt "$@" ;;
  baseline) shift; cmd_baseline "$@" ;;
  -h|--help|"") sed -n '2,20p' "$SELF" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command $1" ;;
esac

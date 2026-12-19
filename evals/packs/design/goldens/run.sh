#!/usr/bin/env bash
# goldens/run.sh — the design pack's own eval: do the gates pass a good change and
# fail a bad one, for the right reasons? Needs node, jq, python3 and Playwright's
# Chromium; no model and no network. Not part of the bash+jq CI (no browser there):
#   ./evals/packs/design/goldens/run.sh            # exit 0 when every golden behaves
set -uo pipefail
G="$(cd "$(dirname "$0")" && pwd)"
ENGINE="$G/../../../task-eval.sh"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/design-goldens.XXXXXX")"
pids=()
trap 'for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done' EXIT
port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }
serve() { local p; p="$(port)"; ( cd "$G/site/$1" && exec python3 -m http.server "$p" --bind 127.0.0.1 ) >/dev/null 2>&1 & pids+=("$!")
  for _ in $(seq 1 30); do curl -s -o /dev/null "http://127.0.0.1:$p/" && break; sleep 0.2; done; echo "http://127.0.0.1:$p"; }
BASE="$(serve base)"; GOOD="$(serve good)"; BAD="$(serve bad)"
fails=0
check() {  # $1 name  $2 config  $3 after-url
  local run="$OUT/$1" got want gotfail wantfail
  "$ENGINE" run --config "$G/$2" --base "$3" --before "$BASE" --out "$run" --goal "golden: $1" >"$OUT/$1.log" 2>&1
  got="$(jq -r .verdict "$run/verdict.json" 2>/dev/null)"
  gotfail="$(jq -r '[.gates.results[] | select(.status=="fail") | .id] | sort | join(",")' "$run/verdict.json" 2>/dev/null)"
  want="$(jq -r --arg k "$1" '.[$k].verdict' "$G/expected.json")"
  wantfail="$(jq -r --arg k "$1" '.[$k].fail | sort | join(",")' "$G/expected.json")"
  if [ "$got" = "$want" ] && [ "$gotfail" = "$wantfail" ]; then
    echo "PASS  $1: verdict=$got fail=[$gotfail]"
  else
    echo "FAIL  $1: verdict=$got (want $want) fail=[$gotfail] (want [$wantfail]) — see $run/report.html"; fails=$((fails+1))
  fi
}
check good config.json "$GOOD"
check bad config.json "$BAD"
check blocked config-blocked.json "$GOOD"
echo "artifacts: $OUT"
[ "$fails" -eq 0 ]

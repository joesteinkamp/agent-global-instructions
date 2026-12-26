#!/usr/bin/env bash
# goldens/run.sh — the design pack's own eval: do the gates pass a good change and
# fail a bad one, for the right reasons? Needs node, jq, python3 and Playwright's
# Chromium; no model and no network. Not part of the bash+jq CI (no browser there):
#   ./evals/packs/design/goldens/run.sh            # gates only: exit 0 when every golden behaves
#   ./evals/packs/design/goldens/run.sh --live     # also grade with the cross-vendor model and
#                                                  # check it separates good from bad (spends quota)
set -uo pipefail
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
LIVE=0; [ "${1:-}" = "--live" ] && LIVE=1
GRADE=(--gates-only); [ "$LIVE" = 1 ] && GRADE=(--author "${TASK_EVAL_AUTHOR:-anthropic}")
# The live grader must find the planted defects in the images, not read them off the
# gate details, so its prompt gets no gate text.
export TASK_EVAL_BLIND_GATES=1
G="$(cd "$(dirname "$0")" && pwd)"
ENGINE="$G/../../../task-eval.sh"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/design-goldens.XXXXXX")"
# serve() runs inside $(…), a subshell, so PIDs go to a file the trap reads.
PIDS="$OUT/server.pids"; : > "$PIDS"
trap 'while IFS= read -r p; do kill "$p" 2>/dev/null; done < "$PIDS"' EXIT
port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }
serve() { local p; p="$(port)"; ( cd "$G/site/$1" && exec python3 -m http.server "$p" --bind 127.0.0.1 ) >/dev/null 2>&1 & echo "$!" >> "$PIDS"
  for _ in $(seq 1 30); do curl -s -o /dev/null "http://127.0.0.1:$p/" && break; sleep 0.2; done; echo "http://127.0.0.1:$p"; }
BASE="$(serve base)"; GOOD="$(serve good)"; BAD="$(serve bad)"
fails=0
check() {  # $1 name  $2 config  $3 after-url
  local run="$OUT/$1" got want gotfail wantfail
  "$ENGINE" run --config "$G/$2" --base "$3" --before "$BASE" --out "$run" --goal "$(jq -r --arg k "$1" '.[$k].goal // "golden"' "$G/expected.json")" "${GRADE[@]}" >"$OUT/$1.log" 2>&1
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
if [ "$LIVE" = 1 ]; then
  # The grader golden: it must see the planted defects with the gate details withheld.
  # Bad scores well below good, and bad carries at least one blocker.
  # Name the grader: a fallback (agy out of quota → codex Luna) is a weaker test.
  echo "      grader: good=$(jq -r '[.graders[] | "\(.cli):\(.model)"] | join(",")' "$OUT/good/verdict.json") bad=$(jq -r '[.graders[] | "\(.cli):\(.model)"] | join(",")' "$OUT/bad/verdict.json")"
  grep -h "task-eval: grader" "$OUT/good.log" "$OUT/bad.log" | sed 's/^/      /' | sort -u
  gs="$(jq -r '.graders[0].overallScore // empty' "$OUT/good/verdict.json")"
  bs="$(jq -r '.graders[0].overallScore // empty' "$OUT/bad/verdict.json")"
  bb="$(jq -r '[.graders[0].findings[]? | select(.severity=="blocker")] | length' "$OUT/bad/verdict.json")"
  bb="${bb:-0}"
  if [ -n "$gs" ] && [ -n "$bs" ] && [ "$((gs - bs))" -ge 30 ] && [ "$bb" -ge 1 ]; then
    echo "PASS  grader separates good ($gs) from bad ($bs, $bb blocker(s))"
  else
    echo "FAIL  grader: good=${gs:-none} bad=${bs:-none} blockers=$bb (want good − bad ≥ 30 and ≥ 1 blocker)"; fails=$((fails+1))
  fi
fi
echo "artifacts: $OUT"
[ "$fails" -eq 0 ]

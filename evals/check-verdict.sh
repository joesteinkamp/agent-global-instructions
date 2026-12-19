#!/usr/bin/env bash
# check-verdict.sh — validate a task-eval verdict.json (schema version 1), bash + jq only.
#
#   evals/check-verdict.sh <verdict.json>     # exit 0 valid, 1 invalid (reasons on stdout)
#   evals/check-verdict.sh --fixtures         # every evals/fixtures/verdict/valid*.json passes,
#                                             # every invalid-*.json fails (CI runs this)
#
# The enums come from verdict-v1.schema.json, so there is one list. Beyond the
# schema's shape it enforces the rules that make a verdict honest:
#   1. no screenshots → the verdict can only be "blocked"
#   2. a failed hard gate → the verdict is "fail" or "blocked", never pass/with-issues
#   3. a design verdict of pass/with-issues needs G-01 (evidence-completeness) passed
#   4. a grader must have seen the screenshots, and come from another model family
#      than the author
#   5. every grader finding cites a screenshot id, a gate id, or a file:line
#   6. a grader "blocker" finding rules out a top-level "pass"
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
SCHEMA="$DIR/verdict-v1.schema.json"

check() {
  local f="$1"
  jq -e . "$f" >/dev/null 2>&1 || { echo "  not valid JSON"; return 1; }
  jq -r --slurpfile s "$SCHEMA" '
    def enum(p): ($s[0] | getpath(p).enum);
    . as $v
    | [ ($s[0].required[] as $k | select(($v | has($k)) | not) | "missing field: \($k)"),
        (if .schemaVersion != 1 then "schemaVersion must be 1" else empty end),
        (if (enum(["properties","verdict"]) | index($v.verdict)) == null then "bad verdict: \($v.verdict)" else empty end),
        (if (enum(["properties","graderStatus"]) | index($v.graderStatus)) == null then "bad graderStatus: \($v.graderStatus)" else empty end),
        ( (.gates.results // [])[] | . as $g
          | (if (["id","name","status","detail","hard"] - keys) != [] then "gate \($g.id // "?") is missing fields" else empty end),
            (if ($s[0].properties.gates.properties.results.items.properties.status.enum | index($g.status)) == null then "gate \($g.id) has bad status \($g.status)" else empty end),
            (if (($g.id // "") | test("^G-[0-9]{2}$")) | not then "bad gate id \($g.id)" else empty end) ),
        ( ($v.evidence.screenshots // []) as $shots
          | (if ($shots | length) == 0 and $v.verdict != "blocked" then "rule 1: no screenshots but verdict is \($v.verdict)" else empty end) ),
        ( [ (.gates.results // [])[] | select(.hard and .status == "fail") | .id ] as $hf
          | (if ($hf | length) > 0 and ($v.verdict == "pass" or $v.verdict == "with-issues") then "rule 2: hard gate(s) \($hf | join(",")) failed but verdict is \($v.verdict)" else empty end) ),
        ( if $v.pack == "design" and ($v.verdict == "pass" or $v.verdict == "with-issues")
             and ([ (.gates.results // [])[] | select(.id == "G-01" and .status == "pass") ] | length) == 0
          then "rule 3: design verdict \($v.verdict) without G-01 passed" else empty end ),
        ( ([ ($v.evidence.screenshots // [])[] | .id ] + [ (.gates.results // [])[] | .id ]) as $refs
          | (.graders // [])[] | . as $gr
          | (if $gr.sawScreenshots != true then "rule 4: grader \($gr.cli)/\($gr.model) did not see the screenshots" else empty end),
            (if ($gr.family // "") == "" or $gr.family == $gr.authorFamily then "rule 4: grader family \($gr.family // "?") is the author'"'"'s own (\($gr.authorFamily // "?"))" else empty end),
            ( ($gr.findings // [])[] | . as $fd
              | (($fd.evidence.ref // "") | tostring) as $r
              | if ($refs | index($r)) == null and ($r | test("^[^ :]+:[0-9]+$") | not)
                then "rule 5: finding \"\($fd.title)\" cites \"\($r)\", not a screenshot, gate or file:line" else empty end ) ),
        ( if $v.verdict == "pass" and ([ (.graders // [])[] | .findings[]? | select(.severity == "blocker") ] | length) > 0
          then "rule 6: a grader raised a blocker but verdict is pass" else empty end )
      ] | .[] | "  " + .' "$f" | { out="$(cat)"; [ -z "$out" ] || { echo "$out"; return 1; }; }
}

if [ "${1:-}" = "--fixtures" ]; then
  fx="$DIR/fixtures/verdict"; bad=0; n=0
  for f in "$fx"/valid*.json; do n=$((n+1)); out="$(check "$f")" && echo "ok    accepts $(basename "$f")" || { echo "FAIL  rejects $(basename "$f"):"; echo "$out"; bad=$((bad+1)); }; done
  for f in "$fx"/invalid-*.json; do n=$((n+1)); if check "$f" >/dev/null; then echo "FAIL  accepts $(basename "$f")"; bad=$((bad+1)); else echo "ok    rejects $(basename "$f")"; fi; done
  [ "$n" -gt 0 ] || { echo "no fixtures in $fx"; exit 1; }
  exit $(( bad > 0 ))
fi
[ -f "${1:-}" ] || { echo "usage: $0 <verdict.json> | --fixtures" >&2; exit 2; }
check "$1" && echo "valid: $1"

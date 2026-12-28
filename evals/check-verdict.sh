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
#   6. a grader "blocker" finding (sourced or not), or a grader verdict of "fail", rules
#      out a top-level "pass"
#   7. a design pass/with-issues carries every hard gate G-01…G-06 as hard and not
#      skipped, plus G-07, and no gate of any kind with status "fail"
#   8. graderStatus "ran" exactly when graders is non-empty
#   9. every screenshot has its required fields, and pass/with-issues needs every one of
#      them free of errors
#  11. authorFamily is a known family (Anthropic, Google, OpenAI, xAI)
#  10. finding severities come from the schema's enum
set -uo pipefail
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
DIR="$(cd "$(dirname "$0")" && pwd)"
SCHEMA="$DIR/verdict-v1.schema.json"

check() {
  local f="$1"
  [ -s "$f" ] && jq -e . "$f" >/dev/null 2>&1 || { echo "  not valid JSON"; return 1; }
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
        ( ([ ($v.evidence.screenshots // [])[] | .id, (.id + "~diff") ] + [ (.gates.results // [])[] | .id ]) as $refs
          | (.graders // [])[] | . as $gr
          | (if $gr.sawScreenshots != true then "rule 4: grader \($gr.cli)/\($gr.model) did not see the screenshots" else empty end),
            (if ($gr.family // "") == "" or (($gr.family | ascii_downcase) == (($gr.authorFamily // "") | ascii_downcase)) or ($gr.family | ascii_downcase) == "unknown" then "rule 4: grader family \($gr.family // "?") is the author'"'"'s own (\($gr.authorFamily // "?"))" else empty end),
            ( ($gr.findings // [])[] | . as $fd
              | (($fd.evidence.ref // "") | tostring) as $r
              | if ($refs | index($r)) == null and ($r | test("^[^ :]+:[0-9]+$") | not)
                then "rule 5: finding \"\($fd.title)\" cites \"\($r)\", not a screenshot, gate or file:line" else empty end ),
            ( (($gr.findings // []) + ($gr.unsourcedFindings // []))[]
              | . as $fd
              | select(($s[0].properties.graders.items.properties.findings.items.properties.severity.enum | index($fd.severity)) == null)
              | "rule 10: finding \"\($fd.title)\" has severity \($fd.severity)" ) ),
        ( if $v.verdict == "pass" and ([ (.graders // [])[] | ((.findings // []) + (.unsourcedFindings // []))[] | select(.severity == "blocker") ] | length) > 0
          then "rule 6: a grader raised a blocker but verdict is pass" else empty end ),
        ( if $v.verdict == "pass" and ([ (.graders // [])[] | select(.verdict == "fail") ] | length) > 0
          then "rule 6: a grader failed the work but verdict is pass" else empty end ),
        ( if $v.pack == "design" and ($v.verdict == "pass" or $v.verdict == "with-issues") then
            ((.gates.results // []) as $gs
             | (["G-01","G-02","G-03","G-04","G-05","G-06"][] as $id
                | select(([ $gs[] | select(.id == $id and .hard == true and .status != "skip") ] | length) == 0)
                | "rule 7: design verdict \($v.verdict) without hard, run gate \($id)"),
               ([ $gs[] | select(.status == "fail") | .id ] as $f | if ($f | length) > 0 then "rule 7: gate(s) \($f | join(",")) failed but verdict is \($v.verdict)" else empty end),
               (if ([ $gs[] | select(.id == "G-07") ] | length) == 0 then "rule 7: design verdict \($v.verdict) without G-07" else empty end))
          else empty end ),
        ( if ($v.graderStatus == "ran") != (((.graders // []) | length) > 0)
          then "rule 8: graderStatus \($v.graderStatus) with \((.graders // []) | length) grader(s)" else empty end ),
        ( ($v.evidence.screenshots // [])[] | . as $sh
          | select((["id","route","breakpoint","state","file"] - keys) != [])
          | "rule 9: screenshot \($sh.id // "?") is missing fields" ),
        ( if ($v.verdict == "pass" or $v.verdict == "with-issues")
             and ([ ($v.evidence.screenshots // [])[] | select(.error != null) ] | length) > 0
          then "rule 9: a screenshot errored but verdict is \($v.verdict)" else empty end ),
        ( (.graders // [])[] | . as $gr
          | select((["anthropic","google","openai","xai"] | index(($gr.authorFamily // "") | ascii_downcase)) == null)
          | "rule 11: authorFamily \($gr.authorFamily // "?") is not a known family" )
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

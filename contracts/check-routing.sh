#!/usr/bin/env bash
# check-routing.sh — validate the shared routing data.
#   check-routing.sh <strengths.json> [observations.json]...
# strengths.json follows contracts/strengths-v1.schema.json, observations
# contracts/observations-v1.schema.json. Beyond shape, it checks what a schema
# can't: every ranked id is a known model, no model appears twice in one kind,
# every kind's output matches what its models produce, board references resolve,
# and active (non-stale) observations form no cycle in a kind.
# Exit 0 valid, 1 invalid (each problem on its own line), 2 bad usage.
set -u
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || { echo "check-routing: jq is required" >&2; exit 2; }
[ $# -ge 1 ] || { echo "usage: check-routing.sh <strengths.json> [observations.json]..." >&2; exit 2; }
s="$1"; shift
[ -f "$s" ] || { echo "check-routing: no such file: $s" >&2; exit 2; }
[ -s "$s" ] && jq -e . "$s" >/dev/null 2>&1 || { echo "error: $s is not valid JSON"; exit 1; }

errs="$(jq -r '
  def kinds: ["architecture","frontend","build","review","product-design","graphic-design","motion-design","research","writing","mechanical"];
  def date: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$");
  def idok: type == "string" and test("^[a-z0-9][a-z0-9.-]*[0-9][a-z0-9.-]*$");
  . as $r
  | (if .schemaVersion != 1 then "schemaVersion: expected 1" else empty end),
    (if (.generatedAt | date) then empty else "generatedAt: expected YYYY-MM-DD" end),
    (if (.models | type) != "object" then "models: expected an object keyed by model id" else
      (.models | to_entries[] | .key as $k | .value as $m
        | (if ($k | idok) then empty else "models.\($k): id must be lowercase, dotted, and carry a version number" end),
          (["name","family","series","version","outputs","tier"][] as $f | select($m[$f] == null) | "models.\($k).\($f): required"),
          (if ($m.tier // "T1") | IN("T1","T2","T3") then empty else "models.\($k).tier: expected T1, T2 or T3" end),
          (($m.outputs // [])[] | select(IN("text","image","video") | not) | "models.\($k).outputs: unknown output \(.)"),
          (($m.demands // [])[] | select(IN("long-context","reasoning-high","fabrication-low") | not) | "models.\($k).demands: unknown demand \(.)"),
          (if ($m.apiKeyEnv // "") != "" and (($m.apiKeyEnv) | test("^[A-Z][A-Z0-9_]*$") | not) then "models.\($k).apiKeyEnv: expected an environment variable name" else empty end),
          (($m.priceIn, $m.priceOut) | select(. != null and ((type != "number") or . < 0)) | "models.\($k): prices must be null or a non-negative number"))
    end),
    (if (.kinds | type) != "object" then "kinds: expected an object" else
      ((kinds - (.kinds | keys))[] | "kinds: missing \(.)"),
      (((.kinds | keys) - kinds)[] | "kinds: unknown kind \(.)"),
      (.kinds | to_entries[] | .key as $k | .value as $v
        | (if ($v.evidence // "") | IN("measured","proxy","unmeasured") then empty else "kinds.\($k).evidence: expected measured, proxy or unmeasured" end),
          (if ($v.requiredOutput // "") | IN("text","image","video") then empty else "kinds.\($k).requiredOutput: expected text, image or video" end),
          (if $v.evidence == "proxy" and (($v.proxyNote // "") == "") then "kinds.\($k).proxyNote: a proxy kind says what its boards really measure" else empty end),
          (($v.boards // [])[] | select(($r.boards // {})[.] == null) | "kinds.\($k).boards: unknown board \(.)"),
          (($v.tiers // {}) | keys[] | select(IN("T1","T2","T3") | not) | "kinds.\($k).tiers: unknown tier \(.)"),
          ([($v.tiers // {})[] | .[] | .[]] as $ids
            | ($ids[] | select(($r.models // {})[.] == null) | "kinds.\($k): unknown model id \(.)"),
              ($ids | group_by(.) | map(select(length > 1) | .[0])[] | "kinds.\($k): \(.) is ranked twice"),
              ($ids[] | select(($r.models // {})[.] != null) | . as $id
                | select((($r.models[$id].outputs // ["text"]) | index($v.requiredOutput)) | not)
                | "kinds.\($k): \($id) cannot produce \($v.requiredOutput)")),
          (($v.tiers // {})[] | .[] | select((type != "array") or length == 0) | "kinds.\($k): each rank group is a non-empty list of ids"))
    end),
    ((.boards // {}) | to_entries[] | .key as $b | .value
      | (["name","url","measures","retrieved"][] as $f | select(.[$f] == null) | "boards.\($b).\($f): required"),
        (if (.retrieved // "x") | date then empty else "boards.\($b).retrieved: expected YYYY-MM-DD" end))
' "$s" 2>&1)"

for o in "$@"; do
  [ -f "$o" ] || { errs="${errs:+$errs
}$o: no such file"; continue; }
  [ -s "$o" ] && jq -e . "$o" >/dev/null 2>&1 || { errs="${errs:+$errs
}$o: not valid JSON"; continue; }
  oe="$(jq -r --slurpfile S "$s" --arg f "$(basename "$o")" '
    def kinds: ["architecture","frontend","build","review","product-design","graphic-design","motion-design","research","writing","mechanical"];
    def idok: type == "string" and test("^[a-z0-9][a-z0-9.-]*[0-9][a-z0-9.-]*$");
    def ver: tostring | split(".") | map(tonumber? // 0);
    ($S[0].models // {}) as $M
    | def newer($id): ($M[$id]) as $m | if $m == null then true
        else [$M | to_entries[] | select(.value.series == $m.series and (.value.version|ver) > ($m.version|ver))] | length > 0 end;
    (if (.schemaVersion // 1) != 1 then "\($f): schemaVersion: expected 1" else empty end),
    ((.entries // []) | to_entries[] | .key as $i | .value as $e
      | (if ($e.kind // "") | IN(kinds[]) then empty else "\($f): entries[\($i)].kind: unknown kind \($e.kind)" end),
        (if ($e.better | idok) and ($e.worse | idok) then empty else "\($f): entries[\($i)]: better and worse must be versioned model ids" end),
        (if $e.better == $e.worse then "\($f): entries[\($i)]: a model cannot beat itself" else empty end),
        (if (($e.by // "") == "") then "\($f): entries[\($i)].by: required" else empty end),
        (if ($e.date // "x") | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then empty else "\($f): entries[\($i)].date: expected YYYY-MM-DD" end)),
    # Cycles among active entries, per kind: repeatedly strip models with no "better than" edge into them.
    ((.entries // []) | map(select((newer(.better) or newer(.worse)) | not)) | group_by(.kind)[]
      | . as $edges | (.[0].kind) as $k
      | (reduce range(0; 50) as $_ ($edges;
          (map(.better) - map(.worse)) as $sources | map(select(.better as $b | ($sources | index($b)) | not))))
      | select(length > 0) | "\($f): kind \($k): observations form a cycle (\(map("\(.better) > \(.worse)") | join(", ")))")
  ' "$o" 2>&1)"
  [ -n "$oe" ] && errs="${errs:+$errs
}$oe"
done

if [ -n "$errs" ]; then
  printf '%s\n' "$errs" | sed 's/^/error: /'
  exit 1
fi
echo "ok: $(jq '.models | length' "$s") models, $(jq '.kinds | length' "$s") kinds$( [ $# -gt 0 ] && printf ', %s observation file(s)' "$#")"
exit 0

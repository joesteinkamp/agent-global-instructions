#!/usr/bin/env bash
# render-routing-review.sh — the review page for a strengths refresh.
#   render-routing-review.sh <current-strengths.json|-> <proposed-strengths.json> <observations.json> <out.html>
# Per kind: the proposed order beside the current one, the evidence for every
# row, and a red block for every place the boards contradict an active
# observation, every stale observation, and every unmeasured kind the installer
# has to order. Self-contained HTML (no network), light and dark, every string
# escaped. Writes only <out.html>.
set -u
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || { echo "render-routing-review: jq is required" >&2; exit 2; }
[ $# -eq 4 ] || { echo "usage: render-routing-review.sh <current.json|-> <proposed.json> <observations.json> <out.html>" >&2; exit 2; }
cur="$1" new="$2" obs="$3" out="$4"
[ "$cur" = - ] && cur=/dev/null
curj="$( [ -s "$cur" ] && jq -c . "$cur" 2>/dev/null || echo '{"models":{},"kinds":{}}')"
obsj="$( [ -s "$obs" ] && jq -c . "$obs" 2>/dev/null || echo '{"entries":[]}')"
[ -s "$new" ] && jq -e . "$new" >/dev/null 2>&1 || { echo "render-routing-review: $new is not valid JSON" >&2; exit 2; }

body="$(jq -r --argjson C "$curj" --argjson O "$obsj" '
  def e: tostring | @html;
  def ver: tostring | split(".") | map(tonumber? // 0);
  . as $N | ($N.models) as $M
  | def newer($id): ($M[$id]) as $m | if $m == null then true
      else [$M | to_entries[] | select(.value.series == $m.series and (.value.version|ver) > ($m.version|ver))] | length > 0 end;
    def flat($k): [ (($k.tiers // {}) | to_entries[] | .key as $t | .value | to_entries[] | .key as $g | .value[] | {id: ., tier: $t, group: $g}) ];
    def pos($list; $id): ($list | map(.id) | index($id));
  ($O.entries // []) as $obs
  | [ $N.kinds | to_entries[] | .key as $kind | .value as $k
      | flat($k) as $rows | flat($C.kinds[$kind] // {}) as $old
      | ($obs | map(select(.kind == $kind))) as $ko
      | ($ko | map(select(newer(.better) or newer(.worse)))) as $stale
      | ($ko | map(select((newer(.better) or newer(.worse)) | not))) as $active
      | ($active | map(select(pos($rows; .worse) != null and pos($rows; .better) != null and pos($rows; .worse) < pos($rows; .better)))) as $contra
      | "<section class=\"kind\"><h2>\($kind | e) <span class=\"tag \($k.evidence | e)\">\($k.evidence | e)</span></h2>"
        + (if ($k.proxyNote // "") != "" then "<p class=\"note\">\($k.proxyNote | e)</p>" else "" end)
        + (if $k.evidence == "unmeasured" then "<div class=\"alert\">No maintained board ranks this kind. The order below is the installer'"'"'s: confirm or reorder it.</div>" else "" end)
        + ($contra | map("<div class=\"alert\">Boards contradict an observation: <b>\(.better | e)</b> &gt; <b>\(.worse | e)</b> (\(.by | e), \(.date | e)) but the boards rank \(.worse | e) higher. The observation wins unless you retire it.</div>") | join(""))
        + ($stale | map("<div class=\"alert stale\">Stale observation, not routed: \(.better | e) &gt; \(.worse | e) (\(.by | e), \(.date | e)). A newer version exists; re-judge it.</div>") | join(""))
        + "<table><thead><tr><th>#</th><th>Tier</th><th>Model</th><th>Move</th><th>Evidence</th></tr></thead><tbody>"
        + ($rows | to_entries | map(.key as $i | .value as $r | pos($old; $r.id) as $was
            | "<tr><td>\($i + 1)</td><td>\($r.tier | e)</td><td>\(($M[$r.id].name // $r.id) | e)<div class=\"sub\">\($M[$r.id].family // "" | e)</div></td><td class=\"move\">"
              + (if $was == null then "<span class=\"new\">new</span>" elif $was > $i then "<span class=\"up\">up \($was - $i)</span>" elif $was < $i then "<span class=\"down\">down \($i - $was)</span>" else "" end)
              + "</td><td>\(($k.why[$r.id] // $M[$r.id].evidence // "") | e)</td></tr>") | join(""))
        + "</tbody></table>"
        + ([ $old[] | select(pos($rows; .id) == null) | ($C.models[.id].name // .id) ] | if length > 0 then "<p class=\"note\">Dropped: \(join(", ") | e)</p>" else "" end)
        + "<p class=\"boards\">Boards: \(($k.boards // []) | map(. as $b | $N.boards[$b] | "<a href=\"\(.url | e)\">\(.name | e)</a> (\(.retrieved | e))") | join(", "))</p></section>" ]
  | "<header><h1>Model strengths review</h1><p>Proposed \($N.generatedAt | e) against current \(($C.generatedAt // "none") | e). Nothing is written until you approve.</p></header>" + join("")
' "$new")" || { echo "render-routing-review: could not render" >&2; exit 1; }

cat > "$out" <<HTML
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Model Strengths Review</title>
<style>
:root{--bg:#fbfaf7;--fg:#1d1b18;--muted:#6b665d;--line:#e4e0d8;--card:#fff;--alert-bg:#fdecea;--alert-fg:#8a1c12;--stale-bg:#fff4d6;--stale-fg:#6b4e00;--up:#1d6b3a;--down:#9a2b1d;--accent:#2a4d8f}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#16150f;--fg:#ece8df;--muted:#a29c90;--line:#34312a;--card:#1f1d17;--alert-bg:#3a1714;--alert-fg:#ffb4a8;--stale-bg:#3a2f10;--stale-fg:#f3d27a;--up:#7fd49b;--down:#ff9c8a;--accent:#9db8f2}}
:root[data-theme="dark"]{--bg:#16150f;--fg:#ece8df;--muted:#a29c90;--line:#34312a;--card:#1f1d17;--alert-bg:#3a1714;--alert-fg:#ffb4a8;--stale-bg:#3a2f10;--stale-fg:#f3d27a;--up:#7fd49b;--down:#ff9c8a;--accent:#9db8f2}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}
header,section{max-width:960px;margin:0 auto;padding:16px}
h1{font-size:1.75rem;margin:.5rem 0}h2{font-size:1.25rem;margin:0 0 .5rem}
.kind{background:var(--card);border:1px solid var(--line);border-radius:8px;margin:16px auto}
.tag{font-size:.75rem;padding:2px 8px;border-radius:99px;border:1px solid var(--line);color:var(--muted);vertical-align:middle}
.tag.unmeasured,.tag.proxy{color:var(--stale-fg);background:var(--stale-bg)}
.note,.boards,.sub{color:var(--muted);font-size:.875rem}
.alert{background:var(--alert-bg);color:var(--alert-fg);padding:8px 12px;border-radius:6px;margin:8px 0}
.alert.stale{background:var(--stale-bg);color:var(--stale-fg)}
table{width:100%;border-collapse:collapse;display:block;overflow-x:auto}
th,td{text-align:left;padding:6px 8px;border-top:1px solid var(--line);vertical-align:top}
.up{color:var(--up)}.down{color:var(--down)}.new{color:var(--accent)}
a{color:var(--accent)}
</style></head><body>
$body
</body></html>
HTML
echo "$out"

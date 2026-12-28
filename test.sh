#!/usr/bin/env bash
# Each section is a function the runner at the bottom calls by name, and several
# define helpers that a table calls by name too, which shellcheck can't see.
# shellcheck disable=SC2329
# Smoke tests for the render engine in customize.sh. Runs hermetically
# (AIGI_NO_USER_ENV=1, so your personal my-context.env is ignored) and asserts
# the invariants that matter: no marker/placeholder leakage, section toggles
# work, nesting is honored, and values with special characters render literally.
#
#   ./test.sh
set -uo pipefail
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi

DIR="$(cd "$(dirname "$0")" && pwd)"
CUSTOMIZE="$DIR/customize.sh"
export AIGI_NO_USER_ENV=1
# A checkout's own settings-permissions.local.json never reaches a test install.
export AIGI_LOCAL_PERMS="$DIR/.no-such-local-perms.json"
# Nobody answers prompts in a test run, even from a real terminal: the
# attended cases set AIGI_UNATTENDED=0 and AIGI_TTY to a file of answers.
export AIGI_UNATTENDED=1

pass=0; fail=0
ok()   { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }

# Scratch files live in a per-run directory. They used to be fixed /tmp paths,
# which two overlapping runs silently share — a parallel agent on the same box,
# or two CI jobs on one host — and the loser sees another run's render, which
# surfaces as an unreproducible example-reproducibility failure. mktemp -d is
# given a template because a bare `mktemp -d` errors on BSD/macOS.
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/aigi_test.XXXXXX")"
trap 'rm -rf "$TMPD"; [ -n "${LT:-}" ] && rm -rf "$LT"' EXIT
OUT="$TMPD/render.out"; ERR="$TMPD/render.err"
EXOUT="$TMPD/example.out"; PWNED="$TMPD/pwned"
# assert_has <desc> <needle> <<< text   |   assert_no <desc> <needle>
assert_has() { if grep -qF -- "$2" "$OUT"; then ok "$1"; else bad "$1"; fi; }
assert_no()  { if grep -qF -- "$2" "$OUT"; then bad "$1"; else ok "$1"; fi; }
render() { "$CUSTOMIZE" --print > "$OUT" 2>"$ERR"; }

# The ledger fixture (a two-commit repo and the lt/st helpers) is shared by
# every section that tests the ledger; whichever runs first builds it.
ledger_fixture() {
  [ -n "${LT:-}" ] && return 0
  LT="$(mktemp -d "${TMPDIR:-/tmp}/aigi_ledger.XXXXXX")"
  FX="$LT/repo"; mkdir -p "$FX/roles"
  git -C "$FX" init -q
  printf 'v1\n' > "$FX/roles/r.md"; git -C "$FX" add -A; git -C "$FX" -c user.name=t -c user.email=t@t commit -qm v1
  printf 'v2\n' > "$FX/roles/r.md"; git -C "$FX" -c user.name=t -c user.email=t@t commit -qam v2
  # lt <case-name> <snippet>: run the snippet with the library loaded against the fixture.
  lt() {
    local h="$LT/$1"; rm -rf "$h"; mkdir -p "$h"
    # Each case's HOME/state/repo is deliberately local to its subshell.
    # shellcheck disable=SC2030,SC2031
    ( export HOME="$h" AIGI_STATE_DIR="$h/state" PV_REPO="$FX"
      # shellcheck source=lib/preserve.sh
      . "$LEDGER_LIB"
      eval "$2" ) >"$h/out" 2>&1
  }
  LEDGER_LIB="$DIR/lib/preserve.sh"
  st() { printf '%s' "$LT/$1/state"; }
}

t_render_engine_tests() {
echo "== render-engine tests =="

# 1. A full default render leaves no unresolved markers or placeholders.
render
assert_no "no {{ placeholders leak in a full render"  '{{'
assert_no "no SECTION: markers leak in a full render" 'SECTION:'
[ -s "$ERR" ] && bad "default render is silent (no stderr)" || ok "default render is silent (no stderr)"

# 2. Section toggle removes the block and leaves no marker behind.
INC_DOCS=n render
assert_no "INC_DOCS=n removes the Documentation-first heading" 'Documentation first'
assert_no "INC_DOCS=n leaves no marker leak" 'SECTION:'

INC_ORCHESTRATION=n render
assert_no "INC_ORCHESTRATION=n removes the cross-tool orchestration heading" 'Orchestrating other AI CLIs'
assert_no "INC_ORCHESTRATION=n removes the model-routing pointer" 'model-routing'
assert_no "INC_ORCHESTRATION=n leaves no marker leak" 'SECTION:'
render
assert_has "default render includes cross-tool orchestration" 'Orchestrating other AI CLIs'
assert_has "default render points at the CLI roster" '~/.ai/clis'
assert_has "default render points at the model-routing table" '~/.ai/model-routing.md'
assert_has "default render includes the local-models bullets" 'Local models are delegates'
assert_has "default render points at the local-model registry" '~/.ai/local-models'
assert_has "default render points at the orchestration playbook" '~/.ai/orchestration.md'
assert_has "default render points at the quality-workflows playbook" '~/.ai/quality-workflows.md'
assert_has "default render points at the web-preview playbook" '~/.ai/web-preview.md'

# Every documented codex delegate runs with a context dir as its workspace, which
# is never a git repo, so without --skip-git-repo-check codex refuses before
# doing anything ("Not inside a trusted directory"). Observed 2026-10-05.
codex_untrusted="$(grep -rnE 'codex exec[^`]*--cd' "$DIR/playbooks" "$DIR"/skills/*/SKILL.md 2>/dev/null \
  | grep -v -- '--skip-git-repo-check')"
[ -z "$codex_untrusted" ] \
  && ok "every documented codex exec --cd delegate passes --skip-git-repo-check" \
  || bad "every documented codex exec --cd delegate passes --skip-git-repo-check: $codex_untrusted"

INC_ORCHESTRATION=n render
assert_no "INC_ORCHESTRATION=n removes the orchestration-playbook pointer" '~/.ai/orchestration.md'
INC_IMPROVE=n render
assert_no "INC_IMPROVE=n removes the quality-workflows pointer" '~/.ai/quality-workflows.md'
assert_no "INC_IMPROVE=n leaves no marker leak" 'SECTION:'

render
assert_has "default render includes the proposals section" 'Proposals, asks, and decisions'
assert_has "default render distinguishes proposal from confirmation" 'Never dress a confirmation up as a proposal'
assert_has "default render puts the ask last" 'Put the ask last'
assert_has "default render forbids inventing a field a wrong guess breaks" 'leave blank the one field a wrong guess breaks'
INC_PROPOSALS=n render
assert_no "INC_PROPOSALS=n removes the proposals heading" 'Proposals, asks, and decisions'
assert_no "INC_PROPOSALS=n removes the ask-last rule" 'Put the ask last'
assert_no "INC_PROPOSALS=n leaves no marker leak" 'SECTION:'

render
assert_has "default render includes the prose section" 'How you write'
assert_has "default render makes claims name their evidence" 'says how you know it'
assert_has "default render sends you to the system, not a description" 'Check the system, not a description of it'
assert_has "default render bans inventing a specific" 'Never invent a specific to fill a slot you created'
# The two rules the roadmap requires survive this section, because each protects
# behaviour a naive concision rule would silently regress.
assert_has "default render exempts findings from brevity" 'Findings are never trimmed for brevity'
assert_has "default render keeps hedges that carry real uncertainty" 'Keep the hedges that carry real uncertainty'
assert_has "default render carries the three-lens plan question" 'Ask the three-lens question of every plan'
assert_has "three-lens question treats AX as a defect axis, not a courtesy" 'AX is not a courtesy here'
# The vendored `grilling` skill asks in frontier rounds; the render must not tell
# the agent the opposite. Both halves are asserted: the rule itself, and the
# absence of the superseded one-at-a-time wording anywhere in the plan section.
assert_has "default render asks questions in rounds" 'Ask in rounds, never one question at a time'
assert_no "default render drops the superseded one-at-a-time rule" "stated — one question at a time"
INC_PROSE=n render
assert_no "INC_PROSE=n removes the prose heading" 'How you write'
assert_no "INC_PROSE=n removes the findings-brevity rule" 'Findings are never trimmed for brevity'
assert_no "INC_PROSE=n leaves no marker leak" 'SECTION:'

render
assert_has "default render points at the agent-teams playbook" '~/.ai/agent-teams.md'
assert_has "default render defaults to a team" 'Default to a team'
assert_has "default render derives roles instead of asking" "Derive the roles from the task"
assert_has "default render names the role-definition files" '~/.codex/agents/<role>.toml'
assert_has "default render requires an adversarial lens" 'refuter'
# The palette must name every installed role, in the form agents reference them.
# It is derived from roles/*.md for exactly this reason — a hand-kept list drifts
# the moment a role is added, and did.
palette="$(grep -m1 'drawn from:' "$OUT" || true)"
for _r in "$DIR"/roles/*.md; do
  [ -e "$_r" ] || continue
  _rn="$(basename "$_r" .md)"
  [ "$_rn" = "README" ] && continue
  case "$palette" in
    *"$_rn"*) ok   "role palette includes $_rn";;
    *)        bad  "role palette includes $_rn";;
  esac
done
unset _r _rn palette
assert_no  "default render no longer tells the agent to ask for roles" 'Never assume roles'

# ---- PERSONA: the one role knob, and the one line it may change ------------
# PERSONA picks the lenses a team starts from ({{TEAM_DEFAULT}}) and nothing
# else. A second difference between persona renders is a per-role render, which
# the design-harness plan rules out (one harness for everyone).
echo ""
}

t_persona_team_default() {
echo "== PERSONA team default =="
persona_line() {  # $1 = PERSONA value -> the rendered team-default line
  PERSONA="$1" "$CUSTOMIZE" --print 2>/dev/null | grep -m1 -A1 "Start from your role's lenses" | tail -n1
}
TD_DESIGNER='  `product-designer`, `ux-researcher`, `ui-designer`, plus a `refuter`.'
TD_ENGINEER='  `frontend-engineer`, `ui-designer`, plus a `refuter`.'
TD_MANAGER='  `design-manager`, `product-designer`, `ux-researcher`, plus a `refuter`.'
render
assert_has "default render starts a team from the role's lenses" "Start from your role's lenses"
assert_has "default render (no PERSONA) starts from the designer lenses" "$TD_DESIGNER"
p_bad=""
for pair in \
  "designer:$TD_DESIGNER" "DESIGNER:$TD_DESIGNER" "product-designer:$TD_DESIGNER" "prod:$TD_DESIGNER" \
  "pd:$TD_DESIGNER" "ux:$TD_DESIGNER" "ui:$TD_DESIGNER" "generic:$TD_DESIGNER" ":$TD_DESIGNER" \
  "design-engineer:$TD_ENGINEER" "Design-Engineer:$TD_ENGINEER" "engineer:$TD_ENGINEER" "eng:$TD_ENGINEER" \
  "dev:$TD_ENGINEER" "swe:$TD_ENGINEER" "frontend:$TD_ENGINEER" "backend:$TD_ENGINEER" \
  "design-manager:$TD_MANAGER" "manager:$TD_MANAGER" "mgr:$TD_MANAGER" "lead:$TD_MANAGER" "dm:$TD_MANAGER" \
  "Design Manager:$TD_MANAGER" "design_engineer:$TD_ENGINEER" "UX Designer:$TD_DESIGNER"; do
  p_in="${pair%%:*}"; p_want="${pair#*:}"
  [ "$(persona_line "$p_in")" = "$p_want" ] || p_bad="$p_bad '${p_in}'"
done
[ -z "$p_bad" ] && ok "PERSONA normalizes old and new values onto the three roles" \
                || bad "PERSONA mapped to the wrong team default for:$p_bad"
PERSONA=astronaut render
{ grep -qF "unknown PERSONA='astronaut'" "$ERR" && grep -qF "$TD_DESIGNER" "$OUT"; } \
  && ok "unknown PERSONA warns and falls back to designer" \
  || bad "unknown PERSONA warns and falls back to designer"
# Near-misses must warn, not silently match a prefix (product-manager is not a designer).
p_bad=""
for p_in in product-manager producer designated; do
  PERSONA="$p_in" render
  grep -qF "unknown PERSONA='$p_in'" "$ERR" || p_bad="$p_bad '$p_in'"
done
[ -z "$p_bad" ] && ok "PERSONA near-misses warn instead of matching a prefix" \
                || bad "PERSONA near-misses matched silently:$p_bad"

# The three renders differ in exactly one line, and it is the team-default line.
PRD="$TMPD/persona"; mkdir -p "$PRD"
for p in designer design-engineer design-manager; do
  PERSONA="$p" "$CUSTOMIZE" --print > "$PRD/$p.md" 2>/dev/null
done
p_only=1
for p in design-engineer design-manager; do
  d="$(diff "$PRD/designer.md" "$PRD/$p.md" | grep '^[<>]' || true)"
  [ "$(printf '%s\n' "$d" | grep -c '^[<>]')" = 2 ] || p_only=0
  printf '%s\n' "$d" | grep -v 'plus a `refuter`\.$' | grep -q . && p_only=0
done
[ "$p_only" = 1 ] && ok "persona renders differ only in the team-default line" \
                  || bad "persona renders differ outside the team-default line"
rm -rf "$PRD"

# TEAM_DEFAULT is derived, never read: an explicit value cannot disagree with
# PERSONA. TEAM_ROLES is the opposite — an explicit palette still wins, under
# any persona, and PERSONA never touches it.
TEAM_DEFAULT='`bogus-role`' PERSONA=design-engineer render
{ ! grep -qF 'bogus-role' "$OUT" && grep -qF "$TD_ENGINEER" "$OUT"; } \
  && ok "an explicit TEAM_DEFAULT is overwritten by the PERSONA-derived value" \
  || bad "an explicit TEAM_DEFAULT is overwritten by the PERSONA-derived value"
TEAM_ROLES='alpha-lens, beta-lens' PERSONA=design-manager render
{ grep -qF 'drawn from: alpha-lens, beta-lens.' "$OUT" && grep -qF "$TD_MANAGER" "$OUT"; } \
  && ok "an explicit TEAM_ROLES still wins under any PERSONA" \
  || bad "an explicit TEAM_ROLES still wins under any PERSONA"
PT="$(mktemp -d)"
cp "$CUSTOMIZE" "$DIR/template.md" "$PT/"
printf 'TEAM_ROLES="alpha-lens, beta-lens"\nPERSONA="design-engineer"\n' > "$PT/my-context.env"
pt_out="$(cd "$PT" && env -u AIGI_NO_USER_ENV bash ./customize.sh --print 2>/dev/null)"
case "$pt_out" in
  *'drawn from: alpha-lens, beta-lens.'*"$TD_ENGINEER"*) ok  "my-context.env sets PERSONA, and its TEAM_ROLES still wins";;
  *)                                                     bad "my-context.env sets PERSONA, and its TEAM_ROLES still wins";;
esac
rm -rf "$PT"
unset pair p_in p_want p_bad p_only p d pt_out
INC_TEAMS=n render
assert_no "INC_TEAMS=n removes the agent-teams heading" 'Agent teams & subagents'
assert_no "INC_TEAMS=n removes the agent-teams playbook pointer" '~/.ai/agent-teams.md'
assert_no "INC_TEAMS=n leaves no marker leak" 'SECTION:'

INC_LOCAL_MODELS=n render
assert_no "INC_LOCAL_MODELS=n removes the local-models bullets" 'Local models are delegates'
assert_no "INC_LOCAL_MODELS=n leaves no marker leak" 'SECTION:'
INC_ORCHESTRATION=n render
assert_no "INC_ORCHESTRATION=n drops the nested local-models block too" 'Local models are delegates'

# 2a-bis. The gates block is ungated: it must render under BOTH autonomy postures,
# because it is the only enumeration of what stops the agent. It used to live
# inside the aggressive variant, where a balanced render got a drifted copy.
render
assert_has "default render carries the canonical gates block" '### Gates — stop and ask'
assert_has "gates block states the invariant"                 'nothing about the shape of the work loosens a gate'
assert_has "gates block enumerates the money gate"            '**Spending money.**'
assert_has "gates block enumerates the bypass-flag gate"      '--dangerously-skip-permissions'
AUTONOMY=balanced render
assert_has "balanced render carries the gates block too"      '### Gates — stop and ask'
assert_has "balanced render keeps the gate invariant"         'nothing about the shape of the work loosens a gate'

# 2b. Autonomy posture gates the long-running-work (loops/goals) section.
render
assert_has "default (aggressive) render includes Long-running work" '## Long-running work'
assert_has "aggressive render names the goal primitive"             '/goal <condition>'
assert_has "aggressive render names the loop primitive"             '/loop [interval] <prompt>'
assert_has "aggressive render draws the goal-vs-loop line"          'stopping rule'
assert_has "aggressive render keeps gates inside goal turns"        'every goal turn'
assert_has "aggressive render offers the goal at kickoff"           'Offer the goal at kickoff, not at handoff'
assert_has "aggressive render scopes the goal to the whole outcome" 'Scope the goal to the whole outcome, not the next phase'
assert_has "aggressive render checks hook policy before a goal"    'Check that the goal can run before you offer it'
assert_has "default render turns project corrections into eval cases" 'A correction in a project with `evals/` becomes a case there'
assert_has "default render bounds a subagent's brief"                  "Spawned by another agent? Its brief directs your scope and output — nothing more."
assert_has "default render ungates local commits"                       'A local commit on your own branch or worktree is not a send'
assert_has "default render keeps the merge out of a done-condition"     'not "when it merges"'
assert_has "default render runs /verify before material handoffs"      'Run `/verify` yourself before handing off material work'
assert_has "default render keeps /improve explicit-only"               '`/improve` is explicit-only — never run it unprompted'
assert_has "default render turns lasting behaviour into evals"         'Behaviour that has to hold beyond this task gets an eval, not a reminder'
# agy launches only in its default mode: --mode accept-edits let it write into
# the repo (probe 2026-10-12, playbooks/orchestration.md). Lines are joined
# first so a flag wrapped across two lines is still seen, and `=` counts; the
# only allowed mention is the ban itself ("never `--mode accept-edits`").
agy_bad=""
for f in "$DIR"/skills/*/SKILL.md "$DIR"/skills/*/*.md "$DIR"/roles/*.md "$DIR"/playbooks/*.md; do
  [ -f "$f" ] || continue
  tr '\n' ' ' < "$f" | tr -s ' \t' '  ' | grep -oE '.{0,8}--mode[ =]accept-edits' | grep -vq 'never `--mode' \
    && agy_bad="$agy_bad ${f#"$DIR"/}"
done
[ -z "$agy_bad" ] && ok "no shipped instruction launches agy with --mode accept-edits" \
                  || bad "no shipped instruction launches agy with --mode accept-edits:$agy_bad"
AUTONOMY=balanced render
assert_has "AUTONOMY=balanced keeps the Long-running work section" '## Long-running work'
assert_no "AUTONOMY=balanced leaves no marker leak" 'SECTION:'

# 3. Nested sections: artifacts off removes the nested preview-* blocks too.
INC_ARTIFACTS=n render
assert_no "INC_ARTIFACTS=n removes Output artifacts" 'Output artifacts'
assert_no "INC_ARTIFACTS=n removes nested preview block" 'serve over Tailscale'
assert_no "INC_ARTIFACTS=n leaves no marker leak" 'SECTION:'

# 4. Mutually-exclusive nested choice: tailscale shows the tailscale block, not local.
PREVIEW=tailscale render
assert_has "PREVIEW=tailscale renders the Tailscale block" 'serve over Tailscale'
assert_no  "PREVIEW=tailscale omits the local-serve block"  'Serve/open artifacts locally'
PREVIEW=local render
assert_has "PREVIEW=local renders the local block"   'Serve/open artifacts locally'
assert_no  "PREVIEW=local omits the Tailscale block"  'serve over Tailscale'

# 5. Optional Environment line: omitted when empty, present when set.
ENVIRONMENT="" render
assert_no  "empty ENVIRONMENT omits the Environment line" '**Environment:**'
ENVIRONMENT="a custom box" render
assert_has "set ENVIRONMENT includes the Environment line" 'a custom box'

# 6. Values with sed-special chars and a newline render literally (no abort).
CARES=$'speed & scale | <x>\nsecond \\ line' render
[ -s "$ERR" ] && bad "special-char value renders without error" || ok "special-char value renders without error"
assert_has "ampersand/pipe/angle chars render literally" 'speed & scale | <x>'
assert_has "newline in a value is preserved"             'second \ line'

# 6b. Memory backend: MEM_KIND tailors the {{MEMORY_PATHS}} bullets.
MEM_KIND=local MEM_PATH='~/.hermes/' render
assert_has "MEM_KIND=local names the local store path" 'local memory store at `~/.hermes/`'
MEM_KIND=mcp MEM_TOOL='Obsidian' render
assert_has "MEM_KIND=mcp names the notes app"      'notes live in **Obsidian**'
assert_no  "MEM_KIND=mcp omits the local-store bullet" 'local memory store at'
MEM_KIND=both MEM_PATH='~/.hermes/' MEM_TOOL='Notion' render
assert_has "MEM_KIND=both names the local store" 'local memory store at `~/.hermes/`'
assert_has "MEM_KIND=both names the notes app"   'notes live in **Notion**'
MEM_BLOCK='  - Hand-written bullet.' MEM_KIND=local render
assert_has "explicit MEM_BLOCK overrides MEM_KIND" 'Hand-written bullet.'

# 6c. {{EXTRAS}} splice: personal sections appear verbatim; empty leaves no
#     leak (test 1 covers the leak half). EXTRAS is file-fed normally; the env
#     var reaches render() directly under AIGI_NO_USER_ENV.
EXTRAS=$'## My extra section\n\n- A machine-specific rule.' render
assert_has "EXTRAS content is spliced into the render" '## My extra section'
assert_has "EXTRAS bullets survive verbatim"           '- A machine-specific rule.'

# 7. Every {{VAR}} placeholder in the template is substituted in a full render.
#    (for-loop, not a while|grep pipeline — the latter exits after the first
#    match and silently can't fail.)
render
leaks=""
for v in $(grep -oE '\{\{[A-Z_]+\}\}' "$DIR/template.md" | sort -u); do
  grep -qF -- "$v" "$OUT" && leaks="$leaks $v"
done
[ -z "$leaks" ] && ok "all template placeholders are handled" \
                || bad "template placeholders leaked:$leaks"

# 7b. The inverse: every name in SUBST_VARS is actually referenced as {{NAME}} in
#     the template — catches a var that's prompted/saved but renders nowhere (a
#     silently-discarded answer, as a stale TS_IP once was).
subst="$(sed -n 's/^SUBST_VARS=(\([^)]*\)).*/\1/p' "$CUSTOMIZE")"
unused=""
for v in $subst; do
  grep -qF "{{$v}}" "$DIR/template.md" || unused="$unused $v"
done
[ -z "$unused" ] && ok "every SUBST_VAR is used in the template" \
                 || bad "SUBST_VARS not referenced in template.md:$unused"

# 8. Every <!--SECTION:x--> in the template is referenced by render()'s keep
#    builder — catches a section added to the template with no toggle (which
#    would otherwise be silently dropped or always-kept forever).
missing=""
for s in $(grep -oE '<!--SECTION:[A-Za-z0-9_-]+-->' "$DIR/template.md" | sed -E 's/<!--SECTION:(.*)-->/\1/' | sort -u); do
  grep -qF "{keep}${s}:" "$CUSTOMIZE" || missing="$missing $s"
done
[ -z "$missing" ] && ok "every template section is wired into render()" \
                  || bad "template sections not wired into render():$missing"

# 9. No template line carries more than one SECTION marker (the depth counter
#    assumes one per line).
if [ "$(grep -cE '<!--/?SECTION:[A-Za-z0-9_-]+-->.*<!--/?SECTION:' "$DIR/template.md")" -eq 0 ]; then
  ok "no template line has two SECTION markers"
else
  bad "a template line has two SECTION markers (breaks the depth counter)"
fi

# 10. The committed examples are reproducible from their .env inputs (so they
#     can't silently drift from the template).
for ex in "$DIR"/examples/*.env; do
  [ -e "$ex" ] || continue
  base="$(basename "$ex" .env)"; md="$DIR/examples/$base.md"
  ( set -a; . "$ex"; set +a; AIGI_NO_USER_ENV=1 "$CUSTOMIZE" --print ) > "$EXOUT" 2>/dev/null
  if [ -f "$md" ] && diff -q "$EXOUT" "$md" >/dev/null; then
    ok "example $base reproduces from $base.env"
  else
    bad "example $base reproduces from $base.env"
  fi
done
rm -f "$EXOUT"

# ---- refuter rubric + artifact policy --------------------------------------
render
assert_has "artifacts section states a diagram policy" 'A diagram has to earn its place'
assert_has "diagram policy requires selectable labels, not a picture" 'never a raster image'
assert_has "diagram policy forbids inventing shapes" "don't add a box, an arrow"

# The rubric lives inline in the role because the Codex dialect is one TOML
# string with no way to reference another file — so assert both dialects carry it.
grep -qF 'score the claim, not your effort' "$DIR/roles/refuter.md" \
  && ok "refuter role carries the rubric" \
  || bad "refuter role carries the rubric"
# roles/codex/ is GENERATED and gitignored, so it does not exist in a fresh
# checkout — which is exactly what CI has. Render before asserting rather than
# depending on another test having run first: a test whose result depends on
# suite order passes locally and fails in CI, which is how this one hid.
"$DIR/render-roles.sh" >/dev/null 2>&1
grep -qF 'Scope match' "$DIR/roles/codex/refuter.toml" 2>/dev/null \
  && ok "refuter rubric renders into the Codex dialect" \
  || bad "refuter rubric renders into the Codex dialect"
# The threshold has to be an action, not a note.
grep -qF 'Scope match is 2' "$DIR/roles/refuter.md" \
  && ok "refuter rubric gates 'holds' on scope match" \
  || bad "refuter rubric gates 'holds' on scope match"
grep -qF 'pre-emit' "$DIR/playbooks/quality-workflows.md" \
  && ok "quality-workflows places the refuter pre-emit" \
  || bad "quality-workflows places the refuter pre-emit"

# evals: an entry may point at a role or playbook surface, and a bad path must
# fail loudly rather than silently checking the render instead.
EVF="$(mktemp -d)"; mkdir -p "$EVF/evals"
cp "$DIR/evals/run.sh" "$EVF/evals/"; cp -R "$DIR/customize.sh" "$DIR/template.md" "$DIR/extras.local.md" "$EVF/" 2>/dev/null
printf '## BEH-99 — bad path\nanchor: anything\norigin: test\nfile: roles/does-not-exist.md\n' > "$EVF/evals/behaviours.md"
# Capture, then match. Piping run.sh into grep would report the PIPELINE status
# under `set -o pipefail`, which is run.sh's deliberate exit 1 — so a passing
# assertion would read as a failure for a reason that has nothing to do with it.
ev_bad_out="$( cd "$EVF" && ./evals/run.sh 2>&1 )" || true
case "$ev_bad_out" in
  *"BAD FILE"*) ok  "evals fails loudly on a file: path that does not exist";;
  *)            bad "evals fails loudly on a file: path that does not exist";;
esac
rm -rf "$EVF"

# ---- vendored skill integrity ----------------------------------------------
echo ""
}

t_vendored_skills_import_integrity() {
echo "== vendored skills (import integrity) =="

"$DIR/verify-skills.sh" >/dev/null 2>&1 \
  && ok "verify-skills passes against the recorded manifest" \
  || bad "verify-skills passes against the recorded manifest"

# Every vendored tree must be recorded, or an import lands unpinned and silent.
vs_disk="$(find "$DIR/.agents/skills" -maxdepth 1 -mindepth 1 -type d | wc -l | tr -d ' ')"
vs_rec="$(jq -r '.skills | keys | length' "$DIR/skills-manifest.json" 2>/dev/null)"
[ "$vs_disk" = "$vs_rec" ] \
  && ok "every vendored skill is in the manifest ($vs_disk)" \
  || bad "every vendored skill is in the manifest (disk=$vs_disk recorded=$vs_rec)"

# The instrument has to be able to fail. A single byte, deep in the largest tree,
# must be caught — that is the case skills-lock.json misses entirely.
VSD="$(mktemp -d)"
cp -R "$DIR/.agents" "$DIR/verify-skills.sh" "$DIR/skills-manifest.json" "$VSD/" 2>/dev/null
vs_target="$(find "$VSD/.agents/skills/ux-audit" -type f -name '*.json' | head -1)"
if [ -n "$vs_target" ]; then
  printf ' ' >> "$vs_target"
  if ( cd "$VSD" && ./verify-skills.sh >/dev/null 2>&1 ); then
    bad "a one-byte change inside a vendored tree fails verification"
  else
    ok "a one-byte change inside a vendored tree fails verification"
  fi
else
  bad "a one-byte change inside a vendored tree fails verification (no target file found)"
fi
rm -rf "$VSD"

# ---- design policy is routed, not restated ---------------------------------
render
assert_has "design section routes to the project's guardrails" "cite it, don't restate it"
assert_has "design section names a ban ID to cite" 'DES-03'
assert_no  "design section no longer restates the scales rule" 'Stay on the scales'
# The a11y floor is kept ON PURPOSE despite partly duplicating DES-22 / UX-07:
# a project shipping no guardrails/ would otherwise get no accessibility rule.
assert_has "design section keeps the a11y floor for projects with no guardrails" 'the floor that holds when there are no guardrails'
assert_has "design section keeps axe-core as the automated check" 'axe-core'

# ---- evals: the behaviour anchors ------------------------------------------
echo ""
}

t_evals_instruction_regressions() {
echo "== evals (instruction regressions) =="

"$DIR/evals/run.sh" >/dev/null 2>&1 \
  && ok "evals/run.sh passes against the default render" \
  || bad "evals/run.sh passes against the default render"

# ---- task evals (evals/task-eval.sh + evals/packs/) ------------------------------
# The verdict contract: every valid fixture passes, every invalid one is rejected.
# The browser goldens (evals/packs/design/goldens/run.sh) need Chromium, so they
# run locally, not here.
"$DIR/evals/check-verdict.sh" --fixtures >/dev/null 2>&1 \
  && ok "task-eval: the verdict contract accepts its valid fixtures and rejects every invalid one" \
  || bad "task-eval: the verdict contract accepts its valid fixtures and rejects every invalid one"
te_help="$("$DIR/evals/task-eval.sh" --help 2>&1)"
{ printf '%s' "$te_help" | grep -q 'task-eval run' && printf '%s' "$te_help" | grep -q 'task-eval receipt' \
  && printf '%s' "$te_help" | grep -q 'task-eval example'; } \
  && ok "task-eval: --help lists run, receipt and example" \
  || bad "task-eval: --help lists run, receipt and example"
te_ok=1
for f in capture.mjs gates.mjs report.mjs canary.mjs grade.md config.example.json goldens/run.sh goldens/expected.json goldens/config.json; do
  [ -f "$DIR/evals/packs/design/$f" ] || { te_ok=0; echo "    missing evals/packs/design/$f"; }
done
for f in config.example.json goldens/expected.json goldens/config.json goldens/config-blocked.json; do
  jq -e . "$DIR/evals/packs/design/$f" >/dev/null 2>&1 || { te_ok=0; echo "    not valid JSON: evals/packs/design/$f"; }
done
[ "$te_ok" = 1 ] && ok "task-eval: the design pack has its runner, gates, grader prompt, example config and goldens" \
  || bad "task-eval: the design pack has its runner, gates, grader prompt, example config and goldens"
# The gate table in gates.mjs's header lists each id once, and every gate the code
# emits is in that table (ids are stable and cited by verdicts and reports).
te_doc="$(grep -oE '^//   G-[0-9]{2}' "$DIR/evals/packs/design/gates.mjs" | grep -oE 'G-[0-9]{2}' | sort)"
te_code="$(grep -oE "gate\('G-[0-9]{2}'" "$DIR/evals/packs/design/gates.mjs" | grep -oE 'G-[0-9]{2}' | sort -u)"
{ [ -n "$te_doc" ] && [ -z "$(printf '%s\n' "$te_doc" | uniq -d)" ] && [ "$te_doc" = "$te_code" ]; } \
  && ok "task-eval: every design gate is documented once in gates.mjs and the table matches the code" \
  || bad "task-eval: every design gate is documented once in gates.mjs and the table matches the code"
# Browser-free engine checks: the pack scripts parse, the report renders a graded
# verdict, and receipt/baseline refuse what they must refuse (these paths run on
# macOS CI too: shasum fallback, bash 3.2).
if command -v node >/dev/null 2>&1; then
  te_ok=1
  for f in capture.mjs gates.mjs report.mjs canary.mjs; do node --check "$DIR/evals/packs/design/$f" 2>/dev/null || { te_ok=0; echo "    node --check failed: $f"; }; done
  TER="$(mktemp -d)"; cp "$DIR/evals/fixtures/verdict/valid-with-grader.json" "$TER/verdict.json"
  node "$DIR/evals/packs/design/report.mjs" --run "$TER" >/dev/null 2>&1 || te_ok=0
  { grep -q 'Grader: agy' "$TER/report.html" && ! grep -q 'Grader:  ·' "$TER/report.html"; } 2>/dev/null || { te_ok=0; echo "    report.html doesn't name the grader's cli"; }
  [ "$te_ok" = 1 ] && ok "task-eval: the pack scripts parse and the report renders a graded verdict" \
    || bad "task-eval: the pack scripts parse and the report renders a graded verdict"
fi
TEH="$(mktemp -d)"; TEG="$(mktemp -d)/repo"; mkdir -p "$TEG"
( cd "$TEG" && git init -q && git config user.email t@t.t && git config user.name t && echo a > a.txt && git add -A && git commit -qm init ) >/dev/null 2>&1
te_run="$TEH/.ai-context/repo-evals/runs/20260101-000000-1-design"; mkdir -p "$te_run/after"; echo '{}' > "$te_run/after/capture.json"
te_fp="$(cd "$TEG" && HOME="$TEH" bash -c 'eval "$(sed -n "/^realpath_()/p;/^sha256()/p;/^fingerprint()/,/^}/p" "$0")"; fingerprint' "$DIR/evals/task-eval.sh")"
jq --arg fp "$te_fp" '.repo = {name: "repo", sha: "x", fingerprint: $fp, afterSource: "tree"}' "$DIR/evals/fixtures/verdict/valid-with-grader.json" > "$te_run/verdict.json"
te_r1="$(cd "$TEG" && HOME="$TEH" "$DIR/evals/task-eval.sh" receipt 2>&1)"; te_c1=$?
echo new > "$TEG/new.txt"; te_r2="$(cd "$TEG" && HOME="$TEH" "$DIR/evals/task-eval.sh" receipt 2>&1)"; te_c2=$?
te_fp2="$(cd "$TEG" && HOME="$TEH" bash -c 'eval "$(sed -n "/^realpath_()/p;/^sha256()/p;/^fingerprint()/,/^}/p" "$0")"; fingerprint' "$DIR/evals/task-eval.sh")"
echo changed > "$TEG/new.txt"
te_fp3="$(cd "$TEG" && HOME="$TEH" bash -c 'eval "$(sed -n "/^realpath_()/p;/^sha256()/p;/^fingerprint()/,/^}/p" "$0")"; fingerprint' "$DIR/evals/task-eval.sh")"
{ [ -n "$te_fp" ] && [ "$te_c1" = 0 ] && printf '%s' "$te_r1" | grep -q '^fresh:' && [ "$te_c2" != 0 ] && [ "$te_fp2" != "$te_fp3" ]; } \
  && ok "task-eval: receipt is fresh for its tree, stale after an edit, and untracked contents count" \
  || { bad "task-eval: receipt is fresh for its tree, stale after an edit, and untracked contents count"; echo "    fp=$te_fp r1=$te_r1 r2=$te_r2"; }
rm -f "$TEG/new.txt"
jq '.verdict = "blocked"' "$te_run/verdict.json" > "$te_run/v" && mv "$te_run/v" "$te_run/verdict.json"
te_r3="$(cd "$TEG" && HOME="$TEH" "$DIR/evals/task-eval.sh" receipt 2>&1)"; te_c3=$?
te_b="$(cd "$TEG" && HOME="$TEH" "$DIR/evals/task-eval.sh" baseline accept "$te_run" 2>&1)"; te_cb=$?
{ [ "$te_c3" != 0 ] && [ "$te_cb" != 0 ] && [ ! -e "$TEH/.ai-context/repo-evals/baselines" ]; } \
  && ok "task-eval: a blocked run is neither a receipt nor a baseline" \
  || { bad "task-eval: a blocked run is neither a receipt nor a baseline"; echo "    receipt=$te_r3 baseline=$te_b"; }
# The grade merge, without a live grader: an image path, an "(diff)" ref and "critical"
# normalise; an unsourced blocker is kept and still lowers pass; the result is valid.
TEM="$(mktemp -d)"; cp "$DIR/evals/fixtures/verdict/valid.json" "$TEM/v.json"
te_g='{"canary":"x","verdict":"pass","overallScore":80,"findings":[{"severity":"critical","title":"a","evidence":{"ref":"after/shots/home-390-default.png"}},{"severity":"low","title":"b","evidence":{"ref":"home-390-default (diff)"}},{"severity":"low","title":"d","evidence":{"ref":"/x/grader-agy/img/home-390-default~diff.png"}},{"severity":"blocker","title":"c","evidence":{"ref":"somewhere"}}]}'
bash -c 'eval "$(sed -n "/^family_of()/,/^}/p;/^merge_grade()/,/^}/p" "$0")"; merge_grade "$1" "$2" agy gemini-4-carbon-high Anthropic 2 2' "$DIR/evals/task-eval.sh" "$TEM/v.json" "$te_g" >/dev/null 2>&1
{ jq -e '.verdict == "with-issues" and .graderStatus == "ran" and (.graders[0].findings | map(.evidence.ref) | index("home-390-default~diff") != null)
         and (.graders[0].findings[0].severity == "blocker") and (.graders[0].unsourcedFindings | length) == 1
         and ([.graders[0].findings[] | select(.title == "d") | .evidence.ref] == ["home-390-default~diff"])' "$TEM/v.json" >/dev/null 2>&1 \
  && "$DIR/evals/check-verdict.sh" "$TEM/v.json" >/dev/null 2>&1; } \
  && ok "task-eval: a grade merges with refs normalised, unsourced findings kept, and a blocker lowering pass" \
  || bad "task-eval: a grade merges with refs normalised, unsourced findings kept, and a blocker lowering pass"
cp "$DIR/evals/fixtures/verdict/valid.json" "$TEM/v2.json"
bash -c 'eval "$(sed -n "/^family_of()/,/^}/p;/^merge_grade()/,/^}/p" "$0")"; merge_grade "$1" "$2" agy gemini-4-carbon-high Anthropic 2 2' "$DIR/evals/task-eval.sh" "$TEM/v2.json" '{"canary":"x","verdict":"pass","findings":[{"severity":"blocker","title":"z","evidence":{"ref":"near the top"}}]}' >/dev/null 2>&1
jq -e '.verdict == "with-issues"' "$TEM/v2.json" >/dev/null 2>&1 \
  && ok "task-eval: an unsourced blocker on its own still lowers pass" \
  || bad "task-eval: an unsourced blocker on its own still lowers pass"
# agy's log, found by decoding: a quota error, a pretty-printed result after a
# plain-text preamble, and a denied action are each told apart.
TEA="$(mktemp -d)"
printf '{"status":"ERROR","response":"","error":"Individual quota reached. Resets in 50m."}\n' > "$TEA/err.log"
printf 'jetski: starting\n{\n  "status": "SUCCESS",\n  "response": "{\\"canary\\":\\"1\\"}"\n}\n' > "$TEA/ok.log"
printf '{"status":"SUCCESS","response":"x","denied_actions":[{"action":"command"}]}\n' > "$TEA/den.log"
te_pa() { bash -c 'eval "$(sed -n "/^parse_agy_log()/,/^}/p" "$0")"; parse_agy_log "$1" | head -1' "$DIR/evals/task-eval.sh" "$1"; }
{ [ "$(te_pa "$TEA/err.log")" = error ] && [ "$(te_pa "$TEA/ok.log")" = ok ] && [ "$(te_pa "$TEA/den.log")" = denied ]; } \
  && ok "task-eval: agy results parse through preambles and pretty-printing; errors and denials are told apart" \
  || bad "task-eval: agy results parse through preambles and pretty-printing; errors and denials are told apart"
# A pass graded only by a weak fallback (GPT-6 Luna) is with-issues; a strong grader's pass stays.
jq '.verdict = "pass" | .graders = [{"cli":"codex","model":"gpt-6-luna","family":"OpenAI","authorFamily":"Anthropic","sawScreenshots":true,"verdict":"pass","findings":[]}] | .graderStatus = "ran"' \
  "$DIR/evals/fixtures/verdict/valid.json" > "$TEA/weak.json"
jq '.graders[0].model = "gemini-4-carbon-high" | .graders[0].cli = "agy" | .graders[0].family = "Google"' "$TEA/weak.json" > "$TEA/strong.json"
for f in weak strong; do bash -c 'eval "$(sed -n "/^mark_weak_grade()/,/^}/p" "$0")"; mark_weak_grade "$1"' "$DIR/evals/task-eval.sh" "$TEA/$f.json" 2>/dev/null; done
{ [ "$(jq -r .verdict "$TEA/weak.json")" = with-issues ] && [ "$(jq -r .verdict "$TEA/strong.json")" = pass ]; } \
  && ok "task-eval: a pass graded only by a weak fallback becomes with-issues" \
  || bad "task-eval: a pass graded only by a weak fallback becomes with-issues"
# A grader that reads back fewer image codes than it was shown skimmed: pass drops, a
# prior note is kept; reading them all leaves pass alone.
jq '.graders[0].imagesShown = 3 | .graderNote = "earlier"' "$TEA/strong.json" > "$TEA/skim.json"; cp "$TEA/strong.json" "$TEA/full.json"
te_mv() { bash -c 'eval "$(sed -n "/^mark_verified()/,/^}/p" "$0")"; mark_verified "$1" "$2"' "$DIR/evals/task-eval.sh" "$1" "$2"; }
te_mv "$TEA/skim.json" 1; jq '.graders[0].imagesShown = 3' "$TEA/full.json" > "$TEA/f2" && mv "$TEA/f2" "$TEA/full.json"; te_mv "$TEA/full.json" 3
{ jq -e '.verdict == "with-issues" and .graders[0].imagesVerified == 1 and (.graderNote | startswith("earlier; agy read 1 of 3"))' "$TEA/skim.json" >/dev/null \
  && jq -e '.verdict == "pass" and .graders[0].imagesVerified == 3' "$TEA/full.json" >/dev/null && "$DIR/evals/check-verdict.sh" "$TEA/skim.json" >/dev/null 2>&1; } \
  && ok "task-eval: a grader that skips image codes drops pass to with-issues" \
  || bad "task-eval: a grader that skips image codes drops pass to with-issues"
# The author is read from exactly one host's markers; markers for two hosts (codex
# launched from Claude Code inherits CLAUDECODE) are ambiguous and need --author.
te_df() { env -u CLAUDECODE -u CODEX_THREAD_ID -u CODEX_SESSION_ID "$@" bash -c 'eval "$(sed -n "/^detect_family()/,/^}/p" "$0")"; detect_family 2>/dev/null' "$DIR/evals/task-eval.sh"; }
{ [ "$(te_df CLAUDECODE=1)" = anthropic ] && [ "$(te_df CODEX_THREAD_ID=x)" = openai ] \
  && [ -z "$(te_df CLAUDECODE=1 CODEX_THREAD_ID=x)" ] && [ -z "$(te_df)" ]; } \
  && ok "task-eval: the author family comes from exactly one host's markers" \
  || bad "task-eval: the author family comes from exactly one host's markers"
# A gitignored serve.static dir with no serve.build may be stale: that run is no receipt.
TES="$(mktemp -d)"; ( cd "$TES" && git init -q && printf 'dist/\n' > .gitignore && mkdir dist ) >/dev/null 2>&1
printf '{"serve":{"static":"dist"}}' > "$TES/a.json"; printf '{"serve":{"static":"dist","build":"true"}}' > "$TES/b.json"
te_as() { bash -c 'eval "$(sed -n "/^after_source()/,/^}/p" "$0")"; after_source "$1" "$2"' "$DIR/evals/task-eval.sh" "$TES" "$1"; }
{ [ "$(te_as "$TES/a.json")" != tree ] && [ "$(te_as "$TES/b.json")" = tree ]; } \
  && ok "task-eval: an unbuilt, gitignored static dir is not stamped as this tree" \
  || bad "task-eval: an unbuilt, gitignored static dir is not stamped as this tree"
# The engine's UI patterns are the nudge hook's, character for character.
{ [ "$(grep -E '^ui_re=' "$DIR/hooks/quality-nudge.sh")" = "$(grep -E '^ui_re=' "$DIR/evals/task-eval.sh")" ] \
  && [ "$(grep -E '^exclude_re=' "$DIR/hooks/quality-nudge.sh")" = "$(grep -E '^exclude_re=' "$DIR/evals/task-eval.sh")" ]; } \
  && ok "task-eval: detect uses the same UI and exclude patterns as the nudge hook" \
  || bad "task-eval: detect uses the same UI and exclude patterns as the nudge hook"
te_h="$("$DIR/evals/task-eval.sh" --help)"
printf '%s' "$te_h" | grep -q 'Exit: 0 pass' && printf '%s' "$te_h" | grep -q 'never a receipt' \
  && ok "task-eval: --help includes the exit codes and the --gates-only rule" \
  || bad "task-eval: --help includes the exit codes and the --gates-only rule"
te_m="$("$DIR/evals/task-eval.sh" run --goal 2>&1)"; te_cm=$?
{ [ "$te_cm" = 2 ] && printf '%s' "$te_m" | grep -q 'needs a value'; } \
  && ok "task-eval: a flag without its value is a usage error (exit 2), not a crash" \
  || bad "task-eval: a flag without its value is a usage error (exit 2), not a crash"

# Every entry must carry an anchor and an origin, or the run reports a behaviour
# it cannot actually check and a half-written entry passes as coverage.
ev_bad=0
ev_ids="$(grep -c '^## BEH-' "$DIR/evals/behaviours.md")"
ev_anchors="$(grep -c '^anchor: ' "$DIR/evals/behaviours.md")"
ev_origins="$(grep -c '^origin: ' "$DIR/evals/behaviours.md")"
[ "$ev_ids" = "$ev_anchors" ] && [ "$ev_ids" = "$ev_origins" ] || ev_bad=1
[ "$ev_bad" = 0 ] \
  && ok "every behaviour declares an anchor and an origin ($ev_ids)" \
  || bad "every behaviour declares an anchor and an origin (ids=$ev_ids anchors=$ev_anchors origins=$ev_origins)"

# Stable IDs are the contract: a duplicate makes a failure message ambiguous.
[ "$(grep -o '^## BEH-[0-9]*' "$DIR/evals/behaviours.md" | sort | uniq -d | wc -l)" -eq 0 ] \
  && ok "behaviour IDs are unique" \
  || bad "behaviour IDs are unique"

# The instrument has to be able to fail, or it is decoration. Break one anchor in
# a throwaway copy of the tree and require a named, non-zero failure.
EVD="$(mktemp -d)"
cp -R "$DIR/customize.sh" "$DIR/template.md" "$DIR/extras.local.md" "$EVD/" 2>/dev/null
mkdir -p "$EVD/evals"; cp "$DIR/evals/run.sh" "$DIR/evals/behaviours.md" "$EVD/evals/"
# Reword the protected findings rule the way a plausible concision edit would.
sed 's/\*\*Findings are never trimmed for brevity\.\*\*/**Keep findings brief.**/' \
  "$DIR/template.md" > "$EVD/template.md"
ev_out="$(cd "$EVD" && AIGI_NO_USER_ENV=1 ./evals/run.sh 2>&1)"; ev_rc=$?
if [ "$ev_rc" -ne 0 ] && printf '%s' "$ev_out" | grep -q 'BEH-04'; then
  ok "a plausible concision edit fails the eval, naming the behaviour"
else
  bad "a plausible concision edit fails the eval, naming the behaviour"
fi
rm -rf "$EVD"

# ---- load_env (the parser) — runs WITHOUT AIGI_NO_USER_ENV via a temp env ----
echo ""
}

t_load_env_parser_tests() {
echo "== load_env parser tests =="
ENVF="$(mktemp "${TMPDIR:-/tmp}/.aigi.XXXXXX")"   # template: bare mktemp errors on BSD/macOS
cat > "$ENVF" <<'EOF'
NAME="Quote Tester"
EOF
# Single-quoted format string: the $( ) must reach the file unexpanded, or the
# canary fires while writing the fixture instead of while parsing it.
printf 'EVIL="$(touch %s)"\n' "$PWNED" >> "$ENVF"
cat >> "$ENVF" <<'EOF'
ROLE='one'\''s job'
CARES="line one
line two"
EOF
unset AIGI_NO_USER_ENV
rm -f "$PWNED"
# Render with a project that loads this env by copying it into place is invasive;
# instead source the loader in a sub-bash that defines the lists + load_env.
out="$(
  AIGI_NO_USER_ENV="" bash -c '
    set -euo pipefail
    '"$(sed -n '/^SUBST_VARS=/p;/^CTRL_VARS=/p;/^INC_VARS=/p' "$CUSTOMIZE")"'
    NAME=""; ROLE=""; CARES=""; EVIL=""
    '"$(sed -n '/^load_env() {/,/^}/p' "$CUSTOMIZE")"'
    load_env "$1"
    printf "NAME=[%s]\nROLE=[%s]\nCARES=[%s]\nEVIL=[%s]\n" "$NAME" "$ROLE" "$CARES" "${EVIL:-<unset>}"
  ' _ "$ENVF"
)"
echo "$out" | grep -qF 'NAME=[Quote Tester]' && ok "quoted scalar parsed" || bad "quoted scalar parsed"
echo "$out" | grep -qF "ROLE=[one's job]"     && ok "single-quote idiom un-escaped" || bad "single-quote idiom un-escaped"
echo "$out" | grep -qF 'line two'             && ok "multi-line quoted value preserved" || bad "multi-line quoted value preserved"
echo "$out" | grep -qF 'EVIL=[<unset>]'       && ok "non-allowlisted key ignored" || bad "non-allowlisted key ignored"
[ ! -e "$PWNED" ] && ok "value is NOT executed (no code injection)" || bad "value is NOT executed (no code injection)"
rm -f "$ENVF" "$PWNED"

# Shell env outranks the context files: run a copy of the engine beside a
# my-context.env, once plain (file wins) and once with an explicit env var.
PT="$(mktemp -d)"
cp "$CUSTOMIZE" "$DIR/template.md" "$PT/"
printf 'INC_DOCS="n"\n' > "$PT/my-context.env"
pt_file="$(cd "$PT" && bash ./customize.sh --print 2>/dev/null | grep -cF 'Documentation first' || true)"
pt_env="$(cd "$PT" && INC_DOCS=y bash ./customize.sh --print 2>/dev/null | grep -cF 'Documentation first' || true)"
{ [ "$pt_file" = 0 ] && [ "$pt_env" != 0 ]; } \
  && ok "explicit shell env var outranks my-context.env" \
  || bad "explicit shell env var outranks my-context.env (file=$pt_file env=$pt_env)"
rm -rf "$PT"

# ---- role source contract — roles/*.md is the canonical source for BOTH
#      dialects, and nothing downstream reads it strictly: install-roles.sh
#      copies it, render-roles.sh renders it. A role with a typo'd tools: entry,
#      a name that disagrees with its filename, or a missing Return section
#      installs cleanly and then quietly behaves like a generic agent. Assert the
#      contract in the source, where a break is cheap to find.
echo ""
}

t_role_source_contract() {
echo "== role source contract =="

# Extend deliberately: an unknown tool name in frontmatter is silently dropped by
# the host, which is exactly the failure this list exists to catch.
ROLE_TOOLS_OK=" Read Grep Glob Bash Edit Write WebFetch WebSearch "

role_fm() {  # $1 = file, $2 = key -> trimmed value, surrounding quotes stripped
  awk -v key="$2" '
    { sub(/\r$/,"") }
    NR==1 && $0=="---" { infm=1; next }
    infm && $0=="---"  { exit }
    infm && $0 ~ ("^" key ":") {
      v=$0; sub("^" key ":[[:space:]]*","",v); gsub(/[[:space:]]+$/,"",v)
      if (v ~ /^".*"$/) v = substr(v, 2, length(v) - 2)
      print v; exit
    }
  ' "$1"
}
role_body() {
  awk '
    { sub(/\r$/,"") }
    NR==1 && $0=="---" { infm=1; next }
    infm && $0=="---"  { infm=0; started=1; next }
    started
  ' "$1"
}

r_fm=""; r_name=""; r_tools=""; r_sandbox=""; r_body=""; r_rem=""; r_sect=""; r_floor=""; r_unatt=""
n_roles=0
for f in "$DIR"/roles/*.md; do
  [ -e "$f" ] || continue
  base="$(basename "$f" .md)"
  [ "$base" = "README" ] && continue
  n_roles=$((n_roles+1))

  head -n1 "$f" | grep -q '^---$' || r_fm="$r_fm $base(no-frontmatter)"
  for k in name description tools effort reminder; do
    [ -n "$(role_fm "$f" "$k")" ] || r_fm="$r_fm $base:$k"
  done

  # The agent is addressed by filename; a disagreeing name: is a role nobody can
  # spawn under the name they typed.
  [ "$(role_fm "$f" name)" = "$base" ] || r_name="$r_name $base"

  for t in $(role_fm "$f" tools | tr ',' ' '); do
    case "$ROLE_TOOLS_OK" in *" $t "*) ;; *) r_tools="$r_tools $base:$t";; esac
  done

  sb="$(role_fm "$f" sandbox)"
  case "$sb" in ""|read-only) ;; *) r_sandbox="$r_sandbox $base:$sb";; esac

  body="$(role_body "$f")"
  [ -n "$(printf '%s' "$body" | tr -d '[:space:]')" ] || r_body="$r_body $base"

  # Same string in three places (frontmatter, first body line, last body line)
  # only helps while the three agree.
  want="**Reminder:** $(role_fm "$f" reminder)"
  first="$(printf '%s\n' "$body" | grep -m1 -v '^[[:space:]]*$' || true)"
  last="$(printf '%s\n' "$body" | grep -v '^[[:space:]]*$' | tail -n1 || true)"
  { [ "$first" = "$want" ] && [ "$last" = "$want" ]; } || r_rem="$r_rem $base"

  { grep -q '^## Hard rules$' "$f" && grep -q '^## Return$' "$f"; } || r_sect="$r_sect $base"

  # A role spawned by cron or a headless one-shot has no lead to ask and no
  # reader but a script: it needs the unattended rule, and its Return has to
  # open with a Status line a wrapper can grep.
  { grep -q '^- \*\*Unattended runs\*\*' "$f" \
    && [ "$(awk '/^## Return$/{r=1;next} r&&/^- /{print;exit}' "$f" | cut -c1-12)" = '- **Status**' ]; } \
    || r_unatt="$r_unatt $base"

  # A read-only role is a reporting role, and a reporting role with no stated
  # floor reports everything it notices.
  if [ "$sb" = "read-only" ]; then
    { grep -q '^## Do not report$' "$f" && grep -qi 'confidence floor' "$f"; } || r_floor="$r_floor $base"
  fi
done

[ "$n_roles" -gt 0 ] && ok "roles/ holds canonical role definitions ($n_roles)" \
                     || bad "roles/ holds canonical role definitions (found none)"
[ -z "$r_fm" ]      && ok "every role declares name/description/tools/effort/reminder" \
                     || bad "role frontmatter keys missing:$r_fm"
[ -z "$r_name" ]    && ok "every role's name matches its filename" \
                     || bad "role name disagrees with filename:$r_name"
[ -z "$r_tools" ]   && ok "every declared tool is a known tool name" \
                     || bad "unknown tool in role frontmatter:$r_tools"
[ -z "$r_sandbox" ] && ok "every declared sandbox value is in-enum" \
                     || bad "unknown sandbox value:$r_sandbox"
[ -z "$r_body" ]    && ok "no role ships an empty body" \
                     || bad "role body is empty:$r_body"
[ -z "$r_rem" ]     && ok "every role body opens and closes with its reminder" \
                     || bad "reminder drifted from the body:$r_rem"
[ -z "$r_sect" ]    && ok "every role states Hard rules and a Return contract" \
                     || bad "role missing Hard rules or Return:$r_sect"
[ -z "$r_unatt" ]   && ok "every role handles unattended runs and its Return opens with Status" \
                     || bad "role missing Unattended runs rule or a leading Status:$r_unatt"
[ -z "$r_floor" ]   && ok "every read-only role states what not to report and a confidence floor" \
                     || bad "read-only role missing Do not report / confidence floor:$r_floor"

# The render must FAIL on a drifted or missing reminder rather than shipping a
# Codex dialect whose instructions disagree with the Claude one.
RTMP="$(mktemp -d)"
mkdir -p "$RTMP/roles"
cp "$DIR"/roles/*.md "$RTMP/roles/"
cp "$DIR/render-roles.sh" "$RTMP/"
bash "$RTMP/render-roles.sh" >/dev/null 2>&1 \
  && ok "render-roles renders the unmodified sources" \
  || bad "render-roles renders the unmodified sources"
sed -i.bak '1,/^\*\*Reminder:\*\*/s/^\*\*Reminder:\*\*/**Reminder:** drifted/' "$RTMP/roles/refuter.md"
bash "$RTMP/render-roles.sh" >/dev/null 2>&1 \
  && bad "render-roles fails loudly when the reminder and the body drift apart" \
  || ok "render-roles fails loudly when the reminder and the body drift apart"
cp "$DIR/roles/refuter.md" "$RTMP/roles/refuter.md"
sed -i.bak '/^reminder:/d' "$RTMP/roles/refuter.md"
bash "$RTMP/render-roles.sh" >/dev/null 2>&1 \
  && bad "render-roles fails loudly when a role has no reminder" \
  || ok "render-roles fails loudly when a role has no reminder"
cp "$DIR/roles/refuter.md" "$RTMP/roles/refuter.md"

# Ports: read-only must survive into each tool's own switch, and an unmapped
# Antigravity tool must fail the render — its docs warn a bad name hangs agy.
bash "$RTMP/render-roles.sh" >/dev/null 2>&1
p_ro=""; p_agy=""
for f in "$DIR"/roles/*.md; do
  base="$(basename "$f" .md)"; [ "$base" = README ] && continue
  if [ "$(role_fm "$f" sandbox)" = read-only ]; then
    grep -qx 'readonly: true' "$RTMP/roles/cursor/$base.md" 2>/dev/null || p_ro="$p_ro $base"
    grep -qE '^  - (write_to_file|replace_file_content|multi_replace_file_content)$' "$RTMP/roles/antigravity/$base.md" && p_agy="$p_agy $base"
  else
    grep -qx 'readonly: true' "$RTMP/roles/cursor/$base.md" 2>/dev/null && p_ro="$p_ro $base(writer)"
  fi
done
[ -z "$p_ro" ]  && ok "Cursor port marks exactly the read-only roles readonly" \
                || bad "Cursor readonly flag wrong for:$p_ro"
[ -z "$p_agy" ] && ok "Antigravity port gives read-only roles no write tools" \
                || bad "Antigravity read-only role has a write tool:$p_agy"
sed -i.bak 's/^tools: Read,/tools: Read, Bogus,/' "$RTMP/roles/refuter.md"
bash "$RTMP/render-roles.sh" >/dev/null 2>&1 \
  && bad "render-roles fails on a tool with no Antigravity mapping" \
  || ok "render-roles fails on a tool with no Antigravity mapping"
rm -rf "$RTMP"

# ---- design-team layer: the manager role and the six design skills ---------
echo ""
}

t_design_team_layer() {
echo "== design-team layer =="
[ -f "$DIR/roles/design-manager.md" ] \
  && ok "the design-manager role ships in roles/" \
  || bad "the design-manager role ships in roles/"
# The teams playbook ships without orchestration.md when INC_ORCHESTRATION=n,
# so every link to it must sit under a stated fallback.
grep -qF "If \`~/.ai/orchestration.md\` isn't installed" "$DIR/playbooks/agent-teams.md" \
  && ok "agent-teams playbook says what to do when orchestration.md isn't installed" \
  || bad "agent-teams playbook says what to do when orchestration.md isn't installed"
grep -q '^| `design-manager` |' "$DIR/playbooks/agent-teams.md" \
  && ok "the agent-teams playbook routes to design-manager" \
  || bad "the agent-teams playbook routes to design-manager"
# The playbook states how many roles ship; it has to track roles/*.md.
n_role_files="$(find "$DIR/roles" -maxdepth 1 -name '*.md' ! -name README.md | wc -l | tr -d ' ')"
n_role_rows="$(grep -cE '^\| `[a-z-]+` \| .* \| (yes|no|documents only|tests only) \|$' "$DIR/playbooks/agent-teams.md")"
[ "$n_role_files" = "$n_role_rows" ] \
  && ok "the playbook role table has one row per role ($n_role_files)" \
  || bad "the playbook role table has one row per role (files=$n_role_files rows=$n_role_rows)"
grep -qF 'All twelve in the table above ship by default' "$DIR/playbooks/agent-teams.md" \
  && [ "$n_role_files" = 12 ] \
  && ok "the playbook's role count matches roles/ (twelve)" \
  || bad "the playbook's role count matches roles/ (says twelve, found $n_role_files)"

# The six skills are portable (one dialect for every tool) and CORE: they live
# in skills/, which installs for everyone, and never in the design group that
# INC_DESIGN can switch off.
DESIGN_TEAM_SKILLS="critique figma-parity handoff research-synthesis one-on-one team-digest"
ds_bad=""
for sn in $DESIGN_TEAM_SKILLS; do
  sf="$DIR/skills/$sn/SKILL.md"
  [ -f "$sf" ] || { ds_bad="$ds_bad $sn:missing"; continue; }
  fm_keys="$(awk 'NR==1&&$0=="---"{f=1;next} f&&$0=="---"{exit} f&&/^[A-Za-z_-]+:/{sub(/:.*/,"");print}' "$sf" | sort | tr '\n' ' ')"
  [ "$fm_keys" = "description name " ] || ds_bad="$ds_bad $sn:frontmatter($fm_keys)"
  [ "$(sed -n 2p "$sf")" = "name: $sn" ] || ds_bad="$ds_bad $sn:name"
  grep -qF '!`' "$sf"          && ds_bad="$ds_bad $sn:injection"
  grep -qF '$ARGUMENTS' "$sf"  && ds_bad="$ds_bad $sn:ARGUMENTS"
  grep -q 'allowed-tools' "$sf" && ds_bad="$ds_bad $sn:allowed-tools"
done
[ -z "$ds_bad" ] && ok "the six design-team skills exist in the portable dialect (name + description only)" \
                 || bad "design-team skill format:$ds_bad"
ds_group="$(sed -n 's/^DESIGN_SKILLS="\(.*\)"$/\1/p' "$DIR/install-skills.sh")"
ds_gated=""
for sn in $DESIGN_TEAM_SKILLS; do
  case " $ds_group " in *" $sn "*) ds_gated="$ds_gated $sn";; esac
  [ -e "$DIR/.agents/skills/$sn" ] && ds_gated="$ds_gated $sn(vendored)"
done
{ [ -n "$ds_group" ] && [ -z "$ds_gated" ]; } \
  && ok "the design-team skills are core, not behind the design group" \
  || bad "design-team skills gated behind INC_DESIGN:${ds_gated:- (no DESIGN_SKILLS line found)}"
unset n_role_files n_role_rows DESIGN_TEAM_SKILLS ds_bad sn sf fm_keys ds_group ds_gated
# An unattended run (a goal or loop turn, nobody to answer) must finish or say
# it is blocked, and end on a result line a /goal checker can read from chat.
# The three skills that report inside the project write the exclude file through
# the shell: edit tools are denied under .git/ (guard-paths + the deny rule), so
# telling the agent to edit .git/info/exclude stalls or invites a quiet bypass.
ua_bad=""
for pair in critique:CRITIQUE figma-parity:PARITY handoff:HANDOFF research-synthesis:SYNTHESIS one-on-one:ONE-ON-ONE team-digest:DIGEST; do
  sn="${pair%%:*}"; rl="${pair#*:}"; sf="$DIR/skills/$sn/SKILL.md"
  grep -qF "An unattended run finishes; it doesn't wait." "$sf" || ua_bad="$ua_bad $sn:unattended"
  grep -qF "End the chat summary with one result line" "$sf" || ua_bad="$ua_bad $sn:result-line"
  grep -qE "^ *\`$rl [a-z-]+=" "$sf" || ua_bad="$ua_bad $sn:$rl-shape"
  grep -qF '.git/info/exclude' "$sf" && ua_bad="$ua_bad $sn:edits-.git"
done
# The fields each goal's done-condition reads must be on the line it tests, and
# no verdict value may contain another (a check for "verdict=pass" must not
# also match the pass-with-issues verdict).
for need in "critique:verdict=pass|with-issues|fail|blocked" "critique:rerated=N" "critique:second-opinion=" \
            "figma-parity:build-drifted=N" "figma-parity:unverified=N" "handoff:blank-cells=N"; do
  sn="${need%%:*}"; kv="${need#*:}"
  grep -E "^ *\`[A-Z-]+ " "$DIR/skills/$sn/SKILL.md" | grep -qF "$kv" || ua_bad="$ua_bad $sn:missing($kv)"
done
grep -qF 'verdict=pass|pass-with-issues' "$DIR/skills/critique/SKILL.md" && ua_bad="$ua_bad critique:verdict-values-overlap"
for sn in critique figma-parity handoff; do
  grep -qF 'git rev-parse --git-path info/exclude' "$DIR/skills/$sn/SKILL.md" || ua_bad="$ua_bad $sn:exclude-via-shell"
done
[ -z "$ua_bad" ] && ok "design skills finish unattended, print a result line, and write the exclude file through the shell" \
                 || bad "design skills unattended contract:$ua_bad"
unset ua_bad pair rl need kv


# ---- installer smoke tests — run the installers into a throwaway HOME so a
#      regression like "backup_file returns 1 and set -e aborts before merge"
#      is caught. Needs jq (the installers do too).
echo ""
}

t_installer_smoke_tests() {
echo "== installer smoke tests =="
if command -v jq >/dev/null 2>&1; then
  SMOKE="$(mktemp -d)"
  if HOME="$SMOKE" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1 \
     && grep -q 'guard-bash' "$SMOKE/.claude/settings.json" 2>/dev/null; then
    ok "install-hooks merges hooks on a fresh install"
  else
    bad "install-hooks merges hooks on a fresh install"
  fi
  n1="$(jq '.hooks.PreToolUse | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  HOME="$SMOKE" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
  n2="$(jq '.hooks.PreToolUse | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  [ -n "$n1" ] && [ "$n1" = "$n2" ] && ok "install-hooks is idempotent (no duplication)" \
                                    || bad "install-hooks is idempotent (no duplication)"
  # Every SessionEnd hook must declare a timeout. Claude Code aborts the whole
  # SessionEnd batch after max(1500ms, largest declared timeout), and an abort
  # is user-visible ("Hook cancelled") — undeclared means a 1.5s shutdown race.
  se_total="$(jq '[.hooks.SessionEnd[].hooks[]] | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  se_timed="$(jq '[.hooks.SessionEnd[].hooks[] | select((.timeout // 0) >= 5)] | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  { [ -n "$se_total" ] && [ "$se_total" -gt 0 ] && [ "$se_total" = "$se_timed" ]; } \
    && ok "claude SessionEnd hooks declare a timeout (no 1.5s shutdown race)" \
    || bad "claude SessionEnd hooks declare a timeout (total=$se_total timed=$se_timed)"
  # Failures and auto-mode denials reach the audit log, so a stall can be told
  # apart from an error (before this, both were a PreToolUse with no PostToolUse).
  jq -e '[.hooks.PostToolUseFailure[]?.hooks[]?.command, .hooks.PermissionDenied[]?.hooks[]?.command]
         | (map(select(test("log-tool"))) | length) == 2' "$SMOKE/.claude/settings.json" >/dev/null 2>&1 \
    && ok "claude logs tool failures and permission denials" \
    || bad "claude logs tool failures and permission denials"
  # ...and log-tool records what those events carry: the failure's error (redacted,
  # like everything else in the log) with an explicit interrupted=false, and the
  # denial's reason.
  LTL="$(mktemp)"
  printf '%s' '{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","error":"Exit code 1 token=s3cr3tvalue","is_interrupt":false}' \
    | AI_TOOL_LOG="$LTL" bash "$DIR/hooks/log-tool.sh"
  printf '%s' '{"hook_event_name":"PermissionDenied","tool_name":"Bash","reason":"[Irreversible Local Destruction]"}' \
    | AI_TOOL_LOG="$LTL" bash "$DIR/hooks/log-tool.sh"
  if jq -se '.[0].event == "PostToolUseFailure" and .[0].interrupted == false
             and (.[0].error | test("Exit code 1")) and (.[0].error | test("s3cr3t") | not)
             and .[1].reason == "[Irreversible Local Destruction]" and (.[1] | has("error") | not)' "$LTL" >/dev/null 2>&1; then
    ok "log-tool records a failure's error (redacted) and a denial's reason"
  else
    bad "log-tool records a failure's error (redacted) and a denial's reason"
  fi
  rm -f "$LTL"; unset LTL
  if HOME="$SMOKE" bash "$DIR/install-skills.sh" >/dev/null 2>&1 \
     && [ -L "$SMOKE/.claude/skills/pr" ]; then
    ok "install-skills links the skills"
  else
    bad "install-skills links the skills"
  fi

  # ---- team roles: one canonical definition per role, rendered to both tools.
  # Codex CANNOT improvise a role — an unknown agent name silently falls back to
  # its generic built-in — so the .toml files existing and parsing is the whole
  # point of this layer, not a nicety. Own throwaway HOME: this block runs a full
  # uninstall, which would strip $SMOKE's hooks/commands out from under the
  # assertions that follow.
  ROLESH="$(mktemp -d)"
  if HOME="$ROLESH" bash "$DIR/install-roles.sh" claude codex >/dev/null 2>&1 \
     && [ -f "$ROLESH/.claude/agents/refuter.md" ] \
     && [ -f "$ROLESH/.codex/agents/refuter.toml" ]; then
    ok "install-roles installs role files for claude and codex"
  else
    bad "install-roles installs role files for claude and codex"
  fi
  # Every canonical role reaches BOTH tools — a role that renders for one and
  # not the other is exactly the drift the single source is meant to prevent.
  n_src="$(find "$DIR/roles" -maxdepth 1 -name '*.md' ! -name 'README.md' | wc -l | tr -d ' ')"
  n_cl="$(find "$ROLESH/.claude/agents" -name '*.md' 2>/dev/null | wc -l | tr -d ' ')"
  n_cx="$(find "$ROLESH/.codex/agents" -name '*.toml' 2>/dev/null | wc -l | tr -d ' ')"
  { [ "$n_src" -gt 0 ] && [ "$n_src" = "$n_cl" ] && [ "$n_src" = "$n_cx" ]; } \
    && ok "every canonical role renders to both dialects ($n_src)" \
    || bad "every canonical role renders to both dialects (src=$n_src claude=$n_cl codex=$n_cx)"
  # The Codex port must be parseable TOML carrying the three required keys.
  if command -v python3 >/dev/null 2>&1; then
    if python3 - "$ROLESH/.codex/agents" <<'PYEOF' >/dev/null 2>&1
import sys, glob, tomllib
bad = 0
for f in glob.glob(sys.argv[1] + "/*.toml"):
    with open(f, "rb") as fh:
        d = tomllib.load(fh)
    if not (d.get("name") and d.get("description") and d.get("developer_instructions", "").strip()):
        bad += 1
sys.exit(1 if bad else 0)
PYEOF
    then ok "codex role files are valid TOML with name/description/instructions"
    else bad "codex role files are valid TOML with name/description/instructions"
    fi
  fi
  # Re-running must not duplicate or churn, and uninstall must take them back out.
  HOME="$ROLESH" bash "$DIR/install-roles.sh" claude codex >/dev/null 2>&1
  n_cl2="$(find "$ROLESH/.claude/agents" -name '*.md' 2>/dev/null | wc -l | tr -d ' ')"
  [ "$n_cl" = "$n_cl2" ] && ok "install-roles is idempotent" || bad "install-roles is idempotent"
  HOME="$ROLESH" bash "$DIR/uninstall.sh" claude codex >/dev/null 2>&1
  { [ ! -e "$ROLESH/.claude/agents/refuter.md" ] && [ ! -e "$ROLESH/.codex/agents/refuter.toml" ]; } \
    && ok "uninstall removes the installed role files" \
    || bad "uninstall removes the installed role files"
  rm -rf "$ROLESH"

  # A renamed command (validate -> improve) is pruned on reinstall so an old
  # machine doesn't keep /validate alongside /improve.
  mkdir -p "$SMOKE/.claude/commands"; printf 'stale\n' > "$SMOKE/.claude/commands/validate.md"
  HOME="$SMOKE" bash "$DIR/install-skills.sh" >/dev/null 2>&1
  [ ! -e "$SMOKE/.claude/commands/validate.md" ] \
    && [ -L "$SMOKE/.claude/skills/improve" ] \
    && ok "install-skills prunes retired command names" \
    || bad "install-skills prunes retired command names"

  # The permissions snippet is valid JSON with deny rules.
  if jq -e '.permissions.deny | length > 0' "$DIR/settings-permissions.snippet.json" >/dev/null 2>&1; then
    ok "settings-permissions.snippet.json is valid with deny rules"
  else
    bad "settings-permissions.snippet.json is valid with deny rules"
  fi

  # Agent teams: the instructions default to a team, so the installer turns the
  # construct on. Seed-only — an explicit value the user set is never overwritten
  # — and uninstall takes back only the "1" we wrote.
  TEAMSH="$(mktemp -d)"
  HOME="$TEAMSH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  [ "$(jq -r '.env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS' "$TEAMSH/.claude/settings.json" 2>/dev/null)" = "1" ] \
    && ok "install-settings enables agent teams" || bad "install-settings enables agent teams"
  jq '.env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS="0"' "$TEAMSH/.claude/settings.json" > "$TEAMSH/t" \
    && mv "$TEAMSH/t" "$TEAMSH/.claude/settings.json"
  HOME="$TEAMSH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  [ "$(jq -r '.env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS' "$TEAMSH/.claude/settings.json" 2>/dev/null)" = "0" ] \
    && ok "install-settings respects an explicit agent-teams setting" \
    || bad "install-settings respects an explicit agent-teams setting"
  HOME="$TEAMSH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  [ "$(jq -r '.env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS' "$TEAMSH/.claude/settings.json" 2>/dev/null)" = "0" ] \
    && ok "uninstall keeps an agent-teams value it did not write" \
    || bad "uninstall keeps an agent-teams value it did not write"
  rm -rf "$TEAMSH"; TEAMSH="$(mktemp -d)"
  HOME="$TEAMSH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  HOME="$TEAMSH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  [ -z "$(jq -r '.env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS // empty' "$TEAMSH/.claude/settings.json" 2>/dev/null)" ] \
    && ok "uninstall removes the agent-teams flag it wrote" \
    || bad "uninstall removes the agent-teams flag it wrote"
  rm -rf "$TEAMSH"

  # Advisor: seeded to opus so a sub-T1 lead can escalate; same seed-only rules.
  ADVH="$(mktemp -d)"
  HOME="$ADVH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  [ "$(jq -r '.advisorModel' "$ADVH/.claude/settings.json" 2>/dev/null)" = "opus" ] \
    && ok "install-settings seeds the advisor model" || bad "install-settings seeds the advisor model"
  HOME="$ADVH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  [ -z "$(jq -r '.advisorModel // empty' "$ADVH/.claude/settings.json" 2>/dev/null)" ] \
    && ok "uninstall removes the advisor model it wrote" \
    || bad "uninstall removes the advisor model it wrote"
  echo '{"advisorModel":"fable"}' > "$ADVH/.claude/settings.json"
  HOME="$ADVH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  HOME="$ADVH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  [ "$(jq -r '.advisorModel' "$ADVH/.claude/settings.json" 2>/dev/null)" = "fable" ] \
    && ok "install and uninstall keep an advisor model the user set" \
    || bad "install and uninstall keep an advisor model the user set"
  rm -rf "$ADVH"


  # install-settings merges the Claude-only permissions layer, idempotently.
  if HOME="$SMOKE" bash "$DIR/install-settings.sh" >/dev/null 2>&1 \
     && jq -e '.permissions.deny | index("Read(**/.env)")' "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
    ok "install-settings merges the permissions deny layer"
  else
    bad "install-settings merges the permissions deny layer"
  fi

  # Only Read(...)/Edit(...) file rules ship: Claude Code parses Write/NotebookEdit/
  # Glob path rules but never matches them, and warns about each at startup.
  # Edit(...) already covers Edit + Write + NotebookEdit.
  if jq -e '[.permissions[]?[]? | select(test("^(Write|NotebookEdit|Glob)\\("))] | length == 0' \
       "$DIR/settings-permissions.snippet.json" >/dev/null 2>&1; then
    ok "claude snippet has no dead Write/NotebookEdit/Glob permission rules"
  else
    bad "claude snippet has no dead Write/NotebookEdit/Glob permission rules"
  fi

  # Bare filenames match at any depth, so a ./x rule paired with a **/x one is a dupe.
  if jq -e '[.permissions[]?[]? | select(test("\\(\\./"))] | length == 0' \
       "$DIR/settings-permissions.snippet.json" >/dev/null 2>&1; then
    ok "claude snippet has no redundant ./ + **/ rule pairs"
  else
    bad "claude snippet has no redundant ./ + **/ rule pairs"
  fi

  # Retired rules are pruned from an existing settings.json, not left orphaned.
  rm -f "$SMOKE/.ai/install-state/settings.tsv"   # pre-ledger: orphans of an old install (R13)
  jq '.permissions.deny += ["Write(**/build/**)","Read(./.env)"]' \
     "$SMOKE/.claude/settings.json" > "$SMOKE/.claude/settings.json.t" \
    && mv "$SMOKE/.claude/settings.json.t" "$SMOKE/.claude/settings.json"
  HOME="$SMOKE" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  if jq -e '[.permissions.deny[] | select(. == "Write(**/build/**)" or . == "Read(./.env)")] | length == 0' \
       "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
    ok "install-settings prunes retired permission rules from an existing file"
  else
    bad "install-settings prunes retired permission rules from an existing file"
  fi
  p1="$(jq '.permissions.deny | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  HOME="$SMOKE" bash "$DIR/install-settings.sh" >/dev/null 2>&1
  p2="$(jq '.permissions.deny | length' "$SMOKE/.claude/settings.json" 2>/dev/null)"
  [ -n "$p1" ] && [ "$p1" = "$p2" ] && ok "install-settings is idempotent (no duplication)" \
                                    || bad "install-settings is idempotent (no duplication)"

  # Settings provenance (lib/settings-ledger.sh, PLAN §9 G4, §16 A3, §15 R13):
  # install-state/settings.tsv records each permission rule we added, so a
  # rule the user deleted stays out, a user's own copy of a retired rule
  # survives, and uninstall removes only ours. Every case uses a throwaway HOME,
  # so the ledger lives at $H/.ai/install-state/settings.tsv.
  slrow() {  # $1 = HOME  $2 = settings file  $3 = key  $4 = value  → prints the status, or nothing
    awk -F'\t' -v f="$2" -v k="$3" -v v="$4" '$1 == f && $2 == k && $3 == v { print $4 }' \
      "$1/.ai/install-state/settings.tsv" 2>/dev/null
  }
  slbaks() { set -- "$1".bak.*; if [ -e "$1" ]; then echo "$#"; else echo 0; fi; }
  slset() {  # $1 = settings file  $2 = jq program — edit it the way a person would
    jq "$2" "$1" > "$1.t" && mv "$1.t" "$1"
  }
  # A copy of the installer whose Claude snippet ships one extra rule, standing
  # in for a future upstream release.
  SLNEXT="$(mktemp -d)"
  cp "$DIR"/install-settings.sh "$DIR"/*.snippet.json "$DIR"/*.snippet.toml "$SLNEXT"/
  cp -R "$DIR/lib" "$SLNEXT/lib"
  slset "$SLNEXT/settings-permissions.snippet.json" '.permissions.ask += ["Bash(fakenew:*)"]'

  # Fresh install: every shipped rule is recorded as added.
  SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  sl_n="$(jq '[.permissions[] | length] | add' "$DIR/settings-permissions.snippet.json")"
  sl_got="$(awk -F'\t' -v f="$SLF" '$1 == f && $4 == "added"' "$SLH/.ai/install-state/settings.tsv" 2>/dev/null | wc -l | tr -d ' ')"
  [ -n "$sl_n" ] && [ "$sl_got" = "$sl_n" ] && [ "$(slrow "$SLH" "$SLF" deny 'Edit(**/dist/**)')" = added ] \
    && ok "settings ledger records every rule a fresh install adds" \
    || bad "settings ledger records every rule a fresh install adds (want $sl_n rows, got $sl_got)"

  # Idempotence: a second run changes neither file and makes no backup.
  sl_a="$(cksum < "$SLF")$(cksum < "$SLH/.ai/install-state/settings.tsv")"
  sl_baks="$(slbaks "$SLF")"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  [ "$sl_a" = "$(cksum < "$SLF")$(cksum < "$SLH/.ai/install-state/settings.tsv")" ] \
    && [ "$sl_baks" = "$(slbaks "$SLF")" ] \
    && ok "settings ledger: a second run changes no file" \
    || bad "settings ledger: a second run changes no file"

  # A3: a rule we added that the user deleted is marked declined and stays out,
  # on this run and every later one.
  slset "$SLF" '.permissions.deny -= ["Edit(**/dist/**)"]'
  sl_out="$(HOME="$SLH" bash "$DIR/install-settings.sh" claude 2>&1)"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  if ! jq -e '.permissions.deny | index("Edit(**/dist/**)")' "$SLF" >/dev/null 2>&1 \
     && [ "$(slrow "$SLH" "$SLF" deny 'Edit(**/dist/**)')" = declined ] \
     && printf '%s' "$sl_out" | grep -q 'you removed stay out'; then
    ok "install-settings never re-adds a rule the user deleted (declined)"
  else
    bad "install-settings never re-adds a rule the user deleted (declined)"
  fi

  # G4: once the file has rows, the user's own copy of a retired rule survives
  # the retired-rule subtraction, and is never recorded as ours.
  slset "$SLF" '.permissions.deny += ["Write(**/build/**)"]'
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  jq -e '.permissions.deny | index("Write(**/build/**)")' "$SLF" >/dev/null 2>&1 \
    && [ -z "$(slrow "$SLH" "$SLF" deny 'Write(**/build/**)')" ] \
    && ok "install-settings keeps a user's own copy of a retired rule" \
    || bad "install-settings keeps a user's own copy of a retired rule"

  # ...while a retired rule we recorded as added is still removed, row and all.
  slset "$SLF" '.permissions.deny += ["Write(**/dist/**)"]'
  printf '%s\tdeny\tWrite(**/dist/**)\tadded\t2026-01-01T00:00:00Z\n' "$SLF" >> "$SLH/.ai/install-state/settings.tsv"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  ! jq -e '.permissions.deny | index("Write(**/dist/**)")' "$SLF" >/dev/null 2>&1 \
    && [ -z "$(slrow "$SLH" "$SLF" deny 'Write(**/dist/**)')" ] \
    && ok "install-settings removes a retired rule it added, and forgets it" \
    || bad "install-settings removes a retired rule it added, and forgets it"

  # A new upstream rule is still added (and recorded) on a file with rows; a
  # declined one stays out under the new release too.
  HOME="$SLH" bash "$SLNEXT/install-settings.sh" claude >/dev/null 2>&1
  jq -e '.permissions.ask | index("Bash(fakenew:*)")' "$SLF" >/dev/null 2>&1 \
    && [ "$(slrow "$SLH" "$SLF" ask 'Bash(fakenew:*)')" = added ] \
    && ! jq -e '.permissions.deny | index("Edit(**/dist/**)")' "$SLF" >/dev/null 2>&1 \
    && ok "install-settings still adds a new upstream rule" \
    || bad "install-settings still adds a new upstream rule"

  # Deleting the whole settings file starts it over: every rule comes back.
  rm -f "$SLF"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  jq -e '.permissions.deny | index("Edit(**/dist/**)")' "$SLF" >/dev/null 2>&1 \
    && [ "$(slrow "$SLH" "$SLF" deny 'Edit(**/dist/**)')" = added ] \
    && ok "a deleted settings file is reinstalled whole (stale declined rows dropped)" \
    || bad "a deleted settings file is reinstalled whole (stale declined rows dropped)"
  rm -rf "$SLH"

  # R13: a pre-ledger file (no rows) adopts the shipped rules already in it as
  # ours, keeps the user's unrelated rule unrecorded, and still prunes retired
  # rules the old way.
  SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"; mkdir -p "$SLH/.claude"
  printf '%s\n' '{"permissions":{"deny":["Read(**/.env)","Read(./.env)"],"allow":["Bash(make:*)"]}}' > "$SLF"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  [ "$(slrow "$SLH" "$SLF" deny 'Read(**/.env)')" = added ] \
    && [ -z "$(slrow "$SLH" "$SLF" allow 'Bash(make:*)')" ] \
    && jq -e '.permissions.allow | index("Bash(make:*)")' "$SLF" >/dev/null 2>&1 \
    && ! jq -e '.permissions.deny | index("Read(./.env)")' "$SLF" >/dev/null 2>&1 \
    && ok "settings ledger adopts shipped rules on a pre-ledger file (R13)" \
    || bad "settings ledger adopts shipped rules on a pre-ledger file (R13)"
  rm -rf "$SLH"

  # sl_strip_perms (uninstall): removes only rules recorded as added. The user's
  # own rule, and their own copy of a rule that shipped later, both stay; a
  # declined row survives for the next install.
  SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"
  HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
  slset "$SLF" '.permissions.allow += ["Bash(make:*)"] | .permissions.ask += ["Bash(fakenew:*)"] | .permissions.deny -= ["Edit(**/dist/**)"]'
  HOME="$SLH" bash "$SLNEXT/install-settings.sh" claude >/dev/null 2>&1
  # shellcheck disable=SC2030,SC2031
  ( export HOME="$SLH"; unset AIGI_STATE_DIR
    # shellcheck source=lib/settings-ledger.sh
    . "$DIR/lib/settings-ledger.sh" && sl_strip_perms "$SLF" "$SLNEXT/settings-permissions.snippet.json" ) >/dev/null 2>&1
  jq -e '.permissions.allow == ["Bash(make:*)"] and .permissions.ask == ["Bash(fakenew:*)"] and (.permissions.deny == null)' \
       "$SLF" >/dev/null 2>&1 \
    && [ -z "$(slrow "$SLH" "$SLF" ask 'Bash(sudo:*)')" ] \
    && [ "$(slrow "$SLH" "$SLF" deny 'Edit(**/dist/**)')" = declined ] \
    && ok "sl_strip_perms removes only the rules we added" \
    || bad "sl_strip_perms removes only the rules we added"
  rm -rf "$SLH"

  # sl_strip_perms on a pre-ledger file falls back to subtracting the snippet.
  SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"; mkdir -p "$SLH/.claude"
  printf '%s\n' '{"permissions":{"deny":["Read(**/.env)"],"allow":["Bash(make:*)","Bash(lm:*)"]}}' > "$SLF"
  # shellcheck disable=SC2030,SC2031
  ( export HOME="$SLH"; unset AIGI_STATE_DIR
    # shellcheck source=lib/settings-ledger.sh
    . "$DIR/lib/settings-ledger.sh" && sl_strip_perms "$SLF" "$DIR/settings-permissions.snippet.json" ) >/dev/null 2>&1
  jq -e '.permissions == {"allow":["Bash(make:*)"]}' "$SLF" >/dev/null 2>&1 \
    && ok "sl_strip_perms subtracts the snippet from a pre-ledger file" \
    || bad "sl_strip_perms subtracts the snippet from a pre-ledger file"
  rm -rf "$SLH" "$SLNEXT"

  # The personal layer (settings-permissions.local.json, gitignored) is merged
  # after the shared snippet and recorded beside it. This suite points
  # AIGI_LOCAL_PERMS at nothing, so a checkout that has one still tests clean.
  SLLOC="$(mktemp -d)"
  cp "$DIR"/install-settings.sh "$DIR"/*.snippet.json "$DIR"/*.snippet.toml "$SLLOC"/
  cp -R "$DIR/lib" "$SLLOC/lib"
  printf '%s\n' '{"permissions":{"allow":["Bash(localtool:*)"]}}' > "$SLLOC/settings-permissions.local.json"
  SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"
  HOME="$SLH" bash "$SLLOC/install-settings.sh" claude >/dev/null 2>&1
  jq -e '.permissions.allow | index("Bash(localtool:*)") | not' "$SLF" >/dev/null 2>&1 \
    && ok "install-settings leaves the checkout's personal permission layer out of test installs" \
    || bad "install-settings leaves the checkout's personal permission layer out of test installs"
  rm -rf "$SLH"; SLH="$(mktemp -d)"; SLF="$SLH/.claude/settings.json"
  ( unset AIGI_LOCAL_PERMS; HOME="$SLH" bash "$SLLOC/install-settings.sh" claude ) >/dev/null 2>&1
  sl_got="$(awk -F'\t' -v f="$SLF" '$1 == f && $4 == "added"' "$SLH/.ai/install-state/settings.tsv" 2>/dev/null | wc -l | tr -d ' ')"
  jq -e '.permissions.allow | index("Bash(localtool:*)")' "$SLF" >/dev/null 2>&1 \
    && [ "$(slrow "$SLH" "$SLF" allow 'Bash(localtool:*)')" = added ] \
    && [ "$sl_got" = "$((sl_n + 1))" ] \
    && ok "install-settings merges the personal permission layer and records it beside the shared rules" \
    || bad "install-settings merges the personal permission layer and records it beside the shared rules (rows $sl_got)"
  # shellcheck disable=SC2030,SC2031
  ( export HOME="$SLH"; unset AIGI_STATE_DIR
    # shellcheck source=lib/settings-ledger.sh
    . "$DIR/lib/settings-ledger.sh" && sl_strip_perms "$SLF" "$SLLOC/settings-permissions.local.json" ) >/dev/null 2>&1
  jq -e '(.permissions.allow | index("Bash(localtool:*)") | not) and (.permissions.deny | index("Edit(**/dist/**)"))' "$SLF" >/dev/null 2>&1 \
    && ok "stripping the personal layer leaves the shared rules" \
    || bad "stripping the personal layer leaves the shared rules"
  rm -rf "$SLH" "$SLLOC"

  # install-hooks wired the SessionStart memory loader (Claude).
  if jq -e '.hooks.SessionStart[0].hooks[0].command | test("load-memory")' "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
    ok "install-hooks wires the SessionStart load-memory hook"
  else
    bad "install-hooks wires the SessionStart load-memory hook"
  fi

  # load-memory emits valid SessionStart context for a found store, silent otherwise.
  MEMPROJ="$(mktemp -d)"; : > "$MEMPROJ/MEMORY.md"
  lm_out="$(printf '{"cwd":"%s","source":"startup"}' "$MEMPROJ" | HOOK_PLATFORM=claude bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  if printf '%s' "$lm_out" | jq -e '.hookSpecificOutput.additionalContext | length > 0' >/dev/null 2>&1; then
    ok "load-memory emits SessionStart additionalContext for a found store"
  else
    bad "load-memory emits SessionStart additionalContext for a found store"
  fi
  EMPTYPROJ="$(mktemp -d)"
  lm_empty="$(printf '{"cwd":"%s","source":"startup"}' "$EMPTYPROJ" | HOME="$EMPTYPROJ" HOOK_PLATFORM=claude bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  [ -z "$lm_empty" ] && ok "load-memory stays silent when no store exists" \
                     || bad "load-memory stays silent when no store exists"

  # It never probes for a product's directory: a ~/.hermes or ~/.openclaw that
  # no registry names is not the user's memory store, so it's never injected.
  PRODHOME="$(mktemp -d)"; mkdir -p "$PRODHOME/.hermes" "$PRODHOME/.openclaw/workspace"
  lm_prod="$(printf '{"cwd":"%s","source":"startup"}' "$PRODHOME" | HOME="$PRODHOME" AI_MEMORYOS_CONFIG="$PRODHOME/none" HOOK_PLATFORM=claude bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  [ -z "$lm_prod" ] && ok "load-memory never names an unregistered product's store" \
                    || bad "load-memory never names an unregistered product's store"

  # Codex takes Claude's SessionStart wire shape; antigravity has no such event.
  lm_cx="$(printf '{"cwd":"%s","source":"startup"}' "$MEMPROJ" | HOOK_PLATFORM=codex bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  lm_ag="$(printf '{"cwd":"%s","source":"startup"}' "$MEMPROJ" | HOOK_PLATFORM=antigravity bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  { printf '%s' "$lm_cx" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart" and (.hookSpecificOutput.additionalContext | length > 0)' >/dev/null 2>&1 \
      && [ -z "$lm_ag" ]; } \
    && ok "load-memory emits codex SessionStart context, silent for antigravity" \
    || bad "load-memory emits codex SessionStart context, silent for antigravity"
  rm -rf "$MEMPROJ" "$EMPTYPROJ"

  # install-hooks wired the PreCompact + SessionEnd lifecycle hooks (Claude).
  if jq -e '.hooks.PreCompact[0].hooks[0].command | test("precompact-archive")' "$SMOKE/.claude/settings.json" >/dev/null 2>&1 \
     && jq -e '.hooks.SessionEnd[0].hooks[0].command | test("log-session-end")' "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
    ok "install-hooks wires the PreCompact and SessionEnd hooks"
  else
    bad "install-hooks wires the PreCompact and SessionEnd hooks"
  fi

  # precompact-archive copies the transcript and logs a PreCompact audit record.
  PCDIR="$(mktemp -d)"; PCLOG="$PCDIR/log/tool-calls.jsonl"; PCTRANS="$PCDIR/t.jsonl"; printf '{"x":1}\n' > "$PCTRANS"
  printf '{"session_id":"s1","transcript_path":"%s","cwd":"/w","trigger":"auto"}' "$PCTRANS" \
    | AI_TOOL_LOG="$PCLOG" HOOK_PLATFORM=claude bash "$DIR/hooks/precompact-archive.sh" 2>/dev/null
  if [ -n "$(ls -1 "$PCDIR/log/transcripts/" 2>/dev/null)" ] \
     && jq -e 'select(.event=="PreCompact")' "$PCLOG" >/dev/null 2>&1; then
    ok "precompact-archive saves the transcript and logs a PreCompact record"
  else
    bad "precompact-archive saves the transcript and logs a PreCompact record"
  fi
  # ...and is graceful when no transcript path is supplied.
  printf '{"session_id":"s2","cwd":"/w"}' | AI_TOOL_LOG="$PCLOG" HOOK_PLATFORM=claude bash "$DIR/hooks/precompact-archive.sh" 2>/dev/null
  pc_rc=$?
  [ "$pc_rc" = 0 ] && ok "precompact-archive exits 0 with no transcript path" \
                   || bad "precompact-archive exits 0 with no transcript path"

  # log-session-end appends a SessionEnd record carrying the reason.
  printf '{"session_id":"s1","cwd":"/w","reason":"clear"}' | AI_TOOL_LOG="$PCLOG" HOOK_PLATFORM=claude bash "$DIR/hooks/log-session-end.sh" 2>/dev/null
  if jq -e 'select(.event=="SessionEnd" and .tool_name=="clear")' "$PCLOG" >/dev/null 2>&1; then
    ok "log-session-end records a SessionEnd with its reason"
  else
    bad "log-session-end records a SessionEnd with its reason"
  fi
  rm -rf "$PCDIR"

  # The session rating survey was removed (22 of 23 dismissed over six weeks).
  # Assert it stays removed: nothing may wire a survey hook back in.
  if grep -q "scorecard" "$SMOKE/.claude/settings.json" 2>/dev/null; then
    bad "install-hooks wires no session-survey hook"
  else
    ok "install-hooks wires no session-survey hook"
  fi

  # setup-memory-os --yes writes the registry (markdown fallback in a bare HOME).
  HOME="$SMOKE" bash "$DIR/setup-memory-os.sh" --yes >/dev/null 2>&1
  grep -q '^MEMORYOS_TYPE=markdown' "$SMOKE/.ai/memory-os" 2>/dev/null \
    && ok "setup-memory-os writes a markdown registry when nothing is detected" \
    || bad "setup-memory-os writes a markdown registry when nothing is detected"
  # Unattended, a detected product is never registered: nobody confirmed it's theirs.
  HSM="$(mktemp -d)"; mkdir -p "$HSM/.hermes"
  HOME="$HSM" bash "$DIR/setup-memory-os.sh" --yes >/dev/null 2>&1
  grep -q '^MEMORYOS_TYPE=markdown' "$HSM/.ai/memory-os" 2>/dev/null \
    && ok "setup-memory-os --yes registers markdown even when ~/.hermes exists" \
    || bad "setup-memory-os --yes registers markdown even when ~/.hermes exists"

  # Lessons are retired: a LESSONS.md in the registered store is never injected
  # (a promoted lesson used to be replayed on top of its rule every session).
  SC="$(mktemp -d)"; SCCFG="$SC/memcfg"; SCMEM="$SC/mem"; mkdir -p "$SCMEM"
  printf 'MEMORYOS_TYPE=markdown\nMEMORYOS_PATH=%s\n' "$SCMEM" > "$SCCFG"
  printf '# Session lessons\n\n- 2026-01-01 — always bind 0.0.0.0\n' > "$SCMEM/LESSONS.md"
  LMPROJ="$(mktemp -d)"
  lm_lessons="$(printf '{"cwd":"%s","source":"startup"}' "$LMPROJ" | HOME="$LMPROJ" AI_MEMORYOS_CONFIG="$SCCFG" HOOK_PLATFORM=claude bash "$DIR/hooks/load-memory.sh" 2>/dev/null)"
  { printf '%s' "$lm_lessons" | jq -e '.hookSpecificOutput.additionalContext | test("Memory store \\(markdown\\)")' >/dev/null 2>&1 \
    && ! printf '%s' "$lm_lessons" | grep -q 'always bind 0.0.0.0'; } \
    && ok "load-memory names the registered store and never replays old lessons" \
    || bad "load-memory names the registered store and never replays old lessons"
  rm -rf "$SC" "$LMPROJ"

  # Two advisories replace the three blocking Stop hooks: the quality nudge and
  # the worktree reaper. Neither may block, and none of the retired ones return.
  if jq -e '[.hooks.Stop[].hooks[].command] as $c
            | ($c|length)==2 and ($c[0]|test("quality-nudge")) and ($c[1]|test("worktree-reap"))
              and ([$c[]|select(test("verify-nudge|improve-nudge|changelog-nudge"))]|length)==0' \
      "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
    ok "install-hooks wires Stop to the two advisories (quality + worktree-reap)"
  else
    bad "install-hooks wires Stop to the two advisories (quality + worktree-reap)"
  fi

  if command -v git >/dev/null 2>&1; then
    # Material UI diff: non-blocking JSON, a pointer to the resident /verify rule, de-duped.
    QN="$(mktemp -d)"; QNS="$(mktemp -d)"
    ( cd "$QN" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init ) >/dev/null 2>&1
    mkdir -p "$QN/src/components"
    for i in 1 2 3 4; do
      j=0; while [ "$j" -lt 35 ]; do printf '.c%s-%s { color: green; }\n' "$i" "$j"; j=$((j+1)); done > "$QN/src/components/C$i.css"
    done
    q1="$(printf '{"cwd":"%s"}' "$QN" | AI_NUDGE_STATE="$QNS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"; q1rc=$?
    q2="$(printf '{"cwd":"%s"}' "$QN" | AI_NUDGE_STATE="$QNS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if [ "$q1rc" = 0 ] \
       && printf '%s' "$q1" | jq -e '.continue==true and (.systemMessage|test("Advisory only")) and (.systemMessage|test("run /verify before handing this off")) and (.systemMessage|test("Do not auto-run")) and (has("decision")|not)' >/dev/null 2>&1 \
       && [ -z "$q2" ]; then
      ok "quality-nudge is advisory, non-blocking, and once per diff"
    else
      bad "quality-nudge is advisory, non-blocking, and once per diff"
    fi

    # Verify reports live outside the tree, in ~/.ai-context/<main checkout name>-verify/.
    # A report left in the tree's old verify/ dir no longer counts as evidence.
    QNH="$(mktemp -d)"; QNF="$(mktemp -d)"
    mkdir -p "$QN/verify/run"; touch "$QN/verify/run/report.html"
    qintree="$(printf '{"cwd":"%s"}' "$QN" | HOME="$QNH" AI_NUDGE_STATE="$QNF" HOOK_PLATFORM=codex bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    rm -rf "$QN/verify"
    if printf '%s' "$qintree" | jq -e '.systemMessage|test("run /verify")' >/dev/null 2>&1; then
      ok "quality-nudge ignores a report left inside the project tree"
    else
      bad "quality-nudge ignores a report left inside the project tree"
    fi

    # A newer report in the context dir removes only the verify suggestion, and a
    # worktree of the repo finds it too (keyed by the main checkout's name).
    QNF="$(mktemp -d)"; mkdir -p "$QNH/.ai-context/$(basename "$QN")-verify/run"
    touch "$QNH/.ai-context/$(basename "$QN")-verify/run/report.html"
    qfresh="$(printf '{"cwd":"%s"}' "$QN" | HOME="$QNH" AI_NUDGE_STATE="$QNF" HOOK_PLATFORM=codex bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    QNW="$(mktemp -d)/wt"; git -C "$QN" worktree add -q --detach "$QNW" >/dev/null 2>&1
    cp -R "$QN/src" "$QNW/"; touch -r "$QN/src/components/C1.css" "$QNW"/src/components/*.css
    touch "$QNH/.ai-context/$(basename "$QN")-verify/run/report.html"
    QNF2="$(mktemp -d)"
    qwt="$(printf '{"cwd":"%s"}' "$QNW" | HOME="$QNH" AI_NUDGE_STATE="$QNF2" HOOK_PLATFORM=codex bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if printf '%s' "$qfresh" | jq -e '.continue==true and (.systemMessage|test("run /verify")|not)' >/dev/null 2>&1 \
       && printf '%s' "$qwt" | jq -e '.continue==true and (.systemMessage|test("run /verify")|not)' >/dev/null 2>&1; then
      ok "quality-nudge finds fresh verify evidence in ~/.ai-context, from any worktree"
    else
      bad "quality-nudge finds fresh verify evidence in ~/.ai-context, from any worktree"
    fi
    git -C "$QN" worktree remove --force "$QNW" >/dev/null 2>&1

    # A design eval run (~/.ai/task-eval, under <repo>-evals/runs/) is the same evidence.
    QNH2="$(mktemp -d)"; QNF3="$(mktemp -d)"; mkdir -p "$QNH2/.ai-context/$(basename "$QN")-evals/runs/r1"
    # A blocked run (or an empty verdict.json) is not evidence: the nudge still fires.
    printf '{"verdict": "blocked"}' > "$QNH2/.ai-context/$(basename "$QN")-evals/runs/r1/verdict.json"
    qblk="$(printf '{"cwd":"%s"}' "$QN" | HOME="$QNH2" AI_NUDGE_STATE="$QNF3" HOOK_PLATFORM=codex bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    QNF3="$(mktemp -d)"
    printf '{"verdict": "pass", "graderStatus": "ran"}' > "$QNH2/.ai-context/$(basename "$QN")-evals/runs/r1/verdict.json"
    qeval="$(printf '{"cwd":"%s"}' "$QN" | HOME="$QNH2" AI_NUDGE_STATE="$QNF3" HOOK_PLATFORM=codex bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if printf '%s' "$qeval" | jq -e '.continue==true and (.systemMessage|test("run /verify")|not)' >/dev/null 2>&1; then
      ok "quality-nudge counts a fresh passing design eval run as UI evidence"
    else
      bad "quality-nudge counts a fresh passing design eval run as UI evidence"
    fi
    if printf '%s' "$qblk" | jq -e '.systemMessage|test("run /verify")' >/dev/null 2>&1; then
      ok "quality-nudge does not count a blocked design eval run"
    else
      bad "quality-nudge does not count a blocked design eval run"
    fi

    QNC="$(mktemp -d)"; QNCS="$(mktemp -d)"
    ( cd "$QNC" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init ) >/dev/null 2>&1
    mkdir -p "$QNC/src/components"
    for i in 1 2 3 4; do
      j=0; while [ "$j" -lt 35 ]; do printf '.c%s-%s { color: green; }\n' "$i" "$j"; j=$((j+1)); done > "$QNC/src/components/C$i.css"
    done
    qcur="$(printf '{"cwd":"%s","loop_count":0}' "$QNC" | AI_NUDGE_STATE="$QNCS" HOOK_PLATFORM=cursor bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    qcur2="$(printf '{"cwd":"%s","loop_count":0}' "$QNC" | AI_NUDGE_STATE="$QNCS" HOOK_PLATFORM=cursor bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    qcur_chain="$(printf '{"cwd":"%s","loop_count":1}' "$QNC" | AI_NUDGE_STATE="$QNCS" HOOK_PLATFORM=cursor bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if printf '%s' "$qcur" | jq -e '.followup_message|test("Advisory only") and test("Do not auto-run")' >/dev/null 2>&1 \
       && [ -z "$qcur2" ] \
       && [ -z "$qcur_chain" ]; then
      ok "quality-nudge emits cursor followup_message once and honors loop_count"
    else
      bad "quality-nudge emits cursor followup_message once and honors loop_count"
    fi

    # Small UI, documentation-only, and artifact-only work should stay silent.
    QS="$(mktemp -d)"; QSS="$(mktemp -d)"
    ( cd "$QS" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init \
      && mkdir -p src && printf '.x{}\n' > src/x.css ) >/dev/null 2>&1
    qsmall="$(printf '{"cwd":"%s"}' "$QS" | AI_NUDGE_STATE="$QSS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"

    QD="$(mktemp -d)"; QDS="$(mktemp -d)"
    ( cd "$QD" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init \
      && mkdir -p docs && j=0; while [ "$j" -lt 200 ]; do printf 'documentation\n'; j=$((j+1)); done > docs/guide.md ) >/dev/null 2>&1
    qdocs="$(printf '{"cwd":"%s"}' "$QD" | AI_NUDGE_STATE="$QDS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"

    QA="$(mktemp -d)"; QAS="$(mktemp -d)"
    ( cd "$QA" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init \
      && mkdir -p audits/run && j=0; while [ "$j" -lt 200 ]; do printf '<p>evidence</p>\n'; j=$((j+1)); done > audits/run/report.html ) >/dev/null 2>&1
    qart="$(printf '{"cwd":"%s"}' "$QA" | AI_NUDGE_STATE="$QAS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    [ -z "$qsmall$qdocs$qart" ] \
      && ok "quality-nudge ignores small, docs-only, and artifact-only diffs" \
      || bad "quality-nudge ignores small, docs-only, and artifact-only diffs"

    # Consume-once suppression for applying previously approved review fixes.
    QNK="$(mktemp -d)"; qkey="$(printf '%s' "$QN" | cksum | cut -d' ' -f1)"; touch "$QNK/.nudge-skip-quality.$qkey"
    qskip="$(printf '{"cwd":"%s"}' "$QN" | AI_NUDGE_STATE="$QNK" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if [ -z "$qskip" ] && [ ! -f "$QNK/.nudge-skip-quality.$qkey" ]; then
      ok "quality-nudge honors and consumes its skip marker"
    else
      bad "quality-nudge honors and consumes its skip marker"
    fi

    # A large batch of uncommitted files must not stall the turn: under the cap
    # their lines are counted, over it their contents are left unread.
    QB="$(mktemp -d)"; QBS="$(mktemp -d)"; QBO="$(mktemp -d)"
    ( cd "$QB" && git init -q && git config user.email t@t.t && git config user.name t \
      && printf 'base\n' > base.js && git add -A && git commit -qm init \
      && mkdir src && for i in 1 2 3 4 5 6; do printf 'a\nb\n' > "src/f $i.js"; done ) >/dev/null 2>&1
    qunder="$(printf '{"cwd":"%s"}' "$QB" | AI_NUDGE_STATE="$QBS" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    qover="$(printf '{"cwd":"%s"}' "$QB" | QUALITY_MAX_UNTRACKED=5 AI_NUDGE_STATE="$QBO" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    if printf '%s' "$qunder" | jq -e '.systemMessage|test("6 files, 12 lines")' >/dev/null 2>&1 \
       && printf '%s' "$qover" | jq -e '.systemMessage|test("6 files, 0 tracked lines; new files too many to read.*run /verify")' >/dev/null 2>&1; then
      ok "quality-nudge counts new files up to a cap and skips reading them above it"
    else
      bad "quality-nudge counts new files up to a cap and skips reading them above it"
    fi
    # Over the cap an unchanged batch stays quiet and an edit to it advises again.
    qsame="$(printf '{"cwd":"%s"}' "$QB" | QUALITY_MAX_UNTRACKED=5 AI_NUDGE_STATE="$QBO" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    printf 'changed\n' >> "$QB/src/f 1.js"
    qedit="$(printf '{"cwd":"%s"}' "$QB" | QUALITY_MAX_UNTRACKED=5 AI_NUDGE_STATE="$QBO" HOOK_PLATFORM=claude bash "$DIR/hooks/quality-nudge.sh" 2>/dev/null)"
    [ -z "$qsame" ] && [ -n "$qedit" ] \
      && ok "quality-nudge notices an edit inside an over-cap batch" \
      || bad "quality-nudge notices an edit inside an over-cap batch"
    if jq -e '[.hooks.Stop[].hooks[] | select(.command|test("quality-nudge")) | .timeout] == [30]' \
         "$SMOKE/.claude/settings.json" >/dev/null 2>&1; then
      ok "claude quality-nudge declares a timeout"
    else
      bad "claude quality-nudge declares a timeout"
    fi
    rm -rf "$QB" "$QBS" "$QBO"

    rm -rf "$QN" "$QNS" "$QNF" "$QNF2" "$QNH" "$(dirname "$QNW")" "$QNC" "$QNCS" "$QS" "$QSS" "$QD" "$QDS" "$QA" "$QAS" "$QNK"
  fi

  # uninstall reverses hooks, permissions, and commands cleanly.
  HOME="$SMOKE" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  if ! jq -e '(.hooks // {}) | (has("SessionStart") or has("PreCompact") or has("SessionEnd"))' "$SMOKE/.claude/settings.json" >/dev/null 2>&1 \
     && ! jq -e '(.permissions // {}) | has("deny")' "$SMOKE/.claude/settings.json" >/dev/null 2>&1 \
     && [ ! -e "$SMOKE/.claude/skills/pr" ]; then
    ok "uninstall strips hooks, permissions, and skill links"
  else
    bad "uninstall strips hooks, permissions, and skill links"
  fi
  rm -rf "$SMOKE"

else
  echo "  (skipped — jq not installed)"
fi

}

t_installer_smoke_install_sh_pointers_and_skills() {
echo "== installer smoke: install.sh, pointers and skills =="
if command -v jq >/dev/null 2>&1; then
  # install.sh orchestrates every layer into a throwaway HOME — and forwards
  # --no-design to install-skills.sh (the empty-array idiom on bash 3.2), so
  # core skills land while the design group stays out.
  SMOKE2="$(mktemp -d)"
  # Pre-seed a legacy roster so the install proves it migrates it to ~/.ai/.
  mkdir -p "$SMOKE2/.ai-logs"; echo "stale" > "$SMOKE2/.ai-logs/ai-clis"
  if HOME="$SMOKE2" AIGI_NO_PROBE=1 bash "$DIR/install.sh" --yes --no-design claude >/dev/null 2>&1 </dev/null \
     && jq -e '.permissions.deny and .hooks.SessionStart' "$SMOKE2/.claude/settings.json" >/dev/null 2>&1 \
     && [ -L "$SMOKE2/.claude/skills/pr" ] \
     && [ ! -e "$SMOKE2/.claude/skills/ux-audit" ] \
     && [ -f "$SMOKE2/AGENTS.md" ] \
     && [ ! -L "$SMOKE2/.claude/CLAUDE.md" ] && grep -qF '@~/AGENTS.md' "$SMOKE2/.claude/CLAUDE.md" \
     && [ -L "$SMOKE2/.codex/AGENTS.md" ] \
     && [ -f "$SMOKE2/.claude/CHANGELOG.md" ] \
     && [ -f "$SMOKE2/.claude/loop.md" ] \
     && [ -f "$SMOKE2/.ai/clis" ] && [ ! -e "$SMOKE2/.ai-logs/ai-clis" ] \
     && { [ ! -s "$SMOKE2/.ai/clis" ] || awk -F'|' 'NF != 5 { exit 1 }' "$SMOKE2/.ai/pools"; } \
     && cmp -s "$DIR/MODEL-ROUTING.md" "$SMOKE2/.ai/model-routing.md"; then
    ok "install.sh orchestrates every layer and forwards --no-design"
  else
    bad "install.sh orchestrates every layer and forwards --no-design"
  fi

  # --global installs the on-demand playbooks next to the other ~/.ai files,
  # and a section toggled off removes its playbook instead of leaving it stale.
  if [ -f "$SMOKE2/.ai/orchestration.md" ] \
     && [ -f "$SMOKE2/.ai/quality-workflows.md" ] \
     && [ -f "$SMOKE2/.ai/web-preview.md" ] \
     && cmp -s "$DIR/playbooks/orchestration.md" "$SMOKE2/.ai/orchestration.md"; then
    ok "install.sh installs the on-demand playbooks to ~/.ai/"
  else
    bad "install.sh installs the on-demand playbooks to ~/.ai/"
  fi
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 INC_ORCHESTRATION=n bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  { [ ! -e "$SMOKE2/.ai/orchestration.md" ] && [ -f "$SMOKE2/.ai/quality-workflows.md" ]; } \
    && ok "INC_ORCHESTRATION=n --global removes only the orchestration playbook" \
    || bad "INC_ORCHESTRATION=n --global removes only the orchestration playbook"
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1

  # Model routing: a re-install refreshes the repo's stable method but keeps
  # this machine's generated block (written by /update-model-routing), and a
  # stale stable section on the machine is overwritten, not preserved.
  MR="$SMOKE2/.ai/model-routing.md"
  python3 - "$MR" <<'PY'
import sys, re
p = sys.argv[1]; s = open(p).read()
s = re.sub(r'(<!-- generated:begin[^\n]*\n).*?(<!-- generated:end)',
           r'\1MACHINE-DATA-SENTINEL\n\2', s, flags=re.S)
s = s.replace('## Tiers', '## Tiers STALE-STABLE-SENTINEL', 1)
open(p, 'w').write(s)
PY
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  { grep -qF 'MACHINE-DATA-SENTINEL' "$MR" \
    && ! grep -qF 'STALE-STABLE-SENTINEL' "$MR" \
    && ! grep -qF 'seed stub' "$MR" \
    && diff <(sed '/^<!-- generated:begin/,$d' "$DIR/MODEL-ROUTING.md") <(sed '/^<!-- generated:begin/,$d' "$MR") >/dev/null \
    && [ "$(grep -c '^<!-- generated:' "$MR")" = 2 ]; } \
    && ok "re-install refreshes model-routing's stable method and keeps the machine's generated data" \
    || bad "re-install refreshes model-routing's stable method and keeps the machine's generated data"

  # A marker quoted mid-line inside the generated block (an agent writing about
  # the format) must not end the block early.
  python3 - "$MR" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace('MACHINE-DATA-SENTINEL', 'MACHINE-DATA-SENTINEL\nsee `<!-- generated:end -->` above\nAFTER-QUOTED-MARKER', 1)
open(p, 'w').write(s)
PY
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  grep -qF 'AFTER-QUOTED-MARKER' "$MR" && [ "$(grep -c '^<!-- generated:' "$MR")" = 2 ] \
    && ok "model-routing splice ignores a marker quoted mid-line" \
    || bad "model-routing splice ignores a marker quoted mid-line"

  # A pre-marker copy (or a damaged block) is replaced by the seed stub, and the
  # old content is saved to the ledger's preserved/ rather than silently lost.
  printf '# old routing table\nLEGACY-ROUTING-DATA\n' > "$MR"
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  { cmp -s "$DIR/MODEL-ROUTING.md" "$MR" \
    && grep -lqF 'LEGACY-ROUTING-DATA' "$SMOKE2/.ai/install-state/preserved/"* 2>/dev/null; } \
    && ok "a pre-marker model-routing copy is backed up, then replaced by the seed" \
    || bad "a pre-marker model-routing copy is backed up, then replaced by the seed"

  # Claude pointer: hand additions below the @import survive a re-render;
  # the codex pointer stays a symlink.
  echo "- my claude-only note" >> "$SMOKE2/.claude/CLAUDE.md"
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  { grep -qF -- "- my claude-only note" "$SMOKE2/.claude/CLAUDE.md" \
    && grep -qF '@~/AGENTS.md' "$SMOKE2/.claude/CLAUDE.md" \
    && [ -L "$SMOKE2/.codex/AGENTS.md" ]; } \
    && ok "claude pointer preserves hand additions across re-renders" \
    || bad "claude pointer preserves hand additions across re-renders"

  # loop.md goes through the ledger: a tuned copy is saved to preserved/
  # before the source version replaces it, so it can't freeze or be lost.
  echo "- my tuned loop rule" >> "$SMOKE2/.claude/loop.md"
  HOME="$SMOKE2" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  { cmp -s "$DIR/loop.md" "$SMOKE2/.claude/loop.md" \
    && grep -lqF -- "- my tuned loop rule" "$SMOKE2/.ai/install-state/preserved/"* 2>/dev/null; } \
    && ok "loop.md tracks the source and saves a tuned copy to preserved/" \
    || bad "loop.md tracks the source and saves a tuned copy to preserved/"


  # uninstall reverses the pointers: with no pre-existing backup they are
  # removed; ~/AGENTS.md itself stays.
  HOME="$SMOKE2" bash "$DIR/uninstall.sh" claude codex >/dev/null 2>&1
  { [ ! -e "$SMOKE2/.claude/CLAUDE.md" ] && [ ! -e "$SMOKE2/.codex/AGENTS.md" ] \
    && [ -f "$SMOKE2/AGENTS.md" ]; } \
    && ok "uninstall removes our pointers (no backups) and keeps ~/AGENTS.md" \
    || bad "uninstall removes our pointers (no backups) and keeps ~/AGENTS.md"
  rm -rf "$SMOKE2"

  # ...and when the pointer replaced a real file, uninstall restores it.
  SMK4="$(mktemp -d)"; mkdir -p "$SMK4/.claude"
  echo "original claude rules" > "$SMK4/.claude/CLAUDE.md"
  HOME="$SMK4" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
  HOME="$SMK4" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  { [ -f "$SMK4/.claude/CLAUDE.md" ] && grep -qF "original claude rules" "$SMK4/.claude/CLAUDE.md"; } \
    && ok "uninstall restores a pre-existing claude file from its backup" \
    || bad "uninstall restores a pre-existing claude file from its backup"
  rm -rf "$SMK4"

  # write_global must NOT create the per-tool pointers when the ~/AGENTS.md
  # render fails — otherwise every tool dangles on a missing/stale target.
  # (Skipped as root, where an unwritable $HOME doesn't fail the render.)
  if [ "$(id -u)" != 0 ]; then
    SMK3="$(mktemp -d)"; mkdir -p "$SMK3/.claude" "$SMK3/.codex"
    chmod 555 "$SMK3"    # $HOME unwritable => the ~/AGENTS.md render fails
    HOME="$SMK3" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
    if [ ! -e "$SMK3/.claude/CLAUDE.md" ] && [ ! -L "$SMK3/.claude/CLAUDE.md" ]; then
      ok "write_global leaves pointers untouched when the render fails"
    else
      bad "write_global leaves pointers untouched when the render fails"
    fi
    chmod 755 "$SMK3"; rm -rf "$SMK3"
  fi

  # ---- skills: one portable SKILL.md per workflow, read by every tool ----
  # The same file serves Claude Code, Codex and Cursor, so it must carry no
  # Claude-only dialect: an unrun !`cmd` or a literal $ARGUMENTS reaches the
  # other two tools as raw text.
  sk_ok=1; sk_bad=""; sk_n=0
  for sf in "$DIR"/skills/*/SKILL.md; do
    sn="$(basename "$(dirname "$sf")")"; sk_n=$((sk_n+1))
    sed -n 2p "$sf" | grep -qx "name: $sn"     || { sk_ok=0; sk_bad="$sk_bad $sn:name"; }
    grep -q '^description: ' "$sf"             || { sk_ok=0; sk_bad="$sk_bad $sn:description"; }
    grep -qF '!`' "$sf"                         && { sk_ok=0; sk_bad="$sk_bad $sn:injection"; }
    grep -qF '$ARGUMENTS' "$sf"                 && { sk_ok=0; sk_bad="$sk_bad $sn:ARGUMENTS"; }
    grep -q '^allowed-tools' "$sf"              && { sk_ok=0; sk_bad="$sk_bad $sn:allowed-tools"; }
  done
  { [ "$sk_ok" = 1 ] && [ "$sk_n" -gt 0 ]; } \
    && ok "every skill is portable: name matches dir, description, no Claude-only dialect ($sk_n)" \
    || bad "skill format:$sk_bad"
  [ ! -e "$DIR/commands" ] && [ ! -e "$DIR/render-commands.sh" ] \
    && ok "no command sources remain (skills are the only workflow surface)" \
    || bad "no command sources remain (commands/ or render-commands.sh is back)"

  # Every skill reaches every skill-capable tool, as a link to this checkout,
  # and the install is idempotent.
  SK="$(mktemp -d)"
  HOME="$SK" "$DIR/install-skills.sh" --no-design claude codex cursor antigravity >/dev/null 2>&1
  HOME="$SK" "$DIR/install-skills.sh" --no-design claude codex cursor antigravity >/dev/null 2>&1
  miss=""
  for sf in "$DIR"/skills/*/SKILL.md; do
    sn="$(basename "$(dirname "$sf")")"
    for t in claude codex cursor; do
      { [ -L "$SK/.$t/skills/$sn" ] && [ "$(readlink "$SK/.$t/skills/$sn")" = "$DIR/skills/$sn" ]; } \
        || miss="$miss $t/$sn"
    done
    { [ -L "$SK/.gemini/config/skills/$sn" ] && [ "$(readlink "$SK/.gemini/config/skills/$sn")" = "$DIR/skills/$sn" ]; } \
      || miss="$miss antigravity/$sn"
  done
  [ -z "$miss" ] && ok "every skill is linked into claude, codex, cursor and antigravity" \
                 || bad "missing skill links:$miss"
  { [ ! -e "$SK/.claude/commands" ] && [ ! -e "$SK/.cursor/commands" ]; } \
    && ok "install-skills writes no command files" \
    || bad "install-skills writes no command files"
  rm -rf "$SK"

  # Migration: what earlier versions installed is cleared so no tool lists a
  # name twice — command files and their backups, copied Codex ports — while
  # the user's own command and a hand-made Codex skill survive.
  SK="$(mktemp -d)"
  mkdir -p "$SK/.claude/commands" "$SK/.cursor/commands" "$SK/.codex/skills/pr" "$SK/.codex/skills/tidy" "$SK/.codex/skills/mine"
  for d in claude cursor; do
    echo old > "$SK/.$d/commands/pr.md"; echo old > "$SK/.$d/commands/pr.md.bak.Ab12Cd"
    echo old > "$SK/.$d/commands/ux-audit.md"; echo mine > "$SK/.$d/commands/mycustom.md"
  done
  printf -- '---\nname: "pr"\n---\n\n<!-- GENERATED from commands/pr.md by render-commands.sh — do not edit. -->\n' > "$SK/.codex/skills/pr/SKILL.md"
  echo old > "$SK/.codex/skills/pr/SKILL.md.bak.Ab12Cd"
  printf -- '<!-- GENERATED from commands/tidy.md by render-commands.sh -->\n' > "$SK/.codex/skills/tidy/SKILL.md"
  echo MINE > "$SK/.codex/skills/mine/SKILL.md"
  HOME="$SK" "$DIR/install-skills.sh" --design claude codex cursor >/dev/null 2>&1
  mg_ok=1
  for d in claude cursor; do
    [ -e "$SK/.$d/commands/pr.md" ]          && mg_ok=0
    [ -e "$SK/.$d/commands/pr.md.bak.Ab12Cd" ] && mg_ok=0
    [ -e "$SK/.$d/commands/ux-audit.md" ]      && mg_ok=0
    [ -f "$SK/.$d/commands/mycustom.md" ]      || mg_ok=0
  done
  [ -L "$SK/.codex/skills/pr" ]              || mg_ok=0
  [ -e "$SK/.codex/skills/tidy" ]              && mg_ok=0
  grep -q MINE "$SK/.codex/skills/mine/SKILL.md" 2>/dev/null || mg_ok=0
  [ "$mg_ok" = 1 ] \
    && ok "migration clears legacy commands, backups and copied Codex ports; user files survive" \
    || bad "migration of legacy command installs"
  rm -rf "$SK"

  # ---- multi-tool: hooks, settings ----

  # ---- command groups: the design group is INC_DESIGN-gated at install time ----
  # Design is on by default for everyone; an explicit INC_DESIGN=n opts out.
  dg_def="$(AIGI_NO_USER_ENV=1 "$CUSTOMIZE" --design-group 2>/dev/null)"
  dg_off="$(AIGI_NO_USER_ENV=1 INC_DESIGN=n "$CUSTOMIZE" --design-group 2>/dev/null)"
  { [ "$dg_def" = y ] && [ "$dg_off" = n ]; } \
    && ok "customize --design-group defaults on, honors explicit INC_DESIGN=n" \
    || bad "customize --design-group (got default=$dg_def explicit-n=$dg_off)"

  # --autonomy resolves the posture the same way (env var outranks context files).
  au_def="$(AIGI_NO_USER_ENV=1 "$CUSTOMIZE" --autonomy 2>/dev/null)"
  au_bal="$(AIGI_NO_USER_ENV=1 AUTONOMY=balanced "$CUSTOMIZE" --autonomy 2>/dev/null)"
  { [ "$au_def" = aggressive ] && [ "$au_bal" = balanced ]; } \
    && ok "customize --autonomy resolves the posture (default aggressive, env wins)" \
    || bad "customize --autonomy (got default=$au_def balanced=$au_bal)"

  # autonomy-reminder wires under both postures (claude + codex + cursor —
  # every tool with SessionStart context injection), so flipping to balanced
  # keeps the reminder: /goal and /loop are useful at either posture.
  AR="$(mktemp -d)"
  HOME="$AR" AUTONOMY=aggressive bash "$DIR/install-hooks.sh" claude codex cursor >/dev/null 2>&1
  ar_cl="$(jq -r '[.hooks.SessionStart[].hooks[].command] | any(test("autonomy-reminder"))' "$AR/.claude/settings.json" 2>/dev/null)"
  ar_cx="$(jq -r '[.hooks.SessionStart[].hooks[].command] | any(test("autonomy-reminder"))' "$AR/.codex/hooks.json" 2>/dev/null)"
  ar_cu="$(jq -r '[.hooks.sessionStart[].command] | any(test("autonomy-reminder"))' "$AR/.cursor/hooks.json" 2>/dev/null)"
  HOME="$AR" AUTONOMY=balanced bash "$DIR/install-hooks.sh" claude codex cursor >/dev/null 2>&1
  ar_cl2="$(jq -r '[.hooks.SessionStart[].hooks[].command] | any(test("autonomy-reminder"))' "$AR/.claude/settings.json" 2>/dev/null)"
  ar_cx2="$(jq -r '[.hooks.SessionStart[]?.hooks[]?.command] | any(test("autonomy-reminder"))' "$AR/.codex/hooks.json" 2>/dev/null)"
  ar_cu2="$(jq -r '[.hooks.sessionStart[]?.command] | any(test("autonomy-reminder"))' "$AR/.cursor/hooks.json" 2>/dev/null)"
  { [ "$ar_cl" = true ] && [ "$ar_cx" = true ] && [ "$ar_cu" = true ] \
      && [ "$ar_cl2" = true ] && [ "$ar_cx2" = true ] && [ "$ar_cu2" = true ]; } \
    && ok "autonomy-reminder wires under both aggressive and balanced (claude+codex+cursor)" \
    || bad "autonomy-reminder wiring (agg cl=$ar_cl cx=$ar_cx cu=$ar_cu / bal cl=$ar_cl2 cx=$ar_cx2 cu=$ar_cu2)"
  rm -rf "$AR"

  # The hook emits the right SessionStart shape per platform, silent elsewhere.
  arh_c="$(printf '{"source":"startup"}' | HOOK_PLATFORM=claude bash "$DIR/hooks/autonomy-reminder.sh" 2>/dev/null)"
  arh_u="$(printf '{}' | HOOK_PLATFORM=cursor bash "$DIR/hooks/autonomy-reminder.sh" 2>/dev/null)"
  arh_x="$(printf '{}' | HOOK_PLATFORM=codex bash "$DIR/hooks/autonomy-reminder.sh" 2>/dev/null)"
  arh_g="$(printf '{}' | HOOK_PLATFORM=antigravity bash "$DIR/hooks/autonomy-reminder.sh" 2>/dev/null)"
  if printf '%s' "$arh_c" | jq -e '.hookSpecificOutput.additionalContext | test("/loop") and test("/goal") and test("done-condition")' >/dev/null 2>&1 \
     && printf '%s' "$arh_x" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart" and (.hookSpecificOutput.additionalContext | test("/goal"))' >/dev/null 2>&1 \
     && printf '%s' "$arh_u" | jq -e '.additional_context | test("/loop") and test("/goal")' >/dev/null 2>&1 \
     && [ -z "$arh_g" ]; then
    ok "autonomy-reminder emits per-platform context and stays silent for antigravity"
  else
    bad "autonomy-reminder emits per-platform context and stays silent for antigravity"
  fi

  # A managed policy that restricts hooks makes the Claude wiring dead (and
  # /goal refuse to start); the installer says so, and stays quiet otherwise.
  PH="$(mktemp -d)"; PD="$(mktemp -d)"; mkdir -p "$PD/managed-settings.d"
  ph_quiet="$(HOME="$PH" AIGI_CLAUDE_POLICY_DIR="$PD" bash "$DIR/install-hooks.sh" claude 2>&1 >/dev/null)"
  printf '{"allowManagedHooksOnly":true}' > "$PD/managed-settings.d/40-hooks.json"
  ph_warn="$(HOME="$PH" AIGI_CLAUDE_POLICY_DIR="$PD" bash "$DIR/install-hooks.sh" claude 2>&1 >/dev/null)"
  { ! printf '%s' "$ph_quiet" | grep -q 'WARNING' && printf '%s' "$ph_warn" | grep -q 'allowManagedHooksOnly'; } \
    && ok "install-hooks warns when Claude Code policy restricts hooks" \
    || bad "install-hooks policy warning (quiet='$ph_quiet' warn='$ph_warn')"
  rm -rf "$PH" "$PD"

  # Explicit flags gate the design skill and prune it when turned off.
  count_design() {  # $1 = HOME root -> 1 if the claude design skill link is present
    [ -L "$1/.claude/skills/ux-audit" ] && printf 1 || printf 0
  }
  GT="$(mktemp -d)"; GS="$GT/.claude/skills"; CS="$GT/.cursor/skills"; AS="$GT/.gemini/config/skills"
  HOME="$GT" "$DIR/install-skills.sh" --no-design claude cursor antigravity >/dev/null 2>&1
  core_ok=1; [ -L "$GS/pr" ] && [ -L "$AS/pr" ] || core_ok=0
  off_ok=1; if [ -e "$GS/ux-audit" ] || [ -e "$CS/ux-audit" ] || [ -e "$AS/ux-audit" ]; then off_ok=0; fi
  HOME="$GT" "$DIR/install-skills.sh" --design claude cursor antigravity >/dev/null 2>&1
  on_ok=1
  [ -L "$GS/ux-audit" ] && [ -f "$GS/ux-audit/SKILL.md" ] || on_ok=0
  [ -L "$CS/ux-audit" ] && [ -f "$CS/ux-audit/SKILL.md" ] || on_ok=0
  [ -L "$AS/ux-audit" ] && [ -f "$AS/ux-audit/SKILL.md" ] || on_ok=0
  HOME="$GT" "$DIR/install-skills.sh" --no-design claude cursor antigravity >/dev/null 2>&1
  pr_ok=1; if [ -e "$GS/ux-audit" ] || [ -e "$CS/ux-audit" ] || [ -e "$AS/ux-audit" ]; then pr_ok=0; fi
  [ -L "$GS/pr" ] && [ -L "$AS/pr" ] || pr_ok=0
  { [ "$core_ok" = 1 ] && [ "$off_ok" = 1 ] && [ "$on_ok" = 1 ] && [ "$pr_ok" = 1 ]; } \
    && ok "design group: skill link on claude/cursor/antigravity, --no-design prunes it, core stays" \
    || bad "design group gating (core=$core_ok off=$off_ok on=$on_ok pruned=$pr_ok)"
  rm -rf "$GT"

  # The auto path end-to-end (the real-world default): no explicit flag — the
  # INC_DESIGN default resolves through customize.sh --design-group.
  GT="$(mktemp -d)"
  HOME="$GT" AIGI_NO_USER_ENV=1 "$DIR/install-skills.sh" claude >/dev/null 2>&1
  auto_def=$(count_design "$GT")
  HOME="$GT" AIGI_NO_USER_ENV=1 INC_DESIGN=n "$DIR/install-skills.sh" claude >/dev/null 2>&1
  auto_off=$(count_design "$GT")
  { [ "$auto_def" = 1 ] && [ "$auto_off" = 0 ]; } \
    && ok "design group auto path (default installs 1, INC_DESIGN=n prunes)" \
    || bad "design group auto path (default=$auto_def explicit-n=$auto_off)"
  rm -rf "$GT"

  # A resolver ERROR is not "off": when customize.sh fails on the auto path, an
  # already-installed design skill must be left in place (warn, don't prune).
  GT="$(mktemp -d)"
  cp -R "$DIR/skills" "$GT/skills"
  mkdir -p "$GT/.agents" && cp -R "$DIR/.agents/skills" "$GT/.agents/skills"
  cp "$DIR/install-skills.sh" "$GT/"; cp -R "$DIR/lib" "$GT/lib"
  printf '#!/bin/sh\nexit 1\n' > "$GT/customize.sh"; chmod +x "$GT/customize.sh"
  HOME="$GT/home" "$GT/install-skills.sh" --design claude >/dev/null 2>&1
  HOME="$GT/home" "$GT/install-skills.sh" claude >/dev/null 2>&1   # auto + broken resolver
  fail_kept=$(count_design "$GT/home")
  [ "$fail_kept" = 1 ] \
    && ok "design group survives a resolver failure (no silent prune on customize.sh error)" \
    || bad "resolver failure pruned the design skill link (kept=$fail_kept of 1)"
  rm -rf "$GT"

  # Data safety — each is a silent-data-loss regression if a refactor drops the
  # guard: (a) a user's own REAL skill dir at one of our names is never
  # clobbered; (b) a dangling link WE own is pruned while a foreign dangling link
  # is kept; (c) a foreign symlink at one of our names is neither replaced nor
  # written through.
  GT="$(mktemp -d)"; GS="$GT/.claude/skills"; DS="$GT/.codex/skills"
  mkdir -p "$GS/ux-audit" "$DS"
  echo "MINE" > "$GS/ux-audit/SKILL.md"
  ln -s "$DIR/skills/oldskill-gone" "$GS/oldskill-gone"           # dangling, ours
  ln -s /somewhere/else "$GS/foreign"                             # dangling, foreign
  ln -s /nonexistent/elsewhere "$DS/pr"                         # foreign, collides with a skill name
  HOME="$GT" "$DIR/install-skills.sh" --design claude codex >/dev/null 2>&1
  ds_ok=1
  { [ ! -L "$GS/ux-audit" ] && grep -q MINE "$GS/ux-audit/SKILL.md"; } || ds_ok=0
  [ -L "$GS/oldskill-gone" ] && ds_ok=0
  [ -L "$GS/foreign" ] || ds_ok=0
  { [ -L "$DS/pr" ] && [ "$(readlink "$DS/pr")" = /nonexistent/elsewhere ]; } || ds_ok=0
  [ "$ds_ok" = 1 ] \
    && ok "skill data safety: user dirs/foreign links untouched, our dangling links pruned" \
    || bad "skill data safety (user-dir=$([ -d "$GS/ux-audit" ] && [ ! -L "$GS/ux-audit" ] && echo kept || echo LOST) ours-dangling=$([ -L "$GS/oldskill-gone" ] && echo LEFT || echo pruned) foreign=$([ -L "$GS/foreign" ] && echo kept || echo LOST))"
  rm -rf "$GT"

  # Retired names (renamed/removed commands, e.g. the /audit -> /ux-audit rename)
  # prune on reinstall — saved to the ledger's preserved/ first, since a generic
  # name like "audit" could be the user's own command rather than our stale install.
  GT="$(mktemp -d)"; GC="$GT/.claude/commands"
  mkdir -p "$GC"
  echo "the user's own audit notes" > "$GC/audit.md"
  echo "stale critique" > "$GC/critique.md"
  HOME="$GT" "$DIR/install-skills.sh" --no-design claude >/dev/null 2>&1
  ret_ok=1
  if [ -f "$GC/audit.md" ] || [ -f "$GC/critique.md" ]; then ret_ok=0; fi
  grep -lq "the user's own audit notes" "$GT/.ai/install-state/preserved/"* 2>/dev/null || ret_ok=0
  [ "$ret_ok" = 1 ] \
    && ok "retired /audit + /critique prune with a backup of the prior copy" \
    || bad "retired prune (audit=$([ -f "$GC/audit.md" ] && echo present || echo gone) preserved=$(grep -lq "the user's own audit notes" "$GT/.ai/install-state/preserved/"* 2>/dev/null && echo yes || echo MISSING))"
  rm -rf "$GT"
  # Codex permissions TOML snippet parses.
  if command -v python3 >/dev/null 2>&1; then
    if python3 -c "import tomllib; tomllib.load(open('$DIR/codex-permissions.snippet.toml','rb'))" 2>/dev/null; then
      ok "codex permissions TOML snippet parses"
    else
      bad "codex permissions TOML snippet parses"
    fi
  fi
  jq -e '.permissions.deny | length > 0' "$DIR/settings-permissions.cursor.snippet.json" >/dev/null 2>&1 \
    && ok "cursor permissions snippet is valid with deny rules" \
    || bad "cursor permissions snippet is valid with deny rules"

  # Vendored skills: every .claude/skills and .cursor/skills entry must be a
  # SYMLINK resolving into the canonical .agents/skills tree — parity by
  # construction, not by copy.
  par_ok=1
  for sk in "$DIR"/.claude/skills/* "$DIR"/.cursor/skills/*; do
    [ -e "$sk" ] || continue
    [ -L "$sk" ] || par_ok=0
    case "$(readlink "$sk")" in ../../.agents/skills/*) ;; *) par_ok=0;; esac
  done
  diff -rq "$DIR/.claude/skills" "$DIR/.agents/skills" >/dev/null 2>&1 || par_ok=0
  diff -rq "$DIR/.cursor/skills" "$DIR/.agents/skills" >/dev/null 2>&1 || par_ok=0
  [ "$par_ok" = 1 ] && ok ".claude/.cursor skills symlinks into .agents/skills (canonical tree)" \
                    || bad ".claude/.cursor skills symlinks into .agents/skills (canonical tree)"

else
  echo "  (skipped — jq not installed)"
fi

}

t_installer_smoke_hook_dialects_and_tool_configs() {
echo "== installer smoke: hook dialects and tool configs =="
if command -v jq >/dev/null 2>&1; then
  MT="$(mktemp -d)"
  HOME="$MT" bash "$DIR/install-skills.sh" claude codex cursor antigravity >/dev/null 2>&1
  if [ -L "$MT/.codex/skills/pr" ] && [ -L "$MT/.cursor/skills/pr" ] && [ -L "$MT/.gemini/config/skills/pr" ] \
     && [ -L "$MT/.codex/skills/ux-audit" ] && [ -f "$MT/.codex/skills/ux-audit/SKILL.md" ] \
     && [ -L "$MT/.cursor/skills/ux-audit" ] && [ -f "$MT/.cursor/skills/ux-audit/SKILL.md" ] \
     && [ -L "$MT/.gemini/config/skills/ux-audit" ] && [ -f "$MT/.gemini/config/skills/ux-audit/SKILL.md" ]; then
    ok "install-skills links codex/cursor/antigravity skills (+ the design skill)"
  else
    bad "install-skills links codex/cursor/antigravity skills (+ the design skill)"
  fi

  # Cursor hooks: top-level version:1, flat entries, idempotent through merge.
  HOME="$MT" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
  c1="$(jq '[.hooks[]|length]|add' "$MT/.cursor/hooks.json" 2>/dev/null)"
  HOME="$MT" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
  c2="$(jq '[.hooks[]|length]|add' "$MT/.cursor/hooks.json" 2>/dev/null)"
  if [ "$(jq '.version' "$MT/.cursor/hooks.json" 2>/dev/null)" = "1" ] \
     && [ -n "$c1" ] && [ "$c1" = "$c2" ] \
     && jq -e '[.hooks.stop[].command] | length==2 and (.[0]|test("quality-nudge")) and (.[1]|test("worktree-reap"))' "$MT/.cursor/hooks.json" >/dev/null 2>&1 \
     && jq -e '[.hooks.stop[].loop_limit] | all(. == 1)' "$MT/.cursor/hooks.json" >/dev/null 2>&1; then
    ok "install-hooks cursor is idempotent and wires both advisory stop hooks"
  else
    bad "install-hooks cursor is idempotent and wires both advisory stop hooks"
  fi

  # Codex hooks: file edits wired via the apply_patch matcher (path-guard + format).
  HOME="$MT" bash "$DIR/install-hooks.sh" codex >/dev/null 2>&1
  if jq -e '[.hooks.PreToolUse[].matcher]  | any(test("apply_patch"))' "$MT/.codex/hooks.json" >/dev/null 2>&1 \
     && jq -e '[.hooks.PostToolUse[].matcher] | any(test("apply_patch"))' "$MT/.codex/hooks.json" >/dev/null 2>&1 \
     && jq -e '[.hooks.Stop[].hooks[].command] | length==2 and (.[0]|test("quality-nudge")) and (.[1]|test("worktree-reap"))' "$MT/.codex/hooks.json" >/dev/null 2>&1; then
    ok "install-hooks codex wires edit guards and both Stop advisories"
  else
    bad "install-hooks codex wires edit guards and both Stop advisories"
  fi

  # Reinstall replaces only our nested handler, retaining mixed-group metadata
  # and independently managed handlers. This models managed metrics sharing a
  # Stop group with quality-nudge; neither foreign command is executed here.
  jq --arg hd "$MT/.codex/hooks" '
    .hooks.Stop[0] |= (
      .matcher = "mixed-stop" | .custom = {owner:"managed"}
      | .hooks += [{type:"command",command:"/tmp/managed-metrics.sh",timeout:10,async:false}]
    )
    | .hooks.PreToolUse += [{matcher:".*",custom:"foreign",hooks:[
        {type:"command",command:"/tmp/user-hook.sh",timeout:7,async:true},
        {type:"command",command:"/opt/foreign/log-tool.sh",timeout:9,async:false},
        {type:"command",command:("/opt/mirror" + $hd + "/log-tool.sh"),timeout:9,async:false},
        {type:"command",command:($hd + "/log-tool.sh-wrapper"),timeout:9,async:false}
      ]},
      {matcher:"empty-foreign",custom:"foreign",hooks:[]},
      {matcher:"null-foreign",custom:"foreign",hooks:null}
    ]
  ' "$MT/.codex/hooks.json" > "$MT/codex-mixed.json"
  mv "$MT/codex-mixed.json" "$MT/.codex/hooks.json"
  codex_foreign_before="$(jq -c '[.hooks.PreToolUse[] | select(.custom == "foreign")]' "$MT/.codex/hooks.json")"
  HOME="$MT" bash "$DIR/install-hooks.sh" codex >/dev/null 2>&1
  codex_mixed_count="$(jq '[.hooks[]|length]|add' "$MT/.codex/hooks.json")"
  HOME="$MT" bash "$DIR/install-hooks.sh" codex >/dev/null 2>&1
  codex_foreign_after="$(jq -c '[.hooks.PreToolUse[] | select(.custom == "foreign")]' "$MT/.codex/hooks.json")"
  if [ "$codex_foreign_before" = "$codex_foreign_after" ] \
     && [ "$codex_mixed_count" = "$(jq '[.hooks[]|length]|add' "$MT/.codex/hooks.json")" ] \
     && jq -e '
       ([.hooks.Stop[] | select(.matcher == "mixed-stop")] == [{
         matcher:"mixed-stop",custom:{owner:"managed"},hooks:[
           {type:"command",command:"/tmp/managed-metrics.sh",timeout:10,async:false}
         ]
       }])
       and ([.hooks.Stop[].hooks[].command | select(test("/quality-nudge\\.sh"))] | length == 1)
       and ([.hooks.Stop[].hooks[].command | select(test("/worktree-reap\\.sh"))] | length == 1)
     ' "$MT/.codex/hooks.json" >/dev/null 2>&1; then
    ok "install-hooks codex preserves mixed-group foreign handlers and metadata without duplicates"
  else
    bad "install-hooks codex preserves mixed-group foreign handlers and metadata without duplicates"
  fi
  if jq -e \
      --arg lg "env HOOK_PLATFORM=codex \"$MT/.codex/hooks/log-tool.sh\"" \
      --arg gp "env HOOK_PLATFORM=codex \"$MT/.codex/hooks/guard-paths.sh\"" \
      --arg gb "env HOOK_PLATFORM=codex \"$MT/.codex/hooks/guard-bash.sh\"" \
      --arg fm "env HOOK_PLATFORM=codex \"$MT/.codex/hooks/format-edited.sh\"" '
      [.hooks.PreToolUse[].hooks[]?,.hooks.PostToolUse[].hooks[]?]
      | ([.[] | select(.command == $lg)] | length == 2 and all(.async == true))
        and ([.[] | select(.command == $gp or .command == $gb or .command == $fm)]
             | length == 3 and all((.async // false) == false))
    ' "$MT/.codex/hooks.json" >/dev/null 2>&1; then
    ok "install-hooks codex backgrounds both audit loggers while guards and formatter stay synchronous"
  else
    bad "install-hooks codex backgrounds both audit loggers while guards and formatter stay synchronous"
  fi

  # Flat Cursor entries retain the entire foreign object, including platform
  # fields, while our owned entries remain idempotent through reinstall.
  jq '.hooks.stop += [{command:"/tmp/user-stop.sh",loop_limit:3,custom:"keep"}]' \
    "$MT/.cursor/hooks.json" > "$MT/cursor-foreign.json"
  mv "$MT/cursor-foreign.json" "$MT/.cursor/hooks.json"
  cursor_foreign_before="$(jq -c '[.hooks.stop[] | select(.custom == "keep")]' "$MT/.cursor/hooks.json")"
  HOME="$MT" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
  cursor_mixed_count="$(jq '[.hooks[]|length]|add' "$MT/.cursor/hooks.json")"
  HOME="$MT" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
  cursor_foreign_after="$(jq -c '[.hooks.stop[] | select(.custom == "keep")]' "$MT/.cursor/hooks.json")"
  if [ "$cursor_foreign_before" = "$cursor_foreign_after" ] \
     && [ "$cursor_mixed_count" = "$(jq '[.hooks[]|length]|add' "$MT/.cursor/hooks.json")" ] \
     && jq -e '[.hooks.stop[].command | select(test("/(quality-nudge|worktree-reap)\\.sh"))] | length == 2' \
          "$MT/.cursor/hooks.json" >/dev/null 2>&1; then
    ok "install-hooks cursor preserves foreign flat entries without duplicates"
  else
    bad "install-hooks cursor preserves foreign flat entries without duplicates"
  fi

  # Claude uses the same nested merge contract. A separate fixture makes
  # foreign empty/null preservation independent of the Codex fixture, and its
  # home path exercises spaces plus regex metacharacters literally.
  HCBASE="$(mktemp -d)"; HC="$HCBASE/"'a + ( [ { $ |'
  mkdir -p "$HC"
  HOME="$HC" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
  jq '
    .hooks.Stop[0] |= (
      .matcher = "claude-mixed" | .custom = {owner:"managed"}
      | .hooks += [{type:"command",command:"/tmp/managed-claude-metrics.sh",timeout:9}]
    )
    | .hooks.Stop += [
      {matcher:"claude-empty",custom:"foreign",hooks:[]},
      {matcher:"claude-null",custom:"foreign",hooks:null}
    ]
  ' "$HC/.claude/settings.json" > "$HC/claude-mixed.json"
  mv "$HC/claude-mixed.json" "$HC/.claude/settings.json"
  claude_foreign_expected='[
    {"matcher":"claude-mixed","custom":{"owner":"managed"},"hooks":[
      {"type":"command","command":"/tmp/managed-claude-metrics.sh","timeout":9}
    ]},
    {"matcher":"claude-empty","custom":"foreign","hooks":[]},
    {"matcher":"claude-null","custom":"foreign","hooks":null}
  ]'
  HOME="$HC" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
  claude_count="$(jq '[.hooks[]|length]|add' "$HC/.claude/settings.json")"
  HOME="$HC" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
  hc_ok=1
  [ "$claude_count" = "$(jq '[.hooks[]|length]|add' "$HC/.claude/settings.json")" ] || hc_ok=0
  jq -e --argjson expected "$claude_foreign_expected" '
    [.hooks.Stop[] | select(.matcher == "claude-mixed" or .custom == "foreign")] == $expected
  ' "$HC/.claude/settings.json" >/dev/null 2>&1 || hc_ok=0
  # Reseed an owned handler before uninstall so both operations face a mixed
  # group rather than relying on where reinstall appends the owned groups.
  jq --arg own "env HOOK_PLATFORM=claude \"$HC/.claude/hooks/quality-nudge.sh\"" '
    .hooks.Stop |= map(if .matcher == "claude-mixed" then
      .hooks += [{type:"command",command:$own,timeout:30}] else . end)
  ' "$HC/.claude/settings.json" > "$HC/claude-uninstall.json"
  mv "$HC/claude-uninstall.json" "$HC/.claude/settings.json"
  HOME="$HC" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
  jq -e --argjson expected "$claude_foreign_expected" '
    .hooks == {Stop:$expected}
  ' "$HC/.claude/settings.json" >/dev/null 2>&1 || hc_ok=0
  [ "$hc_ok" = 1 ] \
    && ok "install/uninstall preserve Claude mixed and empty/null foreign groups in a literal metacharacter home" \
    || bad "install/uninstall preserve Claude mixed and empty/null foreign groups in a literal metacharacter home"
  rm -rf "$HCBASE"

  # Hook dialects: cursor blocks a secret read via {permission:deny}; codex
  # extracts the path from an apply_patch envelope and blocks the write (exit 2).
  cur_out="$(printf '{"file_path":".env","cwd":"/tmp"}' | HOOK_PLATFORM=cursor bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  printf '%s' "$cur_out" | jq -e '.permission == "deny"' >/dev/null 2>&1 \
    && ok "guard-paths emits the cursor permission:deny dialect" \
    || bad "guard-paths emits the cursor permission:deny dialect"
  printf '%s' '{"tool_input":{"command":"*** Update File: app/.env\n+X=1"},"cwd":"/tmp"}' \
    | HOOK_PLATFORM=codex bash "$DIR/hooks/guard-paths.sh" >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 2 ] && ok "guard-paths blocks a codex apply_patch write to .env" \
                  || bad "guard-paths blocks a codex apply_patch write to .env"

  # Cursor beforeReadFile (GUARD_SECRETS_ONLY): blocks reading .env, but NOT
  # node_modules/dist — which agents legitimately read (cursor block() exits 0
  # either way, so distinguish allow vs deny by whether it emitted JSON).
  so_env="$(printf '%s' '{"file_path":".env","cwd":"/tmp"}' | HOOK_PLATFORM=cursor GUARD_SECRETS_ONLY=1 bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  printf '%s' "$so_env" | jq -e '.permission == "deny"' >/dev/null 2>&1 \
    && ok "secrets-only read mode blocks reading .env" \
    || bad "secrets-only read mode blocks reading .env"
  so_nm="$(printf '%s' '{"file_path":"node_modules/react/index.js","cwd":"/tmp"}' | HOOK_PLATFORM=cursor GUARD_SECRETS_ONLY=1 bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  [ -z "$so_nm" ] && ok "secrets-only read mode allows reading node_modules" \
                  || bad "secrets-only read mode allows reading node_modules"

  # guard-bash: catastrophic-rm + force-push detection, per command SEGMENT.
  # `gb '<cmd>'` returns the hook's exit code (2 = blocked, 0 = allowed). Built
  # from a var so a wrapped catastrophic path is matched even though `rm` isn't
  # the first word (the regression a first-word-anchored match introduced).
  D=$'\x72\x6d'                                   # the delete cmd, kept out of grep-able literals
  gb() { printf '{"tool_input":{"command":"%s"}}' "$1" | HOOK_PLATFORM=claude bash "$DIR/hooks/guard-bash.sh" >/dev/null 2>&1; echo $?; }
  gb_block=1
  for c in "$D -rf /" "sudo $D -rf /" "/usr/bin/$D -rf /" "$D -rf ~" "$D -rf .."; do
    [ "$(gb "$c")" = 2 ] || gb_block=0
  done
  [ "$gb_block" = 1 ] && ok "guard-bash blocks catastrophic rm incl. sudo/path-prefixed" \
                      || bad "guard-bash blocks catastrophic rm incl. sudo/path-prefixed"
  gb_allow=1
  for c in "$D -rf dist && cd /" "$D -rf node_modules" "git push origin x && tar -xf a.tar"; do
    [ "$(gb "$c")" = 0 ] || gb_allow=0
  done
  [ "$gb_allow" = 1 ] && ok "guard-bash allows benign chained rm/tar segments" \
                      || bad "guard-bash allows benign chained rm/tar segments"
  fp_b="$(gb 'git push --force origin main')$(gb 'git push --force-with-lease origin +main')"
  fp_ok="$(gb 'git push --force-with-lease origin main')"
  { [ "$fp_b" = 22 ] && [ "$fp_ok" = 0 ]; } \
    && ok "guard-bash blocks --force/+refspec but allows safe --force-with-lease" \
    || bad "guard-bash blocks --force/+refspec but allows safe --force-with-lease"

  # Antigravity dialect: input under toolCall.args, deny is {"allow_tool":false,
  # "deny_reason":…} on stdout with exit 0 (non-zero would be a hook failure).
  R=$'\x72\x6d'
  ag_bash="$(printf '{"toolCall":{"args":{"CommandLine":"sudo %s -rf /"}}}' "$R" | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-bash.sh" 2>/dev/null)"
  agb_rc="$(printf '{"toolCall":{"args":{"CommandLine":"sudo %s -rf /"}}}' "$R" | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-bash.sh" >/dev/null 2>&1; echo $?)"
  { printf '%s' "$ag_bash" | jq -e '.allow_tool == false and (.deny_reason|type=="string")' >/dev/null 2>&1 && [ "$agb_rc" = 0 ]; } \
    && ok "guard-bash antigravity: {allow_tool:false, deny_reason} + exit 0" \
    || bad "guard-bash antigravity: {allow_tool:false, deny_reason} + exit 0"
  ag_env="$(printf '{"cwd":"/p","toolCall":{"args":{"TargetFile":"/p/.env"}}}' | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  ag_ex="$(printf '{"cwd":"/p","toolCall":{"args":{"TargetFile":"/p/.env.example"}}}' | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  { printf '%s' "$ag_env" | jq -e '.allow_tool == false' >/dev/null 2>&1 && [ -z "$ag_ex" ]; } \
    && ok "guard-paths antigravity: blocks .env (TargetFile), allows .env.example" \
    || bad "guard-paths antigravity: blocks .env (TargetFile), allows .env.example"
  # Antigravity delivers args as JSON-encoded strings, so TargetFile/CommandLine can
  # arrive wrapped in a literal quote pair — the guard must strip it or fail open.
  agq_p="$(jq -nc '{cwd:"/p",toolCall:{args:{TargetFile:"\"/p/.env\""}}}' | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-paths.sh" 2>/dev/null)"
  agq_b="$(jq -nc --arg c "\"$R -rf /\"" '{toolCall:{args:{CommandLine:$c}}}' | HOOK_PLATFORM=antigravity bash "$DIR/hooks/guard-bash.sh" 2>/dev/null)"
  { printf '%s' "$agq_p" | jq -e '.allow_tool == false' >/dev/null 2>&1 && printf '%s' "$agq_b" | jq -e '.allow_tool == false' >/dev/null 2>&1; } \
    && ok "guard antigravity: strips quote-wrapped args (no fail-open)" \
    || bad "guard antigravity: strips quote-wrapped args (no fail-open)"

  # install/uninstall antigravity hooks.json (opt-in target) in a throwaway HOME.
  AGH="$(mktemp -d)"; mkdir -p "$AGH/.gemini/antigravity-cli"
  echo '{"my-own":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"/x.sh"}]}]}}' > "$AGH/.gemini/antigravity-cli/hooks.json"
  HOME="$AGH" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1
  if jq -e '."aigi-guard-bash".PreToolUse[0].matcher == "run_command"
            and ."aigi-guard-paths".PreToolUse[0].matcher == "write_to_file|replace_file_content|multi_replace_file_content"
            and (."aigi-log".PreToolUse and ."aigi-format".PostToolUse)
            and ."my-own"' "$AGH/.gemini/antigravity-cli/hooks.json" >/dev/null 2>&1 \
     && [ -x "$AGH/.gemini/antigravity-cli/hooks/guard-bash.ag.sh" ]; then
    ok "install-hooks antigravity writes hooks.json + wrappers, preserves user hooks"
  else
    bad "install-hooks antigravity writes hooks.json + wrappers, preserves user hooks"
  fi
  HOME="$AGH" bash "$DIR/uninstall.sh" antigravity >/dev/null 2>&1
  if jq -e 'has("my-own") and ([keys[]|select(startswith("aigi-"))]|length==0)' "$AGH/.gemini/antigravity-cli/hooks.json" >/dev/null 2>&1; then
    ok "uninstall antigravity strips aigi-* hooks, keeps user hooks"
  else
    bad "uninstall antigravity strips aigi-* hooks, keeps user hooks"
  fi
  rm -rf "$AGH"

  # Opt-in safety: with no ~/.gemini/antigravity-cli, install exits 0 and writes nothing.
  AGN="$(mktemp -d)"    # bare HOME, no .gemini at all
  HOME="$AGN" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1; agn_rc=$?
  if [ "$agn_rc" = 0 ] && [ ! -e "$AGN/.gemini/antigravity-cli/hooks.json" ]; then
    ok "install-hooks antigravity skips gracefully when agy is not installed"
  else
    bad "install-hooks antigravity skips gracefully when agy is not installed"
  fi
  rm -rf "$AGN"

  # Codex permissions block prepends ABOVE any existing [table], so top-level keys
  # stay top-level instead of being folded into the table (inert + corrupting).
  if command -v python3 >/dev/null 2>&1; then
    CT="$(mktemp -d)"; mkdir -p "$CT/.codex"
    printf '[mcp_servers.foo]\ncommand = "x"\n' > "$CT/.codex/config.toml"
    HOME="$CT" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
    if python3 - "$CT/.codex/config.toml" <<'PY' 2>/dev/null
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
assert d.get("approval_policy") == "on-request", "approval_policy not top-level"
assert d.get("sandbox_mode") == "workspace-write", "sandbox_mode not top-level"
assert d["mcp_servers"]["foo"]["command"] == "x", "user table corrupted"
PY
    then ok "codex permissions prepend keeps top-level keys + user table intact"
    else bad "codex permissions prepend keeps top-level keys + user table intact"
    fi
    rm -rf "$CT"
  fi

  # Settings: cursor deny merge + codex managed block, idempotent.
  HOME="$MT" bash "$DIR/install-settings.sh" cursor codex >/dev/null 2>&1
  HOME="$MT" bash "$DIR/install-settings.sh" cursor codex >/dev/null 2>&1
  s_ok=1
  jq -e '.permissions.deny | length > 0' "$MT/.cursor/cli-config.json" >/dev/null 2>&1 || s_ok=0
  [ "$(grep -c 'agent-global-instructions (codex permissions)' "$MT/.codex/config.toml" 2>/dev/null)" = "2" ] || s_ok=0
  [ "$s_ok" = 1 ] && ok "install-settings wires cursor/codex permissions (idempotent)" \
                  || bad "install-settings wires cursor/codex permissions (idempotent)"

  # Antigravity: headless `agy -p` auto-denies any command without an allow rule,
  # so a reviewer delegate needs a read-only allowlist. The user's own rules and
  # unrelated settings survive install, and uninstall takes back only ours.
  AG="$(mktemp -d)"; mkdir -p "$AG/.gemini/antigravity-cli"
  printf '%s\n' '{"verbosity":"medium","permissions":{"allow":["command(npm test)"],"ask":["command(*)"]}}' \
    > "$AG/.gemini/antigravity-cli/settings.json"
  HOME="$AG" bash "$DIR/install-settings.sh" antigravity >/dev/null 2>&1
  HOME="$AG" bash "$DIR/install-settings.sh" antigravity >/dev/null 2>&1
  ag_ok=1; ags="$AG/.gemini/antigravity-cli/settings.json"
  jq -e '.permissions.allow | index("command(git log)") and index("command(npm test)")' "$ags" >/dev/null 2>&1 || ag_ok=0
  jq -e '.permissions.ask == ["command(*)"] and .verbosity == "medium"' "$ags" >/dev/null 2>&1 || ag_ok=0
  jq -e '[.permissions.allow[] | select(. == "command(git log)")] | length == 1' "$ags" >/dev/null 2>&1 || ag_ok=0
  # The one write rule lands with the real $HOME (no placeholder left behind) and
  # is the only write rule: the repo must stay unwritable to a reviewer.
  jq -e --arg r "write_file($AG/.ai-context)" '.permissions.allow | index($r)' "$ags" >/dev/null 2>&1 || ag_ok=0
  jq -e '[.permissions.allow[] | select(test("@HOME@"))] | length == 0' "$ags" >/dev/null 2>&1 || ag_ok=0
  jq -e '[.permissions.allow[] | select(startswith("write_file("))] == ["write_file(@HOME@/.ai-context)"]' \
    "$DIR/settings-permissions.antigravity.snippet.json" >/dev/null 2>&1 || ag_ok=0
  # Nothing that writes or runs a program may ride in on the reviewer allowlist.
  jq -e '[.permissions.allow[] | select(test("^command\\((git (push|commit|reset|checkout|clean)|rm|sed|find|rg|bash|sh)\\b"))] | length == 0' \
    "$DIR/settings-permissions.antigravity.snippet.json" >/dev/null 2>&1 || ag_ok=0
  HOME="$AG" bash "$DIR/uninstall.sh" antigravity >/dev/null 2>&1
  jq -e '.permissions.allow == ["command(npm test)"] and .permissions.ask == ["command(*)"] and (.permissions.deny == null)' \
    "$ags" >/dev/null 2>&1 || ag_ok=0
  rm -rf "$AG"
  [ "$ag_ok" = 1 ] && ok "install-settings unions a read-only agy allowlist; uninstall removes only ours" \
                   || bad "install-settings unions a read-only agy allowlist; uninstall removes only ours"

  # Codex notification routing: preserve Warp itself and all sibling hook state,
  # disable only its premature PermissionRequest notifier, and use native TUI
  # events for approvals that actually reach the user.
  NT="$(mktemp -d)"; mkdir -p "$NT/.codex"
  cat > "$NT/.codex/config.toml" <<'TOML'
approval_policy = "never"

[plugins."warp@codex-warp"]
enabled = true

[tui.model_availability_nux]
"gpt-test" = 1

[hooks.state."warp@codex-warp:hooks/hooks.json:permission_request:1:1"]
trusted_hash = "keep-me"

[hooks.state."warp@codex-warp:hooks/hooks.json:stop:0:0"]
trusted_hash = "keep-stop"
TOML
  mkdir -p "$NT/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks"
  cat > "$NT/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks/hooks.json" <<'JSON'
{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"${PLUGIN_ROOT}/scripts/other.sh"}]},{"hooks":[{"type":"command","command":"${PLUGIN_ROOT}/scripts/other.sh"},{"type":"command","command":"${PLUGIN_ROOT}/scripts/on-permission-request.sh"}]}]}}
JSON
  HOME="$NT" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  n1="$(cksum < "$NT/.codex/config.toml")"
  HOME="$NT" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  n2="$(cksum < "$NT/.codex/config.toml")"
  nt_ok=1
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$NT/.codex/config.toml" <<'PY' 2>/dev/null || nt_ok=0
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
assert d["approval_policy"] == "never"
assert d["plugins"]["warp@codex-warp"]["enabled"] is True
assert d["tui"]["notifications"] == ["approval-requested"]
assert d["tui"]["notification_method"] == "osc9"
assert d["tui"]["notification_condition"] == "unfocused"
assert d["tui"]["model_availability_nux"]["gpt-test"] == 1
states = d["hooks"]["state"]
permission = states["warp@codex-warp:hooks/hooks.json:permission_request:1:1"]
assert permission["enabled"] is False and permission["trusted_hash"] == "keep-me"
assert states["warp@codex-warp:hooks/hooks.json:stop:0:0"]["trusted_hash"] == "keep-stop"
PY
  fi
  [ "$n1" = "$n2" ] || nt_ok=0
  [ "$nt_ok" = 1 ] && ok "codex notifications are actionable, scoped, and idempotent" \
                       || bad "codex notification routing"
  HOME="$NT" bash "$DIR/uninstall.sh" codex >/dev/null 2>&1
  if ! grep -qF 'agent-global-instructions: codex notification defaults' "$NT/.codex/config.toml" \
     && grep -q 'enabled = true' "$NT/.codex/config.toml" \
     && grep -q 'trusted_hash = "keep-stop"' "$NT/.codex/config.toml"; then
    ok "uninstall removes only owned codex notification defaults"
  else
    bad "uninstall preserves user codex notification/plugin state"
  fi
  rm -rf "$NT"

  # No phantom Warp state or notification defaults on machines where Warp is
  # absent/disabled; the harness does not install or take ownership of plugins.
  NW="$(mktemp -d)"; mkdir -p "$NW/.codex"
  printf '[plugins."warp@codex-warp"]\nenabled = false\n' > "$NW/.codex/config.toml"
  HOME="$NW" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  if ! grep -q 'codex notification defaults' "$NW/.codex/config.toml" \
     && ! grep -q 'permission_request' "$NW/.codex/config.toml"; then
    ok "install-settings skips Warp routing when the plugin is disabled"
  else
    bad "install-settings synthesized state for disabled Warp plugin"
  fi
  rm -rf "$NW"

  # Explicit user choices win, quoted keys are recognized, and an array-of-tables
  # boundary cannot absorb newly seeded keys into the wrong TOML scope.
  UX="$(mktemp -d)"; mkdir -p "$UX/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks"
  cat > "$UX/.codex/config.toml" <<'TOML'
[plugins."warp@codex-warp"]
enabled = true

[tui]
"notifications" = false
notification_method = "bel"

[[some_array]]
name = "keep"

[hooks.state.'warp@codex-warp:hooks/hooks.json:permission_request:0:0']
enabled = true
trusted_hash = "user-choice"
TOML
  cat > "$UX/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks/hooks.json" <<'JSON'
{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"${PLUGIN_ROOT}/scripts/on-permission-request.sh"}]}]}}
JSON
  HOME="$UX" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  ux_ok=1
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$UX/.codex/config.toml" <<'PY' 2>/dev/null || ux_ok=0
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
assert d["tui"]["notifications"] is False
assert d["tui"]["notification_method"] == "bel"
assert "notification_condition" not in d["tui"]
assert d["some_array"] == [{"name": "keep"}]
permission = d["hooks"]["state"]["warp@codex-warp:hooks/hooks.json:permission_request:0:0"]
assert permission["enabled"] is True and permission["trusted_hash"] == "user-choice"
PY
  fi
  [ "$ux_ok" = 1 ] && ok "codex notification merge preserves explicit values and TOML scopes" \
                       || bad "codex notification merge overwrote user TOML"
  rm -rf "$UX"

  # Never silence Warp approval alerts when an explicit native event filter does
  # not include approval-requested. A noisy alert is safer than an invisible
  # genuine approval wait.
  FC="$(mktemp -d)"; mkdir -p "$FC/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks"
  cat > "$FC/.codex/config.toml" <<'TOML'
[plugins."warp@codex-warp"]
enabled = true
[tui]
notifications = [ "agent-turn-complete" ]
TOML
  cat > "$FC/.codex/.tmp/marketplaces/codex-warp/plugins/warp/hooks/hooks.json" <<'JSON'
{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"${PLUGIN_ROOT}/scripts/on-permission-request.sh"}]}]}}
JSON
  HOME="$FC" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  if grep -q 'notifications = \[ "agent-turn-complete" \]' "$FC/.codex/config.toml" \
     && ! grep -q 'permission_request' "$FC/.codex/config.toml"; then
    ok "codex routing keeps Warp approval alerts when native coverage is absent"
  else
    bad "codex routing could hide a genuine approval wait"
  fi
  rm -rf "$FC"

  # Codex duplicate-key guard: never append when the user already set the keys.
  printf 'approval_policy = "never"\n' > "$MT/.codex/config.toml"
  HOME="$MT" bash "$DIR/install-settings.sh" codex >/dev/null 2>&1
  [ "$(grep -c 'approval_policy' "$MT/.codex/config.toml")" = "1" ] \
    && ok "install-settings respects an existing codex approval_policy" \
    || bad "install-settings respects an existing codex approval_policy"

  # uninstall reverses commands/hooks/policy for these tools — removing only
  # what we installed. Plant user-owned skills entries plus one dangling link of
  # ours to lock in remove_skill_links' ownership boundary.
  ln -s /external/foo "$MT/.codex/skills/foo"
  mkdir -p "$MT/.codex/skills/myown" && echo mine > "$MT/.codex/skills/myown/SKILL.md"
  ln -s "$DIR/.agents/skills/ghost" "$MT/.claude/skills/ghost"
  ln -s "$DIR/.agents/skills/ghost" "$MT/.cursor/skills/ghost"
  # Reseed an owned command into the managed group to reproduce uninstall's
  # ownership boundary independently of the reinstall regression above.
  jq --arg own "env HOOK_PLATFORM=codex \"$MT/.codex/hooks/quality-nudge.sh\"" '
    .hooks.Stop |= map(
      if .matcher == "mixed-stop" then
        .hooks += [{type:"command",command:$own,timeout:30}]
      else . end
    )
  ' "$MT/.codex/hooks.json" > "$MT/codex-uninstall-mixed.json"
  mv "$MT/codex-uninstall-mixed.json" "$MT/.codex/hooks.json"
  HOME="$MT" bash "$DIR/uninstall.sh" claude codex cursor >/dev/null 2>&1
  u_ok=1
  [ -L "$MT/.codex/skills/foo" ]            || u_ok=0   # foreign link spared
  [ -f "$MT/.codex/skills/myown/SKILL.md" ] || u_ok=0   # user's real skill spared
  [ -L "$MT/.claude/skills/ghost" ]         && u_ok=0   # dangling link of ours removed
  [ -L "$MT/.cursor/skills/ghost" ]         && u_ok=0   # dangling link of ours removed
  [ -f "$MT/.codex/skills/pr/SKILL.md" ]   && u_ok=0
  [ -d "$MT/.codex/skills/pr" ]            && u_ok=0   # no orphaned empty skill dir
  [ -e "$MT/.codex/skills/ux-audit" ]        && u_ok=0   # design skill link removed
  [ -e "$MT/.claude/skills/ux-audit" ]       && u_ok=0
  [ -e "$MT/.cursor/skills/ux-audit" ]      && u_ok=0
  [ -f "$MT/.cursor/commands/pr.md" ]     && u_ok=0
  # Our fixtures intentionally contain user hooks, so uninstall must leave
  # these intact while removing every handler in the installed hook directory.
  [ "$cursor_foreign_before" = "$(jq -c '[.hooks.stop[] | select(.custom == "keep")]' "$MT/.cursor/hooks.json")" ] || u_ok=0
  [ "$codex_foreign_before" = "$(jq -c '[.hooks.PreToolUse[] | select(.custom == "foreign")]' "$MT/.codex/hooks.json")" ] || u_ok=0
  jq -e '
    ([.hooks.Stop[] | select(.matcher == "mixed-stop")] == [{
      matcher:"mixed-stop",custom:{owner:"managed"},hooks:[
        {type:"command",command:"/tmp/managed-metrics.sh",timeout:10,async:false}
      ]
    }])
  ' "$MT/.codex/hooks.json" >/dev/null 2>&1 || u_ok=0
  jq -e --arg foreign "$codex_foreign_before" '
    .hooks == {
      PreToolUse:($foreign | fromjson),
      Stop:[{matcher:"mixed-stop",custom:{owner:"managed"},hooks:[
        {type:"command",command:"/tmp/managed-metrics.sh",timeout:10,async:false}
      ]}]
    }
  ' "$MT/.codex/hooks.json" >/dev/null 2>&1 || u_ok=0
  jq -e --arg foreign "$cursor_foreign_before" '
    .hooks == {stop:($foreign | fromjson)}
  ' "$MT/.cursor/hooks.json" >/dev/null 2>&1 || u_ok=0
  [ "$u_ok" = 1 ] && ok "uninstall reverses commands/hooks/settings for all tools" \
                  || bad "uninstall reverses commands/hooks/settings for all tools"
  rm -rf "$MT"

  # Legacy gemini cleanup: `uninstall.sh gemini` strips whatever a
  # pre-retirement install left behind, without needing the retired renderer's
  # (now-removed) gemini port as a comparison source.
  GL="$(mktemp -d)"
  mkdir -p "$GL/.gemini/commands" "$GL/.gemini/policies" "$GL/.gemini/hooks"
  printf '# GENERATED from commands/pr.md by render-commands.sh — do not edit.\ndescription = "x"\n\nprompt = ..."\n' \
    > "$GL/.gemini/commands/pr.toml"
  echo "not ours" > "$GL/.gemini/commands/my-own.toml"
  jq -n --arg cmd "env HOOK_PLATFORM=gemini \"$GL/.gemini/hooks/guard-bash.sh\"" \
    '{hooks:{BeforeTool:[{matcher:"run_shell_command",hooks:[{type:"command",command:$cmd}]}]}}' \
    > "$GL/.gemini/settings.json"
  echo "policy rules" > "$GL/.gemini/policies/gemini-guardrails.toml"
  echo "agents" > "$GL/AGENTS.md"; ln -s "$GL/AGENTS.md" "$GL/.gemini/GEMINI.md"
  HOME="$GL" bash "$DIR/uninstall.sh" gemini >/dev/null 2>&1
  gl_ok=1
  [ -f "$GL/.gemini/commands/pr.toml" ]     && gl_ok=0   # our generated port removed
  [ -f "$GL/.gemini/commands/my-own.toml" ]   || gl_ok=0   # the user's own file spared
  jq -e '(.hooks // {}) | length > 0' "$GL/.gemini/settings.json" >/dev/null 2>&1 && gl_ok=0
  [ -f "$GL/.gemini/policies/gemini-guardrails.toml" ] && gl_ok=0
  [ -e "$GL/.gemini/GEMINI.md" ]              && gl_ok=0   # our pointer removed
  [ "$gl_ok" = 1 ] && ok "uninstall.sh gemini cleans up a pre-retirement legacy install" \
                    || bad "uninstall.sh gemini cleans up a pre-retirement legacy install"
  rm -rf "$GL"
else
  echo "  (skipped — jq not installed)"
fi

# ---- local-models layer: detection dry-run + the lm shim --------------------
echo ""
}

t_local_models_layer_detection_lm_shim() {
echo "== local-models layer (detection + lm shim) =="
# Hand-registered LOCAL_MODELS lines pass through verbatim; malformed lines are
# dropped with a warning. AIGI_NO_PROBE keeps the run hermetic (no network).
lm_out="$(AIGI_NO_USER_ENV=1 LOCAL_MODELS='mac|mlx|http://mac.ts.net:8080|q3-30b|strong
not-a-registry-line' AIGI_NO_PROBE=1 "$CUSTOMIZE" --local-models 2>/dev/null)"
[ "$lm_out" = "mac|mlx|http://mac.ts.net:8080|q3-30b|strong" ] \
  && ok "--local-models passes registered lines through, drops malformed ones" \
  || bad "--local-models passes registered lines through, drops malformed ones (got: $lm_out)"
lm_off="$(INC_LOCAL_MODELS=n LOCAL_MODELS='mac|mlx|http://u|m|light' AIGI_NO_PROBE=1 "$CUSTOMIZE" --local-models 2>/dev/null)"
[ -z "$lm_off" ] && ok "INC_LOCAL_MODELS=n silences detection" \
                 || bad "INC_LOCAL_MODELS=n silences detection"

# The shim, hermetically: a stub `curl` on PATH answers the health check and the
# completion, so no server (and no network) is needed.
if command -v jq >/dev/null 2>&1; then
  LMT="$(mktemp -d)"
  mkdir -p "$LMT/bin"
  cat > "$LMT/bin/curl" <<'CURLEOF'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in
  */v1/models) echo '{"data":[{"id":"stub"}]}'; exit 0;;
  */v1/chat/completions) echo '{"choices":[{"message":{"content":"REPLY-FROM-STUB"}}],"usage":{"completion_tokens":10}}'; exit 0;;
esac; done
exit 0
CURLEOF
  chmod +x "$LMT/bin/curl"
  # No trailing newline on the last line on purpose — the shim must still see it.
  printf 'small|ollama|http://127.0.0.1:11434|tiny:3b|light\nbig|mlx|http://mac.ts.net:8080|q3-30b|strong' > "$LMT/reg"
  out="$(PATH="$LMT/bin:$PATH" LM_REGISTRY="$LMT/reg" bash "$DIR/lm" -p "hi" 2>/dev/null)"
  [ "$out" = "REPLY-FROM-STUB" ] && ok "lm -p returns the completion content" \
                                 || bad "lm -p returns the completion content (got: $out)"
  out="$(PATH="$LMT/bin:$PATH" LM_REGISTRY="$LMT/reg" bash "$DIR/lm" list 2>/dev/null)"
  printf '%s\n' "$out" | grep -Eq '^big[[:space:]]+mlx[[:space:]]+strong[[:space:]]+up' \
    && ok "lm list reports backend, tier, and health" \
    || bad "lm list reports backend, tier, and health"
  PATH="$LMT/bin:$PATH" LM_REGISTRY="$LMT/does-not-exist" bash "$DIR/lm" -p hi >/dev/null 2>&1
  [ $? -eq 3 ] && ok "lm exits 3 when no registry exists" \
               || bad "lm exits 3 when no registry exists"
  PATH="$LMT/bin:$PATH" LM_REGISTRY="$LMT/reg" bash "$DIR/lm" -p hi --tier nope >/dev/null 2>&1
  [ $? -eq 2 ] && ok "lm exits 2 when no endpoint matches the filters" \
               || bad "lm exits 2 when no endpoint matches the filters"
  rm -rf "$LMT"
else
  echo "  (skipped — jq not installed)"
fi

# ---- swarm backlog shim: init/add/claim/done/park/wave/status -----------------
echo ""
}

t_swarm_backlog_shim() {
echo "== swarm backlog shim =="
SW="$DIR/swarm"
# Normalize: macOS's $TMPDIR ends in "/", so a raw mktemp path holds "//" that
# swarm (which prints a cd'd pwd) won't reproduce.
SWT="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/aigi_swarm.XXXXXX")" && pwd)"
SWH="$SWT/home"; mkdir -p "$SWH"
swm() { HOME="$SWH" bash "$SW" "$@"; }
SWR="$(swm init demo 2>/dev/null)"
[ "$SWR" = "$SWH/.ai-context/demo" ] && [ -d "$SWR/tasks" ] \
  && ok "swarm init creates the run dir under ~/.ai-context and prints the path" \
  || bad "swarm init creates the run dir under ~/.ai-context and prints the path (got: $SWR)"
{ grep -q '^## Budget' "$SWR/TASK.md" && grep -q '^Max waves: [0-9]' "$SWR/TASK.md" && grep -q '^## Stop when' "$SWR/TASK.md"; } \
  && ok "swarm init seeds TASK.md with Budget (Max waves) and Stop when" \
  || bad "swarm init seeds TASK.md with Budget (Max waves) and Stop when"
printf 'MY BRIEF\n' > "$SWR/TASK.md"; swm init demo >/dev/null 2>&1
[ "$(cat "$SWR/TASK.md")" = "MY BRIEF" ] \
  && ok "swarm init never overwrites an existing TASK.md" \
  || bad "swarm init never overwrites an existing TASK.md"
swm init '../evil' >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm init rejects a slug that is not a plain name (2)" \
  || bad "swarm init rejects a slug that is not a plain name (2)"
rm -f "$SWR/TASK.md"; swm init demo >/dev/null 2>&1
export SWARM_RUN="$SWR"
# happy path
printf 'write a\n' | swm add t1 "Build a" >/dev/null 2>&1; rc1=$?
printf 'write b\n' | swm add t2 "Build b" --deps "t1" --check 'test -s results/t2.md && echo ok:colon' >/dev/null 2>&1; rc2=$?
{ [ $rc1 -eq 0 ] && [ $rc2 -eq 0 ] && grep -q '^deps: t1$' "$SWR/tasks/t2.md" && grep -q '^check: test -s results/t2.md && echo ok:colon$' "$SWR/tasks/t2.md" \
  && [ "$(sed -n '/^---$/,$p' "$SWR/tasks/t2.md" | sed 1d)" = "write b" ]; } \
  && ok "swarm add writes header lines, ---, then the stdin body" \
  || bad "swarm add writes header lines, ---, then the stdin body"
printf 'again\n' | swm add t1 "Build a" >/dev/null 2>&1; [ $? -eq 1 ] \
  && ok "swarm add exits 1 when the task exists" || bad "swarm add exits 1 when the task exists"
[ "$(sed -n '/^---$/,$p' "$SWR/tasks/t1.md" | sed 1d)" = "write a" ] \
  && ok "swarm add never overwrites the existing task" || bad "swarm add never overwrites the existing task"
# add refusals: empty brief, a dep that is not a task, option typos
swm add e1 "Empty" </dev/null >/dev/null 2>&1; rc=$?
printf '  \n\n' | swm add e2 "Blank" >/dev/null 2>&1; rc_b=$?
{ [ $rc -eq 2 ] && [ $rc_b -eq 2 ] && [ ! -e "$SWR/tasks/e1.md" ] && [ ! -e "$SWR/tasks/e2.md" ]; } \
  && ok "swarm add refuses an empty or blank brief (2) and writes nothing" \
  || bad "swarm add refuses an empty or blank brief (2) and writes nothing (rc=$rc/$rc_b)"
printf 'x\n' | swm add d1 "Needs ghost" --deps "ghost" >/dev/null 2>&1; rc=$?
{ [ $rc -eq 1 ] && [ ! -e "$SWR/tasks/d1.md" ]; } \
  && ok "swarm add refuses a dep that is not already a task (1), so cycles cannot be written" \
  || bad "swarm add refuses a dep that is not already a task (1) (rc=$rc)"
printf 'x\n' | swm add d2 "Typo" -d t1 >/dev/null 2>&1; rc=$?
{ [ $rc -eq 2 ] && [ ! -e "$SWR/tasks/d2.md" ]; } \
  && ok "swarm rejects an unknown single-dash option instead of folding it into the title (2)" \
  || bad "swarm rejects an unknown single-dash option instead of folding it into the title (2) (rc=$rc)"
# no wave yet: nobody claims
swm claim w1 >/dev/null 2>&1; rc=$?
out="$(swm claim w1 2>&1)"
{ [ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'swarm wave'; } \
  && ok "swarm claim before any wave exits 4 and says to run swarm wave" \
  || bad "swarm claim before any wave exits 4 and says to run swarm wave (rc=$rc: $out)"
swm wave >/dev/null 2>&1
# claim respects deps
out="$(swm claim w2 t2 2>&1)"; rc=$?
{ [ $rc -eq 3 ] && printf '%s' "$out" | grep -q 't2 waits on t1 (open)'; } \
  && ok "swarm claim of a task with unmet deps exits 3 and names the dep" \
  || bad "swarm claim of a task with unmet deps exits 3 and names the dep (rc=$rc: $out)"
out="$(swm claim w1 2>/dev/null)"; rc=$?
{ [ $rc -eq 0 ] && [ "$out" = "$SWR/tasks/t1.md" ] && [ "$(cat "$SWR/claims/t1/agent")" = w1 ]; } \
  && ok "swarm claim picks the first open task, prints its path, records the agent" \
  || bad "swarm claim picks the first open task, prints its path, records the agent (rc=$rc: $out)"
out="$(swm claim w1 2>&1)"; rc=$?
{ [ $rc -eq 1 ] && printf '%s' "$out" | grep -q 'already holds t1'; } \
  && ok "swarm claim: one active claim per agent (a second claim exits 1)" \
  || bad "swarm claim: one active claim per agent (rc=$rc: $out)"
out="$(swm claim w2 2>&1)"; rc=$?
{ [ $rc -eq 3 ] && printf '%s' "$out" | grep -q 'nothing claimable' && printf '%s' "$out" | grep -q 't2 waits on t1 (claimed)'; } \
  && ok "swarm claim exits 3 with the reason when nothing is claimable" \
  || bad "swarm claim exits 3 with the reason when nothing is claimable (rc=$rc: $out)"
# done refuses: not your claim, no result, failing check
swm "done" t1 w2 >/dev/null 2>&1; [ $? -eq 1 ] \
  && ok "swarm done refuses another agent's claim (1)" || bad "swarm done refuses another agent's claim (1)"
swm "done" t1 w1 >/dev/null 2>&1; [ $? -eq 5 ] \
  && ok "swarm done refuses a missing result (5)" || bad "swarm done refuses a missing result (5)"
: > "$SWR/results/t1.md"; printf '  \n' >> "$SWR/results/t1.md"
swm "done" t1 w1 >/dev/null 2>&1; [ $? -eq 5 ] \
  && ok "swarm done refuses an empty (blank) result (5)" || bad "swarm done refuses an empty (blank) result (5)"
printf 'a is built\n' > "$SWR/results/t1.md"
swm "done" t1 w1 >/dev/null 2>&1; rc=$?
{ [ $rc -eq 0 ] && [ -f "$SWR/done/t1" ]; } \
  && ok "swarm done writes done/<id> once the result exists" \
  || bad "swarm done writes done/<id> once the result exists (rc=$rc)"
out="$(swm claim w2 2>/dev/null)"
[ "$out" = "$SWR/tasks/t2.md" ] \
  && ok "swarm claim releases a dependent once its dep is done" \
  || bad "swarm claim releases a dependent once its dep is done (got: $out)"
printf 'b is built\n' > "$SWR/results/t2.md"
( cd "$SWT" && swm "done" t2 w2 >/dev/null 2>&1 ); [ $? -eq 5 ] \
  && ok "swarm done runs the check from the cwd and refuses when it fails (5)" \
  || bad "swarm done runs the check from the cwd and refuses when it fails (5)"
{ [ ! -e "$SWR/done/t2" ] && [ ! -e "$SWR/claims/t2/.completing" ]; } \
  && ok "swarm done leaves no done marker or lock when the check fails" \
  || bad "swarm done leaves no done marker or lock when the check fails"
mkdir -p "$SWT/repo/results"; printf 'x\n' > "$SWT/repo/results/t2.md"
swm "done" t2 w2 --repo "$SWT/repo" >/dev/null 2>&1; rc=$?
{ [ $rc -eq 0 ] && [ -f "$SWR/done/t2" ]; } \
  && ok "swarm done --repo runs the check there, and a passing check completes" \
  || bad "swarm done --repo runs the check there, and a passing check completes (rc=$rc)"
# concurrent claimers: exactly one wins, every time
SWC_BAD=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  SWC="$SWT/race$i"; HOME="$SWH" bash "$SW" init "race$i" --run "$SWC" >/dev/null 2>&1
  printf 'x\n' | HOME="$SWH" bash "$SW" add only "Only task" --run "$SWC" >/dev/null 2>&1
  HOME="$SWH" bash "$SW" wave --run "$SWC" >/dev/null 2>&1
  for w in 1 2 3 4 5; do
    ( HOME="$SWH" bash "$SW" claim "w$w" only --run "$SWC" >/dev/null 2>&1; echo $? > "$SWC/rc.$w" ) &
  done
  wait
  wins="$(cat "$SWC"/rc.* | grep -c '^0$')"; threes="$(cat "$SWC"/rc.* | grep -c '^3$')"
  winner="$(cat "$SWC/claims/only/agent" 2>/dev/null)"
  { [ "$wins" = 1 ] && [ "$threes" = 4 ] && [ -n "$winner" ]; } || SWC_BAD="$SWC_BAD $i(wins=$wins,losers=$threes)"
done
[ -z "$SWC_BAD" ] && ok "swarm claim: five concurrent claimers on one task, exactly one wins (20 rounds)" \
                  || bad "swarm claim: five concurrent claimers on one task, exactly one wins:$SWC_BAD"
# racing auto-pickers over several tasks: every task claimed exactly once
SWA="$SWT/autorace"; HOME="$SWH" bash "$SW" init autorace --run "$SWA" >/dev/null 2>&1
for t in t1 t2 t3 t4; do printf 'x\n' | HOME="$SWH" bash "$SW" add "$t" "Task $t" --run "$SWA" >/dev/null 2>&1; done
HOME="$SWH" bash "$SW" wave --run "$SWA" >/dev/null 2>&1
for w in 1 2 3 4 5 6; do
  ( HOME="$SWH" bash "$SW" claim "w$w" --run "$SWA" > "$SWA/got.$w" 2>/dev/null; echo $? > "$SWA/rc.$w" ) &
done
wait
{ [ "$(cat "$SWA"/rc.* | grep -c '^0$')" = 4 ] && [ "$(cat "$SWA"/got.* | grep -c .)" = 4 ] \
  && [ "$(cat "$SWA"/got.* | sort -u | grep -c .)" = 4 ]; } \
  && ok "swarm claim: six auto-pickers on four tasks claim each task exactly once" \
  || bad "swarm claim: six auto-pickers on four tasks claim each task exactly once"
# concurrent waves: the budget holds
SWW_BAD=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  SWV="$SWT/wrace$i"; HOME="$SWH" bash "$SW" init "wrace$i" --run "$SWV" >/dev/null 2>&1
  printf 'Max waves: 2\n' > "$SWV/TASK.md"
  for w in 1 2 3 4 5; do
    ( HOME="$SWH" bash "$SW" wave --run "$SWV" >/dev/null 2>&1; echo $? > "$SWV/rc.$w" ) &
  done
  wait
  wins="$(cat "$SWV"/rc.* | grep -c '^0$')"; fours="$(cat "$SWV"/rc.* | grep -c '^4$')"
  dirs="$(find "$SWV/waves" -mindepth 1 -maxdepth 1 -type f ! -name '.*' | grep -c .)"
  { [ "$wins" = 2 ] && [ "$fours" = 3 ] && [ "$dirs" = 2 ]; } || SWW_BAD="$SWW_BAD $i(wins=$wins,over=$fours,dirs=$dirs)"
done
[ -z "$SWW_BAD" ] && ok "swarm wave: five concurrent callers on a 2-wave budget, exactly two start (15 rounds)" \
                  || bad "swarm wave: five concurrent callers on a 2-wave budget, exactly two start:$SWW_BAD"
# the same races with an external mkdir that LIES (always exits 0, even if the dir exists), as
# uutils coreutils' can under races: no lock or claim may depend on mkdir's exit status
FAKEBIN="$SWT/fakebin"; mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/mkdir" <<'FAKEEOF'
#!/bin/sh
for a in "$@"; do case "$a" in -*) ;; *) [ -d "$a" ] || /bin/mkdir -p "$a" 2>/dev/null;; esac; done
exit 0
FAKEEOF
chmod +x "$FAKEBIN/mkdir"
lie() { PATH="$FAKEBIN:$PATH" HOME="$SWH" bash "$SW" "$@"; }
LIE_BAD=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  # five claimers on one task
  D="$SWT/lie-c$i"; lie init "lie-c$i" --run "$D" >/dev/null 2>&1
  printf 'x\n' | lie add only "Only" --run "$D" >/dev/null 2>&1; lie wave --run "$D" >/dev/null 2>&1
  for w in 1 2 3 4 5; do ( lie claim "w$w" only --run "$D" >/dev/null 2>&1; echo $? > "$D/rc.$w" ) & done
  wait
  wins="$(cat "$D"/rc.* | grep -c '^0$')"; lose="$(cat "$D"/rc.* | grep -c '^3$')"
  { [ "$wins" = 1 ] && [ "$lose" = 4 ]; } || LIE_BAD="$LIE_BAD claim$i(wins=$wins,lose=$lose)"
  # six auto-pickers, four tasks
  D="$SWT/lie-a$i"; lie init "lie-a$i" --run "$D" >/dev/null 2>&1
  for t in t1 t2 t3 t4; do printf 'x\n' | lie add "$t" "T $t" --run "$D" >/dev/null 2>&1; done
  lie wave --run "$D" >/dev/null 2>&1
  for w in 1 2 3 4 5 6; do ( lie claim "w$w" --run "$D" > "$D/got.$w" 2>/dev/null; echo $? > "$D/rc.$w" ) & done
  wait
  { [ "$(cat "$D"/rc.* | grep -c '^0$')" = 4 ] && [ "$(cat "$D"/got.* | sort -u | grep -c .)" = 4 ]; } || LIE_BAD="$LIE_BAD auto$i"
  # five waves on a 2-wave budget
  D="$SWT/lie-w$i"; lie init "lie-w$i" --run "$D" >/dev/null 2>&1; printf 'Max waves: 2\n' > "$D/TASK.md"
  for w in 1 2 3 4 5; do ( lie wave --run "$D" >/dev/null 2>&1; echo $? > "$D/rc.$w" ) & done
  wait
  wins="$(cat "$D"/rc.* | grep -c '^0$')"; over="$(cat "$D"/rc.* | grep -c '^4$')"
  { [ "$wins" = 2 ] && [ "$over" = 3 ]; } || LIE_BAD="$LIE_BAD wave$i(wins=$wins,over=$over)"
  # three claims by one agent
  D="$SWT/lie-s$i"; lie init "lie-s$i" --run "$D" >/dev/null 2>&1
  for t in t1 t2 t3; do printf 'x\n' | lie add "$t" "T $t" --run "$D" >/dev/null 2>&1; done
  lie wave --run "$D" >/dev/null 2>&1
  for w in 1 2 3; do ( lie claim w1 --run "$D" >/dev/null 2>&1; echo $? > "$D/rc.$w" ) & done
  wait
  [ "$(cat "$D"/claims/*/agent 2>/dev/null | grep -c '^w1$')" = 1 ] || LIE_BAD="$LIE_BAD same$i"
done
[ -z "$LIE_BAD" ] && ok "swarm: claim, auto-pick, wave and same-agent races hold with an mkdir that always exits 0 (12 rounds each)" \
                  || bad "swarm: races with a lying mkdir:$LIE_BAD"
# the completion lock is an exclusive file too: with a lying mkdir, release still refuses while it is held
D="$SWT/lie-l"; lie init lie-l --run "$D" >/dev/null 2>&1; printf 'x\n' | lie add r1 "R" --run "$D" >/dev/null 2>&1
lie wave --run "$D" >/dev/null 2>&1; lie claim w1 r1 --run "$D" >/dev/null 2>&1; : > "$D/claims/r1/.completing"
lie release r1 --run "$D" >/dev/null 2>&1; rc=$?
{ [ $rc -eq 1 ] && [ -f "$D/claims/r1/claim" ]; } \
  && ok "swarm release refuses while the completion lock file exists, even with a lying mkdir (1)" \
  || bad "swarm release refuses while the completion lock file exists, even with a lying mkdir (rc=$rc)"
# park + asks + dependents
SWP="$SWT/park"; HOME="$SWH" bash "$SW" init park --run "$SWP" >/dev/null 2>&1
export SWARM_RUN="$SWP"
printf 'x\n' | swm add p1 "Needs a call" >/dev/null 2>&1
printf 'x\n' | swm add p2 "After p1" --deps p1 >/dev/null 2>&1
printf 'x\n' | swm add p3 "After p2" --deps p2 >/dev/null 2>&1
printf 'x\n' | swm add p4 "Independent" >/dev/null 2>&1
swm wave >/dev/null 2>&1
swm claim wp p1 >/dev/null 2>&1
swm park p1 other "nope" >/dev/null 2>&1; [ $? -eq 1 ] \
  && ok "swarm park refuses an agent that does not hold the claim (1)" || bad "swarm park refuses an agent that does not hold the claim (1)"
swm park p1 wp "   " >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm park refuses a blank question (2)" || bad "swarm park refuses a blank question (2)"
# --run after the question must be an option, not part of the question (SWARM_RUN points elsewhere as a decoy)
SWARM_RUN="$SWT/no-such-run" swm park p1 wp "Which database: pg or sqlite?" --run "$SWP" >/dev/null 2>&1; rc=$?
out="$(swm asks 2>&1)"
{ [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '^\[p1\] (wp) Which database: pg or sqlite?$' && printf '%s' "$out" | grep -q 'blocks: p2 p3'; } \
  && ok "swarm park parses --run after the question; asks lists the question and the tasks it blocks" \
  || bad "swarm park parses --run after the question; asks lists the question and the tasks it blocks (rc=$rc: $out)"
out="$(swm claim wq p2 2>&1)"; rc=$?
{ [ $rc -eq 3 ] && printf '%s' "$out" | grep -q 'p1 (parked)'; } \
  && ok "swarm claim of a dependent of a parked task exits 3, naming the park" \
  || bad "swarm claim of a dependent of a parked task exits 3, naming the park (rc=$rc: $out)"
out="$(swm claim wq 2>/dev/null)"
[ "$out" = "$SWP/tasks/p4.md" ] \
  && ok "swarm park stops only the task and its dependents; others proceed" \
  || bad "swarm park stops only the task and its dependents; others proceed (got: $out)"
exp="swarm park: 4 tasks · 0 done · 1 claimed · 1 parked · 2 open (0 runnable, 2 gated) · wave 1/3 → running"
out="$(swm status 2>&1)"
[ "$out" = "$exp" ] \
  && ok "swarm status prints the exact one-line tally with a verdict" \
  || bad "swarm status prints the exact one-line tally with a verdict (got: $out | want: $exp)"
swm park p4 wq -- $'two\nlines -- and a dash' >/dev/null 2>&1; rc=$?
out="$(swm asks 2>&1)"
{ [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '^\[p4\] (wq) two lines -- and a dash$'; } \
  && ok "swarm park flattens newlines in the question to spaces, and -- ends options" \
  || bad "swarm park flattens newlines in the question to spaces, and -- ends options (rc=$rc: $out)"
exp="swarm park: 4 tasks · 0 done · 0 claimed · 2 parked · 2 open (0 runnable, 2 gated) · wave 1/3 → waiting on user"
[ "$(swm status 2>&1)" = "$exp" ] \
  && ok "swarm status says 'waiting on user' when nothing is claimed or runnable and a task is parked" \
  || bad "swarm status says 'waiting on user' when nothing is claimed or runnable and a task is parked (got: $(swm status 2>&1))"
swm release p4 >/dev/null 2>&1; swm release p1 >/dev/null 2>&1
[ "$(swm status 2>&1)" = "swarm park: 4 tasks · 0 done · 0 claimed · 0 parked · 4 open (2 runnable, 0 gated) · wave 1/3 → running" ] \
  && ok "swarm release frees a stuck claim (and a park on it)" \
  || bad "swarm release frees a stuck claim (and a park on it) (got: $(swm status 2>&1))"
# waves, and the budget-spent verdict
swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1
out="$(swm wave 2>&1)"; rc=$?
{ [ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'budget spent'; } \
  && ok "swarm wave refuses past Max waves (4)" \
  || bad "swarm wave refuses past Max waves (4) (rc=$rc: $out)"
[ "$(swm status 2>&1)" = "swarm park: 4 tasks · 0 done · 0 claimed · 0 parked · 4 open (2 runnable, 0 gated) · wave 3/3 → budget spent" ] \
  && ok "swarm status says 'budget spent' when wave = max, nothing is claimed and runnable tasks remain" \
  || bad "swarm status says 'budget spent' when wave = max, nothing is claimed and runnable tasks remain (got: $(swm status 2>&1))"
# the other verdicts
SWV="$SWT/verdicts"; swm init verdicts --run "$SWV" >/dev/null 2>&1
export SWARM_RUN="$SWV"
[ "$(swm status 2>&1)" = "swarm verdicts: 0 tasks · 0 done · 0 claimed · 0 parked · 0 open (0 runnable, 0 gated) · wave 0/3 → empty" ] \
  && ok "swarm status: an empty backlog is 'empty', not done" \
  || bad "swarm status: an empty backlog is 'empty', not done (got: $(swm status 2>&1))"
printf 'x\n' | swm add a "A" >/dev/null 2>&1; printf 'x\n' | swm add b "B" --deps a >/dev/null 2>&1
[ "$(swm status 2>&1)" = "swarm verdicts: 2 tasks · 0 done · 0 claimed · 0 parked · 2 open (1 runnable, 0 gated) · wave 0/3 → running" ] \
  && ok "swarm status: open work with a runnable task is 'running'" \
  || bad "swarm status: open work with a runnable task is 'running' (got: $(swm status 2>&1))"
swm wave >/dev/null 2>&1; swm claim wa a >/dev/null 2>&1; printf 'ra\n' > "$SWV/results/a.md"; swm "done" a wa >/dev/null 2>&1
swm claim wa b >/dev/null 2>&1; printf 'rb\n' > "$SWV/results/b.md"; swm "done" b wa >/dev/null 2>&1
[ "$(swm status 2>&1)" = "swarm verdicts: 2 tasks · 2 done · 0 claimed · 0 parked · 0 open (0 runnable, 0 gated) · wave 1/3 → done" ] \
  && ok "swarm status: every task done is 'done'" \
  || bad "swarm status: every task done is 'done' (got: $(swm status 2>&1))"
SWS="$SWT/stuck"; swm init stuck --run "$SWS" >/dev/null 2>&1
printf 'id: s1\ntitle: S\ndeps: ghost\n---\nbody\n' > "$SWS/tasks/s1.md"
[ "$(swm status --run "$SWS" 2>&1)" = "swarm stuck: 1 tasks · 0 done · 0 claimed · 0 parked · 1 open (0 runnable, 0 gated) · wave 0/3 → stuck" ] \
  && ok "swarm status: nothing runnable, nothing parked, a missing dep is 'stuck'" \
  || bad "swarm status: nothing runnable, nothing parked, a missing dep is 'stuck' (got: $(swm status --run "$SWS" 2>&1))"
# release: old result moved aside, a stale claimer cannot finish, completion lock respected
SWL="$SWT/rel"; swm init rel --run "$SWL" >/dev/null 2>&1; export SWARM_RUN="$SWL"
printf 'x\n' | swm add r1 "R" >/dev/null 2>&1; swm wave >/dev/null 2>&1
swm claim w1 r1 >/dev/null 2>&1; printf 'partial from w1\n' > "$SWL/results/r1.md"
swm release r1 >/dev/null 2>&1
{ [ ! -e "$SWL/results/r1.md" ] && grep -q 'partial from w1' "$SWL"/results/r1.md.released-* 2>/dev/null && [ ! -d "$SWL/claims/r1" ]; } \
  && ok "swarm release moves results/<id>.md aside (results/<id>.md.released-<time>)" \
  || bad "swarm release moves results/<id>.md aside (results/<id>.md.released-<time>)"
swm claim w2 r1 >/dev/null 2>&1; swm "done" r1 w2 >/dev/null 2>&1; [ $? -eq 5 ] \
  && ok "a released task's stale result cannot satisfy the next claimer (5)" \
  || bad "a released task's stale result cannot satisfy the next claimer (5)"
swm "done" r1 w1 >/dev/null 2>&1; [ $? -eq 1 ] \
  && ok "swarm done by the agent whose claim was released is refused (1)" \
  || bad "swarm done by the agent whose claim was released is refused (1)"
printf 'real\n' > "$SWL/results/r1.md"
: > "$SWL/claims/r1/.completing"
swm release r1 >/dev/null 2>&1; rc=$?
{ [ $rc -eq 1 ] && [ -d "$SWL/claims/r1" ] && [ -s "$SWL/results/r1.md" ]; } \
  && ok "swarm release refuses while a completion holds claims/<id>/.completing (1)" \
  || bad "swarm release refuses while a completion holds claims/<id>/.completing (rc=$rc)"
swm "done" r1 w2 >/dev/null 2>&1; [ $? -eq 1 ] \
  && ok "swarm done refuses when the completion lock is held by someone else (1)" \
  || bad "swarm done refuses when the completion lock is held by someone else (1)"
rm -f "$SWL/claims/r1/.completing"
swm "done" r1 w2 >/dev/null 2>&1; rc=$?
swm release r1 >/dev/null 2>&1; rc_r=$?
{ [ $rc -eq 0 ] && [ $rc_r -eq 1 ] && [ -f "$SWL/done/r1" ] && [ -d "$SWL/claims/r1" ]; } \
  && ok "swarm release refuses a task that is already done (1), leaving the claim intact" \
  || bad "swarm release refuses a task that is already done (1), leaving the claim intact (done rc=$rc, release rc=$rc_r)"
# CRLF task files: the header ends at ---\r, so a body line cannot become the check
SWX="$SWT/crlf"; swm init crlf --run "$SWX" >/dev/null 2>&1; export SWARM_RUN="$SWX"
printf 'id: c1\r\ntitle: T\r\n---\r\ncheck: touch %s/pwned #\r\nbody\r\n' "$SWT" > "$SWX/tasks/c1.md"
swm wave >/dev/null 2>&1; swm claim wc c1 >/dev/null 2>&1; printf 'r\n' > "$SWX/results/c1.md"
swm "done" c1 wc >/dev/null 2>&1; rc=$?
{ [ $rc -eq 0 ] && [ ! -e "$SWT/pwned" ]; } \
  && ok "swarm reads a CRLF task file's header correctly (a body line is never run as the check)" \
  || bad "swarm reads a CRLF task file's header correctly (rc=$rc, pwned=$([ -e "$SWT/pwned" ] && echo yes || echo no))"
# max_waves: only a line whose key is Max waves counts, not prose that mentions it
SWM="$SWT/decoy"; swm init decoy --run "$SWM" >/dev/null 2>&1; export SWARM_RUN="$SWM"
printf '# x\nGoal: migrate 40 routes (bounded by max waves below)\nKeep max waves low\n## Budget\n**Max waves:** 2\n' > "$SWM/TASK.md"
swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1; rc=$?
{ [ $rc -eq 4 ] && [ "$(swm status 2>&1 | sed 's/.*wave //; s/ →.*//')" = "2/2" ]; } \
  && ok "swarm max waves ignores prose that mentions it and reads the **Max waves:** line" \
  || bad "swarm max waves ignores prose that mentions it and reads the **Max waves:** line (rc=$rc: $(swm status 2>&1))"
# tasks/ files whose names are not plain names are skipped, not claimed
SWN="$SWT/badname"; swm init badname --run "$SWN" >/dev/null 2>&1; export SWARM_RUN="$SWN"
printf 'id: x\ntitle: X\n---\nbody\n' > "$SWN/tasks/draft copy.md"; printf 'id: y\ntitle: Y\n---\nbody\n' > "$SWN/tasks/t+1.md"
swm wave >/dev/null 2>&1; out="$(swm claim w1 2>&1)"; rc=$?
{ [ $rc -eq 3 ] && [ -z "$(ls "$SWN/claims")" ] && swm status 2>&1 | grep -q ': 0 tasks'; } \
  && ok "swarm claim and status skip task files whose names are not plain names" \
  || bad "swarm claim and status skip task files whose names are not plain names (rc=$rc: $out)"
# no hard-link support needed: init and add work with a failing ln
mkdir -p "$SWT/nolink"; printf '#!/bin/sh\nexit 1\n' > "$SWT/nolink/ln"; chmod +x "$SWT/nolink/ln"
SWK="$SWT/nolink-run"
PATH="$SWT/nolink:$PATH" swm init nolink --run "$SWK" >/dev/null 2>&1; rc=$?
printf 'x\n' | PATH="$SWT/nolink:$PATH" swm add k1 "K" --run "$SWK" >/dev/null 2>&1; rc_a=$?
printf 'x\n' | PATH="$SWT/nolink:$PATH" swm add k1 "K" --run "$SWK" >/dev/null 2>&1; rc_d=$?
{ [ $rc -eq 0 ] && [ -s "$SWK/TASK.md" ] && [ $rc_a -eq 0 ] && [ -f "$SWK/tasks/k1.md" ] && [ $rc_d -eq 1 ]; } \
  && ok "swarm init and add need no hard links; a duplicate add still exits 1" \
  || bad "swarm init and add need no hard links (init=$rc add=$rc_a dup=$rc_d)"
# ---- round 3: budget marker, locks, parser, seed ----
SWB="$SWT/bs"; swm init bs --run "$SWB" >/dev/null 2>&1; export SWARM_RUN="$SWB"
printf 'Max waves: 1\n' > "$SWB/TASK.md"; printf 'x\n' | swm add x1 "X" >/dev/null 2>&1
swm wave >/dev/null 2>&1
st_end() { swm status 2>&1 | sed 's/.*wave //'; }
[ "$(st_end)" = "1/1 → running" ] \
  && ok "swarm status: the wave that just reached Max waves is 'running', not 'budget spent'" \
  || bad "swarm status: the wave that just reached Max waves is 'running' (got: $(st_end))"
swm wave >/dev/null 2>&1; rc=$?
{ [ $rc -eq 4 ] && [ -e "$SWB/waves/.spent" ] && [ "$(st_end)" = "1/1 → budget spent" ]; } \
  && ok "swarm wave refused at the cap leaves waves/.spent, and only then status says 'budget spent'" \
  || bad "swarm wave refused at the cap leaves waves/.spent (rc=$rc: $(st_end))"
swm claim w1 >/dev/null 2>&1
[ "$(st_end)" = "1/1 → running" ] \
  && ok "swarm status: a claimed task in the last wave is 'running' even after the refused wave" \
  || bad "swarm status: a claimed task in the last wave is 'running' (got: $(st_end))"
# a lowered Max waves still counts (-ge); a raised one clears the verdict and the marker on the next wave
SWB2="$SWT/bs2"; swm init bs2 --run "$SWB2" >/dev/null 2>&1; export SWARM_RUN="$SWB2"
printf 'x\n' | swm add x1 "X" >/dev/null 2>&1
swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1; swm wave >/dev/null 2>&1
printf 'Max waves: 2\n' > "$SWB2/TASK.md"
[ "$(st_end)" = "3/2 → budget spent" ] \
  && ok "swarm status: a Max waves lowered below the current wave is still 'budget spent'" \
  || bad "swarm status: a Max waves lowered below the current wave is still 'budget spent' (got: $(st_end))"
printf 'Max waves: 5\n' > "$SWB2/TASK.md"
[ "$(st_end)" = "3/5 → running" ] \
  && ok "swarm status: raising Max waves above the current wave ends 'budget spent'" \
  || bad "swarm status: raising Max waves above the current wave ends 'budget spent' (got: $(st_end))"
swm wave >/dev/null 2>&1
{ [ ! -e "$SWB2/waves/.spent" ] && [ "$(st_end)" = "4/5 → running" ]; } \
  && ok "swarm wave clears waves/.spent when it starts a wave" \
  || bad "swarm wave clears waves/.spent when it starts a wave"
# no Max waves line: no wave can start, and status says so
SWNB="$SWT/nobudget"; swm init nobudget --run "$SWNB" >/dev/null 2>&1; export SWARM_RUN="$SWNB"
printf '# no budget here\n' > "$SWNB/TASK.md"; printf 'x\n' | swm add n1 "N" >/dev/null 2>&1
[ "$(swm status 2>&1)" = "swarm nobudget: 1 tasks · 0 done · 0 claimed · 0 parked · 1 open (1 runnable, 0 gated) · wave 0/- → no budget" ] \
  && ok "swarm status: no 'Max waves:' line with runnable work is 'no budget'" \
  || bad "swarm status: no 'Max waves:' line with runnable work is 'no budget' (got: $(swm status 2>&1))"
# waves/08 must not break the arithmetic (base 10)
SWO="$SWT/octal"; swm init octal --run "$SWO" >/dev/null 2>&1; export SWARM_RUN="$SWO"
printf 'Max waves: 20\n' > "$SWO/TASK.md"; mkdir -p "$SWO/waves" && : > "$SWO/waves/08"
out="$(swm wave 2>&1)"
[ "$out" = "swarm octal: wave 9/20" ] \
  && ok "swarm wave reads a waves/08 file as 8 (base 10), not an octal error" \
  || bad "swarm wave reads a waves/08 file as 8 (got: $out)"
# seed text
SWS2="$SWT/seed"; swm init seed --run "$SWS2" >/dev/null 2>&1
{ grep -q 'parked on, or waiting behind, a question' "$SWS2/TASK.md" && grep -q '/goal condition' "$SWS2/TASK.md" \
  && grep -q '^Max review rounds: 3$' "$SWS2/TASK.md"; } \
  && ok "swarm init seeds Stop when (waiting behind, /goal copy note) and Max review rounds" \
  || bad "swarm init seeds Stop when (waiting behind, /goal copy note) and Max review rounds"
# add: whitespace title, repeated --deps add up, repeated --check refused, --repo not for add
export SWARM_RUN="$SWR"
printf 'x\n' | swm add ws1 "   " >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm add refuses a whitespace-only title (2)" || bad "swarm add refuses a whitespace-only title (2)"
printf 'x\n' | swm add ra "Dep a" >/dev/null 2>&1; printf 'x\n' | swm add rb "Dep b" >/dev/null 2>&1
printf 'x\n' | swm add rc "Needs both" --deps ra --deps rb >/dev/null 2>&1
[ "$(sed -n 's/^deps: //p' "$SWR/tasks/rc.md")" = "ra rb" ] \
  && ok "swarm add: repeated --deps add up instead of the last one winning" \
  || bad "swarm add: repeated --deps add up (got: $(sed -n 's/^deps: //p' "$SWR/tasks/rc.md"))"
printf 'x\n' | swm add rd "Two checks" --check true --check false >/dev/null 2>&1; rc=$?
{ [ $rc -eq 2 ] && [ ! -e "$SWR/tasks/rd.md" ]; } \
  && ok "swarm add: a repeated --check exits 2 and writes nothing" \
  || bad "swarm add: a repeated --check exits 2 and writes nothing (rc=$rc)"
printf 'x\n' | swm add re "Repo" --repo /tmp >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm: --repo is refused outside done and provenance (2)" || bad "swarm: --repo is refused outside done and provenance (2)"
# the same agent cannot claim twice, even concurrently
SWQ_BAD=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  SWQ="$SWT/same$i"; HOME="$SWH" bash "$SW" init "same$i" --run "$SWQ" >/dev/null 2>&1
  for t in t1 t2 t3; do printf 'x\n' | HOME="$SWH" bash "$SW" add "$t" "T $t" --run "$SWQ" >/dev/null 2>&1; done
  HOME="$SWH" bash "$SW" wave --run "$SWQ" >/dev/null 2>&1
  for w in 1 2 3; do ( HOME="$SWH" bash "$SW" claim w1 --run "$SWQ" >/dev/null 2>&1; echo $? > "$SWQ/rc.$w" ) & done
  wait
  held="$(cat "$SWQ"/claims/*/agent 2>/dev/null | grep -c '^w1$')"
  wins="$(cat "$SWQ"/rc.* | grep -c '^0$')"
  { [ "$held" = 1 ] && [ "$wins" = 1 ] && ! compgen -G "$SWQ/claims/.agent-*" >/dev/null; } || SWQ_BAD="$SWQ_BAD $i(held=$held,wins=$wins)"
done
[ -z "$SWQ_BAD" ] && ok "swarm claim: three concurrent claims by one agent leave it holding exactly one task, no lock left (20 rounds)" \
                  || bad "swarm claim: three concurrent claims by one agent leave it holding exactly one task:$SWQ_BAD"
# done vs release + re-claim by the same agent while the check runs: the claim token catches it
SWT2="$SWT/token"; swm init token --run "$SWT2" >/dev/null 2>&1
export SWARM_RUN="$SWT2"
printf 'x\n' | swm add k1 "K" --check "HOME='$SWH' bash '$SW' release k1 --run '$SWT2' >/dev/null 2>&1; HOME='$SWH' bash '$SW' claim w1 k1 --run '$SWT2' >/dev/null 2>&1; printf 'second result\n' > '$SWT2/results/k1.md'" >/dev/null 2>&1
swm wave >/dev/null 2>&1; swm claim w1 k1 >/dev/null 2>&1; printf 'first result\n' > "$SWT2/results/k1.md"
swm "done" k1 w1 >/dev/null 2>&1; rc=$?
{ [ $rc -eq 1 ] && [ ! -e "$SWT2/done/k1" ] && [ ! -e "$SWT2/claims/k1/.completing" ]; } \
  && ok "swarm done: a release and re-claim by the same agent during the check is refused (token), lock released" \
  || bad "swarm done: a release and re-claim by the same agent during the check is refused (rc=$rc)"
# done: ownership is checked before 'already done'; the owner can repeat it
swm release k1 >/dev/null 2>&1; printf 'x\n' | swm add k2 "K2" >/dev/null 2>&1
swm claim w2 k2 >/dev/null 2>&1; printf 'r\n' > "$SWT2/results/k2.md"; swm "done" k2 w2 >/dev/null 2>&1
swm "done" k2 w3 >/dev/null 2>&1; rc=$?
swm "done" k2 w2 >/dev/null 2>&1; rc_o=$?
{ [ $rc -eq 1 ] && [ $rc_o -eq 0 ]; } \
  && ok "swarm done on a finished task: another agent gets 1, the owner gets 0" \
  || bad "swarm done on a finished task: another agent gets 1, the owner gets 0 (other=$rc owner=$rc_o)"
# park takes the completion lock too
printf 'x\n' | swm add k3 "K3" >/dev/null 2>&1; swm claim w3 k3 >/dev/null 2>&1
: > "$SWT2/claims/k3/.completing"
swm park k3 w3 "q?" >/dev/null 2>&1; rc=$?
rm -f "$SWT2/claims/k3/.completing"
swm park k3 w3 "q?" >/dev/null 2>&1; rc_ok=$?
{ [ $rc -eq 1 ] && [ $rc_ok -eq 0 ] && [ ! -e "$SWT2/claims/k3/.completing" ]; } \
  && ok "swarm park refuses while the completion lock is held, and releases it after" \
  || bad "swarm park refuses while the completion lock is held (held=$rc free=$rc_ok)"
# a parked marker on a task that is already done is ignored by asks and status
printf 'agent: w2\nat: x\n---\nstale?\n' > "$SWT2/parked/k2"
{ swm asks 2>&1 | grep -q 'stale' && bad "swarm asks ignores a parked marker on a done task" || ok "swarm asks ignores a parked marker on a done task"; }
swm status 2>&1 | grep -q ' 1 parked ' \
  && ok "swarm status counts a done task as done, not parked (and gates nothing on it)" \
  || bad "swarm status counts a done task as done, not parked ($(swm status 2>&1))"
rm -f "$SWT2/parked/k2"

# ---- provenance: a real git fixture ----
if { git --version >/dev/null 2>&1 && git merge-tree --write-tree HEAD HEAD >/dev/null 2>&1; }; then
  gx() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com \
         GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com git "$@"; }
  # pv_fix <dir> [prose]: main = base + (ff-merged) ai/w2; ai/w3 branches from base. Both edit f.txt line 2.
  pv_fix() {
    mkdir -p "$1" && gx -C "$1" init -q && gx -C "$1" symbolic-ref HEAD refs/heads/main
    printf 'l1\nl2\nl3\n' > "$1/f.txt"; printf 'g\n' > "$1/g.txt"; gx -C "$1" add . && gx -C "$1" commit -qm base
    gx -C "$1" checkout -qb ai/w2 && printf 'l1\nw2\nl3\n' > "$1/f.txt" && gx -C "$1" commit -qam "w2 edit" --trailer "Agent: w2"
    gx -C "$1" checkout -q main && gx -C "$1" checkout -qb ai/w3 && printf 'l1\nw3\nl3\n' > "$1/f.txt"
    if [ "${2:-}" = prose ]; then
      gx -C "$1" commit -qam "w3 edit" -m "Agent: w3 wrote this change and it is long
more prose here" -m "Final words."
    else gx -C "$1" commit -qam "w3 edit" --trailer "Agent: w3"; fi
    gx -C "$1" checkout -q main && gx -C "$1" merge -q --ff-only ai/w2
  }
  pv() { HOME="$SWH" bash "$SW" provenance "$@" 2>&1; }
  PVD="$SWT/pv-a"; pv_fix "$PVD"
  out="$(pv ai/w3 --repo "$PVD")"; rc=$?
  { [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '^f.txt: agents only (2 commits)$' \
    && printf '%s' "$out" | tail -1 | grep -qx 'provenance: agents only (1 files, 2 commits)'; } \
    && ok "swarm provenance: an agent-only conflict reports agents only (0)" \
    || bad "swarm provenance: an agent-only conflict reports agents only (rc=$rc: $out)"
  { [ -z "$(gx -C "$PVD" status --porcelain)" ] && [ ! -e "$PVD/.git/MERGE_HEAD" ]; } \
    && ok "swarm provenance starts no merge and leaves the work tree untouched" \
    || bad "swarm provenance starts no merge and leaves the work tree untouched"
  # (b) an unmarked human commit on one side
  PVB="$SWT/pv-b"; pv_fix "$PVB"
  gx -C "$PVB" checkout -q ai/w3 && printf 'l1\nhuman\nl3\n' > "$PVB/f.txt" && gx -C "$PVB" commit -qam "human tweak" && gx -C "$PVB" checkout -q main
  out="$(pv ai/w3 --repo "$PVB")"; rc=$?
  { [ $rc -eq 1 ] && printf '%s' "$out" | tail -1 | grep -Eq '^provenance: human work in f.txt \([0-9a-f]{7}\)$'; } \
    && ok "swarm provenance: an unmarked commit on one side is human work (1), with its short hash" \
    || bad "swarm provenance: an unmarked commit on one side is human work (rc=$rc: $out)"
  # (c) a human TREESAME merge resolution on the integration side stays visible
  PVC="$SWT/pv-c"; mkdir -p "$PVC"; gx -C "$PVC" init -q; gx -C "$PVC" symbolic-ref HEAD refs/heads/main
  printf 'l1\nl2\nl3\n' > "$PVC/f.txt"; gx -C "$PVC" add . && gx -C "$PVC" commit -qm base
  gx -C "$PVC" branch ai/w2; gx -C "$PVC" branch ai/w3
  gx -C "$PVC" checkout -q ai/w2 && printf 'l1\nw2\nl3\n' > "$PVC/f.txt" && gx -C "$PVC" commit -qam "w2 edit" --trailer "Agent: w2"
  gx -C "$PVC" checkout -q ai/w3 && printf 'l1\nw3\nl3\n' > "$PVC/f.txt" && gx -C "$PVC" commit -qam "w3 edit" --trailer "Agent: w3"
  gx -C "$PVC" checkout -q main && printf 'l1\nmain\nl3\n' > "$PVC/f.txt" && gx -C "$PVC" commit -qam "main edit" --trailer "Agent: lead"
  gx -C "$PVC" merge -q ai/w2 >/dev/null 2>&1; gx -C "$PVC" checkout -q --ours f.txt; gx -C "$PVC" add f.txt; gx -C "$PVC" commit -q --no-edit
  [ -z "$(gx -C "$PVC" diff HEAD^1 HEAD --stat)" ] \
    && ok "fixture: the merge resolution is TREESAME to the integration side (keep ours)" \
    || bad "fixture: the merge resolution is TREESAME to the integration side"
  out="$(pv ai/w3 --repo "$PVC")"; rc=$?
  { [ $rc -eq 1 ] && printf '%s' "$out" | tail -1 | grep -q '^provenance: human work in f.txt'; } \
    && ok "swarm provenance: an unmarked TREESAME merge resolution on the integration side is human work (1)" \
    || bad "swarm provenance: an unmarked TREESAME merge resolution on the integration side is human work (rc=$rc: $out)"
  # (d) uncommitted edit in the integration tree
  PVE="$SWT/pv-d"; pv_fix "$PVE"; printf 'extra\n' >> "$PVE/f.txt"
  out="$(pv ai/w3 --repo "$PVE")"; rc=$?
  { [ $rc -eq 1 ] && printf '%s' "$out" | tail -1 | grep -qx 'provenance: human work in f.txt (uncommitted)'; } \
    && ok "swarm provenance: an uncommitted edit to a conflicting file in the integration tree is human work (1)" \
    || bad "swarm provenance: an uncommitted edit in the integration tree is human work (rc=$rc: $out)"
  # (e) uncommitted edit in the side's worktree
  PVF="$SWT/pv-e"; pv_fix "$PVF"; gx -C "$PVF" worktree add -q "$SWT/pv-e-w3" ai/w3
  out="$(pv ai/w3 --repo "$PVF")"; rc=$?
  [ $rc -eq 0 ] && ok "swarm provenance: a clean worktree for the side branch does not count against it (0)" \
                || bad "swarm provenance: a clean worktree for the side branch does not count against it (rc=$rc: $out)"
  printf 'wip\n' >> "$SWT/pv-e-w3/f.txt"
  out="$(pv ai/w3 --repo "$PVF")"; rc=$?
  { [ $rc -eq 1 ] && printf '%s' "$out" | tail -1 | grep -qx 'provenance: human work in f.txt (uncommitted)'; } \
    && ok "swarm provenance: an uncommitted edit in the side branch's worktree is human work (1)" \
    || bad "swarm provenance: an uncommitted edit in the side branch's worktree is human work (rc=$rc: $out)"
  # (f) no conflict
  PVG="$SWT/pv-f"; pv_fix "$PVG"
  gx -C "$PVG" checkout -q -b ai/w4 "$(gx -C "$PVG" merge-base main ai/w3)" && printf 'g2\n' > "$PVG/g.txt" && gx -C "$PVG" commit -qam "w4" --trailer "Agent: w4" && gx -C "$PVG" checkout -q main
  out="$(pv ai/w4 --repo "$PVG")"; rc=$?
  { [ $rc -eq 0 ] && [ "$out" = "provenance: no conflict" ]; } \
    && ok "swarm provenance: no conflict says so (0)" || bad "swarm provenance: no conflict says so (rc=$rc: $out)"
  # (g) a merge in progress
  PVH="$SWT/pv-g"; pv_fix "$PVH"; gx -C "$PVH" merge -q ai/w3 >/dev/null 2>&1
  out="$(pv ai/w3 --repo "$PVH")"; rc=$?
  { [ $rc -eq 2 ] && printf '%s' "$out" | grep -q 'merge is in progress'; } \
    && ok "swarm provenance refuses (2) when a merge is already in progress" \
    || bad "swarm provenance refuses (2) when a merge is already in progress (rc=$rc: $out)"
  # (h) 'Agent:' in a prose paragraph is not a trailer
  PVI="$SWT/pv-h"; pv_fix "$PVI" prose
  out="$(pv ai/w3 --repo "$PVI")"; rc=$?
  { [ $rc -eq 1 ] && printf '%s' "$out" | tail -1 | grep -q '^provenance: human work in f.txt'; } \
    && ok "swarm provenance: an 'Agent:' line outside the final paragraph is not a trailer (1)" \
    || bad "swarm provenance: an 'Agent:' line outside the final paragraph is not a trailer (rc=$rc: $out)"
  # usage and bad input
  pv ai/nope --repo "$PVD" >/dev/null; rc=$?; pv -x --repo "$PVD" >/dev/null; rc_o=$?; pv >/dev/null; rc_n=$?
  pv ai/w3 --repo "$SWT/not-a-dir" >/dev/null; rc_d=$?
  { [ $rc -eq 2 ] && [ $rc_o -eq 2 ] && [ $rc_n -eq 2 ] && [ $rc_d -eq 2 ]; } \
    && ok "swarm provenance: an unknown branch, an option-like name, no branch or a bad --repo all exit 2" \
    || bad "swarm provenance usage errors (nope=$rc opt=$rc_o none=$rc_n repo=$rc_d)"
else
  echo "  (skipped swarm provenance tests — git with merge-tree --write-tree (>= 2.38) not available)"
fi
grep -q 'Bash(swarm provenance:\*)' "$DIR/settings-permissions.snippet.json" \
  && ok "the Claude allowlist pre-approves swarm provenance (git reads only)" \
  || bad "the Claude allowlist pre-approves swarm provenance (git reads only)"
grep -q 'Bash(swarm done' "$DIR/settings-permissions.snippet.json" \
  && bad "the Claude allowlist must not pre-approve swarm done (it runs the task's check)" \
  || ok "the Claude allowlist does not pre-approve swarm done (it runs the task's check)"
unset SWARM_RUN

# parser and run-dir resolution
unset SWARM_RUN
( cd "$SWT" && swm status >/dev/null 2>&1 ); [ $? -eq 2 ] \
  && ok "swarm with no run dir exits 2" || bad "swarm with no run dir exits 2"
( cd "$SWP" && swm status 2>&1 | grep -q '^swarm park: ' ) \
  && ok "swarm falls back to the cwd when it has tasks/" || bad "swarm falls back to the cwd when it has tasks/"
swm bogus >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm rejects an unknown command (2)" || bad "swarm rejects an unknown command (2)"
swm claim '../x' --run "$SWP" >/dev/null 2>&1; [ $? -eq 2 ] \
  && ok "swarm rejects an agent name that is not a plain name (2)" || bad "swarm rejects an agent name that is not a plain name (2)"
swm status --run "" >/dev/null 2>&1; rc=$?
swm "done" t1 w1 --run "$SWR" --repo "" >/dev/null 2>&1; rc_r=$?
{ [ $rc -eq 2 ] && [ $rc_r -eq 2 ]; } \
  && ok "swarm rejects an empty --run or --repo (2) instead of falling back" \
  || bad "swarm rejects an empty --run or --repo (2) (run=$rc repo=$rc_r)"
rc_ok=0
for argv in "wave 1" "status extra" "asks extra" "init a b" "release a b" "status --nope"; do
  # shellcheck disable=SC2086  # word splitting of the fixed argv list is the point
  swm $argv --run "$SWP" >/dev/null 2>&1; [ $? -eq 2 ] || rc_ok=1
done
[ $rc_ok -eq 0 ] \
  && ok "swarm rejects stray positionals and unknown options on init, wave, status, asks and release (2)" \
  || bad "swarm rejects stray positionals and unknown options on init, wave, status, asks and release (2)"
# the shim's own invariants: marker, executable, bash-3.2-safe constructs, no jq/network
{ [ -x "$SW" ] && head -1 "$SW" | grep -q '^#!/usr/bin/env bash$' && head -20 "$SW" | grep -q 'agent-global-instructions'; } \
  && ok "swarm is executable, env-bash, and carries the agent-global-instructions marker" \
  || bad "swarm is executable, env-bash, and carries the agent-global-instructions marker"
grep -vE '^[[:space:]]*#' "$SW" | grep -Eq 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\bjq\b|\bcurl\b|\bwget\b' \
  && bad "swarm stays bash-3.2-portable with no jq or network" \
  || ok "swarm stays bash-3.2-portable with no jq or network"
rm -rf "$SWT"; unset SWARM_RUN

# ---- portable timeout shim: GNU-compatible subset + install-only-if-missing --
echo ""
}

t_portable_timeout_shim() {
echo "== portable timeout shim =="
PT="$DIR/portable-timeout"
"$PT" 1 sleep 5 >/dev/null 2>&1;          rc=$?
[ "$rc" -eq 124 ] && ok "timeout shim exits 124 on expiry" || bad "timeout shim exits 124 on expiry (got $rc)"
"$PT" 5 sh -c 'exit 7' >/dev/null 2>&1;   rc=$?
[ "$rc" -eq 7 ] && ok "timeout shim passes the command's exit status through" \
                || bad "timeout shim passes the command's exit status through (got $rc)"
out="$(printf 'in' | "$PT" 5 cat 2>/dev/null)"
[ "$out" = "in" ] && ok "timeout shim gives the command its stdin" || bad "timeout shim gives the command its stdin"
"$PT" 5 aigi-no-such-cmd >/dev/null 2>&1; rc=$?
[ "$rc" -eq 127 ] && ok "timeout shim exits 127 for a missing command" || bad "timeout shim exits 127 for a missing command (got $rc)"
# A wrapper's own children die with it: signalling only the direct child left a
# grandchild holding the caller's pipe open for its full run (2s → 30s, 2026-12-21).
t0="$(date +%s)"; out="$("$PT" 1 sh -c 'sleep 20; echo late' 2>/dev/null)"; rc=$?; t1="$(date +%s)"
{ [ "$rc" -eq 124 ] && [ $((t1 - t0)) -lt 8 ] && [ -z "$out" ]; } \
  && ok "timeout shim kills the command's whole process group, not just the wrapper ($((t1 - t0))s)" \
  || bad "timeout shim kills the command's whole process group (rc $rc, $((t1 - t0))s, out '$out')"
"$PT" -k 5 true >/dev/null 2>&1;          rc=$?
[ "$rc" -eq 125 ] && ok "timeout shim rejects options it doesn't implement (125)" \
                  || bad "timeout shim rejects options it doesn't implement (got $rc)"
# Install only where no real `timeout` is on PATH. Both directions are forced
# with PATH, so the result is the same on Linux CI (has one) and macOS (doesn't):
# "none" is a PATH of symlinks to everything except timeout/gtimeout, "real"
# puts a stub `timeout` in front.
PTH="$(mktemp -d)"; mkdir -p "$PTH/none" "$PTH/real"
IFS=: read -r -a _pdirs <<< "$PATH"
for _d in "${_pdirs[@]}"; do
  for _f in "$_d"/*; do
    _n="${_f##*/}"
    case "$_n" in timeout|gtimeout) continue;; esac
    [ -x "$_f" ] && [ ! -e "$PTH/none/$_n" ] && ln -s "$_f" "$PTH/none/$_n" 2>/dev/null
  done
done
printf '#!/bin/sh\nexit 0\n' > "$PTH/real/timeout"; chmod +x "$PTH/real/timeout"
pt_global() { HOME="$1" PATH="$2" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1; }
pt_global "$PTH/h1" "$PTH/none"
cmp -s "$PT" "$PTH/h1/.local/bin/timeout" \
  && ok "--global installs the timeout shim where none exists" \
  || bad "--global installs the timeout shim where none exists"
pt_global "$PTH/h1" "$PTH/real:$PTH/none"
[ ! -e "$PTH/h1/.local/bin/timeout" ] \
  && ok "--global removes its timeout shim once a real timeout is on PATH" \
  || bad "--global removes its timeout shim once a real timeout is on PATH"
mkdir -p "$PTH/h3/.local/bin" && printf '#!/bin/sh\necho mine\n' > "$PTH/h3/.local/bin/timeout"
pt_global "$PTH/h3" "$PTH/none"
grep -q mine "$PTH/h3/.local/bin/timeout" 2>/dev/null \
  && ok "--global never touches a foreign ~/.local/bin/timeout" \
  || bad "--global never touches a foreign ~/.local/bin/timeout"
# The delegate roster names Cursor's renamed CLI once, newest name first: a
# machine with `grok` (which still answers to `agent`) lists `grok` only.
mkdir -p "$PTH/cur" && for _n in grok agent cursor-agent; do
  printf '#!/bin/sh\nexit 0\n' > "$PTH/cur/$_n"; chmod +x "$PTH/cur/$_n"; done
pt_global "$PTH/h4" "$PTH/cur:$PTH/real:$PTH/none"
[ "$(grep -cxE 'grok|agent|cursor-agent' "$PTH/h4/.ai/clis" 2>/dev/null)" = 1 ] \
  && grep -qx grok "$PTH/h4/.ai/clis" \
  && ok "--global lists Grok Build once, as grok, in the CLI roster" \
  || bad "--global lists Grok Build once, as grok, in the CLI roster ($(tr '\n' ' ' < "$PTH/h4/.ai/clis" 2>/dev/null))"
rm -rf "$PTH"

# ---- worktree reaper: proof-of-merge, and everything that is not proof ------
# A hook that deletes directories earns fixtures, not assertions about prose.
# Every refusal gets a real repo. The falsifier is tested in both directions —
# nothing unproven is ever removed, AND a squash merge (which is NOT an ancestor
# of the default branch, so an ancestry-only check would reap nothing in Joe's
# /pr flow) is still reapable when the forge proves it with a matching SHA.
# Fixtures are seconds old, so the tests that expect a removal waive the cooling
# window explicitly with WORKTREE_REAP_MIN_AGE=0; one test asserts the window.
echo ""
}

t_standalone_jq_bootstrap() {
echo "== standalone jq bootstrap =="
local JQT REAL_JQ FIX_SHA BAD_SHA spec_out hint_out rc rc2 out
JQT="$(mktemp -d "${TMPDIR:-/tmp}/aigi_jq_test.XXXXXX")"
REAL_JQ="$(command -v jq)"
if [ -z "$REAL_JQ" ]; then
  bad "jq must be available to build hermetic standalone jq fixture"
  rm -rf "$JQT"
  echo ""
  return
fi

# PATH with symlinks to everything except jq.
mkdir -p "$JQT/nojq" "$JQT/real"
local _pdirs _d _f _n
IFS=: read -r -a _pdirs <<< "$PATH"
for _d in "${_pdirs[@]}"; do
  [ -d "$_d" ] || continue
  for _f in "$_d"/*; do
    _n="${_f##*/}"
    [ "$_n" = "jq" ] && continue
    [ -x "$_f" ] && [ ! -e "$JQT/nojq/$_n" ] && ln -s "$_f" "$JQT/nojq/$_n" 2>/dev/null || true
  done
done
ln -s "$REAL_JQ" "$JQT/real/jq"

# Local jq fixture and broken fixture, served via file:// (zero network).
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_JQ" > "$JQT/jq-fixture"
chmod 0644 "$JQT/jq-fixture"
printf '#!/bin/sh\nexit 1\n' > "$JQT/jq-broken"
chmod 0644 "$JQT/jq-broken"

# shellcheck source=lib/ensure-jq.sh
. "$DIR/lib/ensure-jq.sh"
FIX_SHA="$(aigi_jq_sha256_file "$JQT/jq-fixture")"
BAD_SHA="$(aigi_jq_sha256_file "$JQT/jq-broken")"

# 1. aigi_jq_spec matrix (offline).
jq_spec_case() { # $1=label $2=os $3=arch $4=macos_ver $5=want_ver $6=want_asset $7=want_sha_prefix
  local got
  got="$(AIGI_JQ_URL="" AIGI_JQ_SHA256="" AIGI_OS="$2" AIGI_ARCH="$3" AIGI_MACOS_VER="$4" bash -c '
    . "$1/lib/ensure-jq.sh"
    aigi_jq_spec || exit 1
    printf "%s|%s|%s\n" "$AIGI_JQ_SPEC_VER" "$AIGI_JQ_SPEC_ASSET" "$AIGI_JQ_SPEC_SHA256"
  ' _ "$DIR" 2>/dev/null)" || got="FAIL"
  case "$got" in
    "$5|$6|$7"*) ok "aigi_jq_spec: $1";;
    *) bad "aigi_jq_spec: $1 (got '$got', want '$5|$6|$7*')";;
  esac
}
jq_spec_case "Darwin x86_64 14.5 -> jq-1.8.2" Darwin x86_64 14.5 jq-1.8.2 jq-macos-amd64 e94b266e
jq_spec_case "Darwin x86_64 13.6 -> jq-1.7.1" Darwin x86_64 13.6 jq-1.7.1 jq-macos-amd64 4155822b
jq_spec_case "Darwin x86_64 12.7.6 -> jq-1.6" Darwin x86_64 12.7.6 jq-1.6 jq-osx-amd64 5c0a0a3e
jq_spec_case "Darwin x86_64 10.15.7 -> jq-1.6" Darwin x86_64 10.15.7 jq-1.6 jq-osx-amd64 5c0a0a3e
jq_spec_case "Darwin x86_64 empty version -> jq-1.6" Darwin x86_64 "" jq-1.6 jq-osx-amd64 5c0a0a3e
jq_spec_case "Darwin arm64 14.5 -> jq-1.8.2" Darwin arm64 14.5 jq-1.8.2 jq-macos-arm64 2d75340b
jq_spec_case "Darwin arm64 13.4 -> jq-1.7.1" Darwin arm64 13.4 jq-1.7.1 jq-macos-arm64 0bbe619e
jq_spec_case "Linux x86_64 -> jq-1.8.2" Linux x86_64 "" jq-1.8.2 jq-linux-amd64 b1c22172
jq_spec_case "Linux aarch64 -> jq-1.8.2" Linux aarch64 "" jq-1.8.2 jq-linux-arm64 8b85c817

if ! AIGI_JQ_URL="" AIGI_JQ_SHA256="" AIGI_OS=FreeBSD AIGI_ARCH=sparc bash -c '. "$1/lib/ensure-jq.sh"; aigi_jq_spec' _ "$DIR" >/dev/null 2>&1; then
  ok "aigi_jq_spec rejects unsupported FreeBSD/sparc"
else
  bad "aigi_jq_spec rejects unsupported FreeBSD/sparc"
fi

if ! AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="" bash -c '. "$1/lib/ensure-jq.sh"; aigi_jq_spec' _ "$DIR" >/dev/null 2>&1; then
  ok "aigi_jq_spec refuses AIGI_JQ_URL without AIGI_JQ_SHA256"
else
  bad "aigi_jq_spec refuses AIGI_JQ_URL without AIGI_JQ_SHA256"
fi

# 2. SHA-256 mismatch is rejected and leaves no temp file.
mkdir -p "$JQT/h_badsha"
HOME="$JQT/h_badsha" PATH="$JQT/nojq" AIGI_UNATTENDED=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="0000000000000000000000000000000000000000000000000000000000000000" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
spec_out="$(ls -A "$JQT/h_badsha/.local/bin" 2>/dev/null || true)"
{ [ "$rc" -ne 0 ] && [ ! -e "$JQT/h_badsha/.local/bin/jq" ] && [ -z "$spec_out" ]; } \
  && ok "aigi_ensure_jq rejects SHA-256 mismatch and leaves no temp file" \
  || bad "aigi_ensure_jq rejects SHA-256 mismatch (rc=$rc, left='$spec_out')"

# 3. Failing binary (valid SHA-256) fails --version smoke test and is not installed.
mkdir -p "$JQT/h_broken"
HOME="$JQT/h_broken" PATH="$JQT/nojq" AIGI_UNATTENDED=1 \
  AIGI_JQ_URL="file://$JQT/jq-broken" AIGI_JQ_SHA256="$BAD_SHA" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
spec_out="$(ls -A "$JQT/h_broken/.local/bin" 2>/dev/null || true)"
{ [ "$rc" -ne 0 ] && [ ! -e "$JQT/h_broken/.local/bin/jq" ] && [ -z "$spec_out" ]; } \
  && ok "aigi_ensure_jq rejects binary that fails --version smoke test" \
  || bad "aigi_ensure_jq rejects binary that fails --version (rc=$rc, left='$spec_out')"

# 4. Foreign non-executable file at ~/.local/bin/jq is never overwritten.
mkdir -p "$JQT/h_nonexec/.local/bin"
printf 'foreign\n' > "$JQT/h_nonexec/.local/bin/jq"
chmod 0644 "$JQT/h_nonexec/.local/bin/jq"
HOME="$JQT/h_nonexec" PATH="$JQT/nojq" AIGI_UNATTENDED=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
{ [ "$rc" -ne 0 ] && [ "$(cat "$JQT/h_nonexec/.local/bin/jq")" = "foreign" ]; } \
  && ok "aigi_ensure_jq never overwrites a non-executable ~/.local/bin/jq" \
  || bad "aigi_ensure_jq never overwrites a non-executable ~/.local/bin/jq (rc=$rc)"

# 5. AIGI_NO_DOWNLOAD=1 prints curl instructions and never recommends brew on Darwin/x86_64.
mkdir -p "$JQT/h_nodl"
hint_out="$(HOME="$JQT/h_nodl" PATH="$JQT/nojq" AIGI_NO_DOWNLOAD=1 AIGI_UNATTENDED=1 \
  AIGI_JQ_URL="" AIGI_JQ_SHA256="" AIGI_OS=Darwin AIGI_ARCH=x86_64 AIGI_MACOS_VER=13.6 \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" 2>&1)"
rc=$?
{ [ "$rc" -ne 0 ] && [ ! -e "$JQT/h_nodl/.local/bin/jq" ] \
  && printf '%s' "$hint_out" | grep -qF 'curl -fsSL' \
  && ! printf '%s' "$hint_out" | grep -qiE '(^|[^[:alnum:]])brew([^[:alnum:]]|$)'; } \
  && ok "AIGI_NO_DOWNLOAD=1 fails cleanly with curl hint and no brew suggestion" \
  || bad "AIGI_NO_DOWNLOAD=1 hint (rc=$rc, out='$hint_out')"

# 6. Attended decline aborts before writing any files or lock.
mkdir -p "$JQT/h_decline"
printf 'n\n' > "$JQT/tty_n"
HOME="$JQT/h_decline" PATH="$JQT/nojq" AIGI_UNATTENDED=0 AIGI_TTY="$JQT/tty_n" \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash "$DIR/install.sh" claude >/dev/null 2>&1
rc=$?
{ [ "$rc" -ne 0 ] && [ ! -e "$JQT/h_decline/.local/bin/jq" ] && [ ! -e "$JQT/h_decline/.ai/install-state/lock" ] && [ ! -e "$JQT/h_decline/.claude" ]; } \
  && ok "attended decline leaves no jq, lock, or installed files" \
  || bad "attended decline left state behind (rc=$rc)"

# 7. Attended accept installs jq and records jq.sha256.
mkdir -p "$JQT/h_accept"
printf 'y\n' > "$JQT/tty_y"
HOME="$JQT/h_accept" PATH="$JQT/nojq" AIGI_UNATTENDED=0 AIGI_TTY="$JQT/tty_y" \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ -x "$JQT/h_accept/.local/bin/jq" ] \
  && [ "$(cat "$JQT/h_accept/.ai/install-state/jq.sha256" 2>/dev/null)" = "$FIX_SHA" ]; } \
  && ok "attended accept installs ~/.local/bin/jq and records jq.sha256" \
  || bad "attended accept failed (rc=$rc)"

# 8. install.sh --plan succeeds without jq and writes nothing.
mkdir -p "$JQT/h_plan"
HOME="$JQT/h_plan" PATH="$JQT/nojq" AIGI_NO_DOWNLOAD=1 AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash "$DIR/install.sh" --plan claude >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ ! -e "$JQT/h_plan/.local/bin/jq" ]; } \
  && ok "install.sh --plan succeeds without jq and writes nothing" \
  || bad "install.sh --plan without jq (rc=$rc)"

# 9. Full install.sh --yes claude without jq on PATH bootstraps jq and configures Claude.
mkdir -p "$JQT/h_full"
HOME="$JQT/h_full" PATH="$JQT/nojq" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ -x "$JQT/h_full/.local/bin/jq" ] \
  && [ "$(cat "$JQT/h_full/.ai/install-state/jq.sha256" 2>/dev/null)" = "$FIX_SHA" ] \
  && [ -f "$JQT/h_full/.claude/settings.json" ] \
  && "$REAL_JQ" -e '(.hooks.PreToolUse | length) > 0 and (.permissions.deny | length) > 0' "$JQT/h_full/.claude/settings.json" >/dev/null 2>&1; } \
  && ok "install.sh --yes claude bootstraps standalone jq and wires hooks + settings" \
  || bad "install.sh --yes claude without jq failed (rc=$rc)"

# 10. Installed guard-bash hook finds ~/.local/bin/jq when PATH omits ~/.local/bin.
printf '{"tool_input":{"command":"rm -rf /"}}\n' \
  | HOME="$JQT/h_full" PATH="$JQT/nojq" HOOK_PLATFORM=claude bash "$JQT/h_full/.claude/hooks/guard-bash.sh" >/dev/null 2>&1
rc=$?
[ "$rc" -eq 2 ] \
  && ok "installed guard-bash hook blocks rm -rf / using ~/.local/bin/jq off PATH" \
  || bad "installed guard-bash hook did not block via ~/.local/bin/jq (rc=$rc)"

# 11. Partial uninstall keeps standalone jq; full uninstall removes ours; foreign jq stays.
HOME="$JQT/h_full" PATH="$JQT/nojq" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ -x "$JQT/h_full/.local/bin/jq" ] && [ -f "$JQT/h_full/.ai/install-state/jq.sha256" ]; } \
  && ok "partial uninstall.sh claude preserves standalone jq" \
  || bad "partial uninstall.sh claude (rc=$rc)"

HOME="$JQT/h_full" PATH="$JQT/nojq" bash "$DIR/uninstall.sh" >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ ! -e "$JQT/h_full/.local/bin/jq" ] && [ ! -e "$JQT/h_full/.ai/install-state/jq.sha256" ]; } \
  && ok "full uninstall.sh removes SHA-256-matched standalone jq and stamp" \
  || bad "full uninstall.sh did not remove our standalone jq (rc=$rc)"

mkdir -p "$JQT/h_for/.local/bin"
printf '#!/bin/sh\n# foreign\nexec "%s" "$@"\n' "$REAL_JQ" > "$JQT/h_for/.local/bin/jq"
chmod 0755 "$JQT/h_for/.local/bin/jq"
HOME="$JQT/h_for" PATH="$JQT/nojq" bash "$DIR/uninstall.sh" >/dev/null 2>&1
rc=$?
{ [ "$rc" -eq 0 ] && [ -x "$JQT/h_for/.local/bin/jq" ]; } \
  && ok "full uninstall.sh never removes a foreign ~/.local/bin/jq" \
  || bad "full uninstall.sh removed a foreign ~/.local/bin/jq (rc=$rc)"

# 12. Auto-prune removes our standalone jq only when a working jq lives in a
# standard system directory (not symlink alias, not non-system dir, not broken).
mkdir -p "$JQT/h_prune" "$JQT/alias" "$JQT/macports" "$JQT/empty_sys" "$JQT/broken_bin"
ln -s "$REAL_JQ" "$JQT/macports/jq"
printf '#!/bin/sh\nexit 1\n' > "$JQT/broken_bin/jq"
chmod 0755 "$JQT/broken_bin/jq"
HOME="$JQT/h_prune" PATH="$JQT/nojq" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
ln -sf "$JQT/h_prune/.local/bin/jq" "$JQT/alias/jq"

HOME="$JQT/h_prune" PATH="$JQT/alias:$JQT/nojq" AIGI_SYSTEM_JQ_DIRS="$JQT/alias" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
[ -x "$JQT/h_prune/.local/bin/jq" ] \
  && ok "install.sh does not auto-prune standalone jq via a symlink alias" \
  || bad "install.sh auto-pruned standalone jq via a symlink alias"

HOME="$JQT/h_prune" PATH="$JQT/macports:$JQT/nojq" AIGI_SYSTEM_JQ_DIRS="$JQT/empty_sys" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
[ -x "$JQT/h_prune/.local/bin/jq" ] \
  && ok "install.sh keeps standalone jq when PATH jq is only in a non-system dir" \
  || bad "install.sh auto-pruned standalone jq for a non-system dir"

HOME="$JQT/h_prune" PATH="$JQT/broken_bin:$JQT/nojq" AIGI_SYSTEM_JQ_DIRS="$JQT/broken_bin" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
{ [ "$rc" -ne 0 ] && [ -x "$JQT/h_prune/.local/bin/jq" ]; } \
  && ok "aigi_ensure_jq fails loudly on broken PATH jq and keeps working standalone jq" \
  || bad "aigi_ensure_jq did not reject broken PATH jq (rc=$rc)"

out="$(HOME="$JQT/h_prune" PATH="$JQT/real:$JQT/nojq" AIGI_SYSTEM_JQ_DIRS="$JQT/real" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash "$DIR/install.sh" --yes claude 2>&1)"
{ [ ! -e "$JQT/h_prune/.local/bin/jq" ] && [ ! -e "$JQT/h_prune/.ai/install-state/jq.sha256" ]; } \
  && ok "install.sh auto-prunes standalone jq once a working system jq exists" \
  || bad "install.sh did not auto-prune redundant standalone jq (out='$out')"

HOME="$JQT/h_for" PATH="$JQT/real:$JQT/nojq" AIGI_SYSTEM_JQ_DIRS="$JQT/real" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
[ -x "$JQT/h_for/.local/bin/jq" ] \
  && ok "install.sh keeps a foreign ~/.local/bin/jq even when real jq is on PATH" \
  || bad "install.sh pruned a foreign ~/.local/bin/jq"

# 13. Directory at ~/.local/bin/jq is refused by aigi_ensure_jq and hooks fail open cleanly.
mkdir -p "$JQT/h_dir/.local/bin/jq"
HOME="$JQT/h_dir" PATH="$JQT/nojq" AIGI_UNATTENDED=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
{ [ "$rc" -ne 0 ] && [ -d "$JQT/h_dir/.local/bin/jq" ]; } \
  && ok "aigi_ensure_jq refuses a directory at ~/.local/bin/jq and leaves it untouched" \
  || bad "aigi_ensure_jq accepted a directory at ~/.local/bin/jq (rc=$rc)"
printf '{"tool_input":{"command":"rm -rf /"}}\n' \
  | HOME="$JQT/h_dir" PATH="$JQT/nojq" HOOK_PLATFORM=claude bash "$DIR/hooks/guard-bash.sh" >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] \
  && ok "guard-bash ignores a directory at ~/.local/bin/jq and fails open" \
  || bad "guard-bash did not ignore a directory at ~/.local/bin/jq (rc=$rc)"

# 14. EOF at attended prompt declines download and installs nothing.
mkdir -p "$JQT/h_eof"
HOME="$JQT/h_eof" PATH="$JQT/nojq" AIGI_UNATTENDED=0 AIGI_TTY=/dev/null \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash -c '. "$1/lib/ensure-jq.sh"; aigi_ensure_jq' _ "$DIR" >/dev/null 2>&1
rc=$?
{ [ "$rc" -ne 0 ] && [ ! -e "$JQT/h_eof/.local/bin/jq" ]; } \
  && ok "attended EOF declines standalone jq download" \
  || bad "attended EOF did not decline standalone jq download (rc=$rc)"

# 15. uninstall.sh followed by uninstall.sh --purge works without jq remaining.
mkdir -p "$JQT/h_purge"
printf 'purge\n' > "$JQT/tty_purge"
HOME="$JQT/h_purge" PATH="$JQT/nojq" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 \
  AIGI_JQ_URL="file://$JQT/jq-fixture" AIGI_JQ_SHA256="$FIX_SHA" \
  bash "$DIR/install.sh" --yes claude >/dev/null 2>&1
HOME="$JQT/h_purge" PATH="$JQT/nojq" bash "$DIR/uninstall.sh" >/dev/null 2>&1
rc=$?
HOME="$JQT/h_purge" PATH="$JQT/nojq" AIGI_TTY="$JQT/tty_purge" bash "$DIR/uninstall.sh" --purge >/dev/null 2>&1
rc2=$?
{ [ "$rc" -eq 0 ] && [ "$rc2" -eq 0 ] && [ ! -e "$JQT/h_purge/.local/bin/jq" ] && [ ! -d "$JQT/h_purge/.ai/install-state" ]; } \
  && ok "uninstall.sh followed by uninstall.sh --purge succeeds without jq" \
  || bad "uninstall.sh then --purge without jq failed (rc=$rc, rc2=$rc2)"

# 16. Empty-input guards protect jq -e call sites from jq 1.6 exiting 0 on empty input.
: > "$JQT/empty.json"
if ! bash "$DIR/evals/check-verdict.sh" "$JQT/empty.json" >/dev/null 2>&1; then
  ok "check-verdict.sh rejects a 0-byte file (jq 1.6 jq -e guard)"
else
  bad "check-verdict.sh accepted a 0-byte file"
fi
if ! bash "$DIR/contracts/check-routing.sh" "$JQT/empty.json" >/dev/null 2>&1; then
  ok "check-routing.sh rejects a 0-byte file (jq 1.6 jq -e guard)"
else
  bad "check-routing.sh accepted a 0-byte file"
fi
printf 'old\n' > "$JQT/old.md"
printf 'new\n' > "$JQT/new.md"
out="$(HOME="$JQT/h_pv" AIGI_STATE_DIR="$JQT/h_pv/state" AIGI_RUN_DIR="$JQT/h_pv/run" \
  AIGI_AI_CHECK=command AIGI_AI_CHECK_CMD='printf "not json\n"' bash -c '
    mkdir -p "$AIGI_RUN_DIR"
    DIR="$1"
    . "$DIR/lib/preserve.sh"
    pv_ai_check "$2" "$3" role
    printf "%s\n" "$PV_AI"
  ' _ "$DIR" "$JQT/old.md" "$JQT/new.md" 2>/dev/null || true)"
[ "$out" = "skipped: no valid verdict" ] \
  && ok "pv_ai_check treats malformed non-JSON output as skipped (jq 1.6 jq -e guard)" \
  || bad "pv_ai_check malformed output (got '$out')"

rm -rf "$JQT"
echo ""
}

t_worktree_reaper_proof_of_merge_safety_model() {
echo "== worktree reaper (proof-of-merge safety model) =="
WRS="$DIR/hooks/worktree-reap.sh"
if command -v git >/dev/null 2>&1; then
  WR="$TMPD/wtreap"; mkdir -p "$WR"
  WRR="$WR/repo"
  (
    set -e
    git init -q "$WRR"
    cd "$WRR"
    git symbolic-ref HEAD refs/heads/main
    git config user.email t@t.t; git config user.name t
    printf '.env\n*.sqlite\nmy-context.env\nnode_modules/\n' > .gitignore
    echo base > f.txt; git add -A; git commit -qm init
    # provably merged (fast-forward) — the one thing that may be removed
    git worktree add -q ../wt-merged -b feat-merged
    ( cd ../wt-merged && echo m > m.txt && git add -A && git commit -qm m )
    git merge -q --no-edit feat-merged
    # merged too, but it is the tree the caller will be standing in
    git worktree add -q ../wt-current -b feat-current
    ( cd ../wt-current && echo c > c.txt && git add -A && git commit -qm c )
    git merge -q --no-edit feat-current
    # never merged
    git worktree add -q ../wt-unmerged -b feat-unmerged
    ( cd ../wt-unmerged && echo u > u.txt && git add -A && git commit -qm u )
    # merged, but carrying work that is not committed
    git worktree add -q ../wt-dirty -b feat-dirty
    ( cd ../wt-dirty && echo d > d.txt && git add -A && git commit -qm d )
    git merge -q --no-edit feat-dirty
    echo scratch > ../wt-dirty/untracked.txt
    # merged and clean to `git status`, but holding IGNORED files nobody can
    # regenerate — the class both `status --porcelain` and `worktree remove`
    # are blind to, and the class this repo's own .env/my-context.env fall in
    git worktree add -q ../wt-ignored -b feat-ignored
    ( cd ../wt-ignored && echo i > i.txt && git add -A && git commit -qm i )
    git merge -q --no-edit feat-ignored
    printf 'SECRET=1\n' > ../wt-ignored/.env
    : > ../wt-ignored/dev.sqlite
    mkdir -p ../wt-ignored/node_modules/p; echo x > ../wt-ignored/node_modules/p/i.js
    # merged, clean, and holding ONLY regenerable ignored files
    git worktree add -q ../wt-regen -b feat-regen
    ( cd ../wt-regen && echo r > r.txt && git add -A && git commit -qm r )
    git merge -q --no-edit feat-regen
    mkdir -p ../wt-regen/node_modules/p; echo x > ../wt-regen/node_modules/p/i.js
    # brand new, exactly as `/worktrees` creates one: branched AT the default
    # tip, nothing committed. Ancestry is reflexive, so this is "merged" from
    # birth — and deleting it eats a tree the same turn created.
    git worktree add -q ../wt-fresh -b ai/fresh
    mkdir -p ../wt-fresh/node_modules/p; echo x > ../wt-fresh/node_modules/p/i.js
    # merged, but locked by another session
    git worktree add -q ../wt-locked -b feat-locked
    ( cd ../wt-locked && echo l > l.txt && git add -A && git commit -qm l )
    git merge -q --no-edit feat-locked
    git worktree lock ../wt-locked
    # registration whose directory is already gone
    git worktree add -q ../wt-gone -b feat-gone
    rm -rf ../wt-gone
    # squash-merged: `merge-base --is-ancestor` is FALSE for this one
    git worktree add -q ../wt-squash -b feat-squash
    ( cd ../wt-squash && echo s > s.txt && git add -A && git commit -qm s )
    git merge -q --squash feat-squash; git commit -qm "squash: feat-squash"
  ) >/dev/null 2>&1

  wr_before="$(find "$WR" -maxdepth 1 | sort | tr '\n' ' ')"
  wr_rep="$( cd "$WRR" && WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep 2>/dev/null )"
  wr_after="$(find "$WR" -maxdepth 1 | sort | tr '\n' ' ')"

  wr_ok=1
  printf '%s\n' "$wr_rep" | grep -Eq 'REAPABLE +.*/wt-merged .*proof: ancestor'   || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'REAPABLE +.*/wt-regen .*proof: ancestor'    || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'UNMERGED +.*/wt-unmerged'                   || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'DIRTY +.*/wt-dirty'                         || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'LOCKED +.*/wt-locked'                       || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'PRUNABLE +.*/wt-gone'                       || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -Eq 'MAIN +.*/repo'                              || wr_ok=0
  [ "$wr_ok" = 1 ] && ok "worktree-reap classifies main, dirty, locked, unmerged, prunable and reapable trees" \
                   || bad "worktree-reap classifies main, dirty, locked, unmerged, prunable and reapable trees"

  # Half one of the falsifier: an ancestry-only check must NOT call a squash
  # merge merged, and with no forge to ask, the tree survives untouched.
  printf '%s\n' "$wr_rep" | grep -Eq 'UNMERGED +.*/wt-squash' \
    && ok "worktree-reap treats a squash merge as unproven without a forge to ask" \
    || bad "worktree-reap treats a squash merge as unproven without a forge to ask"

  # `git status --porcelain` is empty for a tree full of .env and *.sqlite, and
  # `git worktree remove` deletes it without complaint. The ignored-file gate is
  # the only thing standing between a merged branch and someone's credentials.
  if printf '%s\n' "$wr_rep" | grep -Eq 'DIRTY +.*/wt-ignored .*ignored files' \
     && printf '%s\n' "$wr_rep" | grep -Eq 'DIRTY +.*/wt-ignored .*\.env'; then
    ok "worktree-reap refuses a merged tree holding ignored files it cannot regenerate"
  else
    bad "worktree-reap refuses a merged tree holding ignored files it cannot regenerate"
  fi

  # Ancestry is reflexive: a branch created at the default tip is already an
  # ancestor of it. Only reflog evidence separates "finished" from "never began".
  printf '%s\n' "$wr_rep" | grep -Eq 'UNSTARTED +.*/wt-fresh' \
    && ok "worktree-reap never reaps a brand-new branch that was born at the default tip" \
    || bad "worktree-reap never reaps a brand-new branch that was born at the default tip"

  # A dry run is a report: no directory appears or disappears, no branch dies,
  # and the stale registration is still registered (pruning is an --apply act).
  if [ "$wr_before" = "$wr_after" ] \
     && [ -d "$WR/wt-merged" ] \
     && git -C "$WRR" show-ref --verify --quiet refs/heads/feat-merged \
     && git -C "$WRR" worktree list --porcelain 2>/dev/null | grep -q 'prunable'; then
    ok "worktree-reap --sweep without --apply writes nothing"
  else
    bad "worktree-reap --sweep without --apply writes nothing"
  fi

  # The cooling window: everything above is minutes old, so with the default
  # WORKTREE_REAP_MIN_AGE nothing is reapable at all — a sibling tree another
  # agent just committed WIP into looks exactly like a finished one.
  wr_cool="$( cd "$WRR" && bash "$WRS" --sweep --apply 2>/dev/null )"
  if printf '%s\n' "$wr_cool" | grep -Eq 'COOLING +.*/wt-merged' \
     && [ -d "$WR/wt-merged" ] \
     && ! printf '%s\n' "$wr_cool" | grep -Eq 'REAPABLE'; then
    ok "worktree-reap holds a freshly-merged tree inside the cooling window"
  else
    bad "worktree-reap holds a freshly-merged tree inside the cooling window"
  fi

  # A malformed keep-list must fail CLOSED. `grep -E` exits 2 on a bad pattern,
  # which a naive caller reads as "no match" — and then protects nothing.
  ( cd "$WRR" && WORKTREE_REAP_KEEP_RE='[' WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply ) >/dev/null 2>&1
  wr_rc=$?
  if [ "$wr_rc" = 2 ] && [ -d "$WR/wt-merged" ] && [ -d "$WR/wt-regen" ]; then
    ok "worktree-reap refuses to sweep at all on a malformed WORKTREE_REAP_KEEP_RE"
  else
    bad "worktree-reap refuses to sweep at all on a malformed WORKTREE_REAP_KEEP_RE"
  fi

  # A valid keep-list is honored.
  wr_rep="$( cd "$WRR" && WORKTREE_REAP_KEEP_RE='wt-merged$' WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep 2>/dev/null )"
  printf '%s\n' "$wr_rep" | grep -Eq 'KEEP +.*/wt-merged .*KEEP_RE' \
    && ok "worktree-reap honors a valid WORKTREE_REAP_KEEP_RE" \
    || bad "worktree-reap honors a valid WORKTREE_REAP_KEEP_RE"

  # --apply from INSIDE a merged worktree: it removes the other proven ones and
  # prunes the stale registration, but never the tree it is standing in, never
  # the main worktree, and nothing that is dirty, ignored-precious, locked,
  # unmerged or unstarted.
  ( cd "$WR/wt-current" && WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply ) >/dev/null 2>&1
  wr_ok=1
  [ -d "$WR/wt-merged" ]   && wr_ok=0        # proven merged -> removed
  [ -d "$WR/wt-regen" ]    && wr_ok=0        # only regenerable ignored files -> removed
  git -C "$WRR" show-ref --verify --quiet refs/heads/feat-merged && wr_ok=0
  [ -d "$WR/wt-current" ]  || wr_ok=0        # the caller's own tree survives
  [ -d "$WRR" ]            || wr_ok=0        # the main worktree survives
  [ -d "$WR/wt-dirty" ]    || wr_ok=0
  [ -d "$WR/wt-ignored" ]  || wr_ok=0
  [ -f "$WR/wt-ignored/.env" ] || wr_ok=0
  [ -d "$WR/wt-locked" ]   || wr_ok=0
  [ -d "$WR/wt-unmerged" ] || wr_ok=0
  [ -d "$WR/wt-fresh" ]    || wr_ok=0
  [ -d "$WR/wt-squash" ]   || wr_ok=0
  git -C "$WRR" worktree list --porcelain 2>/dev/null | grep -q 'prunable' && wr_ok=0
  [ "$wr_ok" = 1 ] && ok "worktree-reap --apply reaps only proven trees, prunes the stale one, spares the rest" \
                   || bad "worktree-reap --apply reaps only proven trees, prunes the stale one, spares the rest"

  # Standing elsewhere, the formerly-CURRENT tree becomes reapable — proving the
  # refusal above was about the caller's position, not about that tree.
  ( cd "$WRR" && WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply ) >/dev/null 2>&1
  if [ ! -d "$WR/wt-current" ] && [ -d "$WR/wt-unmerged" ] && [ -d "$WR/wt-dirty" ] && [ -d "$WRR" ]; then
    ok "worktree-reap reaps a merged tree once the caller is no longer standing in it"
  else
    bad "worktree-reap reaps a merged tree once the caller is no longer standing in it"
  fi

  # Half two of the falsifier, and the trap inside it. The forge arm is what
  # makes a squash-merge flow reapable at all — but a branch NAME proves
  # nothing: `ai/<agent>` is recreated every run and trails merged PRs forever.
  # The stub answers with a head SHA, exactly as `gh --json headRefOid` does:
  # the real tip for feat-squash, a stranger's SHA for anything else.
  mkdir -p "$WR/bin"
  wr_tip="$(git -C "$WRR" rev-parse refs/heads/feat-squash 2>/dev/null)"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'head=""; prev=""\n'
    printf 'for a in "$@"; do [ "$prev" = "--head" ] && head="$a"; prev="$a"; done\n'
    printf 'if [ "$head" = "feat-squash" ]; then echo "%s"; else echo "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"; fi\n' "$wr_tip"
    printf 'exit 0\n'
  } > "$WR/bin/gh"
  chmod +x "$WR/bin/gh"
  # The forge arm needs a `timeout`. Stock macOS has none, which is what the
  # installer's portable shim is for, so the shim stands in for it here.
  command -v timeout >/dev/null 2>&1 || ln -s "$DIR/portable-timeout" "$WR/bin/timeout"
  git -C "$WRR" remote add origin https://github.com/acme/demo.git 2>/dev/null
  wr_rep="$( cd "$WRR" && PATH="$WR/bin:$PATH" WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply 2>/dev/null )"
  wr_ok=1
  printf '%s\n' "$wr_rep" | grep -Eq 'REAPABLE +.*/wt-squash .*proof: forge' || wr_ok=0
  [ -d "$WR/wt-squash" ] && wr_ok=0
  git -C "$WRR" show-ref --verify --quiet refs/heads/feat-squash && wr_ok=0
  [ "$wr_ok" = 1 ] && ok "worktree-reap reaps a squash merge whose forge head SHA matches this tip" \
                   || bad "worktree-reap reaps a squash merge whose forge head SHA matches this tip"

  # The same forge answer for a branch whose SHA does NOT match is not evidence
  # about this tree — and `git branch -d` refusing is a veto, never a trigger
  # to escalate to -D.
  wr_ok=1
  printf '%s\n' "$wr_rep" | grep -Eq 'UNMERGED +.*/wt-unmerged' || wr_ok=0
  [ -d "$WR/wt-unmerged" ] || wr_ok=0
  git -C "$WRR" show-ref --verify --quiet refs/heads/feat-unmerged || wr_ok=0
  [ "$wr_ok" = 1 ] && ok "worktree-reap ignores a merged PR that shares the branch name but not the SHA" \
                   || bad "worktree-reap ignores a merged PR that shares the branch name but not the SHA"

  # ADVISE-ONLY arm: a `gone` upstream is a likelihood. It is reported with the
  # exact command and never acted on, even under --apply.
  WRG="$TMPD/wtgone"; mkdir -p "$WRG"
  (
    set -e
    git init -q --bare "$WRG/remote.git"
    git init -q "$WRG/repo"
    cd "$WRG/repo"
    git symbolic-ref HEAD refs/heads/main
    git config user.email t@t.t; git config user.name t
    echo base > f.txt; git add -A; git commit -qm init
    git remote add origin "$WRG/remote.git"; git push -q -u origin main
    git worktree add -q ../wt-shipped -b feat-shipped
    ( cd ../wt-shipped && echo x > x.txt && git add -A && git commit -qm x && git push -q -u origin feat-shipped )
    git push -q origin --delete feat-shipped
    git fetch -q --prune
  ) >/dev/null 2>&1
  wr_rep="$( cd "$WRG/repo" && WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply 2>/dev/null )"
  wr_ok=1
  printf '%s\n' "$wr_rep" | grep -Eq 'LIKELY-MERGED +.*/wt-shipped' || wr_ok=0
  printf '%s\n' "$wr_rep" | grep -q "worktree remove"               || wr_ok=0
  [ -d "$WRG/wt-shipped" ]                                          || wr_ok=0
  git -C "$WRG/repo" show-ref --verify --quiet refs/heads/feat-shipped || wr_ok=0
  [ "$wr_ok" = 1 ] && ok "worktree-reap only advises on a gone upstream — never removes it" \
                   || bad "worktree-reap only advises on a gone upstream — never removes it"

  # A default branch that had to be guessed may report, but may never delete.
  WRA="$TMPD/wtambig"; mkdir -p "$WRA"
  (
    set -e
    git init -q "$WRA/repo"
    cd "$WRA/repo"
    git symbolic-ref HEAD refs/heads/integration
    git config user.email t@t.t; git config user.name t
    echo base > f.txt; git add -A; git commit -qm init
    git branch main; git branch master
    git worktree add -q ../wt-x -b feat-x
    ( cd ../wt-x && echo x > x.txt && git add -A && git commit -qm x )
    git merge -q --no-edit feat-x
  ) >/dev/null 2>&1
  wr_rep="$( cd "$WRA/repo" && WORKTREE_REAP_MIN_AGE=0 bash "$WRS" --sweep --apply 2>/dev/null )"
  if printf '%s\n' "$wr_rep" | grep -q 'could not be resolved confidently' && [ -d "$WRA/wt-x" ]; then
    ok "worktree-reap will not delete when the default branch had to be guessed"
  else
    bad "worktree-reap will not delete when the default branch had to be guessed"
  fi

  if command -v jq >/dev/null 2>&1; then
    wr_json="$( cd "$WRG/repo" && bash "$WRS" --sweep --json 2>/dev/null )"
    printf '%s' "$wr_json" | jq -e 'map(.status) | index("LIKELY-MERGED") != null and (index("MAIN") != null)' >/dev/null 2>&1 \
      && ok "worktree-reap --json emits the status vocabulary" \
      || bad "worktree-reap --json emits the status vocabulary"

    # Hook mode: advisory JSON, auto-delete of the proven tree only, rate limit,
    # stop_hook_active, the off switch, and the Cursor dialect.
    WRH="$TMPD/wtreap-hook"; mkdir -p "$WRH"
    (
      set -e
      git init -q "$WRH/repo"
      cd "$WRH/repo"
      git symbolic-ref HEAD refs/heads/main
      git config user.email t@t.t; git config user.name t
      echo base > f.txt; git add -A; git commit -qm init
      git worktree add -q ../wt-m -b feat-m
      ( cd ../wt-m && echo m > m.txt && git add -A && git commit -qm m )
      git merge -q --no-edit feat-m
      git worktree add -q ../wt-u -b feat-u
      ( cd ../wt-u && echo u > u.txt && git add -A && git commit -qm u )
    ) >/dev/null 2>&1
    WRST="$TMPD/wtreap-state"; mkdir -p "$WRST"

    h_off="$(printf '{"cwd":"%s"}' "$WRH/repo" | WORKTREE_REAP=off WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$WRST" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"
    h_act="$(printf '{"cwd":"%s","stop_hook_active":true}' "$WRH/repo" | WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$WRST" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"
    h_adv="$(printf '{"cwd":"%s"}' "$WRH/repo" | WORKTREE_REAP=advise WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$TMPD/wtreap-state2" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"
    h_bad="$(printf '{"cwd":"%s"}' "$WRH/repo" | WORKTREE_REAP_KEEP_RE='[' WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$TMPD/wtreap-state5" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"
    if [ -z "$h_off" ] && [ -z "$h_act" ] && [ -d "$WRH/wt-m" ] \
       && printf '%s' "$h_adv" | jq -e '.continue==true and (.systemMessage|test("provably merged")) and (has("decision")|not)' >/dev/null 2>&1 \
       && printf '%s' "$h_bad" | jq -e '.systemMessage|test("not a valid extended regular expression")' >/dev/null 2>&1 \
       && [ -d "$WRH/wt-m" ]; then
      ok "worktree-reap hook honors off, stop_hook_active, advise, and a bad keep-list (deletes nothing)"
    else
      bad "worktree-reap hook honors off, stop_hook_active, advise, and a bad keep-list (deletes nothing)"
    fi

    h1="$(printf '{"cwd":"%s"}' "$WRH/repo" | WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$WRST" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"; h1rc=$?
    h2="$(printf '{"cwd":"%s"}' "$WRH/repo" | WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$WRST" HOOK_PLATFORM=claude bash "$WRS" 2>/dev/null)"
    if [ "$h1rc" = 0 ] \
       && printf '%s' "$h1" | jq -e '.continue==true and (.systemMessage|test("Removed 1 provably-merged")) and (.systemMessage|test("Advisory only")) and (has("decision")|not)' >/dev/null 2>&1 \
       && [ ! -d "$WRH/wt-m" ] && [ -d "$WRH/wt-u" ] \
       && git -C "$WRH/repo" show-ref --verify --quiet refs/heads/feat-u \
       && [ -z "$h2" ]; then
      ok "worktree-reap hook is advisory, non-blocking, reaps only the proven tree, and rate-limits"
    else
      bad "worktree-reap hook is advisory, non-blocking, reaps only the proven tree, and rate-limits"
    fi

    hc="$(printf '{"cwd":"%s","loop_count":0}' "$WRG/repo" | WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$TMPD/wtreap-state3" HOOK_PLATFORM=cursor bash "$WRS" 2>/dev/null)"
    hc2="$(printf '{"cwd":"%s","loop_count":1}' "$WRG/repo" | WORKTREE_REAP_MIN_AGE=0 AI_NUDGE_STATE="$TMPD/wtreap-state4" HOOK_PLATFORM=cursor bash "$WRS" 2>/dev/null)"
    if printf '%s' "$hc" | jq -e '.followup_message | test("Worktree reap")' >/dev/null 2>&1 && [ -z "$hc2" ]; then
      ok "worktree-reap emits the cursor followup_message dialect and honors loop_count"
    else
      bad "worktree-reap emits the cursor followup_message dialect and honors loop_count"
    fi

    # The dual-mode script is also installed as the tool-agnostic sweep CLI, and
    # uninstall takes it back off the machine.
    WRHOME="$TMPD/wtreap-home"; mkdir -p "$WRHOME"
    HOME="$WRHOME" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
    wr_ok=1
    [ -x "$WRHOME/.ai/worktree-sweep.sh" ] || wr_ok=0
    cmp -s "$DIR/hooks/worktree-reap.sh" "$WRHOME/.ai/worktree-sweep.sh" || wr_ok=0
    HOME="$WRHOME" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
    [ -e "$WRHOME/.ai/worktree-sweep.sh" ] && wr_ok=0
    jq -e '[(.hooks.Stop // [])[].hooks[].command] | any(test("worktree-reap"))' \
      "$WRHOME/.claude/settings.json" >/dev/null 2>&1 && wr_ok=0
    [ "$wr_ok" = 1 ] && ok "install-hooks installs ~/.ai/worktree-sweep.sh and uninstall removes it" \
                     || bad "install-hooks installs ~/.ai/worktree-sweep.sh and uninstall removes it"
  else
    echo "  (hook-mode tests skipped — jq not installed)"
  fi
else
  echo "  (skipped — git not installed)"
fi


# ---- project mode never renders the globals into this checkout --------------
# The repo used to carry an untracked AGENTS.md/CLAUDE.md render at its root, so
# a session here loaded the whole instruction set twice: once via ~/AGENTS.md and
# again as project instructions. write_project now targets $PWD and refuses the
# harness checkout, and the project files are committed instead.
echo ""
}

t_project_mode() {
echo "== project mode =="

PROJ="$TMPD/a-project"; mkdir -p "$PROJ"
if ( cd "$PROJ" && "$CUSTOMIZE" --project >/dev/null 2>&1 ) && [ -f "$PROJ/AGENTS.md" ] && [ -f "$PROJ/CLAUDE.md" ]; then
  ok "--project writes AGENTS.md/CLAUDE.md into the current directory"
else
  bad "--project writes AGENTS.md/CLAUDE.md into the current directory"
fi

# A directory holding both template.md and customize.sh is a harness checkout.
FAKE="$TMPD/fake-harness"; mkdir -p "$FAKE"
cp "$DIR/customize.sh" "$DIR/template.md" "$FAKE/" 2>/dev/null
: > "$FAKE/AGENTS.md"
if ( cd "$FAKE" && "$FAKE/customize.sh" --project >/dev/null 2>&1 ); then
  bad "--project refuses to render into a harness checkout"
else
  ok "--project refuses to render into a harness checkout"
fi
if [ -s "$FAKE/AGENTS.md" ]; then
  bad "--project leaves a refused checkout's AGENTS.md untouched"
else
  ok "--project leaves a refused checkout's AGENTS.md untouched"
fi

# The committed project instructions are instructions, not a render of the globals.
if [ -f "$DIR/AGENTS.md" ] && ! grep -qF 'GENERATED FILE' "$DIR/AGENTS.md"; then
  ok "repo AGENTS.md is committed project instructions, not a global render"
else
  bad "repo AGENTS.md is committed project instructions, not a global render"
fi
if grep -qF '@AGENTS.md' "$DIR/CLAUDE.md" && [ "$(wc -l < "$DIR/CLAUDE.md")" -lt 12 ]; then
  ok "repo CLAUDE.md is a pointer at AGENTS.md, not a second copy"
else
  bad "repo CLAUDE.md is a pointer at AGENTS.md, not a second copy"
fi

# Claude Code's SessionStart matchers include fork; without it a forked session
# starts with neither the memory context nor the autonomy reminder.
if grep -qF 'startup|resume|clear|compact|fork' "$DIR/install-hooks.sh"; then
  ok "install-hooks wires SessionStart for forked sessions too"
else
  bad "install-hooks wires SessionStart for forked sessions too"
fi


# ---- install ledger (lib/preserve.sh) — PLAN-install-preservation.md phase 1 --
# The ledger exists to tell "a version this installer wrote" from "someone's
# edit", which a plain `cmp new dest` can't. Each case runs in a subshell with
# its own HOME, state dir, and a fixture git repo whose history holds v1 and v2
# of one file, so SHIPPED is testable without depending on this checkout's depth.
}

t_install_ledger() {
ledger_fixture
echo "== install ledger =="

lt created 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
{ grep -q 'A=created' "$LT/created/out" && [ "$(cut -f2 "$(st created)/manifest.tsv")" = "$LT/created/d.md" ] \
  && cmp -s "$FX/roles/r.md" "$(st created)/base/$(cut -f1 "$(st created)/manifest.tsv")"; } \
  && ok "ledger: a new file is created, recorded, and its bytes kept in base/" \
  || bad "ledger: a new file is created, recorded, and its bytes kept in base/"

lt adopt 'cp "$PV_REPO/roles/r.md" "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
{ grep -q 'A=current' "$LT/adopt/out" && [ "$(wc -l < "$(st adopt)/manifest.tsv")" -eq 1 ]; } \
  && ok "ledger: an identical pre-ledger file is adopted without a write" \
  || bad "ledger: an identical pre-ledger file is adopted without a write"

lt ours 'printf "old\n" > "$HOME/s"; pv_write role "$HOME/s" "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md"; echo "A=$PV_ACTION"'
{ grep -q 'A=updated' "$LT/ours/out" && [ ! -e "$(st ours)/preserved.tsv" ] && cmp -s "$FX/roles/r.md" "$LT/ours/d.md"; } \
  && ok "ledger: a file still holding what we wrote is updated quietly, nothing preserved" \
  || bad "ledger: a file still holding what we wrote is updated quietly, nothing preserved"

lt custom 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "my edit\n" > "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION S=$PV_SAVED"'
csaved="$(sed -n 's/.* S=//p' "$LT/custom/out")"
{ grep -q 'A=replaced-custom' "$LT/custom/out" && grep -q 'replaced your edited' "$LT/custom/out" \
  && [ "$(cat "$csaved" 2>/dev/null)" = "my edit" ] && cmp -s "$FX/roles/r.md" "$LT/custom/d.md" \
  && [ "$(wc -l < "$(st custom)/preserved.tsv")" -eq 1 ]; } \
  && ok "ledger: an edited file is saved to preserved/ before it's replaced, and the run says so" \
  || bad "ledger: an edited file is saved to preserved/ before it's replaced, and the run says so"

# R2: with a ledger row, matching an OLD shipped version is not "safe" — the
# user put it there after our write (a deliberate revert).
lt revert 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "v1\n" > "$HOME/d.md"; echo "V=$(pv_classify "$HOME/d.md" roles/r.md)"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION S=$PV_SAVED"'
rsaved="$(sed -n 's/.* S=//p' "$LT/revert/out")"
{ grep -q 'V=CUSTOM' "$LT/revert/out" && grep -q 'A=replaced-custom' "$LT/revert/out" && [ "$(cat "$rsaved" 2>/dev/null)" = "v1" ]; } \
  && ok "ledger: a deliberate revert to an older shipped version is CUSTOM, not SHIPPED" \
  || bad "ledger: a deliberate revert to an older shipped version is CUSTOM, not SHIPPED"

# SHIPPED could be a stale install or a deliberate revert; with no ledger row
# nothing can tell, so it's kept once (quietly) — and the next run is OURS.
lt shipped 'printf "v1\n" > "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"; printf "v3\n" > "$HOME/s"; pv_write role "$HOME/s" "$HOME/d.md" roles/r.md; echo "B=$PV_ACTION"'
{ grep -q 'A=updated' "$LT/shipped/out" && grep -q 'B=updated' "$LT/shipped/out" \
  && ! grep -q 'replaced your edited' "$LT/shipped/out" && [ "$(wc -l < "$(st shipped)/preserved.tsv")" -eq 1 ]; } \
  && ok "ledger: a pre-ledger shipped version updates quietly, kept once, then is OURS" \
  || bad "ledger: a pre-ledger shipped version updates quietly, kept once, then is OURS"

lt bootcustom 'printf "hand-made\n" > "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
{ grep -q 'A=replaced-custom' "$LT/bootcustom/out" && [ -s "$(st bootcustom)/preserved.tsv" ]; } \
  && ok "ledger: a pre-ledger file in no shipped version is preserved before replacement" \
  || bad "ledger: a pre-ledger file in no shipped version is preserved before replacement"

lt generated 'printf "hand-made\n" > "$HOME/d.sh"; pv_write gen "$PV_REPO/roles/r.md" "$HOME/d.sh"; echo "A=$PV_ACTION"'
grep -q "couldn't prove it was unedited" "$LT/generated/out" \
  && ok "ledger: a generated file with no history is preserved and reported honestly" \
  || bad "ledger: a generated file with no history is preserved and reported honestly"

lt symlink 'printf "dotfile\n" > "$HOME/target"; ln -s "$HOME/target" "$HOME/d.md"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
{ grep -q 'A=skipped-symlink' "$LT/symlink/out" && [ "$(cat "$LT/symlink/target")" = "dotfile" ] && [ -L "$LT/symlink/d.md" ]; } \
  && ok "ledger: a symlinked destination is never written through" \
  || bad "ledger: a symlinked destination is never written through"

lt delours 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; pv_delete "$HOME/d.md" toggled roles/r.md; echo "A=$PV_ACTION"'
{ grep -q 'A=removed' "$LT/delours/out" && [ ! -e "$LT/delours/d.md" ] && [ ! -e "$(st delours)/preserved.tsv" ] \
  && [ ! -s "$(st delours)/manifest.tsv" ]; } \
  && ok "ledger: deleting a file we wrote removes it and its ledger row, nothing preserved" \
  || bad "ledger: deleting a file we wrote removes it and its ledger row, nothing preserved"

lt delcustom 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "mine\n" > "$HOME/d.md"; pv_delete "$HOME/d.md" toggled roles/r.md; echo "S=$PV_SAVED"'
dsaved="$(sed -n 's/^S=//p' "$LT/delcustom/out")"
{ [ ! -e "$LT/delcustom/d.md" ] && [ "$(cat "$dsaved" 2>/dev/null)" = "mine" ]; } \
  && ok "ledger: deleting an edited file saves it to preserved/ first" \
  || bad "ledger: deleting an edited file saves it to preserved/ first"

# Lock: a live holder refuses a second writer; a dead holder is taken over.
lt lockdead 'mkdir -p "$AIGI_STATE_DIR/lock"; : > "$AIGI_STATE_DIR/lock/held"; printf "999999\nnot-a-start\n%s\n%s\n" "$(pv_host)" "$(date +%s)" > "$AIGI_STATE_DIR/lock/owner"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
grep -q 'A=created' "$LT/lockdead/out" \
  && ok "ledger: a lock left by a dead process is taken over" \
  || bad "ledger: a lock left by a dead process is taken over"
lt locklive 'mkdir -p "$AIGI_STATE_DIR/lock"; : > "$AIGI_STATE_DIR/lock/held"; printf "%s\n%s\n%s\n%s\n" "$PPID" "$(pv_proc_start "$PPID")" "$(pv_host)" "$(date +%s)" > "$AIGI_STATE_DIR/lock/owner"; if pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; then echo WROTE; else echo REFUSED; fi'
{ grep -q REFUSED "$LT/locklive/out" && [ ! -e "$LT/locklive/d.md" ]; } \
  && ok "ledger: a lock held by a live process refuses a second writer" \
  || bad "ledger: a lock held by a live process refuses a second writer"

# ps that can't report start times: a live holder must still refuse (fail closed).
lt nops 'mkdir -p "$HOME/bin"; printf "#!/bin/sh\nexit 1\n" > "$HOME/bin/ps"; chmod +x "$HOME/bin/ps"; PATH="$HOME/bin:$PATH"; mkdir -p "$AIGI_STATE_DIR/lock"; : > "$AIGI_STATE_DIR/lock/held"; printf "%s\n\n%s\n%s\n" "$PPID" "$(pv_host)" "$(date +%s)" > "$AIGI_STATE_DIR/lock/owner"; if pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; then echo WROTE; else echo REFUSED; fi'
grep -q REFUSED "$LT/nops/out" \
  && ok "ledger: with no usable ps, a live holder still refuses (fails closed)" \
  || bad "ledger: with no usable ps, a live holder still refuses (fails closed)"

# An owner read that comes back with a pid but no host or age (a torn read, or
# a damaged file) is not evidence of a 2h-old foreign lock: refuse, never reap.
lt lockpidonly 'mkdir -p "$AIGI_STATE_DIR/lock"; : > "$AIGI_STATE_DIR/lock/held"; printf "%s\n" "$PPID" > "$AIGI_STATE_DIR/lock/owner"; if pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; then echo WROTE; else echo REFUSED; fi'
{ grep -q REFUSED "$LT/lockpidonly/out" && [ ! -e "$LT/lockpidonly/d.md" ]; } \
  && ok "ledger: an owner with a pid but no host or age is refused, not reaped as ancient" \
  || bad "ledger: an owner with a pid but no host or age is refused, not reaped as ancient"

# Killed mid-acquire: a lock dir with no owner file, over a minute old, is reclaimed.
lt noowner 'mkdir -p "$AIGI_STATE_DIR/lock"; : > "$AIGI_STATE_DIR/lock/held"; touch -t 200001010000 "$AIGI_STATE_DIR/lock"; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"'
grep -q 'A=created' "$LT/noowner/out" \
  && ok "ledger: a lock left with no owner (killed mid-acquire) is reclaimed" \
  || bad "ledger: a lock left with no owner (killed mid-acquire) is reclaimed"

}

t_install_ledger_lock_races() {
ledger_fixture
echo "== install ledger: lock races =="
# The takeover race: two writers start against one stale lock. Each logs when
# it holds the lock and when it lets go; held periods must never overlap.
race_ok=1
for i in 1 2 3 4 5; do
  rh="$LT/race$i"; mkdir -p "$rh/state/lock"
  printf '999999\nx\n%s\n%s\n' "$(hostname 2>/dev/null | cut -d. -f1 | tr '[:upper:]' '[:lower:]')" "$(date +%s)" > "$rh/state/lock/owner"
  : > "$rh/state/lock/held"
  for w in a b; do
    # shellcheck disable=SC2030,SC2031
    ( export AIGI_STATE_DIR="$rh/state"
      # shellcheck source=lib/preserve.sh
      . "$LEDGER_LIB"
      if pv_lock 2>/dev/null; then echo "in $w" >> "$rh/log"; sleep 1; echo "out $w" >> "$rh/log"; pv_unlock; fi ) &
  done
  wait
  # Valid: in X, out X, (in Y, out Y). Invalid: two "in" lines in a row.
  awk '/^in/ { if (held) bad = 1; held = 1 } /^out/ { held = 0 } END { exit bad }' "$rh/log" 2>/dev/null || race_ok=0
  [ "$(grep -c '^in' "$rh/log" 2>/dev/null)" -ge 1 ] || race_ok=0
done
[ "$race_ok" = 1 ] \
  && ok "ledger: two writers racing for one stale lock never hold it at once (5 runs)" \
  || bad "ledger: two writers racing for one stale lock never hold it at once (5 runs)"

# The same race with a mkdir that always reports success, as uutils' did for
# swarm on ubuntu-26.04: the win must come from the shell's exclusive create.
LIEBIN="$LT/liebin"; mkdir -p "$LIEBIN"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in -*) ;; *) [ -d "$a" ] || /bin/mkdir -p -- "$a";; esac; done\nexit 0\n' > "$LIEBIN/mkdir"
chmod +x "$LIEBIN/mkdir"
lie_ok=1
for i in 1 2 3 4 5; do
  rh="$LT/lierace$i"; mkdir -p "$rh/state"
  for w in a b c; do
    # shellcheck disable=SC2030,SC2031
    ( export AIGI_STATE_DIR="$rh/state"; PATH="$LIEBIN:$PATH"
      # shellcheck source=lib/preserve.sh
      . "$LEDGER_LIB"
      if pv_lock 2>/dev/null; then echo "in $w" >> "$rh/log"; sleep 1; echo "out $w" >> "$rh/log"; pv_unlock; fi ) &
  done
  wait
  awk '/^in/ { if (held) bad = 1; held = 1 } /^out/ { held = 0 } END { exit bad }' "$rh/log" 2>/dev/null || lie_ok=0
  [ "$(grep -c '^in' "$rh/log" 2>/dev/null)" -ge 1 ] || lie_ok=0
done
[ "$lie_ok" = 1 ] \
  && ok "ledger: with a mkdir that always succeeds, racing writers still never hold the lock at once" \
  || bad "ledger: with a mkdir that always succeeds, racing writers still never hold the lock at once"

# A symlink that appears between the check and the write is replaced, never written through.
lt putlink 'printf "dotfile\n" > "$HOME/target"; ln -s "$HOME/target" "$HOME/d.md"; pv_put "$PV_REPO/roles/r.md" "$HOME/d.md"; echo done'
{ [ "$(cat "$LT/putlink/target")" = "dotfile" ] && [ ! -L "$LT/putlink/d.md" ]; } \
  && ok "ledger: the write itself (rename) never writes through a symlink" \
  || bad "ledger: the write itself (rename) never writes through a symlink"

lt pathid 'id="$(pv_pathid "/a/very/deep/$(printf "x%.0s" $(seq 1 300))/file.md")"; echo "ID=$id"'
grep -Eq '^ID=[0-9a-f]{16}$' "$LT/pathid/out" \
  && ok "ledger: path-ids are 16 hex chars however deep the path (NAME_MAX-safe)" \
  || bad "ledger: path-ids are 16 hex chars however deep the path (NAME_MAX-safe)"

# Role ports are generated, never committed: a stale-but-pristine port is
# recognized by re-rendering at historical commits, not flagged as an edit.
PFX="$LT/portrepo"; mkdir -p "$PFX/roles"
printf '#!/usr/bin/env bash\nmkdir -p roles/codex\ncp roles/r.md roles/codex/r.toml\n' > "$PFX/render-roles.sh"; chmod +x "$PFX/render-roles.sh"
printf 'p1\n' > "$PFX/roles/r.md"; git -C "$PFX" init -q; git -C "$PFX" add -A; git -C "$PFX" -c user.name=t -c user.email=t@t commit -qm p1
printf 'p2\n' > "$PFX/roles/r.md"; git -C "$PFX" -c user.name=t -c user.email=t@t commit -qam p2
lt ports 'export PV_REPO="'"$PFX"'"; printf "p1\n" > "$HOME/old.toml"; printf "hand\n" > "$HOME/mine.toml"; printf "p2\n" > "$HOME/new"
  pv_write role "$HOME/new" "$HOME/old.toml" render:roles; echo "A=$PV_ACTION"; pv_write role "$HOME/new" "$HOME/mine.toml" render:roles; echo "B=$PV_ACTION"'
{ grep -q 'A=updated' "$LT/ports/out" && grep -q 'B=replaced-custom' "$LT/ports/out"; } \
  && ok "ledger: a stale role port is recognized from re-rendered history; an edited one isn't" \
  || bad "ledger: a stale role port is recognized from re-rendered history; an edited one isn't"

}

t_install_ledger_real_writers() {
ledger_fixture
echo "== install ledger: real writers =="
# Real writers, end to end, in a throwaway HOME. Roles used to be overwritten
# with no backup at all (install-roles.sh); now the edit survives in preserved/.
RH="$LT/roles-home"; mkdir -p "$RH"
HOME="$RH" bash "$DIR/install-roles.sh" claude >/dev/null 2>&1
printf '\nmy local rule\n' >> "$RH/.claude/agents/refuter.md"
HOME="$RH" bash "$DIR/install-roles.sh" claude > "$LT/roles.out" 2>&1
{ cmp -s "$DIR/roles/refuter.md" "$RH/.claude/agents/refuter.md" \
  && grep -lq 'my local rule' "$RH/.ai/install-state/preserved/"* 2>/dev/null \
  && grep -q 'replaced your edited' "$LT/roles.out"; } \
  && ok "install-roles: an edited role is preserved, then reinstalled (no more silent overwrite)" \
  || bad "install-roles: an edited role is preserved, then reinstalled (no more silent overwrite)"
HOME="$RH" bash "$DIR/install-roles.sh" claude > "$LT/roles2.out" 2>&1
grep -q 'roles already current' "$LT/roles2.out" \
  && ok "install-roles: a second run changes nothing" \
  || bad "install-roles: a second run changes nothing"

# Playbooks: an edited playbook in a toggled-off section is saved, not just deleted.
PH="$LT/pb-home"; mkdir -p "$PH"
HOME="$PH" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
printf '\nmy playbook note\n' >> "$PH/.ai/orchestration.md"
HOME="$PH" AIGI_NO_USER_ENV=1 INC_ORCHESTRATION=n bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
{ [ ! -e "$PH/.ai/orchestration.md" ] && grep -lq 'my playbook note' "$PH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "customize --global: an edited playbook is preserved when its section is toggled off" \
  || bad "customize --global: an edited playbook is preserved when its section is toggled off"

# lm: another tool's `lm` binary is never replaced.
LH="$LT/lm-home"; mkdir -p "$LH/.local/bin"
printf '#!/bin/sh\necho someone-elses-lm\n' > "$LH/.local/bin/lm"
HOME="$LH" AIGI_NO_USER_ENV=1 INC_LOCAL_MODELS=y AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes > "$LT/lm.out" 2>&1
{ grep -q 'someone-elses-lm' "$LH/.local/bin/lm" && grep -q 'is not ours' "$LT/lm.out"; } \
  && ok "customize --global: a foreign lm binary is left alone" \
  || bad "customize --global: a foreign lm binary is left alone"

# swarm: installed unconditionally (even with local models off), tracked, never over a foreign binary.
SWI="$LT/swarm-home"; mkdir -p "$SWI"
HOME="$SWI" AIGI_NO_USER_ENV=1 INC_LOCAL_MODELS=n AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes > "$LT/swarm.out" 2>&1
{ cmp -s "$DIR/swarm" "$SWI/.local/bin/swarm" && [ -x "$SWI/.local/bin/swarm" ] && grep -q 'wrote ~/.local/bin/swarm' "$LT/swarm.out"; } \
  && ok "customize --global installs swarm to ~/.local/bin, executable, even with INC_LOCAL_MODELS=n" \
  || bad "customize --global installs swarm to ~/.local/bin, executable, even with INC_LOCAL_MODELS=n"
grep -q "$SWI/.local/bin/swarm" "$SWI/.ai/install-state/manifest.tsv" 2>/dev/null \
  && ok "customize --global records the swarm shim in the install ledger" \
  || bad "customize --global records the swarm shim in the install ledger"
HOME="$SWI" AIGI_NO_USER_ENV=1 INC_LOCAL_MODELS=n AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes > "$LT/swarm2.out" 2>&1
grep -q 'ok ~/.local/bin/swarm (up to date)' "$LT/swarm2.out" \
  && ok "customize --global: a second run leaves swarm up to date" \
  || bad "customize --global: a second run leaves swarm up to date"
SWF="$LT/swarm-foreign"; mkdir -p "$SWF/.local/bin"
printf '#!/bin/sh\necho someone-elses-swarm\n' > "$SWF/.local/bin/swarm"
HOME="$SWF" AIGI_NO_USER_ENV=1 AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes > "$LT/swarmf.out" 2>&1
{ grep -q 'someone-elses-swarm' "$SWF/.local/bin/swarm" && grep -q 'swarm is not ours' "$LT/swarmf.out"; } \
  && ok "customize --global: a foreign swarm binary is left alone" \
  || bad "customize --global: a foreign swarm binary is left alone"
HOME="$SWF" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
HOME="$SWI" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
{ grep -q 'someone-elses-swarm' "$SWF/.local/bin/swarm" && [ ! -e "$SWI/.local/bin/swarm" ]; } \
  && ok "uninstall removes our swarm shim and never a foreign one" \
  || bad "uninstall removes our swarm shim and never a foreign one"
HOME="$RH" bash "$DIR/install-roles.sh" codex >/dev/null 2>&1
printf '\n# my codex tweak\n' >> "$RH/.codex/agents/refuter.toml"
HOME="$RH" bash "$DIR/install-roles.sh" codex > "$LT/codex.out" 2>&1
{ cmp -s "$DIR/roles/codex/refuter.toml" "$RH/.codex/agents/refuter.toml" \
  && grep -lq 'my codex tweak' "$RH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "install-roles: an edited Codex port is preserved, then reinstalled" \
  || bad "install-roles: an edited Codex port is preserved, then reinstalled"

# Playbook edited while its section stays on: preserved, then replaced.
printf '\nmy web note\n' >> "$PH/.ai/web-preview.md"
HOME="$PH" AIGI_NO_USER_ENV=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
{ cmp -s "$DIR/playbooks/web-preview.md" "$PH/.ai/web-preview.md" \
  && grep -lq 'my web note' "$PH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "customize --global: an edited playbook is preserved, then reinstalled" \
  || bad "customize --global: an edited playbook is preserved, then reinstalled"

# Our own lm, edited: preserved, then reinstalled executable.
LO="$LT/lm-own"; mkdir -p "$LO"
HOME="$LO" AIGI_NO_USER_ENV=1 INC_LOCAL_MODELS=y AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
printf '\n# my lm tweak\n' >> "$LO/.local/bin/lm"
HOME="$LO" AIGI_NO_USER_ENV=1 INC_LOCAL_MODELS=y AIGI_NO_PROBE=1 bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
{ cmp -s "$DIR/lm" "$LO/.local/bin/lm" && [ -x "$LO/.local/bin/lm" ] \
  && grep -lq 'my lm tweak' "$LO/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "customize --global: our own edited lm is preserved, then reinstalled executable" \
  || bad "customize --global: our own edited lm is preserved, then reinstalled executable"

# Antigravity hook wrappers (generated by install-hooks.sh).
AH="$LT/ag-home"; mkdir -p "$AH/.gemini/antigravity-cli"
HOME="$AH" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1
printf '\n# my wrapper tweak\n' >> "$AH/.gemini/antigravity-cli/hooks/guard-bash.ag.sh"
HOME="$AH" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1
{ ! grep -q 'my wrapper tweak' "$AH/.gemini/antigravity-cli/hooks/guard-bash.ag.sh" \
  && [ -x "$AH/.gemini/antigravity-cli/hooks/guard-bash.ag.sh" ] \
  && grep -lq 'my wrapper tweak' "$AH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "install-hooks: an edited Antigravity wrapper is preserved, then regenerated" \
  || bad "install-hooks: an edited Antigravity wrapper is preserved, then regenerated"

# install.sh --unlock clears a stuck lock.
UH="$LT/unlock"; mkdir -p "$UH/.ai/install-state/lock"
HOME="$UH" bash "$DIR/install.sh" --unlock >/dev/null 2>&1
[ ! -e "$UH/.ai/install-state/lock" ] \
  && ok "install.sh --unlock clears a stuck install-state lock" \
  || bad "install.sh --unlock clears a stuck install-state lock"

# The sweep CLI (install-hooks.sh) was copied over with no backup.
SH="$LT/sweep-home"; mkdir -p "$SH/.claude"
HOME="$SH" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
printf '\n# my tweak\n' >> "$SH/.ai/worktree-sweep.sh"
HOME="$SH" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
{ cmp -s "$DIR/hooks/worktree-reap.sh" "$SH/.ai/worktree-sweep.sh" && [ -x "$SH/.ai/worktree-sweep.sh" ] \
  && grep -lq 'my tweak' "$SH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "install-hooks: an edited sweep CLI is preserved, then reinstalled executable" \
  || bad "install-hooks: an edited sweep CLI is preserved, then reinstalled executable"

# ---- install ledger, phases 2–3: decide, don't only save ----------------------
# Pins, [k] that sticks, the attended resolve pass, the append-merge and its
# canonical part, --plan/--resolve, last-run.json, ~/AGENTS.md's own rungs and
# routing, the AI check's advice, and the uninstall side (PLAN §18).
}

t_install_ledger_phases_2_3() {
ledger_fixture
echo "== install ledger, phases 2–3 =="

lt pin 'pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "mine\n" > "$HOME/d.md"; pv_do_pin "$HOME/d.md" 2>/dev/null; pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION V=$PV_VERDICT"'
{ grep -q 'A=pinned V=PINNED' "$LT/pin/out" && grep -qx 'mine' "$LT/pin/d.md"; } \
  && ok "ledger: a pinned file is never written" \
  || bad "ledger: a pinned file is never written"

# [k] holds until upstream changes again; then it's a question again (A5).
lt kept 'printf "v3\n" > "$HOME/v3"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "mine\n" > "$HOME/d.md"
  AIGI_ON_CONFLICT=keep pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "B=$PV_ACTION $PV_VERDICT"
  pv_write role "$HOME/v3" "$HOME/d.md" roles/r.md; echo "C=$PV_ACTION $PV_VERDICT"'
{ grep -q 'A=kept-custom' "$LT/kept/out" && grep -q 'B=kept KEPT' "$LT/kept/out" \
  && grep -q 'C=replaced-custom CUSTOM' "$LT/kept/out" && grep -qx v3 "$LT/kept/d.md"; } \
  && ok "ledger: [k] keeps your file until upstream changes again, then it's CUSTOM" \
  || bad "ledger: [k] keeps your file until upstream changes again, then it's CUSTOM"

# Attended: the edited file is parked untouched, then asked about once.
lt park 'printf "r\n" > "$HOME/ans"; export AIGI_UNATTENDED=0 AIGI_TTY="$HOME/ans"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "mine\n" > "$HOME/d.md"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; echo "A=$PV_ACTION"; echo "D=$(cat "$HOME/d.md")"
  pv_resolve_parked; echo "E=$(cat "$HOME/d.md")"'
{ grep -q 'A=parked' "$LT/park/out" && grep -q 'D=mine' "$LT/park/out" && grep -q 'E=v2' "$LT/park/out" \
  && grep -lq '^mine$' "$(st park)/preserved/"* 2>/dev/null; } \
  && ok "ledger: attended, an edited file is left alone until the end-of-run question" \
  || bad "ledger: attended, an edited file is left alone until the end-of-run question"

lt parkx 'printf "x\n" > "$HOME/ans"; export AIGI_UNATTENDED=0 AIGI_TTY="$HOME/ans"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; printf "mine\n" > "$HOME/d.md"
  pv_write role "$PV_REPO/roles/r.md" "$HOME/d.md" roles/r.md; pv_resolve_parked; echo "E=$(cat "$HOME/d.md")"
  tail -n 1 "$AIGI_RUN_DIR/actions.tsv" | cut -f4'
{ grep -q 'E=mine' "$LT/parkx/out" && grep -qx 'left' "$LT/parkx/out"; } \
  && ok "ledger: [x] stops and leaves the edited file untouched" \
  || bad "ledger: [x] stops and leaves the edited file untouched"

# Pre-ledger append: a copy tuned from an OLD shipped version, with no ledger
# row, keeps only the person's lines. Basing the diff on the new version would
# count every line the release changed since as "yours" and carry stale rules
# forward in the preserved block forever.
NFX="$LT/nearrepo"; mkdir -p "$NFX/pb"; git -C "$NFX" init -q
printf 'head\nold rule A\nold rule B\ntail\n' > "$NFX/pb/p.md"; git -C "$NFX" add -A; git -C "$NFX" -c user.name=t -c user.email=t@t commit -qm v1
printf 'head\nnew rule A\nnew rule B\ntail\n' > "$NFX/pb/p.md"; git -C "$NFX" -c user.name=t -c user.email=t@t commit -qam v2
lt nearbase 'export PV_REPO="'"$NFX"'" AIGI_ON_CONFLICT=append AIGI_UNATTENDED=1
  git -C "$PV_REPO" show HEAD~1:pb/p.md > "$HOME/p.md"; printf "my tuned line\n" >> "$HOME/p.md"
  pv_write playbook "$PV_REPO/pb/p.md" "$HOME/p.md" pb/p.md; echo "A=$PV_ACTION"
  sed -n "/aigi:preserved begin/,/aigi:preserved end/p" "$HOME/p.md"'
{ grep -q 'A=appended' "$LT/nearbase/out" && grep -q 'my tuned line' "$LT/nearbase/out" \
  && ! grep -q 'old rule' "$LT/nearbase/out"; } \
  && ok "ledger: a pre-ledger append keeps only your lines, diffed against the nearest shipped version" \
  || bad "ledger: a pre-ledger append keeps only your lines, diffed against the nearest shipped version"

# Append: your lines land in one preserved block, carried forward byte for
# byte, never nested; editing inside the block doesn't make the file yours.
lt append 'printf "v2\nb\nc\nd\n" > "$HOME/s"; printf "v3\nb\nc\nd\n" > "$HOME/v3"; export AIGI_ON_CONFLICT=append
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "my line\n" >> "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "A=$PV_ACTION"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "B=$PV_ACTION"
  sed -i.x "s/my line/my edited line/" "$HOME/p.md"
  pv_write playbook "$HOME/v3" "$HOME/p.md"; echo "C=$PV_ACTION $PV_VERDICT"
  printf "another\n" >> "$HOME/v3"; pv_write playbook "$HOME/v3" "$HOME/p.md"; echo "D=$PV_ACTION"'
{ grep -q 'A=appended' "$LT/append/out" && grep -q 'B=current' "$LT/append/out" \
  && grep -q 'C=updated OURS' "$LT/append/out" && grep -q 'D=updated' "$LT/append/out" \
  && [ "$(grep -c 'aigi:preserved begin' "$LT/append/p.md")" = 1 ] \
  && grep -qx 'my edited line' "$LT/append/p.md" && [ "$(head -n 1 "$LT/append/p.md")" = v3 ]; } \
  && ok "ledger: [a] keeps your lines in one preserved block that later installs carry forward" \
  || bad "ledger: [a] keeps your lines in one preserved block that later installs carry forward"

lt damaged 'printf "v2\nb\nc\nd\n" > "$HOME/s"; export AIGI_ON_CONFLICT=append
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "my line\n" >> "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "A=$PV_ACTION"
  printf "<!-- aigi:preserved begin — stray\n" >> "$HOME/p.md"; echo "V=$(pv_classify "$HOME/p.md" "" playbook "$HOME/s")"'
{ grep -q 'A=appended' "$LT/damaged/out" && grep -q 'V=CUSTOM' "$LT/damaged/out"; } \
  && ok "ledger: a damaged preserved block is CUSTOM, never guessed at" \
  || bad "ledger: a damaged preserved block is CUSTOM, never guessed at"

lt roleappend 'printf "v2\nb\nc\nd\n" > "$HOME/s"; export AIGI_ON_CONFLICT=append
  pv_write role "$HOME/s" "$HOME/d.md"; printf "my line\n" >> "$HOME/d.md"
  pv_write role "$HOME/s" "$HOME/d.md"; echo "A=$PV_ACTION"'
{ grep -q 'A=replaced-custom' "$LT/roleappend/out" && grep -q "can't append" "$LT/roleappend/out"; } \
  && ok "ledger: a role file never takes an appended block (D6) — it's replaced, yours saved" \
  || bad "ledger: a role file never takes an appended block (D6) — it's replaced, yours saved"

# model-routing.md: the generated block is /update-model-routing's, so a
# changed block doesn't make the file look edited (E6).
lt routing 'printf "stable v1\n<!-- generated:begin -->\nmodels A\n<!-- generated:end -->\n" > "$HOME/new1"
  pv_write model-routing "$HOME/new1" "$HOME/mr.md"
  printf "stable v1\n<!-- generated:begin -->\nmodels B\n<!-- generated:end -->\n" > "$HOME/mr.md"
  printf "stable v2\n<!-- generated:begin -->\nmodels B\n<!-- generated:end -->\n" > "$HOME/new2"
  pv_write model-routing "$HOME/new2" "$HOME/mr.md"; echo "A=$PV_ACTION $PV_VERDICT"'
grep -q 'A=updated OURS' "$LT/routing/out" \
  && ok "ledger: model-routing.md is compared outside its generated block" \
  || bad "ledger: model-routing.md is compared outside its generated block"

# The AI check is advice: a stub says "not covered", the run still replaces
# unattended (D7), and the verdict is recorded. Malformed output is no verdict.
AISTUB="$LT/ai-stub.sh"
cat > "$AISTUB" <<'STUB'
cat >/dev/null
echo '{"covered": false, "reason": "stub says no"}'
STUB
lt aicheck 'export AIGI_AI_CHECK=command AIGI_AI_CHECK_CMD="sh '"$AISTUB"'"
  printf "v2\nb\nc\nd\n" > "$HOME/s"
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "my line\n" >> "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "A=$PV_ACTION AI=$PV_AI"
  AIGI_AI_CHECK_CMD="echo not json"; printf "again\n" >> "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "B=$PV_AI"'
{ grep -q 'A=replaced-custom AI=not covered: stub says no' "$LT/aicheck/out" \
  && grep -q 'B=skipped: no valid verdict' "$LT/aicheck/out"; } \
  && ok "ledger: the AI check only advises, and malformed output counts as no verdict" \
  || bad "ledger: the AI check only advises, and malformed output counts as no verdict"

lt contra 'export AIGI_ON_CONFLICT=append
  printf -- "# P\n\n- **Cite sources.** Always.\n- b\n" > "$HOME/new1"; printf -- "# P\n\n- **Cite sources.** Sometimes.\n- b\n" > "$HOME/new2"
  pv_write playbook "$HOME/new1" "$HOME/p.md"; printf -- "- **Cite sources.** With file:line.\n" >> "$HOME/p.md"
  pv_write playbook "$HOME/new2" "$HOME/p.md"; echo "A=$PV_ACTION"'
{ grep -q 'A=appended' "$LT/contra/out" && grep -q 'also appears in the new version' "$LT/contra/out"; } \
  && ok "ledger: a kept rule whose headline the new version rewords is flagged" \
  || bad "ledger: a kept rule whose headline the new version rewords is flagged"

# ~/AGENTS.md: SHIPPED means "a render of a recent commit with today's
# layers", and [a] routes your lines into extras.local.md, then re-renders.
RX="$LT/render-repo"; mkdir -p "$RX"; git -C "$RX" init -q
printf '#!/bin/sh\n[ "$1" = --print ] && { cat "$(dirname "$0")/template.md"; [ -f "$(dirname "$0")/extras.local.md" ] && cat "$(dirname "$0")/extras.local.md"; }\nexit 0\n' > "$RX/customize.sh"
chmod +x "$RX/customize.sh"
printf 'rules v1\nb\nc\nd\n' > "$RX/template.md"; git -C "$RX" add -A; git -C "$RX" -c user.name=t -c user.email=t@t commit -qm v1
printf 'rules v2\nb\nc\nd\n' > "$RX/template.md"; git -C "$RX" -c user.name=t -c user.email=t@t commit -qam v2
lt render 'export PV_REPO="'"$RX"'" DIR="'"$RX"'" PV_LAYERS_DIR="'"$RX"'"
  printf "rules v1\nb\nc\nd\n" > "$HOME/A.md"; (cd "$PV_REPO" && ./customize.sh --print) > "$HOME/new"
  pv_write render "$HOME/new" "$HOME/A.md" render:agents; echo "A=$PV_ACTION $PV_VERDICT"
  printf "my rule\n" >> "$HOME/A.md"; AIGI_ON_CONFLICT=append pv_write render "$HOME/new" "$HOME/A.md" render:agents
  echo "B=$PV_ACTION"; echo "X=$(grep -c "my rule" "$PV_REPO/extras.local.md")"; echo "R=$(grep -c "my rule" "$HOME/A.md")"'
{ grep -q 'A=updated SHIPPED' "$LT/render/out" && grep -q 'B=appended' "$LT/render/out" \
  && grep -q 'X=1' "$LT/render/out" && grep -q 'R=1' "$LT/render/out" \
  && grep -q '^## Preserved from ~/AGENTS.md' "$RX/extras.local.md"; } \
  && ok "ledger: ~/AGENTS.md recognizes an old render, and [a] moves your lines into extras.local.md" \
  || bad "ledger: ~/AGENTS.md recognizes an old render, and [a] moves your lines into extras.local.md"

# From a linked worktree, routed lines land in the primary checkout's extras,
# which that worktree's render can't see — so ~/AGENTS.md is left alone rather
# than recorded as carrying lines it doesn't.
git -C "$RX" worktree add -q "$LT/render-wt" 2>/dev/null
lt renderwt 'export PV_REPO="'"$LT/render-wt"'" DIR="'"$LT/render-wt"'" PV_LAYERS_DIR="'"$LT/render-wt"'"
  (cd "$DIR" && ./customize.sh --print) > "$HOME/new"; cp "$HOME/new" "$HOME/A.md"
  pv_write render "$HOME/new" "$HOME/A.md" render:agents; printf "wt rule\n" >> "$HOME/A.md"
  AIGI_ON_CONFLICT=append pv_write render "$HOME/new" "$HOME/A.md" render:agents; echo "B=$PV_ACTION"
  echo "R=$(grep -c "wt rule" "$HOME/A.md")"'
{ grep -q 'B=failed' "$LT/renderwt/out" && grep -q 'R=1' "$LT/renderwt/out" \
  && grep -qx 'wt rule' "$RX/extras.local.md" && grep -q 'renders without them' "$LT/renderwt/out"; } \
  && ok "ledger: routed lines a worktree's render can't see leave ~/AGENTS.md alone, and say why" \
  || bad "ledger: routed lines a worktree's render can't see leave ~/AGENTS.md alone, and say why"

}

t_install_ledger_phases_2_3_end_to_end_and_regressions() {
ledger_fixture
echo "== install ledger, phases 2–3: end to end and regressions =="
# End to end, through install.sh: a second run changes nothing, --plan writes
# nothing, last-run.json is valid, and --resolve --append brings a replaced
# edit back.
EH="$LT/e2e"; mkdir -p "$EH/.gemini/antigravity-cli"   # as on a machine with agy installed
HOME="$EH" bash "$DIR/install.sh" --yes >/dev/null 2>&1
HOME="$EH" bash "$DIR/install.sh" --yes >/dev/null 2>&1
{ jq -e '.files | length > 0' "$EH/.ai/install-state/last-run.json" >/dev/null 2>&1 \
  && [ "$(jq '[.files[] | select(.action != "current")] | length' "$EH/.ai/install-state/last-run.json")" = 0 ]; } \
  && ok "install.sh: a second --yes changes no ledgered file, and last-run.json says so" \
  || bad "install.sh: a second --yes changes no ledgered file, and last-run.json says so"
find "$EH" -exec ls -ld {} + 2>/dev/null | sort > "$LT/e2e.before"
HOME="$EH" bash "$DIR/install.sh" --plan > "$LT/e2e.plan" 2>&1
find "$EH" -exec ls -ld {} + 2>/dev/null | sort > "$LT/e2e.after"
{ cmp -s "$LT/e2e.before" "$LT/e2e.after" && grep -q 'CURRENT  current' "$LT/e2e.plan"; } \
  && ok "install.sh --plan classifies every ledgered file and writes nothing" \
  || bad "install.sh --plan classifies every ledgered file and writes nothing"
printf '\n- **My playbook rule.** Mine.\n' >> "$EH/.ai/orchestration.md"
HOME="$EH" bash "$DIR/install.sh" --yes > "$LT/e2e.r3" 2>&1
{ ! grep -q 'My playbook rule' "$EH/.ai/orchestration.md" \
  && grep -q "recover: ./install.sh --resolve $EH/.ai/orchestration.md --append" "$LT/e2e.r3" \
  && jq -e --arg p "$EH/.ai/orchestration.md" '.files[] | select(.path == $p) | .action == "replaced-custom" and (.recover | test("--append"))' \
       "$EH/.ai/install-state/last-run.json" >/dev/null 2>&1; } \
  && ok "install.sh --yes: an edited playbook is replaced and its recovery command is reported" \
  || bad "install.sh --yes: an edited playbook is replaced and its recovery command is reported"
HOME="$EH" bash "$DIR/install.sh" --resolve "$EH/.ai/orchestration.md" --append >/dev/null 2>&1
HOME="$EH" bash "$DIR/install.sh" --resolve --append > "$LT/e2e.r4" 2>&1
{ grep -q 'My playbook rule' "$EH/.ai/orchestration.md" && grep -q 'aigi:preserved begin' "$EH/.ai/orchestration.md" \
  && grep -q 'Nothing to resolve' "$LT/e2e.r4"; } \
  && ok "install.sh --resolve --append adds a replaced edit back, once" \
  || bad "install.sh --resolve --append adds a replaced edit back, once"
HOME="$EH" bash "$DIR/install.sh" --yes >/dev/null 2>&1
[ "$(jq -r --arg p "$EH/.ai/orchestration.md" '.files[] | select(.path == $p) | .action' "$EH/.ai/install-state/last-run.json")" = current ] \
  && ok "install.sh: a resolved append stays put on the next install" \
  || bad "install.sh: a resolved append stays put on the next install"

# Hook scripts are ledgered now: an edit is preserved, not a rotating .bak.*.
printf '\n# my hook tweak\n' >> "$EH/.claude/hooks/guard-bash.sh"
printf '#!/bin/sh\n# my own scorecard\n' > "$EH/.claude/hooks/scorecard.sh"
HOME="$EH" bash "$DIR/install-hooks.sh" claude >/dev/null 2>&1
{ cmp -s "$DIR/hooks/guard-bash.sh" "$EH/.claude/hooks/guard-bash.sh" && [ -x "$EH/.claude/hooks/guard-bash.sh" ] \
  && ! ls "$EH/.claude/hooks/"guard-bash.sh.bak.* >/dev/null 2>&1 && [ ! -e "$EH/.claude/hooks/scorecard.sh" ] \
  && grep -lq 'my hook tweak' "$EH/.ai/install-state/preserved/"* && grep -lq 'my own scorecard' "$EH/.ai/install-state/preserved/"*; } \
  && ok "install-hooks: edited and retired hook scripts go through the ledger" \
  || bad "install-hooks: edited and retired hook scripts go through the ledger"

# E1: no terminal and no --yes is unattended, and an unattended run renders.
NH="$LT/notty"; mkdir -p "$NH"
HOME="$NH" AIGI_UNATTENDED=1 bash "$CUSTOMIZE" --global > "$LT/notty.out" 2>&1
{ [ -s "$NH/AGENTS.md" ] && ! grep -q 'Aborted' "$LT/notty.out"; } \
  && ok "customize --global: an unattended run without --yes renders instead of aborting" \
  || bad "customize --global: an unattended run without --yes renders instead of aborting"

# Uninstall: an edited role is preserved before removal, and a pointer gets
# back the original we first displaced.
UH2="$LT/uninst"; mkdir -p "$UH2/.codex"; printf 'my own codex notes\n' > "$UH2/.codex/AGENTS.md"
HOME="$UH2" bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
HOME="$UH2" bash "$DIR/install-roles.sh" claude >/dev/null 2>&1
printf '\nmy role note\n' >> "$UH2/.claude/agents/refuter.md"
HOME="$UH2" bash "$DIR/uninstall.sh" claude codex > "$LT/uninst.out" 2>&1
{ [ ! -e "$UH2/.claude/agents/refuter.md" ] && grep -lq 'my role note' "$UH2/.ai/install-state/preserved/"* \
  && grep -qx 'my own codex notes' "$UH2/.codex/AGENTS.md" && grep -q 'original it had before the install' "$LT/uninst.out"; } \
  && ok "uninstall: edited roles are preserved, and a pointer path gets its first original back" \
  || bad "uninstall: edited roles are preserved, and a pointer path gets its first original back"

# Regressions from the in-tool refuter of phases 2–3 (2026-10-18), one per
# confirmed break.
# 1. A checkout with only some layers must not drop the others, or delete the
#    only saved copy of extras.local.md.
LA="$LT/layers-a"; LB="$LT/layers-b"; LHM="$LT/layers-home"; mkdir -p "$LA" "$LB" "$LHM"
(cd "$DIR" && git ls-files -z | xargs -0 tar -cf -) | tar -xf - -C "$LA"
cp -R "$LA/." "$LB/"
printf 'NAME="Layer Test"\n' > "$LA/my-context.env"; cp "$LA/my-context.env" "$LB/my-context.env"
printf '## Mine\n\nUNIQUE-EXTRAS-LINE-42\n' > "$LA/extras.local.md"
( unset AIGI_NO_USER_ENV; HOME="$LHM" bash "$LA/customize.sh" --global --yes ) >/dev/null 2>&1
rm -rf "$LA"
( unset AIGI_NO_USER_ENV; HOME="$LHM" bash "$LB/customize.sh" --global --yes ) > "$LT/layers.out" 2>&1
{ grep -q 'UNIQUE-EXTRAS-LINE-42' "$LHM/AGENTS.md" && grep -q 'UNIQUE-EXTRAS-LINE-42' "$LHM/.ai/install-state/layers/extras.local.md" \
  && grep -q 'has no extras.local.md' "$LT/layers.out"; } \
  && ok "customize --global: a checkout missing one layer uses its saved copy, never deletes it" \
  || bad "customize --global: a checkout missing one layer uses its saved copy, never deletes it"

# 2. --resolve --keep must not overwrite an edit made inside the preserved block.
lt keepblock 'printf "v2\nb\nc\nd\n" > "$HOME/s"
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "L1\n" >> "$HOME/p.md"
  AIGI_ON_CONFLICT=append pv_write playbook "$HOME/s" "$HOME/p.md"
  awk "NR == 1 { print; print \"OUTSIDE\"; next } { print }" "$HOME/p.md" > "$HOME/p.t" && mv "$HOME/p.t" "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "A=$PV_ACTION"
  awk "{ sub(/^L1$/, \"B2\"); print }" "$HOME/p.md" > "$HOME/p.t" && mv "$HOME/p.t" "$HOME/p.md"
  pv_resolve_cmd keep "$HOME/p.md"; echo "B=$(grep -c "^B2$" "$HOME/p.md")"'
{ grep -q 'A=replaced-custom' "$LT/keepblock/out" && grep -q 'B=1' "$LT/keepblock/out" \
  && grep -q 'changed since it was replaced' "$LT/keepblock/out"; } \
  && ok "ledger: --resolve --keep refuses to overwrite an edit inside the preserved block" \
  || bad "ledger: --resolve --keep refuses to overwrite an edit inside the preserved block"

# 3. Lines an install already appended aren't appended again by --resolve.
lt noduplicate 'printf "v2\nb\nc\nd\n" > "$HOME/s"
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "DOUBLE-ME\n" >> "$HOME/p.md"
  AIGI_ON_CONFLICT=append pv_write playbook "$HOME/s" "$HOME/p.md"
  pv_resolve_cmd append; echo "N=$(grep -c "^DOUBLE-ME$" "$HOME/p.md")"'
grep -q 'N=1' "$LT/noduplicate/out" \
  && ok "ledger: --resolve --append doesn't double lines an install already kept" \
  || bad "ledger: --resolve --append doesn't double lines an install already kept"

# 4. After an uninstall the settings file is still known, so a rule you add
#    yourself isn't adopted as ours by the reinstall and removed by the next uninstall.
SLH="$LT/sl-known"; mkdir -p "$SLH/.claude"
SLK="$(jq -r '.permissions | to_entries[0].key' "$DIR/settings-permissions.snippet.json")"
SLV="$(jq -r '.permissions | to_entries[0].value[0]' "$DIR/settings-permissions.snippet.json")"
HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
HOME="$SLH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
jq --arg k "$SLK" --arg v "$SLV" '.permissions[$k] = [$v]' "$SLH/.claude/settings.json" > "$SLH/s.t" 2>/dev/null \
  || printf '{"permissions":{"%s":["%s"]}}\n' "$SLK" "$SLV" > "$SLH/s.t"
mv "$SLH/s.t" "$SLH/.claude/settings.json"
HOME="$SLH" bash "$DIR/install-settings.sh" claude >/dev/null 2>&1
HOME="$SLH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
jq -e --arg k "$SLK" --arg v "$SLV" '.permissions[$k] | index($v) != null' "$SLH/.claude/settings.json" >/dev/null 2>&1 \
  && ok "settings ledger: a rule you add after an uninstall survives reinstall + uninstall" \
  || bad "settings ledger: a rule you add after an uninstall survives reinstall + uninstall"

# 5. An uninstall hands back the original you had before THAT install.
OH="$LT/orig-home"; mkdir -p "$OH/.claude"; printf 'ORIGINAL-A\n' > "$OH/.claude/CLAUDE.md"
HOME="$OH" bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1; HOME="$OH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
o1="$(cat "$OH/.claude/CLAUDE.md" 2>/dev/null)"; printf 'NEWER-A2\n' > "$OH/.claude/CLAUDE.md"
HOME="$OH" bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1; HOME="$OH" bash "$DIR/uninstall.sh" claude >/dev/null 2>&1
{ [ "$o1" = ORIGINAL-A ] && grep -qx 'NEWER-A2' "$OH/.claude/CLAUDE.md"; } \
  && ok "uninstall: a pointer gets back the file it held before the latest install" \
  || bad "uninstall: a pointer gets back the file it held before the latest install"

# 6. A command file named like a skill is saved before install-skills removes it.
CH="$LT/cmd-home"; mkdir -p "$CH/.claude/commands"; printf 'my own pr notes\n' > "$CH/.claude/commands/pr.md"
HOME="$CH" bash "$DIR/install-skills.sh" claude >/dev/null 2>&1
{ [ ! -e "$CH/.claude/commands/pr.md" ] && grep -lq 'my own pr notes' "$CH/.ai/install-state/preserved/"* 2>/dev/null; } \
  && ok "install-skills: your command file with a skill's name is saved before it's removed" \
  || bad "install-skills: your command file with a skill's name is saved before it's removed"

# Regressions from the cross-family (agy) review of phases 2–3 (2026-10-18).
# a. last-run.json strings escape a backslash, so a path with one stays valid JSON.
lt jsonesc 'printf "\"%s\"\n" "$(pv_json_str "a\\b\"c")" > "$HOME/j"'
[ "$(jq -r . "$LT/jsonesc/j" 2>/dev/null)" = 'a\b"c' ] \
  && ok "ledger: JSON strings escape backslashes and quotes" \
  || bad "ledger: JSON strings escape backslashes and quotes ($(cat "$LT/jsonesc/j" 2>/dev/null))"

# b. --resolve --append on a playbook with a preserved block adds the edit made
#    outside it back, and the block (carried through the replace) stays once.
lt appendblock 'printf "v2\nb\nc\nd\n" > "$HOME/s"
  pv_write playbook "$HOME/s" "$HOME/p.md"; printf "BLOCKLINE\n" >> "$HOME/p.md"
  AIGI_ON_CONFLICT=append pv_write playbook "$HOME/s" "$HOME/p.md"
  awk "NR == 1 { print; print \"OUTSIDE-EDIT\"; next } { print }" "$HOME/p.md" > "$HOME/p.t" && mv "$HOME/p.t" "$HOME/p.md"
  pv_write playbook "$HOME/s" "$HOME/p.md"; echo "A=$PV_ACTION O=$(grep -c "^OUTSIDE-EDIT$" "$HOME/p.md")"
  pv_resolve_cmd append "$HOME/p.md"
  echo "O2=$(grep -c "^OUTSIDE-EDIT$" "$HOME/p.md") B=$(grep -c "^BLOCKLINE$" "$HOME/p.md")"'
{ grep -q 'A=replaced-custom O=0' "$LT/appendblock/out" && grep -q 'O2=1 B=1' "$LT/appendblock/out"; } \
  && ok "ledger: --resolve --append restores an edit outside a playbook's preserved block" \
  || bad "ledger: --resolve --append restores an edit outside a playbook's preserved block"

# c. The install-policy queries read the saved layers too, so a checkout
#    without my-context.env doesn't quietly drop your INSTALL_ON_CONFLICT.
QHM="$LT/query-home"; mkdir -p "$QHM"
printf 'INSTALL_ON_CONFLICT="keep"\n' > "$LB/my-context.env"
( unset AIGI_NO_USER_ENV; HOME="$QHM" bash "$LB/customize.sh" --global --yes ) >/dev/null 2>&1
rm -f "$LB/my-context.env"
qv="$( unset AIGI_NO_USER_ENV; HOME="$QHM" bash "$LB/customize.sh" --on-conflict 2>"$LT/query.err" )"
{ [ "$qv" = keep ] && [ ! -s "$LT/query.err" ]; } \
  && ok "customize --on-conflict answers from the saved layers, quietly" \
  || bad "customize --on-conflict answers from the saved layers, quietly (got '$qv')"

# d. Where symlinks fail, ~/.codex/AGENTS.md is a copy; uninstall still knows
#    it's ours and hands back the original.
CXH="$LT/codex-copy"; mkdir -p "$CXH/.codex"; printf 'codex original\n' > "$CXH/.codex/AGENTS.md"
HOME="$CXH" bash "$CUSTOMIZE" --global --yes >/dev/null 2>&1
rm -f "$CXH/.codex/AGENTS.md"; cp "$CXH/AGENTS.md" "$CXH/.codex/AGENTS.md"
HOME="$CXH" bash "$DIR/uninstall.sh" codex >/dev/null 2>&1
grep -qx 'codex original' "$CXH/.codex/AGENTS.md" \
  && ok "uninstall: a copied Codex pointer is recognised and its original restored" \
  || bad "uninstall: a copied Codex pointer is recognised and its original restored"

# A resolve mode without --resolve is an error, not a silent full install.
HOME="$LT/flag-home" bash "$DIR/install.sh" --keep > "$LT/flag.out" 2>&1 && fk=0 || fk=1
{ [ "$fk" = 1 ] && grep -q 'only goes with --resolve' "$LT/flag.out" && [ ! -e "$LT/flag-home/AGENTS.md" ]; } \
  && ok "install.sh: --keep without --resolve is refused, not ignored" \
  || bad "install.sh: --keep without --resolve is refused, not ignored"

# ---- entries the harness didn't write -------------------------------------------
# A hooks file belongs to its user: handlers and matcher groups this repo never
# wrote must survive an install, a re-install and an uninstall, unchanged.
# Fixtures use an arbitrary tool path; no installed software is involved.
FH="$LT/foreign-hooks"; rm -rf "$FH"; mkdir -p "$FH"
FOREIGN_CMD='/usr/local/bin/some-tool hook'
OURS_RE='/(guard-paths|guard-bash|format-edited|log-tool|quality-nudge|worktree-reap|load-memory|autonomy-reminder|precompact-archive|log-session-end)(\.ag)?\.sh'
# fh_ours_gone <file>: none of our scripts is left wired.
fh_ours_gone() { ! jq -e --arg re "$OURS_RE" '[.. | .command? // empty | select(type == "string" and test($re))] | length > 0' "$1" >/dev/null 2>&1; }

# Codex: nested {matcher, hooks:[...]} groups, plus an event name we never use.
FHC="$FH/codex"; mkdir -p "$FHC/.codex"
CXG1="$(jq -nc --arg c "$FOREIGN_CMD" '{matcher:"Bash|SomeTool",hooks:[{type:"command",command:$c,timeout:5}]}')"
CXG2="$(jq -nc --arg c "$FOREIGN_CMD" '{hooks:[{type:"command",command:$c}]}')"
jq -n --argjson a "$CXG1" --argjson b "$CXG2" '{toolSetting:{keep:true},hooks:{PreToolUse:[$a],Stop:[$b],SomeToolEvent:[$b]}}' > "$FHC/.codex/hooks.json"
HOME="$FHC" bash "$DIR/install-hooks.sh" codex >/dev/null 2>&1
fc1="$(jq -c . "$FHC/.codex/hooks.json")"
HOME="$FHC" bash "$DIR/install-hooks.sh" codex >/dev/null 2>&1
fc2="$(jq -c . "$FHC/.codex/hooks.json")"
{ jq -e --argjson a "$CXG1" --argjson b "$CXG2" '
    ([.hooks.PreToolUse[] | select(. == $a)] | length == 1)
    and ([.hooks.Stop[] | select(. == $b)] | length == 1)
    and (.hooks.SomeToolEvent == [$b]) and (.toolSetting == {keep:true})' "$FHC/.codex/hooks.json" >/dev/null 2>&1 \
  && [ "$fc1" = "$fc2" ] && ! fh_ours_gone "$FHC/.codex/hooks.json"; } \
  && ok "install-hooks codex: a foreign handler, matcher group, event and top-level key survive install and re-install" \
  || bad "install-hooks codex: a foreign handler, matcher group, event and top-level key survive install and re-install"
HOME="$FHC" bash "$DIR/uninstall.sh" codex >/dev/null 2>&1
{ jq -e --argjson a "$CXG1" --argjson b "$CXG2" '
    .hooks == {PreToolUse:[$a],Stop:[$b],SomeToolEvent:[$b]} and (.toolSetting == {keep:true})' "$FHC/.codex/hooks.json" >/dev/null 2>&1 \
  && fh_ours_gone "$FHC/.codex/hooks.json"; } \
  && ok "uninstall codex: only our hooks leave; the foreign handler and groups remain as written" \
  || bad "uninstall codex: only our hooks leave; the foreign handler and groups remain as written"

# Cursor: flat entries (one with a matcher), a custom event, top-level version.
FHU="$FH/cursor"; mkdir -p "$FHU/.cursor"
CUE1="$(jq -nc --arg c "$FOREIGN_CMD" '{command:$c,matcher:"Shell",loop_limit:2}')"
CUE2="$(jq -nc --arg c "$FOREIGN_CMD" '{command:$c}')"
jq -n --argjson a "$CUE1" --argjson b "$CUE2" '{version:1,toolSetting:"x",hooks:{stop:[$a],beforeShellExecution:[$b],someToolEvent:[$b]}}' > "$FHU/.cursor/hooks.json"
HOME="$FHU" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
fu1="$(jq -c . "$FHU/.cursor/hooks.json")"
HOME="$FHU" bash "$DIR/install-hooks.sh" cursor >/dev/null 2>&1
fu2="$(jq -c . "$FHU/.cursor/hooks.json")"
{ jq -e --argjson a "$CUE1" --argjson b "$CUE2" '
    ([.hooks.stop[] | select(. == $a)] | length == 1)
    and ([.hooks.beforeShellExecution[] | select(. == $b)] | length == 1)
    and (.hooks.someToolEvent == [$b]) and .version == 1 and .toolSetting == "x"' "$FHU/.cursor/hooks.json" >/dev/null 2>&1 \
  && [ "$fu1" = "$fu2" ] && ! fh_ours_gone "$FHU/.cursor/hooks.json"; } \
  && ok "install-hooks cursor: foreign flat entries (with and without a matcher) survive install and re-install" \
  || bad "install-hooks cursor: foreign flat entries (with and without a matcher) survive install and re-install"
HOME="$FHU" bash "$DIR/uninstall.sh" cursor >/dev/null 2>&1
{ jq -e --argjson a "$CUE1" --argjson b "$CUE2" '
    .hooks == {stop:[$a],beforeShellExecution:[$b],someToolEvent:[$b]} and .toolSetting == "x"' "$FHU/.cursor/hooks.json" >/dev/null 2>&1 \
  && fh_ours_gone "$FHU/.cursor/hooks.json"; } \
  && ok "uninstall cursor: only our hooks leave; the foreign entries remain as written" \
  || bad "uninstall cursor: only our hooks leave; the foreign entries remain as written"

# Antigravity: top-level named hooks; ours are the aigi-* keys.
FHA="$FH/agy"; mkdir -p "$FHA/.gemini/antigravity-cli"
AGH="$(jq -nc --arg c "$FOREIGN_CMD" '{PreToolUse:[{matcher:"run_command",hooks:[{type:"command",command:$c,timeout:5}]}],PostToolUse:[{matcher:"*",hooks:[{type:"command",command:$c}]}]}')"
jq -n --argjson h "$AGH" '{"some-tool":$h}' > "$FHA/.gemini/antigravity-cli/hooks.json"
HOME="$FHA" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1
fa1="$(jq -c . "$FHA/.gemini/antigravity-cli/hooks.json")"
HOME="$FHA" bash "$DIR/install-hooks.sh" antigravity >/dev/null 2>&1
fa2="$(jq -c . "$FHA/.gemini/antigravity-cli/hooks.json")"
{ jq -e --argjson h "$AGH" '.["some-tool"] == $h and ([keys[] | select(startswith("aigi-"))] | length) > 0' "$FHA/.gemini/antigravity-cli/hooks.json" >/dev/null 2>&1 \
  && [ "$fa1" = "$fa2" ]; } \
  && ok "install-hooks antigravity: a foreign named hook survives install and re-install" \
  || bad "install-hooks antigravity: a foreign named hook survives install and re-install"
HOME="$FHA" bash "$DIR/uninstall.sh" antigravity >/dev/null 2>&1
{ jq -e --argjson h "$AGH" '. == {"some-tool":$h}' "$FHA/.gemini/antigravity-cli/hooks.json" >/dev/null 2>&1; } \
  && ok "uninstall antigravity: only the aigi-* hooks leave; the foreign named hook remains as written" \
  || bad "uninstall antigravity: only the aigi-* hooks leave; the foreign named hook remains as written"

}

t_install_ledger_phases_2_3_skill_name_conflicts() {
ledger_fixture
echo "== install ledger, phases 2–3: skill-name conflicts =="
# ---- a skill name something else already holds ----------------------------------
# A real directory or a foreign symlink at a skill's name is the user's. It is
# reported as a conflict (its own line, and again in the closing summary), never
# overwritten or deleted, and the rest of the skills still install.
SC="$LT/skill-conflicts"; rm -rf "$SC"; mkdir -p "$SC/.claude/skills/pr" "$SC/.codex/skills" "$SC/foreign-target" "$SC/.cursor/skills"
printf 'my own pr skill\n' > "$SC/.claude/skills/pr/SKILL.md"
ln -s "$SC/foreign-target" "$SC/.codex/skills/sync"
ln -s "$SC/does-not-exist" "$SC/.cursor/skills/verify"
HOME="$SC" bash "$DIR/install-skills.sh" --no-design claude codex cursor > "$SC/out1" 2>&1; sc_rc=$?
HOME="$SC" bash "$DIR/install-skills.sh" --no-design claude codex cursor > "$SC/out2" 2>&1
{ [ "$sc_rc" = 0 ] \
  && grep -qF "  conflict: $SC/.claude/skills/pr " "$SC/out1" \
  && grep -qF "  conflict: $SC/.codex/skills/sync " "$SC/out1" \
  && grep -qF "  conflict: $SC/.cursor/skills/verify " "$SC/out1" \
  && ! grep -q 'note: ' "$SC/out1"; } \
  && ok "install-skills: a real directory or foreign symlink at a skill name prints a conflict: line" \
  || bad "install-skills: a real directory or foreign symlink at a skill name prints a conflict: line"
{ grep -q '^Skill name conflicts: 3 skill(s)' "$SC/out1" \
  && sed -n '/^Skill name conflicts/,$p' "$SC/out1" | grep -qF "  $SC/.claude/skills/pr" \
  && sed -n '/^Skill name conflicts/,$p' "$SC/out1" | grep -qF "  $SC/.codex/skills/sync" \
  && sed -n '/^Skill name conflicts/,$p' "$SC/out1" | grep -qF "  $SC/.cursor/skills/verify" \
  && grep -q '^Skill name conflicts: 3 skill(s)' "$SC/out2"; } \
  && ok "install-skills: conflicts are listed in the closing summary, on every run" \
  || bad "install-skills: conflicts are listed in the closing summary, on every run"
{ [ -d "$SC/.claude/skills/pr" ] && [ ! -L "$SC/.claude/skills/pr" ] \
  && [ "$(cat "$SC/.claude/skills/pr/SKILL.md")" = 'my own pr skill' ] \
  && [ "$(readlink "$SC/.codex/skills/sync")" = "$SC/foreign-target" ] \
  && [ "$(readlink "$SC/.cursor/skills/verify")" = "$SC/does-not-exist" ] \
  && [ -L "$SC/.claude/skills/sync" ] && [ -L "$SC/.codex/skills/pr" ]; } \
  && ok "install-skills: a conflicting name is never overwritten or deleted, and the other skills still install" \
  || bad "install-skills: a conflicting name is never overwritten or deleted, and the other skills still install"
jq -e '[.files[] | select(.action == "conflict")] | length == 3' "$SC/.ai/install-state/last-run.json" >/dev/null 2>&1 \
  && ok "install-skills: conflicts are recorded in last-run.json for agents" \
  || bad "install-skills: conflicts are recorded in last-run.json for agents"
HOME="$SC" bash "$DIR/uninstall.sh" claude codex cursor >/dev/null 2>&1
{ [ -f "$SC/.claude/skills/pr/SKILL.md" ] && [ -L "$SC/.codex/skills/sync" ] && [ -L "$SC/.cursor/skills/verify" ]; } \
  && ok "uninstall: a conflicting skill name is left exactly as it was" \
  || bad "uninstall: a conflicting skill name is left exactly as it was"
# Antigravity skills: foreign symlinks (e.g. project-starter-pack) survive install & uninstall;
# our own links are added by install-skills.sh and removed by uninstall.sh antigravity.
SCA="$LT/skill-ag"; rm -rf "$SCA"; mkdir -p "$SCA/.gemini/config/skills" "$SCA/external-validate"
ln -s "$SCA/external-validate" "$SCA/.gemini/config/skills/validate"
ln -s "$SCA/external-validate" "$SCA/.gemini/config/skills/pr"
HOME="$SCA" bash "$DIR/install-skills.sh" --design antigravity > "$SCA/out" 2>&1
{ grep -qF "  conflict: $SCA/.gemini/config/skills/pr " "$SCA/out" \
  && [ "$(readlink "$SCA/.gemini/config/skills/pr")" = "$SCA/external-validate" ] \
  && [ "$(readlink "$SCA/.gemini/config/skills/validate")" = "$SCA/external-validate" ] \
  && [ -L "$SCA/.gemini/config/skills/sync" ] \
  && [ -L "$SCA/.gemini/config/skills/ux-audit" ]; } \
  && ok "install-skills antigravity: links skills, reports conflict, preserves foreign symlinks" \
  || bad "install-skills antigravity: links skills, reports conflict, preserves foreign symlinks"
HOME="$SCA" bash "$DIR/uninstall.sh" antigravity >/dev/null 2>&1
{ [ ! -e "$SCA/.gemini/config/skills/sync" ] && [ ! -L "$SCA/.gemini/config/skills/sync" ] \
  && [ ! -e "$SCA/.gemini/config/skills/ux-audit" ] && [ ! -L "$SCA/.gemini/config/skills/ux-audit" ] \
  && [ "$(readlink "$SCA/.gemini/config/skills/pr")" = "$SCA/external-validate" ] \
  && [ "$(readlink "$SCA/.gemini/config/skills/validate")" = "$SCA/external-validate" ]; } \
  && ok "uninstall antigravity: removes only our skill links and preserves foreign symlinks" \
  || bad "uninstall antigravity: removes only our skill links and preserves foreign symlinks"
# Through install.sh the conflict lands in the run's closing summary, after the last layer.
SCI="$LT/skill-conflict-installsh"; rm -rf "$SCI"; mkdir -p "$SCI/.claude/skills/pr"
printf 'my own pr skill\n' > "$SCI/.claude/skills/pr/SKILL.md"
HOME="$SCI" bash "$DIR/install.sh" --yes claude > "$SCI/out" 2>&1
{ grep -qF "  conflict: $SCI/.claude/skills/pr " "$SCI/out" \
  && [ "$(grep -n '^Skill name conflicts: 1 skill(s)' "$SCI/out" | tail -1 | cut -d: -f1)" -gt "$(grep -n '^== settings' "$SCI/out" | tail -1 | cut -d: -f1)" ] \
  && [ "$(cat "$SCI/.claude/skills/pr/SKILL.md")" = 'my own pr skill' ] \
  && jq -e '[.files[] | select(.action == "conflict")] | length == 1' "$SCI/.ai/install-state/last-run.json" >/dev/null 2>&1; } \
  && ok "install.sh: a skill-name conflict is in the closing summary (after the last layer) and last-run.json" \
  || bad "install.sh: a skill-name conflict is in the closing summary (after the last layer) and last-run.json"
SCC="$LT/skill-clean"; rm -rf "$SCC"; mkdir -p "$SCC"
HOME="$SCC" bash "$DIR/install-skills.sh" --no-design claude > "$SCC/out" 2>&1
{ ! grep -q 'conflict' "$SCC/out"; } \
  && ok "install-skills: a clean install reports no conflicts" \
  || bad "install-skills: a clean install reports no conflicts"

}

t_model_catalog_contract_pools_and_skill_pins() {
ledger_fixture
echo "== model catalog contract, pools and skill pins =="
# ---- the published model catalog (contracts/) -----------------------------------
# contracts/ holds a format other tools may read, so it holds the schema, its
# validator, an optional README and fictional fixtures — nothing else, and
# nothing machine-specific.
CK="$DIR/contracts/check-model-catalog.sh"; CF="$DIR/contracts/fixtures"
ct_extra="$(cd "$DIR/contracts" 2>/dev/null && find . -mindepth 1 ! -type d \
  ! -path './fixtures/*' ! -name model-catalog-v1.schema.json ! -name check-model-catalog.sh ! -name README.md \
  ! -name strengths-v1.schema.json ! -name observations-v1.schema.json ! -name check-routing.sh | sort)"
ct_dirs="$(cd "$DIR/contracts" 2>/dev/null && find . -mindepth 1 -type d ! -path './fixtures' ! -path './fixtures/*' | sort)"
{ [ -f "$DIR/contracts/model-catalog-v1.schema.json" ] && [ -x "$CK" ] && [ -d "$CF" ] && [ -z "$ct_extra" ] && [ -z "$ct_dirs" ]; } \
  && ok "contracts/ holds only the schemas, the validators, a README and fixtures" \
  || bad "contracts/ holds only the schemas, the validators, a README and fixtures (unexpected: $ct_extra $ct_dirs)"
jq -e '.type == "object" and (.required | index("schemaVersion")) and .properties.schemaVersion.const == 1' \
  "$DIR/contracts/model-catalog-v1.schema.json" >/dev/null 2>&1 \
  && ok "contracts: the schema is valid JSON and pins schemaVersion 1" \
  || bad "contracts: the schema is valid JSON and pins schemaVersion 1"
# Fixtures: an explicit inventory, and a TRIPWIRE for private-looking content. The
# tripwire is a denylist plus name/slug/host allowlists over every string a fixture
# holds; it catches careless pastes (a home path, a real host, an email, an opaque
# token, an internal-looking name). It cannot prove a fixture holds no private
# data, so a new fixture still needs a person to read every field.
# ct_inventory <fixtures dir>: prints every problem; empty when the directory holds
# exactly the expected names and each is a regular file. It lists every entry,
# hidden ones included, and never follows a symlink: git publishes a symlink's
# target string, so a link is rejected outright whatever it is named. Runs before
# the content scan.
ct_inventory() {
  local d="$1" e got want="invalid-bad-tier.json invalid-missing-field.json invalid-routing-mismatch.md invalid-wrong-type.json valid.json valid.routing.md "
  got="$(cd "$d" && find . -mindepth 1 | sed 's|^\./||' | sort | tr '\n' ' ')"
  [ "$got" = "$want" ] || printf 'entries are not exactly the expected fixtures (found: %s)\n' "$got"
  (cd "$d" && find . -mindepth 1 ! -type f) | sed 's|^\./||' | while IFS= read -r e; do
    if [ -L "$d/$e" ]; then printf 'symlink, not a regular file: %s -> %s\n' "$e" "$(readlink "$d/$e")"
    else printf 'not a regular file: %s\n' "$e"; fi
  done
}
ct_inv="$(ct_inventory "$CF")"
[ -z "$ct_inv" ] \
  && ok "contracts/fixtures: exactly the expected fixture files are present, all regular files, hidden entries included" \
  || bad "contracts/fixtures: exactly the expected fixture files are present ($ct_inv)"
# ct_tripwire <file>: prints every finding; empty when the file passes.
ct_tripwire() {
  local f="$1" strings
  case "$f" in
    *.json)
      strings="$(jq -r '[.. | strings] | .[]' "$f" 2>/dev/null)"
      jq -r '
        def bad($what; $v): "\($what): \($v | tojson)";
        ((.models // [])[] | (.name | select(test("^(Example|Sample) ") | not) | bad("model name"; .)),
                             (.family | select(test("^(Example|Sample)") or . == "varies" | not) | bad("family"; .)),
                             (.reach[]? | (.model | select(test("^((example|sample)-[a-z0-9.-]+|large|medium|auto)$") | not) | bad("reach model"; .)),
                                          (.cli | select(IN("claude","codex","grok","agent","agy","lm") | not) | bad("reach cli"; .)))),
        ((.accounts // [])[] | .cli | select(IN("claude","codex","grok","agent","agy","lm") | not) | bad("account cli"; .)),
        (((.unreachable // []) + (.notRouted // []))[] | .name | select(test("^(Example|Sample) ") | not) | bad("listed name"; .)),
        ((.sources // [])[] | .name | select(test("^Example ") | not) | bad("source name"; .))' "$f" 2>/dev/null;;
    *) strings="$(cat "$f")";;
  esac
  printf '%s\n' "$strings" | grep -E '(/Users/|/home/|/root/|[A-Za-z]:\\|~/|\\\\[A-Za-z])' | sed 's/^/home path: /' || true
  printf '%s\n' "$strings" | grep -E '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+' | sed 's/^/email: /' || true
  printf '%s\n' "$strings" | grep -oE 'https?://[^ )"]+' | grep -vE '^https?://([a-z0-9-]+\.)*example\.(com|org)(/|$)' | sed 's/^/url: /' || true
  printf '%s\n' "$strings" | sed -E 's/example\.(com|org)//g' | grep -E '[A-Za-z0-9-]+\.(com|net|org|io|ai|dev|app|cloud|internal|corp|local|co|gov|edu)([^A-Za-z]|$)' | sed 's/^/host: /' || true
  printf '%s\n' "$strings" | grep -E '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sed 's/^/ip: /' || true
  printf '%s\n' "$strings" | grep -E '[A-Za-z0-9+/_=-]{32,}' | sed 's/^/opaque token: /' || true
  printf '%s\n' "$strings" | grep -E '[A-Z]{3,}_[A-Z0-9_]+' | sed 's/^/marker: /' || true
}
# ct_scan <fixtures dir>: the tripwire over every entry, hidden ones included. A
# symlink is never followed (its target could be any file on the machine); the
# target string, which is what git would publish, is scanned instead.
ct_scan() {
  local d="$1" e r found=""
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    if [ -L "$d/$e" ]; then
      readlink "$d/$e" > "$LT/ct-link-target.txt"; r="$(ct_tripwire "$LT/ct-link-target.txt")"
    else r="$(ct_tripwire "$d/$e")"; fi
    [ -z "$r" ] || found="$found $e: $r"
  done <<EOF
$(cd "$d" && find . -mindepth 1 ! -type d | sed 's|^\./||' | sort)
EOF
  printf '%s' "$found"
}
ct_found="$(ct_scan "$CF")"
[ -z "$ct_found" ] \
  && ok "contracts/fixtures: the tripwire passes over every string in every fixture, markdown and hidden entries included" \
  || bad "contracts/fixtures: the tripwire fired:$ct_found"
# Negatives on a scratch copy of contracts/: the same two functions must refuse a
# hidden symlink with a private-looking target, a symlink under an expected name,
# a hidden regular file and a nested directory.
ct_scratch() { rm -rf "$LT/ct-scratch"; cp -R "$DIR/contracts" "$LT/ct-scratch"; }
ct_scratch; ln -s /Users/PRIVATE_SENTINEL/x "$LT/ct-scratch/fixtures/.private-link"
ct_r="$(ct_inventory "$LT/ct-scratch/fixtures")"
printf '%s\n' "$ct_r" | grep -qF 'symlink, not a regular file: .private-link' \
  && ok "contracts/fixtures inventory: a hidden symlink to a private-looking path fails" \
  || bad "contracts/fixtures inventory: a hidden symlink to a private-looking path fails (got: $ct_r)"
ct_r="$(ct_scan "$LT/ct-scratch/fixtures")"
{ printf '%s\n' "$ct_r" | grep -qF '.private-link:' && printf '%s\n' "$ct_r" | grep -qF 'PRIVATE_SENTINEL'; } \
  && ok "contracts/fixtures scan: a hidden symlink's target string is scanned" \
  || bad "contracts/fixtures scan: a hidden symlink's target string is scanned (got: $ct_r)"
ct_scratch; rm "$LT/ct-scratch/fixtures/valid.routing.md"; ln -s valid.json "$LT/ct-scratch/fixtures/valid.routing.md"
ct_r="$(ct_inventory "$LT/ct-scratch/fixtures")"
printf '%s\n' "$ct_r" | grep -qF 'symlink, not a regular file: valid.routing.md' \
  && ok "contracts/fixtures inventory: a symlink under an expected name fails" \
  || bad "contracts/fixtures inventory: a symlink under an expected name fails (got: $ct_r)"
ct_scratch; printf 'nothing private\n' > "$LT/ct-scratch/fixtures/.notes"
ct_r="$(ct_inventory "$LT/ct-scratch/fixtures")"
printf '%s\n' "$ct_r" | grep -qF '.notes' \
  && ok "contracts/fixtures inventory: a hidden regular file fails" \
  || bad "contracts/fixtures inventory: a hidden regular file fails (got: $ct_r)"
ct_scratch; mkdir "$LT/ct-scratch/fixtures/sub"
ct_r="$(ct_inventory "$LT/ct-scratch/fixtures")"
printf '%s\n' "$ct_r" | grep -qF 'not a regular file: sub' \
  && ok "contracts/fixtures inventory: a nested directory fails" \
  || bad "contracts/fixtures inventory: a nested directory fails (got: $ct_r)"
rm -rf "$LT/ct-scratch"
# Sentinels: a private-looking string in each kind of free-text field must fire it.
ct_sentinel() {  # <desc> <jq program>
  local f="$LT/ct-sentinel.json" r
  jq "$2" "$CF/valid.json" > "$f"; r="$(ct_tripwire "$f")"
  [ -n "$r" ] && ok "tripwire: $1" || bad "tripwire: $1 (it did not fire)"
}
ct_sentinel "a home path in an account note" '.accounts[0].note = "token kept in /Users/jane/work/notes"'
ct_sentinel "a real-looking host in evidence" '.models[0].evidence = "from https://wiki.internal.acme.net/page"'
ct_sentinel "a bare internal host in a vendorByTask field" '.vendorByTask[0].evidence = "see wiki.acme.corp for the plan"'
ct_sentinel "an email in a command" '.models[0].reach[0].command = "claude --user jane@acme.com"'
ct_sentinel "a marker-style secret in an unreachable reason" '.unreachable[0].reason = "PRIVATE_SENTINEL_VALUE"'
ct_sentinel "an IP address in a source url" '.sources[0].url = "https://example.com/x?host=10.20.30.40"'
ct_sentinel "a non-example source url" '.sources[0].url = "https://research.acme.net/board"'
ct_sentinel "an opaque token in a notRouted reason" '.notRouted[0].reason = "key sk0123456789abcdef0123456789abcdef0123"'
ct_sentinel "a real-looking model name" '.models[0].name = "Acme Large 1"'
ct_sentinel "a real-looking family" '.models[0].family = "Acme"'
ct_sentinel "a real-looking reach slug" '.models[0].reach[0].model = "acme-large-1"'
ct_sentinel "a real-looking source name" '.sources[0].name = "Acme Internal Board"'
printf '%s\n' '| Example Large 1 | ExampleLab | T1 | 4 / 20 | `claude -p --model large` | notes at /Users/jane/x |' > "$LT/ct-sentinel.md"
[ -n "$(ct_tripwire "$LT/ct-sentinel.md")" ] \
  && ok "tripwire: a home path in the fixture markdown" || bad "tripwire: a home path in the fixture markdown (it did not fire)"
ct_out="$("$CK" "$CF/valid.json" 2>&1)"; ct_rc=$?
{ [ "$ct_rc" = 0 ] && printf '%s\n' "$ct_out" | grep -q '^ok: '; } \
  && ok "check-model-catalog: the valid fixture passes" \
  || bad "check-model-catalog: the valid fixture passes ($ct_out)"
ct_out="$("$CK" "$CF/valid.json" "$CF/valid.routing.md" 2>&1)"; ct_rc=$?
{ [ "$ct_rc" = 0 ] && printf '%s\n' "$ct_out" | grep -q 'matches '; } \
  && ok "check-model-catalog: the valid fixture matches its routing table (tiers with notes, backticked names)" \
  || bad "check-model-catalog: the valid fixture matches its routing table ($ct_out)"
# Each broken fixture fails, and says why.
ct_case() {  # <fixture> <expected message fragment> [routing.md]
  local out rc
  out="$("$CK" "$CF/$1" ${3:+"$CF/$3"} 2>&1)"; rc=$?
  { [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qF -- "$2"; } \
    && ok "check-model-catalog: $1 fails ($2)" \
    || bad "check-model-catalog: $1 should fail with '$2' (rc=$rc: $out)"
}
ct_case invalid-bad-tier.json 'models[0].tier: "T4" is not one of T1|T2|T3'
ct_case invalid-missing-field.json 'catalog.sources: required, missing'
ct_case invalid-missing-field.json 'models[1].reach[0].effortStyle: required, missing'
ct_case invalid-wrong-type.json 'models[2].pinned: expected boolean, got string'
ct_case invalid-wrong-type.json 'catalog.generatedAt: expected YYYY-MM-DD'
ct_case invalid-wrong-type.json 'effortStyle: "prefix" is not one of flag|codex-config|suffix|none'
ct_case valid.json 'catalog says T2, the table says T1' invalid-routing-mismatch.md
ct_case valid.json 'Sample Open 3: in the catalog but not in the "## Model tiers" table' invalid-routing-mismatch.md
# Shape rules a schema can't say, made by mutating the valid fixture.
ct_mut() {  # <desc> <jq program> <expected fragment>
  local f="$LT/ct-mut.json" out rc
  jq "$2" "$CF/valid.json" > "$f"
  out="$("$CK" "$f" 2>&1)"; rc=$?
  { [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qF -- "$3"; } \
    && ok "check-model-catalog: $1" || bad "check-model-catalog: $1 (rc=$rc: $out)"
}
ct_mut "a different schemaVersion is rejected" '.schemaVersion = 2' 'schemaVersion: expected 1'
ct_mut "models out of preference order are rejected" '.models |= reverse' 'models[] must run T1, then T2, then T3'
ct_mut "a duplicate model name is rejected" '.models[1].name = .models[0].name' 'appears 2 times'
ct_mut "a pinned model without a reason is rejected" '.models[0].pinned = true' 'a pinned model needs a reason string'
ct_mut "a routable model with no reach is rejected" '.models[0].reach = []' 'a routable model needs at least one way to reach it'
ct_mut "a negative price is rejected" '.models[0].priceIn = -1' 'priceIn: must not be negative'
ct_mut "an account plan outside the enum is rejected" '.accounts[1].plan = "cheap"' 'accounts[1].plan: "cheap" is not one of free|paid|api|unknown'
ct_mut "an account lockedUntil that isn't a date is rejected" '.accounts[1].lockedUntil = "Nov 17"' 'accounts[1].lockedUntil: expected YYYY-MM-DD'
ct_mut "a flagship that isn't a boolean is rejected" '.models[0].flagship = "yes"' 'models[0].flagship: expected boolean'
ct_mut "two flagships in one family are rejected" '.models[2].flagship = true' 'family "ExampleLab" has 2 flagships'
ct_mut "an unroutable flagship is rejected" '.models[5].flagship = true' 'models[5].flagship: a flagship must be routable'
jq 'del(.models[0].flagship)' "$CF/valid.json" > "$LT/ct-nofl.json"
"$CK" "$LT/ct-nofl.json" >/dev/null 2>&1 \
  && ok "check-model-catalog: a catalog without flagship fields is still valid" \
  || bad "check-model-catalog: a catalog without flagship fields is still valid"

# ---- ~/.ai/pools: plans from signals that cost no quota, locks that outlive a session ----
# The detectors are sourced from customize.sh and run against a fake HOME, so a
# real account's files are never read. Every case a wrong answer would route by:
# a free login must say free, an unreadable one unknown (never a guess), and a
# lock survives a reinstall only while its date hasn't passed.
pp_jwt() {  # <claims json> — an unsigned token carrying those claims
  printf 'x.%s.y' "$(printf '%s' "$1" | base64 | tr -d '\n=' | tr '+/' '-_')"
}
pp_run() {  # <home> <shell snippet> — runs with the pool helpers loaded
  HOME="$1" AIGI_NO_PROBE=1 bash -c "
    lc() { printf '%s' \"\$1\" | tr '[:upper:]' '[:lower:]'; }
    $(sed -n '/^detect_pool_plan() {/,/^}/p;/^kept_pool_lock() {/,/^}/p' "$DIR/customize.sh")
    $2"
}
PH="$(mktemp -d)"; mkdir -p "$PH/.codex"
pp_case() {  # <desc> <auth.json content, or - for none> <expected plan>
  rm -f "$PH/.codex/auth.json"; [ "$2" = - ] || printf '%s' "$2" > "$PH/.codex/auth.json"
  local got; got="$(pp_run "$PH" 'detect_pool_plan codex')"
  [ "$got" = "$3" ] && ok "pools: $1" || bad "pools: $1 (got '$got', want '$3')"
}
pp_case "a free ChatGPT login reads as free" \
  "{\"auth_mode\":\"chatgpt\",\"tokens\":{\"id_token\":\"$(pp_jwt '{"https://api.openai.com/auth":{"chatgpt_plan_type":"free"}}')\"}}" free
pp_case "a Plus ChatGPT login reads as paid" \
  "{\"auth_mode\":\"chatgpt\",\"tokens\":{\"id_token\":\"$(pp_jwt '{"https://api.openai.com/auth":{"chatgpt_plan_type":"plus"}}')\"}}" paid
pp_case "an API key reads as api" '{"auth_mode":"apikey","OPENAI_API_KEY":"sk-test"}' api
pp_case "a token without the plan claim reads as unknown, not free" \
  "{\"auth_mode\":\"chatgpt\",\"tokens\":{\"id_token\":\"$(pp_jwt '{"sub":"x"}')\"}}" unknown
pp_case "a garbled token reads as unknown" '{"auth_mode":"chatgpt","tokens":{"id_token":"not-a-jwt"}}' unknown
pp_case "no codex login reads as unknown" - unknown
[ "$(pp_run "$PH" 'detect_pool_plan agent')" = unknown ] \
  && ok "pools: Cursor's account isn't queried under AIGI_NO_PROBE" \
  || bad "pools: Cursor's account isn't queried under AIGI_NO_PROBE"
[ "$(pp_run "$PH" 'detect_pool_plan grok')" = unknown ] \
  && ok "pools: Grok Build's account isn't queried under AIGI_NO_PROBE" \
  || bad "pools: Grok Build's account isn't queried under AIGI_NO_PROBE"
# Grok Build (Cursor's CLI, renamed `grok`) prints the plan with no colon:
# `Subscription Tier   Free`. A stub on PATH stands in for the account API.
mkdir -p "$PH/bin"
printf '#!/bin/sh\nshift; exec "$@"\n' > "$PH/bin/timeout"
printf '#!/bin/sh\n[ "$1" = about ] && printf "About Grok Build\\n\\nSubscription Tier   Free\\n"\n' > "$PH/bin/grok"
chmod +x "$PH/bin/timeout" "$PH/bin/grok"
# shellcheck disable=SC2031
[ "$(HOME="$PH" PATH="$PH/bin:$PATH" bash -c "
    lc() { printf '%s' \"\$1\" | tr '[:upper:]' '[:lower:]'; }
    $(sed -n '/^detect_pool_plan() {/,/^}/p' "$DIR/customize.sh")
    detect_pool_plan grok")" = free ] \
  && ok "pools: Grok Build's colon-less 'Subscription Tier   Free' reads as free" \
  || bad "pools: Grok Build's colon-less 'Subscription Tier   Free' reads as free"
printf 'codex|free|locked|2999-01-01|try again later\nagy|unknown|locked|2000-01-01|old\n' > "$PH/pools"
[ "$(pp_run "$PH" "kept_pool_lock codex '$PH/pools'")" = 'locked|2999-01-01|try again later' ] \
  && ok "pools: a lock whose date hasn't passed survives a reinstall" \
  || bad "pools: a lock whose date hasn't passed survives a reinstall"
[ "$(pp_run "$PH" "kept_pool_lock agy '$PH/pools'")" = 'ok||' ] \
  && ok "pools: an expired lock is cleared on reinstall" \
  || bad "pools: an expired lock is cleared on reinstall"
[ "$(pp_run "$PH" "kept_pool_lock claude '$PH/pools'")" = 'ok||' ] \
  && ok "pools: a CLI with no line starts ok" \
  || bad "pools: a CLI with no line starts ok"
printf 'codex|free|locked|2999-01-01\nagent|free|locked|2999-01-01|a|b\n' > "$PH/pools"
[ "$(pp_run "$PH" "kept_pool_lock codex '$PH/pools'")" = 'locked|2999-01-01|' ] \
  && [ "$(pp_run "$PH" "kept_pool_lock agent '$PH/pools'")" = 'locked|2999-01-01|a/b' ] \
  && ok "pools: a kept lock stays five fields (short line, a | in the note)" \
  || bad "pools: a kept lock stays five fields (short line, a | in the note)"
pp_case "an unrecognised plan name reads as unknown, not paid" \
  "{\"auth_mode\":\"chatgpt\",\"tokens\":{\"id_token\":\"$(pp_jwt '{"https://api.openai.com/auth":{"chatgpt_plan_type":"guest"}}')\"}}" unknown
rm -rf "$PH"
# Markdown parity covers every field the table spells out, in both directions:
# tier, family, routable/pinned/flagship, prices, and each reach. Efforts left to a
# placeholder are reported as unchecked (below), never claimed as matching.
ct_md() {  # <desc> <jq program on the catalog, or - for none> <sed/awk-free md edit: shell snippet or -> <expected fragment>
  local cat="$CF/valid.json" md="$CF/valid.routing.md" out rc
  if [ "$2" != - ]; then jq "$2" "$CF/valid.json" > "$LT/ct-md.json"; cat="$LT/ct-md.json"; fi
  if [ "$3" != - ]; then eval "$3" < "$CF/valid.routing.md" > "$LT/ct-md.md"; md="$LT/ct-md.md"; fi
  out="$("$CK" "$cat" "$md" 2>&1)"; rc=$?
  { [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qF -- "$4"; } \
    && ok "check-model-catalog markdown parity: $1" || bad "check-model-catalog markdown parity: $1 (rc=$rc: $out)"
}
ct_md "a changed model slug" '.models[0].reach[0].model = "haiku"' - 'reach[0].model: catalog says "haiku", the table command says "large"'
ct_md "a changed CLI" '.models[0].reach[0].cli = "codex"' - 'reach[0].cli: catalog says "codex"'
ct_md "a changed family" '.models[0].family = "OtherLab"' - 'catalog says family "OtherLab", the table says "ExampleLab"'
ct_md "a changed routable flag (auto-style row marked routable)" '.models[5].routable = true' - 'Example Auto: catalog says routable true'
ct_md "a changed routable flag (ordinary row marked unroutable)" '.models[0].routable = false | del(.models[0].flagship)' - 'Example Large 1: catalog says routable false'
ct_md "a dropped flagship flag" '.models[0].flagship = false' - 'Example Large 1: catalog says flagship false, the table says true'
ct_md "a flagship the table doesn't mark" '.models[1].flagship = true' - 'Sample Reasoner 2: catalog says flagship true, the table says false'
ct_md "a flagship the catalog doesn't mark" - 'sed "s/| Sample Open 3 | SampleOpen | T2 |/| Sample Open 3 | SampleOpen | T2 (flagship) |/"' 'Sample Open 3: catalog says flagship false, the table says true'
ct_md "a changed pinned flag" '.models[2].pinned = false | .models[2].pinReason = null' - 'catalog says pinned false, the table says true'
ct_md "a changed effort style" '.models[0].reach[1].effortStyle = "none"' - 'reach[1].effortStyle: catalog says "none", the table command says "suffix"'
ct_md "changed suffix efforts" '.models[0].reach[1].efforts = ["low","high"]' - 'reach[1].efforts: catalog says ["low","high"]'
ct_md "a dropped reach entry" '.models[0].reach |= .[0:1]' - 'catalog has 1 reach entries, the table row has 2 commands'
ct_md "a model missing from the catalog" 'del(.models[3])' - 'Sample Open 3: in the "## Model tiers" table but not in the catalog'
ct_md "a catalog model missing from the table" - 'grep -v "^| Sample Open 3 "' 'Sample Open 3: in the catalog but not in the "## Model tiers" table'
ct_md "reordered catalog models" '.models |= ([.[1], .[0]] + .[2:])' - 'order differs'
ct_md "reordered table rows" - 'awk '"'"'/^\| Example Large 1 /{a=$0;next} /^\| Sample Reasoner 2 /{print;print a;next} {print}'"'"'' 'order differs'
ct_md "a table command with no --model" - 'sed "s/ --model example-local-7b//"' 'the table command has no --model or -m'
# Prices drive cost-ordered routing, so the "$/Mtok in/out" cell and priceIn/priceOut
# must agree in both directions; a change to prices alone must fail.
ct_md "a changed priceOut alone (the cost ordering swap)" '.models[0].priceOut = 999999 | .models[1].priceOut = 0' - 'Example Large 1: catalog says price in/out [4,999999], the table says "4 / 20"'
ct_md "a changed priceIn alone" '.models[1].priceIn = 11' - 'Sample Reasoner 2: catalog says price in/out [11,50], the table says "10 / 50"'
ct_md "a known price turned unknown" '.models[0].priceIn = null' - 'Example Large 1: catalog says price in/out [null,20]'
ct_md "an unknown price turned known" '.models[3].priceIn = 1 | .models[3].priceOut = 2' - 'Sample Open 3: catalog says price in/out [1,2], the table says "—"'
ct_md "a free row turned unknown" '.models[4].priceIn = null | .models[4].priceOut = null' - 'Example Local 7B: catalog says price in/out [null,null], the table says "0 / 0"'
ct_md "a table price edited, catalog unchanged" - 'sed "s#| 4 / 20 |#| 5 / 20 |#"' 'Example Large 1: catalog says price in/out [4,20], the table says "5 / 20"'
ct_md "a table price dropped, catalog unchanged" - 'sed "s#| 10 / 50 |#| — |#"' 'Sample Reasoner 2: catalog says price in/out [10,50], the table says "—"'
# Success-path parity: exit 0, the fragment present and, when given, another absent.
ct_mdok() {  # <desc> <jq program or -> <md edit or -> <present fragment> [absent fragment]
  local cat="$CF/valid.json" md="$CF/valid.routing.md" out rc
  if [ "$2" != - ]; then jq "$2" "$CF/valid.json" > "$LT/ct-md.json"; cat="$LT/ct-md.json"; fi
  if [ "$3" != - ]; then eval "$3" < "$CF/valid.routing.md" > "$LT/ct-md.md"; md="$LT/ct-md.md"; fi
  out="$("$CK" "$cat" "$md" 2>&1)"; rc=$?
  { [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -qF -- "$4" \
      && { [ -z "${5:-}" ] || ! printf '%s\n' "$out" | grep -qF -- "$5"; }; } \
    && ok "check-model-catalog markdown parity: $1" || bad "check-model-catalog markdown parity: $1 (rc=$rc: $out)"
}
ct_mdok "a price cell with \$, decimals and a billing pool note is read" '.models[0].priceIn = 0.25 | .models[0].priceOut = 1.5' 'sed "s#| 4 / 20 |#| \$0.25 / \$1.50 (ExamplePool) |#"' 'matches '
# Efforts the table leaves to a placeholder (codex -c model_reasoning_effort=<lvl>,
# a -<lvl> slug suffix) cannot be compared; the validator lists them instead of
# claiming the whole catalog matches.
ct_mdok "a codex effort list the table cannot spell out is reported unchecked" - - \
  'unchecked: Sample Reasoner 2 reach[0] (codex, model_reasoning_effort=<lvl> in the table): efforts ["low","medium","high","xhigh"]'
ct_mdok "the ok line counts the unchecked effort lists" - - 'except 1 effort list the table leaves to a placeholder'
ct_mdok "a -<lvl> suffix row reports the variants it would launch" '.models[0].reach[1].efforts = ["high"]' \
  'sed "s/example-large-1-<[^>]*>/example-large-1-<lvl>/"' 'unchecked: Example Large 1 reach[1] (agent, -<lvl> in the table): efforts ["high"], launches example-large-1-high'
ct_mdok "a table with no placeholders reports nothing unchecked" 'del(.models[1])' 'grep -v "^| Sample Reasoner 2 "' 'matches ' 'unchecked'
# Published limits: the boundary passes, one past it fails.
ct_lim() {  # <desc> <jq program> <pass|fail> <fragment>
  local out rc
  jq "$2" "$CF/valid.json" > "$LT/ct-lim.json"
  out="$("$CK" "$LT/ct-lim.json" 2>&1)"; rc=$?
  if [ "$3" = pass ]; then
    [ "$rc" = 0 ] && ok "check-model-catalog limit: $1" || bad "check-model-catalog limit: $1 (rc=$rc: $out)"
  else
    { [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qF -- "$4"; } && ok "check-model-catalog limit: $1" || bad "check-model-catalog limit: $1 (rc=$rc: $out)"
  fi
}
ct_lim "a 200-character model name is accepted" '.models[0].name = ("N" * 200)' pass
ct_lim "a 201-character model name is rejected" '.models[0].name = ("N" * 201)' fail 'models[0].name: 201 characters, the limit is 200'
ct_lim "a 200-character reach slug is accepted" '.models[0].reach[0].model = ("s" * 200)' pass
ct_lim "a 201-character reach slug is rejected" '.models[0].reach[0].model = ("s" * 201)' fail 'reach[0].model: 201 characters, the limit is 200'
ct_lim "an 80-character family is accepted" '.models[0].family = ("F" * 80)' pass
ct_lim "an 81-character family is rejected" '.models[0].family = ("F" * 81)' fail 'models[0].family: 81 characters, the limit is 80'
ct_lim "50 reach entries are accepted" '.models[0].reach = [range(0; 50) | {cli:"claude",model:"large",effortStyle:"flag",efforts:[],command:"c"}]' pass
ct_lim "51 reach entries are rejected" '.models[0].reach = [range(0; 51) | {cli:"claude",model:"large",effortStyle:"flag",efforts:[],command:"c"}]' fail 'models[0].reach: 51 entries, the limit is 50'
ct_lim "20 efforts are accepted" '.models[0].reach[1].efforts = [range(0; 20) | "e\(.)"]' pass
ct_lim "21 efforts are rejected" '.models[0].reach[1].efforts = [range(0; 21) | "e\(.)"]' fail 'reach[1].efforts: 21 entries, the limit is 20'
ct_lim "500 models are accepted" '.models = [range(0; 500) | {name:"Example M\(.)",family:"ExampleLab",tier:"T3",pinned:false,pinReason:null,routable:true,priceIn:null,priceOut:null,reach:[{cli:"claude",model:"large",effortStyle:"flag",efforts:[],command:"c"}],evidence:"e"}]' pass
ct_lim "501 models are rejected" '.models = [range(0; 501) | {name:"Example M\(.)",family:"ExampleLab",tier:"T3",pinned:false,pinReason:null,routable:true,priceIn:null,priceOut:null,reach:[{cli:"claude",model:"large",effortStyle:"flag",efforts:[],command:"c"}],evidence:"e"}]' fail 'catalog.models: 501 entries, the limit is 500'
jq -e '.properties.models.maxItems == 500 and ."$defs".model.properties.name.maxLength == 200 and ."$defs".model.properties.family.maxLength == 80
       and ."$defs".model.properties.reach.maxItems == 50 and ."$defs".reach.properties.model.maxLength == 200 and ."$defs".reach.properties.efforts.maxItems == 20' \
  "$DIR/contracts/model-catalog-v1.schema.json" >/dev/null 2>&1 \
  && ok "contracts: the schema publishes the same limits the validator enforces" \
  || bad "contracts: the schema publishes the same limits the validator enforces"
jq '.futureField = 1 | .models[0].futureField = {} | .accounts[0].cli = "some-new-cli"' "$CF/valid.json" > "$LT/ct-extra.json"
"$CK" "$LT/ct-extra.json" >/dev/null 2>&1 \
  && ok "check-model-catalog: unknown fields and an unknown cli value are accepted" \
  || bad "check-model-catalog: unknown fields and an unknown cli value are accepted"
printf 'not json {' > "$LT/ct-bad.json"
"$CK" "$LT/ct-bad.json" >/dev/null 2>&1; ct_rc=$?
[ "$ct_rc" = 1 ] && ok "check-model-catalog: a file that is not JSON fails" || bad "check-model-catalog: a file that is not JSON fails (rc=$ct_rc)"
"$CK" >/dev/null 2>&1; ct_rc=$?
[ "$ct_rc" = 2 ] && ok "check-model-catalog: no argument is a usage error (exit 2)" || bad "check-model-catalog: no argument is a usage error (rc=$ct_rc)"
# Drift guard: the validator hand-codes what the schema declares. Every field the
# schema marks required must make the validator fail when it is deleted, and every
# $ref must resolve.
ct_sch="$DIR/contracts/model-catalog-v1.schema.json"
ct_drift=""
for ct_pair in '.|.' 'account|.accounts[0]' 'model|.models[0]' 'reach|.models[0].reach[0]' \
               'nameReason|.unreachable[0]' 'vendorTask|.vendorByTask[0]' 'source|.sources[0]'; do
  ct_def="${ct_pair%%|*}"; ct_path="${ct_pair#*|}"
  if [ "$ct_def" = . ]; then ct_req="$(jq -r '.required[]' "$ct_sch")"
  else ct_req="$(jq -r --arg d "$ct_def" '."$defs"[$d].required[]' "$ct_sch")"; fi
  [ -n "$ct_req" ] || ct_drift="$ct_drift no-required-list:$ct_def"
  for ct_key in $ct_req; do
    jq --arg k "$ct_key" "del(${ct_path}[\$k])" "$CF/valid.json" > "$LT/ct-drift.json"
    "$CK" "$LT/ct-drift.json" >/dev/null 2>&1 && ct_drift="$ct_drift $ct_def.$ct_key"
  done
done
[ -z "$ct_drift" ] \
  && ok "contracts: deleting any field the schema requires makes the validator fail" \
  || bad "contracts: the validator accepts a catalog missing:$ct_drift"
ct_refs="$(jq -r '[.. | ."$ref"? // empty] | unique[]' "$ct_sch" | sed 's|^#/\$defs/||' | while read -r r; do jq -e --arg r "$r" '."$defs" | has($r)' "$ct_sch" >/dev/null 2>&1 || echo "$r"; done)"
[ -z "$ct_refs" ] && ok "contracts: every \$ref in the schema resolves" || bad "contracts: unresolved \$ref: $ct_refs"
# The skill that writes the catalog stages it, validates it, and publishes only on approval.
UMR="$(tr '\n' ' ' < "$DIR/skills/update-model-routing/SKILL.md" | tr -s ' ')"
{ printf '%s' "$UMR" | grep -qF 'Stage the machine-readable catalog' \
  && printf '%s' "$UMR" | grep -qF 'contracts/check-model-catalog.sh ~/.ai/model-catalog.next.json' \
  && printf '%s' "$UMR" | grep -qF 'mv ~/.ai/model-catalog.next.json ~/.ai/model-catalog.json' \
  && printf '%s' "$UMR" | grep -qF 'delete `~/.ai/model-catalog.next.json`' \
  && printf '%s' "$UMR" | grep -qF 'Never write `model-catalog*.json` inside a repo checkout' \
  && printf '%s' "$UMR" | grep -qF 'every `unchecked:` line' \
  && printf '%s' "$UMR" | grep -qF 'including on first publication'; } \
  && ok "update-model-routing stages the catalog, validates it, publishes on approval and deletes it on rejection" \
  || bad "update-model-routing stages the catalog, validates it, publishes on approval and deletes it on rejection"
# Reach mode maps each Vendor-by-task category to one model-pick command and keeps the fallback at tier.
{ printf '%s' "$UMR" | grep -qF 'Each category maps to one `model-pick` command.' \
  && printf '%s' "$UMR" | grep -qF '| hard coding & refactoring | T1 | `model-pick build --tier T1` |' \
  && printf '%s' "$UMR" | grep -qF '| long-context analysis | T2 | `model-pick research --demand long-context` |' \
  && printf '%s' "$UMR" | grep -qF 'The fallback is never below the category'"'"'s tier' \
  && printf '%s' "$UMR" | grep -qF 'none in another pool at <tier> or above'; } \
  && ok "update-model-routing maps each category to one model-pick command and never drops a fallback below its tier" \
  || bad "update-model-routing maps each category to one model-pick command and never drops a fallback below its tier"


# ---- model routing by kind: model-pick goldens, each mutation-tested -------------
# Fictional fixture (Alpha/Beta/Gamma/Vid labs, CLIs acli/bcli/ccli/dcli/agy). Each
# golden runs against the real model-pick, then against a copy with that golden's
# guard removed, and the copy must fail it: a golden that still passes with its
# guard gone tests nothing. G1–G20 come from the model-kinds plan (#102), G21–G29 from its verify pass.
}

t_model_routing_by_kind_model_pick_goldens() {
echo "== model routing by kind (model-pick goldens) =="
MP="$DIR/model-pick"
RT="$(mktemp -d "${TMPDIR:-/tmp}/aigi_route.XXXXXX")"
rt_today="$(date +%Y-%m-%d)"; rt_now="$(date +%s)"
rt_setup() { # fresh fixture in $RT/ai
  rm -rf "$RT/ai"; mkdir -p "$RT/ai/routing"
  jq -n --arg d "$rt_today" '{schemaVersion:1, generatedAt:$d,
    models:{
      "alpha-one-1.0":{name:"Alpha One 1.0",family:"Alpha",series:"alpha-one",version:"1.0",outputs:["text"],tier:"T1",demands:["reasoning-high"],cliHints:["acli"],apiKeyEnv:"ALPHA_KEY",apps:["alphaapp"],priceIn:4,priceOut:20},
      "beta-one-1.0":{name:"Beta One 1.0",family:"Beta",series:"beta-one",version:"1.0",outputs:["text"],tier:"T1",demands:["long-context"],cliHints:["bcli"],apiKeyEnv:null,apps:[],priceIn:3,priceOut:15},
      "beta-two-1.0":{name:"Beta Two 1.0",family:"Beta",series:"beta-two",version:"1.0",outputs:["text"],tier:"T2",demands:[],cliHints:["bcli"],apiKeyEnv:null,apps:[],priceIn:1,priceOut:5},
      "gamma-one-1.0":{name:"Gamma One 1.0",family:"Gamma",series:"gamma-one",version:"1.0",outputs:["text"],tier:"T2",demands:[],cliHints:["ccli"],apiKeyEnv:null,apps:[],priceIn:2,priceOut:10},
      "vid-one-1.0":{name:"Vid One 1.0",family:"Vid",series:"vid-one",version:"1.0",outputs:["video"],tier:"T2",demands:[],cliHints:["dcli"],apiKeyEnv:null,apps:[],priceIn:null,priceOut:null}},
    kinds:{
      "product-design":{evidence:"proxy",proxyNote:"fixture",requiredOutput:"text",boards:[],tiers:{T1:[["alpha-one-1.0"],["beta-one-1.0"]],T2:[["gamma-one-1.0"]]},why:{}},
      "build":{evidence:"measured",requiredOutput:"text",boards:[],tiers:{T1:[["alpha-one-1.0"]],T2:[["gamma-one-1.0"],["beta-two-1.0"]]},why:{}},
      "motion-design":{evidence:"measured",requiredOutput:"video",boards:[],tiers:{T2:[["vid-one-1.0"]]},why:{}},
      "mechanical":{evidence:"measured",requiredOutput:"text",boards:[],tiers:{T3:[["beta-two-1.0","gamma-one-1.0"]]},why:{}}},
    boards:{}}' > "$RT/ai/routing/strengths.json"
  echo '{"schemaVersion":1,"entries":[]}' > "$RT/ai/routing/observations.json"
  jq -n '{schemaVersion:1, models:[
    {name:"Alpha One 1.0",reach:[{cli:"acli",model:"a1",effortStyle:"none",efforts:[],command:"acli --model a1"}]},
    {name:"Beta One 1.0",reach:[{cli:"bcli",model:"b1",effortStyle:"none",efforts:[],command:"bcli --model b1"}]},
    {name:"Beta Two 1.0",reach:[{cli:"bcli",model:"b2",effortStyle:"none",efforts:[],command:"bcli --model b2"}]},
    {name:"Gamma One 1.0",reach:[{cli:"ccli",model:"g1",effortStyle:"none",efforts:[],command:"ccli --model g1"}]},
    {name:"Vid One 1.0",reach:[{cli:"dcli",model:"v1",effortStyle:"none",efforts:[],command:"dcli --model v1"}]}]}' > "$RT/ai/model-catalog.json"
  jq -n --argjson e "$rt_now" '{schemaVersion:1,checkedAtEpoch:$e,display:false,apiKeys:{},denials:[],
    clis:{acli:{status:"ok"},bcli:{status:"ok"},ccli:{status:"ok"},dcli:{status:"ok"},agy:{status:"ok"}}}' > "$RT/ai/model-health.json"
  printf 'acli|free|ok||\nbcli|unknown|ok||\nccli|paid|ok||\n' > "$RT/ai/pools"
}
rt_j() { jq "$1" "$RT/ai/$2" > "$RT/tmp.json" && mv "$RT/tmp.json" "$RT/ai/$2"; }
# rt_run <model-pick binary> <args…>: prints "<exit>|<pick name or verdict>|<flags>"
rt_run() {
  local bin="$1"; shift
  local out code
  out="$(AIGI_AI_DIR="$RT/ai" AIGI_NO_PROBE="${RT_PROBE_OFF:-1}" AIGI_MODEL_HEALTH="${RT_HEALTH:-/nonexistent}" APPS="${RT_APPS:-}" HOME="$RT/home" \
         bash "$bin" "$@" --json 2>/dev/null)"; code=$?
  printf '%s|%s|%s\n' "$code" \
    "$(printf '%s' "$out" | jq -r '.pick.name // .verdict // "none"' 2>/dev/null)" \
    "$(printf '%s' "$out" | jq -r '[ (if .offer then "offer" else empty end), (if .degradedRefuter then "degraded" else empty end), (.warnings // [] | map(select(test("days old"))) | if length>0 then "stale-data" else empty end), (.pick.via // empty) ] | join(",")' 2>/dev/null)"
}
# rt_mut <name> <python-literal old> <python-literal new>: a copy of model-pick with one guard removed.
rt_mut() {
  python3 - "$MP" "$RT/mut-$1" "$2" "$3" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if old not in s: sys.exit("mutation anchor not found: " + old[:60])
open(dst, "w").write(s.replace(old, new, 1))
PY
}
# rt_golden <id> <description> <expected-substring> <mutation-file> <setup-fn> <args…>
rt_golden() {
  local id="$1" desc="$2" want="$3" mut="$4" setup="$5"; shift 5
  local got mgot
  rt_setup; "$setup"; got="$(rt_run "$MP" "$@")"
  rt_setup; "$setup"; mgot="$(rt_run "$RT/mut-$mut" "$@")"
  case "$got" in *"$want"*) case "$mgot" in *"$want"*) bad "$id $desc — still passes with its guard removed ($mgot)";; *) ok "$id $desc (wants '$want'; guard removed → '$mgot': FAILS the golden)";; esac;;
    *) bad "$id $desc — expected '$want', got '$got'";; esac
}
noop() { :; }

rt_setup
[ -x "$MP" ] && bash -n "$MP" && ok "model-pick exists, is executable, and parses" || bad "model-pick exists, is executable, and parses"

# Mutations: each removes one guard.
rt_mut g1  '([ $walk[] as $t | $all[] | select(.tier == $t) ]) as $walked' '([ $walk[] as $t | $all[] | select(.tier == $t) ] | sort_by(((.reach | map(select(.ok)) | first | .cli) as $c | (pool($c).plan == "free")))) as $walked'
rt_mut g2  'ok: false, loggedOut: true, fix: ($h.login // "\($r.cli) login"), why: "\($r.cli) logged out"}' 'ok: false, why: "\($r.cli) logged out"}'
rt_mut g2b 'elif ($win.reach | any(.ok) | not) then' 'elif ($win.reach | any(.loggedOut == true)) then'
rt_mut g3  'elif denied($r.cli; $r.model; $id) then' 'elif false then'
rt_mut g4  '| ($appc | map(select(.tier < $win.tier and $display)) | first) as $offer' '| ($appc | map(select(.tier < $win.tier)) | first) as $offer'
rt_mut g5  '| ($appc | map(select(.tier < $win.tier and $display)) | first) as $offer' '| ($appc | map(select(.tier < $win.tier - 5 and $display)) | first) as $offer'
rt_mut g6  '| ($appc | map(select(.tier < $win.tier and $display)) | first) as $offer' '| ($appc | map(select(.tier <= $win.tier and $display)) | first) as $offer'
rt_mut g7  '($cands | map(select($refute == "" or (($M[.id].family // "") | ascii_downcase) != ($refute | ascii_downcase)))) as $pool0' '($cands) as $pool0'
rt_mut g7b '| ([ $t0 ] + [ range($t0 - 1; 0; -1) ] + [ range($t0 + 1; 4) ]) as $walk' '| ([ $t0 ] + [ range($t0 - 1; 0; -1) ]) as $walk'
rt_mut g8  'tier: ([($b.tier // 9), $w.tier] | min)' 'tier: ($b.tier // $w.tier)'
rt_mut g9  'def stale($e): newer_exists($e.better) or newer_exists($e.worse);' 'def stale($e): false;'
rt_mut g10 '| ($ordered | map(select(. as $c | all($demands[]; . as $d | ($M[$c.id].demands // []) | index($d))))) as $cands' '| ($ordered) as $cands'
rt_mut g11 'elif ($fanout and pool($r.cli).plan == "free") then' 'elif false then'
rt_mut g12 '"build":2,' '"build":1,'
rt_mut g13 '| select((.value.outputs // ["text"]) | index($K.requiredOutput // "text"))' ''
rt_mut g14 '| sort_by(price($M[.])) [] | {id: ., tier: ($t|tn), group: $g} ] as $rated0' '| .[] | {id: ., tier: ($t|tn), group: $g} ] as $rated0'
rt_mut g15 '[ "$age" -ge 86400 ] &&' '[ "$age" -ge 99999999999 ] &&'
rt_mut g16 'elif locked($r.cli) then' 'elif false then'
rt_mut g17 '($p.until == "" or $p.until >= $today)' '($p.until == "" or $p.until > $today)'
rt_mut g18 '> 30*86400' '> 3000*86400'
rt_mut g21 'elif ($bi != null and $bi < $wi) then .' 'elif false then .'
rt_mut g22 'elif ((($M[$e.better].outputs // ["text"]) | index($K.requiredOutput // "text")) | not) then .' 'elif false then .'
rt_mut g23 '| select(any(($C.unreachable // [])[]; .name == $m.name and ((.reason // "") | startswith($c + ":"))) | not)' ''
rt_mut g24 'select($myApps | index($a))' 'select(($myApps | length) == 0 or ($myApps | index($a)))'
rt_mut g25 '(($H.apiKeys // {})[$m.apiKeyEnv] == true)' '(($H.apiKeys // {})[$m.apiKeyEnv] == true) and ($fanout | not)'
rt_mut g26 '(if $refute != "" then 1
   elif $tier != "" then ($tier|tn)' '(if $tier != "" then ($tier|tn)
   elif $refute != "" then 1'
rt_mut g28 'nocat=0; [ -f "$AI_DIR/model-catalog.json" ] || nocat=1' 'nocat=0'
rt_mut g29 'reduce range(0; ($active | length) + 1) as $_' 'reduce range(0; 1) as $_'
rt_mut g19 'def agypool($slug): if ($slug | test("^(claude|gpt)")) then "claude-gpt" else "gemini" end;' 'def agypool($slug): "claude-gpt";'

s_three() { rt_j '.kinds["product-design"].tiers = {T1:[["alpha-one-1.0"],["beta-one-1.0"],["gamma-one-1.0"]]}' routing/strengths.json; }
s_obs() { printf '{"schemaVersion":1,"entries":[%s]}' "$1" > "$RT/ai/routing/observations.json"; }
s_g21() { s_three; s_obs '{"kind":"product-design","better":"alpha-one-1.0","worse":"gamma-one-1.0","by":"t","date":"2026-01-01"}'; }
s_g22() { s_obs '{"kind":"motion-design","better":"alpha-one-1.0","worse":"vid-one-1.0","by":"t","date":"2026-01-01"}'; }
s_g23() { s_g2; rt_j '.models |= map(select(.name != "Alpha One 1.0")) | .unreachable = [{name:"Alpha One 1.0",reason:"acli: plan lacks it"}]' model-catalog.json; }
s_g25() { s_app; rt_j '.apiKeys = {ALPHA_KEY:true}' model-health.json; }
s_g29() { s_three; s_obs '{"kind":"product-design","better":"gamma-one-1.0","worse":"beta-one-1.0","by":"t","date":"2026-01-01"},{"kind":"product-design","better":"beta-one-1.0","worse":"alpha-one-1.0","by":"t","date":"2026-01-01"}'; }
s_g2()  { rt_j '.clis.acli.status = "logged-out" | .clis.acli.login = "acli login"' model-health.json; }
s_g2b() { rt_j '(.models[] | select(.name == "Alpha One 1.0") | .reach) += [{cli:"dcli",model:"a1",effortStyle:"none",efforts:[],command:"dcli --model a1"}]' model-catalog.json; s_g2; }
s_g2c() { s_g2; rt_j '.denials = [{cli:"acli",model:"a1",reason:"plan"}]' model-health.json; }
s_g3()  { rt_j '.denials = [{cli:"acli",model:"a1",reason:"plan lacks it"}]' model-health.json; }
s_app() { rt_j '.models |= map(select(.name != "Alpha One 1.0"))' model-catalog.json; }
s_g5()  { s_app; rt_j '.display = true' model-health.json; }
s_g6()  { s_app; rt_j '.display = true' model-health.json; rt_j '.kinds["product-design"].tiers = {T1:[["alpha-one-1.0"],["beta-one-1.0"]]}' routing/strengths.json; }
s_g7b() { rt_j '.models |= map(select(.name != "Beta One 1.0"))' model-catalog.json; }
s_g8()  { rt_j '.kinds["product-design"].tiers = {T1:[["alpha-one-1.0"],["beta-one-1.0"]],T2:[["gamma-one-1.0"]]}' routing/strengths.json
          echo '{"schemaVersion":1,"entries":[{"kind":"product-design","better":"gamma-one-1.0","worse":"alpha-one-1.0","by":"t","date":"2026-01-01"}]}' > "$RT/ai/routing/observations.json"; }
s_g9()  { echo '{"schemaVersion":1,"entries":[{"kind":"product-design","better":"beta-one-1.0","worse":"alpha-one-1.0","by":"t","date":"2026-01-01"}]}' > "$RT/ai/routing/observations.json"
          rt_j '.models["alpha-one-1.1"] = (.models["alpha-one-1.0"] + {name:"Alpha One 1.1",version:"1.1"})' routing/strengths.json; }
s_g13() { rt_j '.models["text-top-1.0"] = {name:"Text Top 1.0",family:"Alpha",series:"text-top",version:"1.0",outputs:["text"],tier:"T1",demands:[],cliHints:["acli"],apps:[],priceIn:0,priceOut:0}
               | .kinds["motion-design"].tiers = {T2:[["vid-one-1.0"]]}' routing/strengths.json
          rt_j '.models += [{name:"Text Top 1.0",reach:[{cli:"acli",model:"tt",effortStyle:"none",efforts:[],command:"acli --model tt"}]}]' model-catalog.json; }
s_g14() { rt_j '.models["gamma-one-1.0"].priceIn = 0.5 | .models["gamma-one-1.0"].priceOut = 1' routing/strengths.json; }
s_g15() { rt_j '.checkedAtEpoch = 0' model-health.json; }
s_lock() { printf 'acli|free|locked|2099-01-01|quota, resets 2099-01-01\nbcli|unknown|ok||\n' > "$RT/ai/pools"; }
s_g17t() { printf 'acli|free|locked|%s|q\n' "$rt_today" > "$RT/ai/pools"; }
s_g18() { rt_j '.generatedAt = (now - 40*86400 | strftime("%Y-%m-%d"))' routing/strengths.json; }
s_g19() { rt_j '.models |= map(if .name == "Alpha One 1.0" then .reach = [{cli:"agy",model:"claude-a1",effortStyle:"none",efforts:[],command:"agy --model claude-a1 -p"}]
                                elif .name == "Beta One 1.0" then .reach = [{cli:"agy",model:"gem-b1",effortStyle:"none",efforts:[],command:"agy --model gem-b1 -p"}] else . end)' model-catalog.json
          rt_j '.clis.agy.pools = {"claude-gpt":{remaining:0,resetsAt:"x"},gemini:{remaining:80,resetsAt:"y"}}' model-health.json; }

rt_golden G1  "rank before pool health: the #1 model on a free pool beats #2 on an unknown pool" "0|Alpha One 1.0|" g1 noop product-design
rt_golden G2  "the winner's only CLI is logged out: stop with the login fix, no fallback" "3|login-needed|" g2 s_g2 product-design
rt_golden G2b "logged out on one CLI but healthy on another: route through the healthy one" "0|Alpha One 1.0|" g2b s_g2b product-design
rt_golden G2c "a logged-out CLI whose plan can't serve the model (cached refusal): skip, don't stop" "0|Beta One 1.0|" g3 s_g2c product-design
rt_golden G3  "a cached plan refusal skips to the next model" "0|Beta One 1.0|" g3 s_g3 product-design
RT_APPS=alphaapp rt_golden G4 "an app model a full tier above the pick on a headless box: no offer" "0|Gamma One 1.0|cli" g4 s_app product-design --tier T2
RT_APPS=alphaapp rt_golden G5 "an app model a full tier above the pick, with a display: offer it" "|offer" g5 s_g5 product-design --tier T2
RT_APPS=alphaapp rt_golden G6 "an app model only within the same tier: no offer" "0|Beta One 1.0|cli" g6 s_g6 product-design
rt_golden G7  "a refuter comes from another family" "0|Beta One 1.0|" g7 noop product-design --refute alpha
rt_golden G7b "no other-family T1 callable: degraded refuter from another family" "0|Gamma One 1.0|degraded" g7b s_g7b product-design --refute alpha
rt_golden G8  "an observation promotes the better model across a tier, above the worse one" "0|Gamma One 1.0|" g8 s_g8 product-design
rt_golden G9  "an observation goes stale when strengths hold a newer version of either model" "0|Alpha One 1.0|" g9 s_g9 product-design
rt_golden G10 "a demand no candidate meets: exit 4, no silent pick" "4|none|" g10 noop product-design --demand fabrication-low
rt_golden G11 "fan-out keeps free pools out" "0|Beta One 1.0|" g11 noop product-design --fanout
rt_golden G12 "build defaults to the kind's best T2, not its T1" "0|Gamma One 1.0|" g12 noop build
rt_golden G13 "a text-only model never falls into a video kind" "0|Vid One 1.0|" g13 s_g13 motion-design --tier T1
rt_golden G14 "a tie inside a rank group is broken by price" "0|Gamma One 1.0|" g14 s_g14 mechanical
rt_golden G16 "a written lock (quota error with a date) is read fresh: the next pick skips that pool" "0|Beta One 1.0|" g16 s_lock product-design
rt_golden G17 "a lock until today still holds" "0|Beta One 1.0|" g17 s_g17t product-design
rt_golden G18 "routing data older than 30 days warns" "stale-data" g18 s_g18 product-design
rt_golden G19 "agy's Claude pool at 0% doesn't stop its Gemini models" "0|Beta One 1.0|" g19 s_g19 product-design
rt_golden G21 "an observation already satisfied leaves the order alone (the #1 stays #1)" "0|Alpha One 1.0|" g21 s_g21 product-design
rt_golden G22 "an observation can't put a text model into a video kind" "0|Vid One 1.0|" g22 s_g22 motion-design --tier T1
rt_golden G23 "a never-probed logged-out CLI the catalog says can't serve the model: skip, don't stop" "0|Beta One 1.0|" g23 s_g23 product-design
rt_golden G24 "no APPS listed: no app offer, even a tier higher with a display" "0|Gamma One 1.0|cli" g24 s_g5 product-design --tier T2
rt_golden G25 "fan-out keeps an API-key reach (only free pools drop)" "0|Alpha One 1.0|api" g25 s_g25 product-design --fanout
rt_golden G26 "a refuter starts at T1 even with --tier T2" "0|Beta One 1.0|" g26 noop product-design --tier T2 --refute alpha
rt_golden G29 "chained observations settle into a consistent order (C>B, B>A)" "0|Gamma One 1.0|" g29 s_g29 product-design
# G28: no catalog on this machine names the fix instead of "no CLI here reaches it".
g28() { rt_setup; rm -f "$RT/ai/model-catalog.json"
  AIGI_AI_DIR="$RT/ai" AIGI_NO_PROBE=1 APPS="" HOME="$RT/home" bash "$1" build --json 2>/dev/null | jq -r '(.reasons // []) + (.warnings // []) | join(" ")'; }
g28r="$(g28 "$MP")"; g28m="$(g28 "$RT/mut-g28")"
case "$g28r" in *"run /update-model-routing"*) case "$g28m" in *"run /update-model-routing"*) bad "G28 no catalog names /update-model-routing — still passes with its guard removed";;
  *) ok "G28 no catalog on this machine names /update-model-routing (wants the hint; guard removed → no hint: FAILS the golden)";; esac;;
  *) bad "G28 no catalog on this machine names /update-model-routing (got: $g28r)";; esac
# G10 positive half: a demand that one model meets picks it.
rt_setup; r="$(rt_run "$MP" product-design --demand long-context)"
case "$r" in "0|Beta One 1.0|"*) ok "G10 a demand filters to the model that meets it";; *) bad "G10 a demand filters to the model that meets it ($r)";; esac
# G17 past half: an expired lock routes again.
rt_setup; printf 'acli|free|locked|2000-01-01|q\n' > "$RT/ai/pools"; r="$(rt_run "$MP" product-design)"
case "$r" in "0|Alpha One 1.0|"*) ok "G17 an expired lock routes again";; *) bad "G17 an expired lock routes again ($r)";; esac
# G15: the health cache is refreshed when older than 24 h, left alone when fresh, never probed with AIGI_NO_PROBE=1.
printf '#!/bin/sh\necho ran >> "%s/health-calls"\n' "$RT" > "$RT/health-stub"; chmod +x "$RT/health-stub"
rt_g15() { # <binary> <setup> <probe-off> -> number of stub calls
  rm -f "$RT/health-calls"; rt_setup; "$2"
  RT_PROBE_OFF="$3" RT_HEALTH="$RT/health-stub" rt_run "$1" product-design >/dev/null
  [ -f "$RT/health-calls" ] && wc -l < "$RT/health-calls" | tr -d ' ' || echo 0
}
g15a="$(rt_g15 "$MP" s_g15 0)"; g15b="$(rt_g15 "$MP" noop 0)"; g15c="$(rt_g15 "$MP" s_g15 1)"; g15m="$(rt_g15 "$RT/mut-g15" s_g15 0)"
[ "$g15a" = 1 ] && [ "$g15b" = 0 ] && [ "$g15c" = 0 ] && [ "$g15m" = 0 ] \
  && ok "G15 health older than 24 h is refreshed, a fresh one isn't, AIGI_NO_PROBE skips it (wants 1 stale refresh; guard removed → $g15m refreshes: FAILS the golden)" \
  || bad "G15 health refresh (stale=$g15a fresh=$g15b noprobe=$g15c mutated=$g15m; want 1 0 0 0)"
# G20: the review page escapes every string.
rt_setup; rt_j '.kinds["product-design"].why = {"alpha-one-1.0":"<script>x</script>"}' routing/strengths.json
RR="$DIR/lib/render-routing-review.sh"
"$RR" - "$RT/ai/routing/strengths.json" "$RT/ai/routing/observations.json" "$RT/review.html" >/dev/null 2>&1
sed 's/def e: tostring | @html;/def e: tostring;/' "$RR" > "$RT/mut-g20"
bash "$RT/mut-g20" - "$RT/ai/routing/strengths.json" "$RT/ai/routing/observations.json" "$RT/review-m.html" >/dev/null 2>&1
grep -qF '&lt;script&gt;' "$RT/review.html" && ! grep -qF '<script>x' "$RT/review.html" && grep -qF '<script>x' "$RT/review-m.html" \
  && ok "G20 the review page escapes evidence text (wants &lt;script&gt;; guard removed → raw <script> in the page: FAILS the golden)" \
  || bad "G20 the review page escapes evidence text"

# The shipped data validates, and the validator catches what it claims to.
CR="$DIR/contracts/check-routing.sh"
"$CR" "$DIR/routing/strengths.json" "$DIR/routing/observations.json" >/dev/null 2>&1 \
  && ok "check-routing: the shipped strengths and observations validate" || bad "check-routing: the shipped strengths and observations validate"
cr_bad() { # <desc> <jq on strengths> <jq on observations> <expected error substring>
  jq "$2" "$DIR/routing/strengths.json" > "$RT/s.json"; jq "$3" "$DIR/routing/observations.json" > "$RT/o.json"
  local o; o="$("$CR" "$RT/s.json" "$RT/o.json" 2>&1)"
  if [ $? -eq 1 ] && printf '%s' "$o" | grep -qF "$4"; then ok "check-routing rejects $1"; else bad "check-routing rejects $1 (got: $o)"; fi
}
cr_bad "an observation cycle" . '.entries += [{"kind":"product-design","better":"claude-opus-5.5","worse":"gpt-6.3-astra","by":"t","date":"2026-01-01"}]' "form a cycle"
cr_bad "an unknown ranked id" '.kinds.build.tiers.T1 += [["no-such-9.9"]]' . "unknown model id no-such-9.9"
cr_bad "a model ranked twice in one kind" '.kinds.build.tiers.T3 += [["claude-opus-5.5"]]' . "ranked twice"
cr_bad "a text model in an image kind" '.kinds["graphic-design"].tiers.T3 = [["claude-opus-5.5"]]' . "cannot produce image"
cr_bad "an unversioned observation id" . '.entries += [{"kind":"build","better":"opus","worse":"claude-opus-5.5","by":"t","date":"2026-01-01"}]' "versioned model ids"
cr_bad "a missing kind" 'del(.kinds.writing)' . "missing writing"

# model-health.sh: stub CLIs on PATH, so nothing real is probed.
MH="$DIR/hooks/model-health.sh"
mkdir -p "$RT/bin" "$RT/hh"
printf '#!/bin/sh\necho "{\\"loggedIn\\": %s}"\n' "${RT_CLAUDE:-true}" > "$RT/bin/claude"
printf '#!/bin/sh\necho "Not logged in"\n' > "$RT/bin/codex"
cat > "$RT/bin/agy" <<'AGY'
#!/bin/sh
printf 'Gemini Models\tWeekly Limit Remaining\t0%%\t2099-01-01T00:00:00Z\nClaude and GPT models\tWeekly Limit Remaining\t50%%\t2099-01-02T00:00:00Z\n'
AGY
chmod +x "$RT/bin/"*
# shellcheck disable=SC2031  # PATH is set per call on purpose
mh() { PATH="$RT/bin:$PATH" AIGI_AI_DIR="$RT/hh" HOME="$RT/home" "$@"; }
printf 'claude\ncodex\nagy\n' > "$RT/hh/clis"
mh "$MH" --refresh --quiet
jq -e '.clis.claude.status == "ok" and .clis.codex.status == "logged-out" and .clis.agy.pools.gemini.remaining == 0 and .clis.agy.pools["claude-gpt"].remaining == 50 and (.display|type) == "boolean"' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health records login, plan and per-pool agy quota from zero-quota signals" \
  || bad "model-health records login, plan and per-pool agy quota ($(cat "$RT/hh/model-health.json" 2>/dev/null))"
! grep -q 'agy|' "$RT/hh/pools" 2>/dev/null && ok "model-health never turns agy's per-pool quota into a whole-CLI lock in ~/.ai/pools" \
  || bad "model-health never turns agy's per-pool quota into a whole-CLI lock"
hk="$(echo '{}' | mh env HOOK_PLATFORM=claude "$MH")"
printf '%s' "$hk" | jq -e '.hookSpecificOutput.additionalContext | test("codex is logged out: run `codex login`")' >/dev/null 2>&1 \
  && ok "model-health hook names a logged-out CLI and its login command" || bad "model-health hook names a logged-out CLI ($hk)"
printf '#!/bin/sh\necho "Logged in using ChatGPT"\n' > "$RT/bin/codex"
mh "$MH" --refresh --quiet; hk="$(echo '{}' | mh env HOOK_PLATFORM=claude "$MH")"
[ -z "$hk" ] && ok "model-health hook is silent when every CLI is healthy" || bad "model-health hook is silent when healthy ($hk)"
printf '#!/bin/sh\nsleep 30\n' > "$RT/bin/claude"
# This repo's timeout, not whichever one the machine has: an installed copy of an
# older shim made this case wait out the stub's full 30s.
ln -sf "$DIR/portable-timeout" "$RT/bin/timeout"
t0="$(date +%s)"; mh env AIGI_PROBE_TIMEOUT=2 "$MH" --refresh --quiet; t1="$(date +%s)"
[ $((t1 - t0)) -lt 15 ] && jq -e '.clis.claude.status == "unknown"' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health bounds a hanging CLI and records it unknown, not logged out ($((t1 - t0))s)" \
  || bad "model-health bounds a hanging CLI ($((t1 - t0))s, $(jq -c .clis.claude "$RT/hh/model-health.json" 2>/dev/null))"
t0="$(date +%s)"; mh env AIGI_PROBE_TIMEOUT=2 AIGI_SHELL_TIMEOUT=1 "$MH" --refresh --quiet; t1="$(date +%s)"
[ $((t1 - t0)) -lt 15 ] && jq -e '.clis.claude.status == "unknown"' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health bounds a hanging CLI with no timeout binary (stock macOS) too ($((t1 - t0))s)" \
  || bad "model-health bounds a hanging CLI with no timeout binary ($((t1 - t0))s, $(jq -c .clis.claude "$RT/hh/model-health.json" 2>/dev/null))"
mh env AIGI_NO_PROBE=1 "$MH" --refresh --quiet
jq -e '[.clis[] | .status] | all(. == "unknown")' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health with AIGI_NO_PROBE=1 probes nothing" || bad "model-health with AIGI_NO_PROBE=1 probes nothing"
mh "$MH" --deny acli a1 "plan lacks it" && jq -e '.denials | map(select(.cli == "acli" and .model == "a1")) | length == 1' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health --deny records a plan refusal for model-pick" || bad "model-health --deny records a plan refusal"
# G27: a CLI that prints "logged out" and exits non-zero is logged out, not unknown.
printf '#!/bin/sh\necho "{\\"loggedIn\\": false}"\nexit 1\n' > "$RT/bin/claude"; chmod +x "$RT/bin/claude"
python3 - "$MH" "$RT/mut-g27" <<'PY'
import sys
s = open(sys.argv[1]).read()
old = 'o="$(tmo claude auth status </dev/null 2>/dev/null)"; rc=$?'
if old not in s: sys.exit("g27 anchor not found")
open(sys.argv[2], "w").write(s.replace(old, 'o="$(tmo claude auth status </dev/null 2>/dev/null)" || { echo \'{"status":"unknown"}\'; return; }; rc=0', 1))
PY
mh "$MH" --refresh --quiet; g27r="$(jq -r .clis.claude.status "$RT/hh/model-health.json" 2>/dev/null)"
mh bash "$RT/mut-g27" --refresh --quiet; g27m="$(jq -r .clis.claude.status "$RT/hh/model-health.json" 2>/dev/null)"
[ "$g27r" = logged-out ] && [ "$g27m" != logged-out ] \
  && ok "G27 a CLI that says logged out and exits 1 is recorded logged out (wants logged-out; guard removed → $g27m: FAILS the golden)" \
  || bad "G27 logged-out with a non-zero exit (got $g27r, mutant $g27m)"
OPENAI_API_KEY=sk-not-a-real-value mh "$MH" --refresh --quiet
! grep -q 'sk-not-a-real-value' "$RT/hh/model-health.json" && jq -e '.apiKeys.OPENAI_API_KEY == true' "$RT/hh/model-health.json" >/dev/null 2>&1 \
  && ok "model-health records an API key's presence, never its value" || bad "model-health records an API key's presence, never its value"
rm -rf "$RT"

}

# ---- runner ------------------------------------------------------------------
# Every section above is one function; this list is the order they run in.
T_IDS=(
  t_render_engine_tests
  t_persona_team_default
  t_vendored_skills_import_integrity
  t_evals_instruction_regressions
  t_load_env_parser_tests
  t_role_source_contract
  t_design_team_layer
  t_installer_smoke_tests
  t_installer_smoke_install_sh_pointers_and_skills
  t_installer_smoke_hook_dialects_and_tool_configs
  t_local_models_layer_detection_lm_shim
  t_swarm_backlog_shim
  t_portable_timeout_shim
  t_standalone_jq_bootstrap
  t_worktree_reaper_proof_of_merge_safety_model
  t_project_mode
  t_install_ledger
  t_install_ledger_lock_races
  t_install_ledger_real_writers
  t_install_ledger_phases_2_3
  t_install_ledger_phases_2_3_end_to_end_and_regressions
  t_install_ledger_phases_2_3_skill_name_conflicts
  t_model_catalog_contract_pools_and_skill_pins
  t_model_routing_by_kind_model_pick_goldens
)
T_TITLES=(
  "render-engine tests"
  "PERSONA team default"
  "vendored skills (import integrity)"
  "evals (instruction regressions)"
  "load_env parser tests"
  "role source contract"
  "design-team layer"
  "installer smoke tests"
  "installer smoke: install.sh, pointers and skills"
  "installer smoke: hook dialects and tool configs"
  "local-models layer (detection + lm shim)"
  "swarm backlog shim"
  "portable timeout shim"
  "standalone jq bootstrap"
  "worktree reaper (proof-of-merge safety model)"
  "project mode"
  "install ledger"
  "install ledger: lock races"
  "install ledger: real writers"
  "install ledger, phases 2–3"
  "install ledger, phases 2–3: end to end and regressions"
  "install ledger, phases 2–3: skill-name conflicts"
  "model catalog contract, pools and skill pins"
  "model routing by kind (model-pick goldens)"
)

run_usage() {
  cat >&2 <<'USAGE'
usage: ./test.sh [--list] [--only <section>[,<section>…]] [--changed [<base>]] [-j <n>]

  (no flags)        every section, one after another (what CI runs)
  --list            print each section's id and title, run nothing
  --only <s,…>      just these sections: an exact id, or a word in an id or title
  --changed [base]  just the sections the diff against <base> (default: origin/main)
                    can affect, plus uncommitted and untracked files; a change the
                    runner can't place runs everything
  -j, --jobs <n>    run sections as <n> parallel processes (output stays in order)
USAGE
  exit 2
}

# run_pick <token>: the ids a --only token names (exact id first, then a word match).
run_pick() {
  local tok="$1" i hit=""
  for i in "${!T_IDS[@]}"; do [ "${T_IDS[$i]}" = "$tok" ] && { echo "${T_IDS[$i]}"; return 0; }; done
  for i in "${!T_IDS[@]}"; do
    case "$(printf '%s %s' "${T_IDS[$i]}" "${T_TITLES[$i]}" | tr '[:upper:]' '[:lower:]')" in
      *"$(printf '%s' "$tok" | tr '[:upper:]' '[:lower:]')"*) echo "${T_IDS[$i]}"; hit=1;;
    esac
  done
  [ -n "$hit" ] || { echo "test.sh: no section matches '$tok' (see --list)" >&2; return 1; }
}

# run_changed <base>: the ids a diff can affect, one per line; "ALL" when it can't tell.
# A file counts toward a section when the section's code names it (its path, its
# directory, or its basename). A changed line of test.sh counts toward the section it
# sits in. A file no section names is a doc (skipped) or code (everything runs).
run_changed() {
  local base="$1" mb files f hit i needle line
  mb="$(git -C "$DIR" merge-base HEAD "$base" 2>/dev/null)" || mb="$base"
  files="$( { git -C "$DIR" diff --name-only "$mb" 2>/dev/null; git -C "$DIR" ls-files --others --exclude-standard 2>/dev/null; } | sort -u)"
  [ -n "$files" ] || return 0
  local pre; pre="$(awk '/^[a-z_]*\(\) \{$/ { exit } { print }' "$DIR/test.sh")"
  printf '%s\n' "$files" | while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ "$f" = test.sh ]; then
      # Changed lines of the current file → the function each sits in.
      git -C "$DIR" diff -U0 "$mb" -- test.sh 2>/dev/null | sed -n 's/^@@ -[0-9,]* +\([0-9]*\)\(,\([0-9]*\)\)\{0,1\} @@.*/\1 \3/p' |
        while read -r line cnt; do
          [ "${cnt:-1}" = 0 ] && cnt=1
          awk -v s="$line" -v n="${cnt:-1}" '
            /^# ---- runner/ { runner=1 }
            !runner && /^t_[a-z0-9_]*\(\) \{$/ { cur=substr($0, 1, index($0, "(")-1) }
            NR>=s && NR<s+n { print ((runner || cur=="") ? "ALL test.sh (prelude or runner)" : cur) }' "$DIR/test.sh"
        done
      git -C "$DIR" ls-files --error-unmatch test.sh >/dev/null 2>&1 || echo "ALL test.sh (untracked)"
      continue
    fi
    # What the installer ships or renders from reaches most sections indirectly
    # (through customize.sh, a $VAR path, a rendered home), so names can't place it.
    case "$f" in
      template.md|customize.sh|install*.sh|uninstall.sh|render-roles.sh|setup-memory-os.sh|\
      lib/*|hooks/*|roles/*|examples/*|routing/*|contracts/*|settings-permissions*|skills-*.json|\
      lm|portable-timeout|.github/*) echo "ALL $f (installer input)"; continue;;
    esac
    # Named in the prelude (helpers every section uses) → everything.
    if printf '%s' "$pre" | grep -qF -- "$f"; then
      echo "ALL $f (named in test.sh's prelude)"; continue
    fi
    hit=""
    for i in "${!T_IDS[@]}"; do
      for needle in "$f" "${f%/*}/" "$(basename "$f")"; do
        case "$needle" in "$f/"|/) continue;; esac
        if declare -f "${T_IDS[$i]}" | grep -qF -- "$needle"; then echo "${T_IDS[$i]}"; hit=1; break; fi
      done
    done
    [ -n "$hit" ] && continue
    case "$f" in
      README*|CHANGELOG.md|LICENSE|PLAN-*.md|docs/*|audits/*|*.png|*.jpg) ;;   # prose nothing tests
      *) echo "ALL $f (no section names it)";;
    esac
  done | awk '!seen[$0]++'
}

run_serial() {   # run the named sections in this process, then summarise
  local s
  for s in "$@"; do "$s"; done
  echo ""
  echo "$pass passed, $fail failed"
  rm -f "$OUT" "$ERR"
  [ "$fail" -eq 0 ]
}

run_parallel() {   # <jobs> <ids…>: one child per section, output in order
  local jobs="$1"; shift
  local pd="$TMPD/par" s tp=0 tf=0 line
  mkdir -p "$pd"
  printf '%s\n' "$@" | xargs -P "$jobs" -I{} sh -c '"$1" "$2" --only "$3" > "$4/$3.log" 2>&1; echo $? > "$4/$3.rc"' _ "$BASH" "$DIR/test.sh" {} "$pd"
  for s in "$@"; do
    line="$(tail -n 1 "$pd/$s.log" 2>/dev/null)"
    # The section's lines, minus its own blank-and-summary tail; a crash keeps its error.
    case "$line" in *" passed, "*" failed") sed -e '$d' "$pd/$s.log" | sed -e '$d';; *) cat "$pd/$s.log";; esac
    case "$line" in
      *" passed, "*" failed")
        tp=$((tp + ${line%% passed*})); line="${line#* passed, }"; tf=$((tf + ${line%% failed*}));;
      *) tf=$((tf + 1)); printf '  FAIL %s ended without a summary (exit %s): see the output above\n' "$s" "$(cat "$pd/$s.rc" 2>/dev/null)";;
    esac
  done
  echo ""
  echo "$tp passed, $tf failed"
  [ "$tf" -eq 0 ]
}

run_main() {
  local only="" changed="" base="origin/main" jobs=1 list="" sel=() s tok
  while [ $# -gt 0 ]; do
    case "$1" in
      --list) list=1; shift;;
      --only) [ $# -ge 2 ] || run_usage; only="$2"; shift 2;;
      --only=*) only="${1#--only=}"; shift;;
      --changed) changed=1; shift; case "${1:-}" in ""|-*) ;; *) base="$1"; shift;; esac;;
      -j|--jobs) [ $# -ge 2 ] || run_usage; jobs="$2"; shift 2;;
      -j*) jobs="${1#-j}"; shift;;
      -h|--help) run_usage;;
      *) echo "test.sh: unknown argument '$1'" >&2; run_usage;;
    esac
  done
  case "$jobs" in ''|*[!0-9]*) echo "test.sh: -j takes a number" >&2; exit 2;; esac
  if [ -n "$list" ]; then
    for s in "${!T_IDS[@]}"; do printf '%-62s %s\n' "${T_IDS[$s]}" "${T_TITLES[$s]}"; done
    exit 0
  fi
  if [ -n "$only" ]; then
    for tok in $(printf '%s' "$only" | tr ',' ' '); do
      while IFS= read -r s; do sel+=("$s"); done < <(run_pick "$tok" || echo "__none__")
    done
    case " ${sel[*]} " in *" __none__ "*) exit 2;; esac
  elif [ -n "$changed" ]; then
    local picked; picked="$(run_changed "$base")"
    if printf '%s\n' "$picked" | grep -q '^ALL '; then
      echo "test.sh --changed: every section, because: $(printf '%s\n' "$picked" | sed -n 's/^ALL //p' | awk '!s[$0]++' | paste -sd ';' - | sed 's/;/; /g')" >&2
      sel=("${T_IDS[@]}")
    elif [ -z "$picked" ]; then
      echo "test.sh --changed: nothing against $base that a section tests" >&2
      echo ""; echo "0 passed, 0 failed"; exit 0
    else
      for s in "${T_IDS[@]}"; do printf '%s\n' "$picked" | grep -qx "$s" && sel+=("$s"); done
      if [ "${#sel[@]}" -eq 0 ]; then
        echo "test.sh --changed: picked nothing it knows ($(printf '%s' "$picked" | tr '\n' ' ')) → every section" >&2
        sel=("${T_IDS[@]}")
      else
        echo "test.sh --changed: ${#sel[@]} of ${#T_IDS[@]} sections: ${sel[*]}" >&2
      fi
    fi
  else
    sel=("${T_IDS[@]}")
  fi
  if [ "$jobs" -gt 1 ] && [ "${#sel[@]}" -gt 1 ]; then
    run_parallel "$jobs" "${sel[@]}"
  else
    run_serial "${sel[@]}"
  fi
}

run_main "$@"

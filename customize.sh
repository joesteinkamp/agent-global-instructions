#!/usr/bin/env bash
# Customize this AI instruction set for YOUR context by answering a few
# questions, then write finalized file(s). Source of truth is template.md.
#
#   ./customize.sh             interactive — asks questions, then writes output
#   ./customize.sh --print     non-interactive — render to stdout (uses defaults
#                              + my-context.env if present)
#   ./customize.sh --project   non-interactive — write AGENTS.md/CLAUDE.md into
#                              the CURRENT directory (uses defaults +
#                              my-context.env). Refuses to write into this
#                              harness checkout: rendering the globals on top of
#                              the repo that authors them makes every session
#                              here load the same instructions twice.
#   ./customize.sh --global    non-interactive — write the machine-wide files
#                              (~/.claude, ~/AGENTS.md, ~/.codex).
#                              Prompts to confirm; add --yes (or -y) to skip the
#                              prompt for scripted / zero-prompt re-runs.
#   ./customize.sh --scan-mcp  detect MCP servers and write mcp-rules.local
#
# Defaults are GENERIC on purpose (this is a shareable template). To keep your
# own answers without editing this script or committing them, copy
# my-context.env.example -> my-context.env (gitignored) and set your values.
#
# Env knobs: set any variable below in the environment to override a default
# (e.g. PREVIEW=tailscale ./customize.sh --print). Set AIGI_NO_USER_ENV=1 to
# ignore my-context.env / mcp-rules.local (used by the examples and test.sh).
set -euo pipefail

if [ "${BASH_VERSINFO[0]:-0}" -lt 3 ] \
   || { [ "${BASH_VERSINFO[0]:-0}" -eq 3 ] && [ "${BASH_VERSINFO[1]:-0}" -lt 2 ]; }; then
  echo "customize.sh needs bash 3.2+ (found ${BASH_VERSION:-unknown})." >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi

# Lowercase helper — bash 3.2 (macOS' system bash) lacks the ${var,,} expansion.
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$DIR/template.md"
[ -f "$TEMPLATE" ] || { echo "Missing template: $TEMPLATE" >&2; exit 1; }

# ---- single source of truth for variable names ------------------------------
# Adding a template {{VAR}} is a one-line change here: SUBST_VARS drives both the
# values handed to awk and the substitution loop, and all three lists drive the
# load_env allowlist — nothing to keep in sync by hand.
SUBST_VARS=(NAME CALL_ME PRONOUNS ROLE TIMEZONE CARES ENVIRONMENT TEAM_ROLES TEAM_DEFAULT TS_HOST)  # {{VAR}} <-> $VAR
CTRL_VARS=(PREVIEW AUTONOMY PERSONA MEM_BLOCK MEM_KIND MEM_PATH MEM_TOOL LOCAL_MODELS INSTALL_ON_CONFLICT INSTALL_AI_CHECK INSTALL_AI_CHECK_CMD)  # control render/install, not substituted
INC_VARS=(INC_MEMORY INC_TEAMS INC_WORKTREES INC_ORCHESTRATION INC_LOCAL_MODELS INC_IMPROVE INC_TOOLS INC_PROPOSALS INC_ARTIFACTS INC_PROSE INC_DESIGN INC_PROJECT INC_DOCS INC_CORRECTIONS INC_CHANGELOG)

# ---- temp-file cleanup (no leaks on error paths) ----------------------------
TMPFILES=()
cleanup() { [ ${#TMPFILES[@]} -gt 0 ] && rm -f "${TMPFILES[@]}" || true; }
trap cleanup EXIT
# mktmp [dir]: temp file in $dir (default $TMPDIR). render_to passes the
# destination's dir so the later mv is a same-filesystem (atomic) rename.
mktmp() {
  local d="${1:-${TMPDIR:-/tmp}}" t
  t="$(mktemp "$d/.aigi.XXXXXX" 2>/dev/null)" || { echo "mktemp failed in $d" >&2; return 1; }
  TMPFILES+=("$t"); printf '%s' "$t"
}

# Record which allow-listed keys arrived via the SHELL ENVIRONMENT before the
# defaults below fill in the rest: an explicit `INC_DESIGN=n ./customize.sh`
# must outrank team-context.env / my-context.env (the context files supply
# defaults, not overrides). load_env skips these keys.
ENV_SET=" "
for _v in "${SUBST_VARS[@]}" "${CTRL_VARS[@]}" "${INC_VARS[@]}"; do
  [ -n "${!_v+x}" ] && ENV_SET="$ENV_SET$_v "
done

# ---- generic defaults (override via env or my-context.env) -------------------
# `: "${VAR:=default}"` keeps an inherited environment value if one is set.
: "${NAME:=Your full name}"
: "${CALL_ME:=your name}"
: "${PRONOUNS:=they/them}"
: "${ROLE:=your role}"
: "${TIMEZONE:=your timezone & city}"
: "${CARES:=quality work and shipping fast}"
: "${ENVIRONMENT:=}"            # optional; if empty, the Environment line is omitted
: "${PREVIEW:=local}"          # tailscale | local | none
: "${TS_HOST:=your-host.ts.net}"
: "${AUTONOMY:=aggressive}"    # aggressive | balanced
: "${PERSONA:=designer}"       # designer | design-engineer | design-manager — picks the team default only
# TEAM_DEFAULT is DERIVED from PERSONA in normalize_inputs(), never asked or read:
# the lenses an agent team starts from. It is the ONE thing PERSONA changes in
# the render (test.sh asserts that), so a value set in the environment or a
# context file is overwritten rather than allowed to disagree with PERSONA.
TEAM_DEFAULT=""
# The team-role palette is DERIVED from roles/*.md rather than restated here.
# Those files are what install-roles.sh renders into every tool's agents
# directory, so they are what an agent can actually spawn by name — and a
# second, hand-kept list drifts the moment a role is added. It already did:
# harness-steward shipped and the palette still named six roles, in prose form
# ("front-end engineer") that never matched the file names agents must reference
# ("frontend-engineer"). An explicit TEAM_ROLES from the environment or
# my-context.env still wins; the literal below is the fallback for a checkout
# with no roles/ dir, so the template stays usable on its own.
if [ -z "${TEAM_ROLES:-}" ] && [ -d "$DIR/roles" ]; then
  _tr=""
  for _f in "$DIR"/roles/*.md; do
    [ -e "$_f" ] || continue
    [ "$(basename "$_f")" = "README.md" ] && continue
    # Same frontmatter reader as render-roles.sh, CR-stripped so CRLF files parse.
    _n="$(awk '
      { sub(/\r$/,"") }
      NR==1 && $0!="---" { exit }
      NR==1 { infm=1; next }
      infm && $0=="---" { exit }
      infm && /^name:/ { v=$0; sub(/^name:[[:space:]]*/,"",v); gsub(/[[:space:]]+$/,"",v); print v; exit }
    ' "$_f")"
    [ -n "$_n" ] || _n="$(basename "$_f" .md)"
    _tr="${_tr:+$_tr, }$_n"
  done
  [ -n "$_tr" ] && TEAM_ROLES="$_tr"
  unset _f _n _tr
fi
: "${TEAM_ROLES:=front-end engineer, back-end engineer, technical architect, product designer, UI designer, UX researcher}"
: "${MCP_RULES:=}"             # per-server "when to use" bullets; usually filled by --scan-mcp
: "${LOCAL_MODELS:=}"          # hand-registered local-model endpoints, verbatim registry lines
                               # (name|backend|base_url|model|tier), one per line — the escape
                               # hatch for servers autodetection can't see (custom ports, remote
                               # boxes over Tailscale, an MLX Mac). Merged ahead of autodetection.
: "${EXTRAS:=}"                # personal sections spliced in verbatim; filled from extras.local.md
# What install.sh does with a file you edited when nobody can answer (D1:
# replace, after saving yours), and the optional advisory AI check of edited
# Markdown (off | local = the lm shim | command = INSTALL_AI_CHECK_CMD, which
# reads the prompt on stdin and prints a JSON verdict). PLAN-install-preservation.md §7.
: "${INSTALL_ON_CONFLICT:=replace}"
: "${INSTALL_AI_CHECK:=off}"
: "${INSTALL_AI_CHECK_CMD:=}"
: "${INC_MEMORY:=y}"; : "${INC_TEAMS:=y}"; : "${INC_WORKTREES:=y}"; : "${INC_ORCHESTRATION:=y}"; : "${INC_LOCAL_MODELS:=y}"; : "${INC_IMPROVE:=y}"; : "${INC_TOOLS:=y}"
: "${INC_PROPOSALS:=y}"; : "${INC_ARTIFACTS:=y}"; : "${INC_PROSE:=y}"; : "${INC_PROJECT:=y}"; : "${INC_DOCS:=y}"; : "${INC_CORRECTIONS:=y}"; : "${INC_CHANGELOG:=y}"
# INC_DESIGN starts UNSET (empty) on purpose: normalize_inputs() seeds it to "y"
# (design is on for everyone), while an explicit y/n from the environment or
# my-context.env always wins.
: "${INC_DESIGN:=}"            # y | n | "" (unset → y)

# Where the user's memory / notes actually live. MEM_KIND drives which bullets
# the memory-os section renders ({{MEMORY_PATHS}}); MEM_PATH / MEM_TOOL fill in
# the specifics. Default stays GENERIC so the shared template names no one store.
: "${MEM_KIND:=generic}"        # generic | local | mcp | both
: "${MEM_PATH:=}"               # local store path (e.g. ~/.ai-memory/) when local/both
: "${MEM_TOOL:=}"               # notes app via MCP (e.g. Notion, Obsidian) when mcp/both

# ---- safe loader: parse KEY=VALUE (NO sourcing => no code execution) ---------
# Only allow-listed keys are honored; values may be single/double quoted and may
# span multiple lines while inside quotes. Assignment is via printf -v, never eval.
# A value's closing quote must end its line (the natural shell style); the
# continuation loop reads further lines only while the quote is still open.
load_env() {
  local file="$1" line key val rest
  local sq="'" bs='\'   # single chars; used to build the '\'' idiom literally
  # Allowlist as a space-delimited set (keys are identifiers, never contain
  # spaces) — bash 3.2 has no associative arrays. Leading/trailing spaces let
  # the membership test below match whole tokens only.
  local allowed=" ${SUBST_VARS[*]} ${CTRL_VARS[*]} ${INC_VARS[*]} "
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"                       # tolerate CRLF (Windows) files
    case "$line" in ''|'#'*) continue;; esac
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"; key="${key//[[:space:]]/}"
    [[ "$allowed" == *" $key "* ]] || continue
    [[ "${ENV_SET:-}" == *" $key "* ]] && continue   # explicit shell env wins over context files
    val="${line#*=}"
    case "$val" in
      \"*) val="${val#\"}"
           while [[ "$val" != *\" ]]; do
             IFS= read -r rest || { echo "load_env: unterminated \" for $key in ${file##*/} — ignoring" >&2; continue 2; }
             val="$val"$'\n'"${rest%$'\r'}"
           done
           val="${val%\"}";;
      \'*) val="${val#\'}"
           while [[ "$val" != *\' ]]; do
             IFS= read -r rest || { echo "load_env: unterminated ' for $key in ${file##*/} — ignoring" >&2; continue 2; }
             val="$val"$'\n'"${rest%$'\r'}"
           done
           val="${val%\'}"
           # POSIX single-quote idiom '\'' -> ' . Build the 4-char pattern from
           # single-char vars and quote it in the substitution so the match is
           # literal — bash 3.2 mishandles backslashes in an inline ${//} pattern.
           val="${val//"$sq$bs$sq$sq"/$sq}";;
      *)   val="${val#"${val%%[![:space:]]*}"}" # unquoted: trim surrounding whitespace
           val="${val%"${val##*[![:space:]]}"}";;
    esac
    printf -v "$key" '%s' "$val"
  done < "$file"
}

# Where the personal layers come from: this checkout, file by file. A global
# render from a checkout that lacks one (a fresh clone, a worktree, a team
# fork that only commits team-context.env) would silently drop that layer from
# ~/AGENTS.md, so for any layer missing here it uses the copy the last global
# render saved in install-state/layers/, and says so (PLAN R7/A6). To retire a
# layer for good, empty the file rather than deleting it.
STATE_DIR="${AIGI_STATE_DIR:-$HOME/.ai/install-state}"
GLOBAL_RENDER=""
# The install-policy queries install.sh makes count as global too: they must
# answer with the layers ~/AGENTS.md was rendered from, not the defaults.
case "${1:-}" in --global) _gq=1;; --on-conflict|--ai-check|--ai-check-cmd|--autonomy) _gq=quiet;; *) _gq="";; esac
if [ -z "${AIGI_NO_USER_ENV:-}" ] && { [ "${AIGI_GLOBAL_RENDER:-}" = 1 ] || [ -n "$_gq" ]; }; then GLOBAL_RENDER=1; fi
layer_file() {  # $1 = layer name — prints the file to read, or nothing
  if [ -f "$DIR/$1" ]; then printf '%s\n' "$DIR/$1"
  elif [ -n "$GLOBAL_RENDER" ] && [ -f "$STATE_DIR/layers/$1" ]; then
    [ "$_gq" = quiet ] || echo "  note: $DIR has no $1 — using the copy the last install saved ($STATE_DIR/layers/$1)" >&2
    printf '%s\n' "$STATE_DIR/layers/$1"
  fi
}
export PV_LAYERS_DIR="$DIR" PV_LAYERS_FALLBACK="$STATE_DIR/layers"

if [ -z "${AIGI_NO_USER_ENV:-}" ]; then
  # Team baseline first (committed by a team fork), personal answers second —
  # so my-context.env overrides team-context.env key by key.
  _lf="$(layer_file team-context.env)"; [ -n "$_lf" ] && load_env "$_lf"
  _lf="$(layer_file my-context.env)";   [ -n "$_lf" ] && load_env "$_lf"
  _lf="$(layer_file mcp-rules.local)";  [ -n "$_lf" ] && MCP_RULES="$(cat "$_lf")"
  # Personal sections the shared template can't express (e.g. machine-specific
  # serving notes) — spliced in verbatim at {{EXTRAS}}, so they survive every
  # re-render instead of living as hand-edits in the rendered output.
  _lf="$(layer_file extras.local.md)";  [ -n "$_lf" ] && EXTRAS="$(cat "$_lf")"
fi

# Record whether MEM_BLOCK was supplied verbatim (env or my-context.env) BEFORE
# we ever build one — build_mem_block honors that as a power-user escape hatch.
MEM_BLOCK_EXPLICIT=""; [ -n "${MEM_BLOCK:-}" ] && MEM_BLOCK_EXPLICIT=1

# Build the {{MEMORY_PATHS}} bullets from MEM_KIND/MEM_PATH/MEM_TOOL. Re-runnable:
# it only short-circuits on an explicit MEM_BLOCK, so calling it after the
# interactive prompts rebuilds from the freshly chosen backend.
build_mem_block() {
  [ -n "$MEM_BLOCK_EXPLICIT" ] && return 0
  local proj='  - Any `MEMORY.md` / `memory/` directory, or `AGENTS.md` / `CLAUDE.md`, shipped by the project or tool you'\''re running under.'
  local localb mcpb
  if [ -n "$MEM_PATH" ]; then
    localb="  - A local memory store at \`$MEM_PATH\` — read its identity/values files, curated user facts, and any per-agent memory directories before anything personal."
  else
    localb='  - A local memory store on this machine — an agent "memory OS" with identity/values files, curated user facts, and per-agent memory directories.'
  fi
  if [ -n "$MEM_TOOL" ]; then
    mcpb="  - My notes live in **$MEM_TOOL** — reach it through its MCP server and search there for relevant context before asking me."
  else
    mcpb='  - My notes live in a connected notes app — reach it through its MCP server and search there before asking me.'
  fi
  case "$MEM_KIND" in
    local) MEM_BLOCK="$localb"$'\n'"$proj";;
    mcp)   MEM_BLOCK="$mcpb"$'\n'"$proj";;
    both)  MEM_BLOCK="$localb"$'\n'"$mcpb"$'\n'"$proj";;
    *)     MEM_BLOCK='  - A dedicated memory store on this machine — e.g. an agent "memory OS" with identity/values files, curated user facts, and per-agent memory directories.'$'\n'"$proj";;
  esac
}

# ---- normalize & validate enum/toggle inputs --------------------------------
# Canonicalize toggles (accept y/Y/yes/YES/true/1/on) and the enums (any case)
# from ANY source — environment, my-context.env, or interactive answers — so
# render()'s exact-match comparisons can never silently drop a section on a
# capital "Y" or a typo'd enum. Unknown enum values warn (instead of silently
# dropping the block) and fall back to the documented default. Called once for
# the non-interactive paths below, and again after the interactive prompts.
normalize_inputs() {
  local _v
  # PERSONA: the three design-team roles. The older values (product-designer,
  # engineer, generic) still parse, mapped onto the nearest new one. Spaces and
  # underscores read as hyphens ("Design Manager" = design-manager). Patterns
  # are exact rather than "design*" / "prod*" prefixes, so a value like
  # product-manager warns instead of silently becoming designer.
  _v="$(lc "$PERSONA" | tr ' _' '--')"
  case "$_v" in
    design-engineer|design-eng|design-dev|eng*|dev*|swe|frontend|front-end|backend|back-end)
      PERSONA=design-engineer;;
    design-manager|design-mgr|design-lead|manager|mgr|lead|dm)
      PERSONA=design-manager;;
    designer|design|product-designer|prod|pd|ux|ui|ux-designer|ui-designer|generic|'')
      PERSONA=designer;;
    *) echo "customize.sh: unknown PERSONA='$PERSONA' (expected designer/design-engineer/design-manager); using designer." >&2; PERSONA=designer;;
  esac
  # The lenses a team starts from, by persona. `refuter` is not listed here:
  # the template bullet adds it for every persona. render() reads it
  # indirectly (${!v} over SUBST_VARS), which shellcheck can't see.
  # shellcheck disable=SC2034
  case "$PERSONA" in
    design-engineer) TEAM_DEFAULT='`frontend-engineer`, `ui-designer`';;
    design-manager)  TEAM_DEFAULT='`design-manager`, `product-designer`, `ux-researcher`';;
    *)               TEAM_DEFAULT='`product-designer`, `ux-researcher`, `ui-designer`';;
  esac
  # The Design section is ON by default for every persona — everyone should
  # design better. Only an explicit INC_DESIGN=n (env or my-context.env) turns
  # it off. Runs before the toggle loop so the value gets canonicalized.
  [ -z "$INC_DESIGN" ] && INC_DESIGN=y
  for _v in "${INC_VARS[@]}"; do
    case "$(lc "${!_v}")" in y*|true|1|on) printf -v "$_v" y;; *) printf -v "$_v" n;; esac
  done
  case "$(lc "$AUTONOMY")" in
    agg*) AUTONOMY=aggressive;;
    bal*) AUTONOMY=balanced;;
    *) echo "customize.sh: unknown AUTONOMY='$AUTONOMY' (expected aggressive/balanced); using aggressive." >&2; AUTONOMY=aggressive;;
  esac
  case "$(lc "$PREVIEW")" in
    tail*) PREVIEW=tailscale;;
    loc*)  PREVIEW=local;;
    non*)  PREVIEW=none;;
    *) echo "customize.sh: unknown PREVIEW='$PREVIEW' (expected tailscale/local/none); using local." >&2; PREVIEW=local;;
  esac
  case "$(lc "$MEM_KIND")" in
    loc*)        MEM_KIND=local;;
    both)        MEM_KIND=both;;
    mcp|note*|notion*|obsid*) MEM_KIND=mcp;;
    gen*|'')     MEM_KIND=generic;;
    *) echo "customize.sh: unknown MEM_KIND='$MEM_KIND' (expected generic/local/mcp/both); using generic." >&2; MEM_KIND=generic;;
  esac
  build_mem_block
}
normalize_inputs

# ---- MCP detection ----------------------------------------------------------
# Print the names of MCP servers configured for Claude Code on this machine.
detect_mcps() {
  command -v claude >/dev/null 2>&1 || return 0
  claude mcp list 2>/dev/null \
    | grep -E ': https?://' \
    | sed -E 's/: https?:\/\/.*$//; s/[[:space:]]+$//' \
    | awk 'NF && !seen[$0]++'
}

# Suggest a default "when to use" rule for a server, by name.
suggest_rule() {
  local n; n="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$n" in
    *notion*work*)     echo "**Notion (work)** — work notes, projects, and docs; keep separate from personal.";;
    *notion*personal*) echo "**Notion (personal)** — personal notes only; keep separate from work.";;
    *notion*)          echo "**Notion** — notes and docs.";;
    *gmail*)           echo "**Gmail** — read/search freely; draft replies but never send without my confirmation.";;
    *calendar*)        echo "**Calendar** — read/check freely; never create, change, or RSVP to events without my confirmation.";;
    *drive*)           echo "**Google Drive** — read/search freely; ask before creating or overwriting files.";;
    *figma*)           echo "**Figma** — pull designs and specs for reference.";;
    *robinhood*)       echo "**Robinhood** — read positions/quotes only; NEVER place, cancel, or modify orders without my explicit confirmation.";;
    *)                 echo "**$1** — (describe when to use this).";;
  esac
}

# Build MCP_RULES from detected servers + suggested defaults, save to
# mcp-rules.local (gitignored). $1=interactive lets you edit each rule.
scan_mcp() {
  local names out="" n def rule
  names="$(detect_mcps)"
  if [ -z "$names" ]; then
    echo "No MCP servers detected (needs the 'claude' CLI with servers configured)."; return 0
  fi
  echo "Detected MCP servers:"; printf '%s\n' "$names" | sed 's/^/  - /'; echo ""
  while IFS= read -r n; do
    [ -z "$n" ] && continue
    def="$(suggest_rule "$n")"
    if [ "${1:-}" = "interactive" ]; then rule="$(ask "Rule for '$n'" "$def")"; else rule="$def"; fi
    out="${out}${out:+
}- ${rule}"
  done <<< "$names"
  printf '%s\n' "$out" > "$DIR/mcp-rules.local"
  MCP_RULES="$out"
  echo ""; echo "Saved $DIR/mcp-rules.local"
}

# ---- local-model detection ---------------------------------------------------
# Coarse capability tier from the parameter count embedded in a model name or
# size string ("qwen3:32b", "7.6B"): >=14B => strong, else light. A default the
# hand-registered LOCAL_MODELS lines can override per entry.
lm_tier() {
  local n
  n="$(printf '%s' "$(lc "$1")" | grep -oE '[0-9]+(\.[0-9]+)?b' | head -1)" || true
  n="${n%b}"
  if [ -n "$n" ] && awk -v s="$n" 'BEGIN{exit !(s+0>=14)}'; then echo strong; else echo light; fi
}

# Emit the ~/.ai/local-models registry (name|backend|base_url|model|tier, one
# per line) for every local-model endpoint this machine can reach. Sources:
#   1. LOCAL_MODELS from my-context.env — verbatim registry lines, authoritative
#      (the escape hatch for custom ports, remote boxes over Tailscale, an MLX
#      Mac — anything autodetection can't see).
#   2. A running Ollama at 127.0.0.1:11434 — every pulled model, enumerated.
#   3. A generic OpenAI-compatible server at 127.0.0.1:8080 (llama-server and
#      mlx_lm.server both default there) — whatever /v1/models reports.
# Autodetection needs curl+jq and a RUNNING server (a bare binary reveals no
# models or ports — never start one on the user's behalf). AIGI_NO_PROBE=1
# skips the network probes (tests, air-gapped renders). Empty output means
# "no local models here" — the caller then removes the registry file.
detect_local_models() {
  local out="" seen=" " line url model size tier json backend
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue;; esac
    case "$line" in
      *\|*\|*\|*\|*) ;;
      *) echo "local-models: skipping malformed LOCAL_MODELS line (need name|backend|url|model|tier): $line" >&2; continue;;
    esac
    out="$out$line"$'\n'
    url="$(printf '%s' "$line" | cut -d'|' -f3)"
    model="$(printf '%s' "$line" | cut -d'|' -f4)"
    seen="$seen$url,$model "
  done <<EOF
$LOCAL_MODELS
EOF
  if [ -z "${AIGI_NO_PROBE:-}" ] && command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    url="http://127.0.0.1:11434"
    json="$(curl -fsS --max-time 2 "$url/api/tags" 2>/dev/null)" || json=""
    if [ -n "$json" ]; then
      while IFS=$'\t' read -r model size; do
        [ -z "$model" ] && continue
        case "$seen" in *" $url,$model "*) continue;; esac
        tier="$(lm_tier "$model $size")"
        out="${out}ollama:$model|ollama|$url|$model|$tier"$'\n'
        seen="$seen$url,$model "
      done <<EOF
$(printf '%s' "$json" | jq -r '.models[] | [.name, (.details.parameter_size // "")] | @tsv' 2>/dev/null)
EOF
    fi
    url="http://127.0.0.1:8080"
    json="$(curl -fsS --max-time 2 "$url/v1/models" 2>/dev/null)" || json=""
    if [ -n "$json" ]; then
      # Which runtime answers a generic /v1/models is a guess from installed
      # binaries; the label is informational — the API contract is identical.
      backend=openai
      command -v llama-server >/dev/null 2>&1 && backend=llamacpp
      command -v mlx_lm.server >/dev/null 2>&1 && backend=mlx
      while IFS= read -r model; do
        [ -z "$model" ] && continue
        case "$seen" in *" $url,$model "*) continue;; esac
        tier="$(lm_tier "$model")"
        out="${out}$backend:${model##*/}|$backend|$url|$model|$tier"$'\n'
        seen="$seen$url,$model "
      done <<EOF
$(printf '%s' "$json" | jq -r '.data[].id // empty' 2>/dev/null)
EOF
    fi
  fi
  printf '%s' "$out"
}

# The playbooks bound every delegate with `timeout N …` (GNU coreutils), which
# stock macOS doesn't have: the hardened launch form dies with exit 127 and
# worktree-reap skips its forge check. So install the portable stand-in at
# ~/.local/bin/timeout, but only where no other `timeout` is on PATH — a real
# one always wins, and once one appears our shim is removed again. Marker-
# checked, like `lm`, so a foreign file at that path is never touched.
install_timeout_shim() {
  local dest="$HOME/.local/bin/timeout" other ours=""
  [ -f "$DIR/portable-timeout" ] || return 0
  [ -f "$dest" ] && grep -q 'agent-global-instructions' "$dest" 2>/dev/null && ours=1
  [ -e "$dest" ] && [ -z "$ours" ] && return 0
  other="$(type -aP timeout 2>/dev/null | grep -vxF "$dest" | head -1 || true)"
  if [ -n "$other" ]; then
    [ -n "$ours" ] && rm -f "$dest" && echo "  removed ~/.local/bin/timeout (shim no longer needed: $other)"
    return 0
  fi
  mkdir -p "$HOME/.local/bin"
  if cmp -s "$DIR/portable-timeout" "$dest" 2>/dev/null; then
    echo "  ok ~/.local/bin/timeout (up to date)"
  else
    install -m 0755 "$DIR/portable-timeout" "$dest" \
      && echo "  wrote ~/.local/bin/timeout (portable shim — this machine has no GNU timeout)"
  fi
  command -v timeout >/dev/null 2>&1 \
    || echo "  (note: ~/.local/bin is not on PATH — add it so 'timeout' is invocable)"
}

# ---- pool plans: ~/.ai/pools, one `cli|plan|status|until|note` line per CLI ----
# plan is free, paid, api or unknown; status is ok or locked. Each detector
# reads only what costs no quota, and anything it can't read is `unknown` —
# never a guess, since a wrong `free` sends work away from a pool that's fine.
detect_pool_plan() {  # $1 = roster CLI name — prints the plan
  local raw="" t=""
  case "$1" in
    codex)
      # ChatGPT login: the plan rides in the token's (undocumented)
      # chatgpt_plan_type claim. API key: billed per token, no plan to exhaust.
      [ -f "$HOME/.codex/auth.json" ] && command -v jq >/dev/null 2>&1 \
        && raw="$(jq -r '
             if (.OPENAI_API_KEY // "") != "" or .auth_mode == "apikey" then "api"
             else (.tokens.id_token // "" | split(".")[1] // ""
                   | gsub("-"; "+") | gsub("_"; "/")
                   | . + ("=" * ((4 - length % 4) % 4))
                   | try (@base64d | fromjson
                          | .["https://api.openai.com/auth"].chatgpt_plan_type // "")
                     catch "")
             end' "$HOME/.codex/auth.json" 2>/dev/null)" ;;
    grok|agent|cursor-agent)
      # `about` asks the account API (Grok Build, formerly Cursor), not a model.
      # Grok Build prints `Subscription Tier   Free` (no colon). Skipped under
      # AIGI_NO_PROBE, like every other probe here.
      # The shim path covers a macOS shell whose PATH lacks ~/.local/bin yet.
      for t in timeout gtimeout "$HOME/.local/bin/timeout"; do
        command -v "$t" >/dev/null 2>&1 && break; t=""
      done
      if [ -z "${AIGI_NO_PROBE:-}" ] && [ -n "$t" ]; then
        raw="$("$t" 20 "$1" about < /dev/null 2>/dev/null \
               | sed -n 's/^Subscription Tier:\{0,1\}[[:space:]]*//p' | head -1)"
      fi ;;
  esac
  # Only names known to mean a plan count; anything else is unknown, since
  # a guessed `paid` routes named-model calls a free account can't make.
  case "$(lc "$raw")" in
    api) echo api ;;
    free|hobby) echo free ;;
    plus|pro|pro+|ultra|team|teams|business|enterprise|edu) echo paid ;;
    *) echo unknown ;;
  esac
}

kept_pool_lock() {  # $1 = CLI, $2 = existing pools file — prints status|until|note
  local line until today note
  today="$(date +%Y-%m-%d)"
  line="$(grep "^$1|" "$2" 2>/dev/null | head -1 || true)"
  until="$(printf '%s' "$line" | cut -d'|' -f4)"
  # ISO dates compare as strings, so a lock ends the day its date passes.
  if [ "$(printf '%s' "$line" | cut -d'|' -f3)" = locked ] && [ -n "$until" ] \
     && [ ! "$until" \< "$today" ]; then
    # Rebuilt field by field: a short line or a `|` in the note would
    # otherwise break the five-field format.
    note="$(printf '%s' "$line" | cut -s -d'|' -f5- | tr '|' '/')"
    printf 'locked|%s|%s' "$until" "$note"
  else
    printf 'ok||'
  fi
}

# ---- render(): filter sections + substitute vars, print to stdout -----------
# One awk pass. Variable values are passed through the environment (ENVIRON[],
# which performs NO escape processing), and substituted literally — so newlines,
# backslashes, ampersands, pipes, and braces in any value are safe. Section
# nesting is handled with a depth counter, so blocks can nest arbitrarily.
render() {
  local keep=":"
  [ -n "$ENVIRONMENT" ]          && keep="${keep}env-desc:"
  [ "$INC_MEMORY" = "y" ]        && keep="${keep}memory-os:"
  [ "$AUTONOMY" = "aggressive" ] && keep="${keep}autonomy-aggressive:" || keep="${keep}autonomy-balanced:"
  # Long-running-work guidance (/goal, /loop) ships under both postures: the
  # posture decides how far the agent goes before asking, not whether it knows
  # the long-run primitives exist. Its gates hold either way.
  keep="${keep}long-autonomy:"
  [ "$INC_TEAMS" = "y" ]         && keep="${keep}agent-teams:"
  [ "$INC_WORKTREES" = "y" ]     && keep="${keep}parallel-worktrees:"
  [ "$INC_ORCHESTRATION" = "y" ] && keep="${keep}cross-tool-orchestration:"
  [ "$INC_LOCAL_MODELS" = "y" ]  && keep="${keep}local-models:"
  [ "$INC_IMPROVE" = "y" ]       && keep="${keep}improve:"
  [ "$INC_TOOLS" = "y" ]         && keep="${keep}tools-mcp:"
  [ "$INC_PROPOSALS" = "y" ]     && keep="${keep}proposals:"
  [ "$INC_ARTIFACTS" = "y" ]     && keep="${keep}artifacts:"
  [ "$INC_PROSE" = "y" ]         && keep="${keep}prose:"
  case "$PREVIEW" in
    tailscale) keep="${keep}preview-tailscale:";;
    local)     keep="${keep}preview-local:";;
  esac
  [ "$INC_DESIGN" = "y" ]        && keep="${keep}design:"
  [ "$INC_PROJECT" = "y" ]       && keep="${keep}project-instructions:"
  [ "$INC_DOCS" = "y" ]          && keep="${keep}docs-first:"
  [ "$INC_CORRECTIONS" = "y" ]   && keep="${keep}corrections:"
  [ "$INC_CHANGELOG" = "y" ]     && keep="${keep}changelog:"

  # Pass values via the environment (ENVIRON[] does NO escape processing) using
  # `env`, so nothing leaks into the calling shell. SUBST_VARS drives both the
  # passthrough and the awk substitution loop.
  local v envargs=(AIGI_KEEP="$keep" AIGI_MEMORY_PATHS="$MEM_BLOCK" AIGI_MCP_RULES="$MCP_RULES" AIGI_EXTRAS="$EXTRAS" "AIGI_SUBST_VARS=${SUBST_VARS[*]}")
  for v in "${SUBST_VARS[@]}"; do envargs+=("AIGI_$v=${!v}"); done

  env "${envargs[@]}" awk '
    # Single left-to-right pass: copy literal text, and on each {{KEY}} emit the
    # mapped value WITHOUT re-scanning it — so a value that itself contains
    # "{{OTHER}}" is never re-expanded (order-independent, values stay literal).
    function render_line(s,   out, i, j, key) {
      out = ""
      while ((i = index(s, "{{")) > 0) {
        j = index(substr(s, i + 2), "}}")
        if (j == 0) break                              # no closing braces: rest is literal
        key = substr(s, i + 2, j - 1)
        out = out substr(s, 1, i - 1)
        out = out (key in val ? val[key] : "{{" key "}}")   # unknown placeholder: leave literal
        s = substr(s, i + j + 3)
      }
      return out s
    }
    BEGIN {
      keep = ENVIRON["AIGI_KEEP"]; drop = 0
      nv = split(ENVIRON["AIGI_SUBST_VARS"], vars, " ")
      for (k = 1; k <= nv; k++) val[vars[k]] = ENVIRON["AIGI_" vars[k]]
    }
    {
      line = $0
      if (line ~ /<!--SECTION:[A-Za-z0-9_-]+-->/) {
        if (drop > 0) { drop++; next }                 # nested inside a dropped block
        n = line; sub(/^.*<!--SECTION:/, "", n); sub(/-->.*$/, "", n)
        if (index(keep, ":" n ":") > 0) next           # keep: strip marker line only
        drop = 1; next                                 # start dropping this block
      }
      if (line ~ /<!--\/SECTION:[A-Za-z0-9_-]+-->/) {
        if (drop > 0) { drop--; next }                 # close of a dropped (possibly nested) block
        next                                           # close of a kept block: strip marker
      }
      if (drop > 0) next

      if (line == "{{MEMORY_PATHS}}") { if (ENVIRON["AIGI_MEMORY_PATHS"] != "") printf "%s\n", ENVIRON["AIGI_MEMORY_PATHS"]; next }
      if (line == "{{MCP_RULES}}")    { if (ENVIRON["AIGI_MCP_RULES"]    != "") printf "%s\n", ENVIRON["AIGI_MCP_RULES"];    next }
      if (line == "{{EXTRAS}}")       { if (ENVIRON["AIGI_EXTRAS"]       != "") printf "%s\n\n", ENVIRON["AIGI_EXTRAS"];     next }   # \n\n: blank line before the next section (the placeholder line has none after it)

      print render_line(line)
    }
  ' "$TEMPLATE"
}

# Render to a file atomically: temp file in the SAME dir as the destination, so
# the mv is a same-filesystem rename. A failed render never touches the dest and
# leaves no temp behind. Pass a second arg to back up an existing dest first.
render_to() {  # $1 = destination path, $2 = "backup" to save dest.bak.XXXXXX if it exists
  local dest="$1" tmp; tmp="$(mktmp "$(dirname "$dest")")" || return 1
  # mktmp's own TMPFILES+= ran in a command-substitution subshell and was lost, so
  # register the temp here (the real shell) — otherwise the cleanup trap never
  # sees it and a signal mid-render leaks a hidden .aigi.XXXXXX in the dest dir.
  TMPFILES+=("$tmp")
  if ! render > "$tmp"; then rm -f "$tmp"; echo "Render failed; $dest left unchanged." >&2; return 1; fi
  # Identical content — don't churn the inode/mtime (and skip the backup below).
  if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then rm -f "$tmp"; return 0; fi
  if [ "${2:-}" = "backup" ] && [ -f "$dest" ]; then
    cp "$dest" "$(mktemp "$dest.bak.XXXXXX")" && echo "  backed up existing $dest"
    local n=0 b
    while IFS= read -r b; do n=$((n+1)); if [ "$n" -gt 5 ]; then rm -f -- "$b"; fi; done \
      < <(ls -1t -- "$dest".bak.* 2>/dev/null)
  fi
  mv "$tmp" "$dest"
}

write_project() {
  local target="$PWD"
  # Never render the globals into the harness's own checkout. The repo already
  # ships committed project instructions, and a render here is loaded a second
  # time alongside ~/AGENTS.md — the duplication the instructions themselves ban.
  if [ -f "$target/template.md" ] && [ -f "$target/customize.sh" ]; then
    echo "Refusing to write project files into the agent-global-instructions checkout." >&2
    echo "  Its own AGENTS.md/CLAUDE.md are committed; the globals live in ~/AGENTS.md." >&2
    echo "  cd into the project you want instructions for, then re-run --project." >&2
    return 1
  fi
  render_to "$target/AGENTS.md" backup || return 1
  echo "  wrote $target/AGENTS.md"
  cp "$target/AGENTS.md" "$target/CLAUDE.md"; echo "  wrote $target/CLAUDE.md"
}

# Back up $1 to a collision-free .bak name, keeping only the 5 newest backups.
backup_keep5() {
  cp "$1" "$(mktemp "$1.bak.XXXXXX")" || return 1
  local n=0 b
  while IFS= read -r b; do n=$((n+1)); if [ "$n" -gt 5 ]; then rm -f -- "$b"; fi; done \
    < <(ls -1t -- "$1".bak.* 2>/dev/null)
  return 0
}

# Machine-wide install: ONE rendered file (~/AGENTS.md) + per-tool pointers, so
# every tool reads the same bytes and there is nothing to keep in sync.
#   - Codex: symlink — it only ever reads its file.
#   - Claude Code: a real pointer FILE holding `@~/AGENTS.md` (the documented
#     import pattern). NOT a symlink, because Claude appends `#` memories and
#     /memory edits to ~/.claude/CLAUDE.md — through a symlink those writes
#     would mutate the shared ~/AGENTS.md and be wiped by the next render.
#     Anything below the import line survives re-renders untouched.
# A real (possibly hand-curated) file at a pointer path is backed up first;
# a foreign symlink at a pointer path is replaced without backup (its target
# file is untouched and still owns the content).
write_global() {
  # The install ledger (pv_write / pv_delete) tells a file this installer
  # wrote from one someone edited, and saves the edited one before replacing
  # it. Loaded here, not at the top: rendering (--print) needs none of it.
  # shellcheck source=lib/preserve.sh
  . "$DIR/lib/preserve.sh" || { echo "missing $DIR/lib/preserve.sh — refusing to install" >&2; return 1; }
  # A plan run (install.sh --plan) classifies the ledgered files and writes
  # nothing, so everything else here is skipped when planning.
  local planning=""; pv_planning && planning=1
  if [ -z "$planning" ]; then
  mkdir -p "$HOME/.claude" "$HOME/.codex"
  # The legacy Gemini CLI is retired (Antigravity replaced it and reads
  # AGENTS.md natively). Clean up a stale pointer this script wrote in the
  # past, but only our own symlink — never touch a real file at that path.
  if [ -L "$HOME/.gemini/GEMINI.md" ] && [ "$(readlink "$HOME/.gemini/GEMINI.md")" = "$HOME/AGENTS.md" ]; then
    rm -f "$HOME/.gemini/GEMINI.md"
    echo "  removed stale ~/.gemini/GEMINI.md pointer (Gemini CLI retired)"
  fi
  fi
  # If the render fails, stop before touching the pointers — otherwise we'd
  # replace real per-tool files with pointers to a stale or missing target.
  # The render goes through the ledger: one you edited by hand is saved (and,
  # attended, asked about) instead of being overwritten. Its "shipped"
  # versions are re-renders of recent commits with today's layers.
  local rtmp
  if [ -n "$planning" ]; then rtmp="$(mktemp "${TMPDIR:-/tmp}/aigi_render.XXXXXX")" || return 1
  else rtmp="$(mktmp "$HOME")" || return 1; fi
  TMPFILES+=("$rtmp")
  AIGI_GLOBAL_RENDER=1 render > "$rtmp" || { rm -f "$rtmp"; echo "Render failed; ~/AGENTS.md left unchanged." >&2; return 1; }
  # The first original we displace is kept forever (G2). Before the ledger
  # existed, the oldest surviving .bak.* is the best guess at it.
  if [ -z "$planning" ] && ! pv_has_row "$HOME/AGENTS.md"; then
    local oldest
    # shellcheck disable=SC2012  # oldest by mtime; names are mktemp-safe
    oldest="$(ls -1tr -- "$HOME/AGENTS.md".bak.* 2>/dev/null | head -n 1 || true)"
    [ -n "$oldest" ] && pv_orig "$HOME/AGENTS.md" "$oldest"
  fi
  pv_write render "$rtmp" "$HOME/AGENTS.md" render:agents || { rm -f "$rtmp"; return 1; }
  rm -f "$rtmp"
  case "$PV_ACTION" in
    current) echo "  ok ~/AGENTS.md (up to date)";;
    parked|kept|kept-custom|pinned|skipped-symlink|would-*) ;;
    *) echo "  wrote ~/AGENTS.md";;
  esac
  # Save the personal layers this render used, so a later render from a
  # checkout without them still produces your file (see layer_file above).
  # A layer this checkout lacks keeps its saved copy: deleting it here would
  # destroy the only surviving copy of your extras.
  if [ -z "$planning" ] && [ -z "${AIGI_NO_USER_ENV:-}" ]; then
    local lf; mkdir -p "$PV_STATE/layers"
    for lf in my-context.env team-context.env extras.local.md mcp-rules.local; do
      [ -f "$DIR/$lf" ] || continue
      cmp -s "$DIR/$lf" "$PV_STATE/layers/$lf" || cp -p "$DIR/$lf" "$PV_STATE/layers/$lf"
    done
  fi
  if [ -z "$planning" ]; then

  local cf="$HOME/.claude/CLAUDE.md"
  [ -L "$cf" ] && rm -f "$cf"   # migrate the old symlink layout; target keeps the content
  if [ -f "$cf" ] && grep -qF '@~/AGENTS.md' "$cf"; then
    echo "  ok $cf imports ~/AGENTS.md"
  else
    if [ -f "$cf" ]; then pv_orig "$cf"; backup_keep5 "$cf" && echo "  backed up existing $cf"; fi
    printf '%s\n%s\n\n%s\n' \
      '<!-- Pointer file: the real instructions live in ~/AGENTS.md, rendered by agent-global-instructions.' \
      '     Claude-specific additions and # memories accumulate below the import and survive re-renders. -->' \
      '@~/AGENTS.md' > "$cf"
    echo "  wrote $cf (imports ~/AGENTS.md)"
  fi

  local t pointers=("$HOME/.codex/AGENTS.md")
  for t in "${pointers[@]}"; do
    if [ -L "$t" ] && [ "$(readlink "$t")" = "$HOME/AGENTS.md" ]; then
      echo "  ok $t -> ~/AGENTS.md"; continue
    fi
    # Already-identical real file (e.g. the copy fallback on a prior run):
    # nothing to back up or churn — try to upgrade it to a link in place.
    if [ -e "$t" ] && [ ! -L "$t" ] && ! cmp -s "$HOME/AGENTS.md" "$t"; then
      pv_orig "$t"; backup_keep5 "$t" && echo "  backed up existing $t"
    fi
    if ln -sf "$HOME/AGENTS.md" "$t" 2>/dev/null; then
      echo "  linked $t -> ~/AGENTS.md"
    else
      # No symlink support (e.g. some Windows setups): fall back to a copy.
      cmp -s "$HOME/AGENTS.md" "$t" 2>/dev/null \
        || { cp "$HOME/AGENTS.md" "$t" && echo "  copied $t (symlinks unavailable)"; }
    fi
  done
  # ~/.ai/ is the machine-level governance/contract layer — durable files the
  # rendered instructions tell agents to consult (CLI roster, local-model
  # registry, model-routing table). Operational exhaust (logs, hook state)
  # stays in ~/.ai-logs/.
  mkdir -p "$HOME/.ai"
  install_timeout_shim
  fi
  # Local-model layer: install the `lm` shim and record this machine's
  # local-model endpoints (Ollama / llama.cpp / MLX / a remote box — one
  # OpenAI-compatible contract) at ~/.ai/local-models. The file's ABSENCE is
  # the "this machine has no local models" signal, so on empty detection or an
  # explicit opt-out the registry is removed, not left stale.
  local lmf="$HOME/.ai/local-models" reg
  if [ "$INC_LOCAL_MODELS" = "y" ]; then
    if [ -f "$DIR/lm" ]; then
      [ -n "$planning" ] || mkdir -p "$HOME/.local/bin"
      # Never replace a foreign `lm` — another tool's binary of the same name.
      # Ours carries the repo name, the same marker the removal below checks.
      if [ -e "$HOME/.local/bin/lm" ] && ! grep -q 'agent-global-instructions' "$HOME/.local/bin/lm" 2>/dev/null; then
        echo "  note: ~/.local/bin/lm is not ours (no agent-global-instructions marker) — left alone"
      elif pv_write shim "$DIR/lm" "$HOME/.local/bin/lm" lm; then
        case "$PV_ACTION" in
          current) echo "  ok ~/.local/bin/lm (up to date)";;
          created|updated|replaced-custom)
            chmod 0755 "$HOME/.local/bin/lm" 2>/dev/null || true
            echo "  wrote ~/.local/bin/lm (local-model shim)";;
        esac
      fi
      command -v lm >/dev/null 2>&1 \
        || echo "  (note: ~/.local/bin is not on PATH — add it so 'lm' is invocable)"
    fi
    if [ -z "$planning" ]; then
    reg="$(detect_local_models)"
    if [ -n "$reg" ]; then
      # $(…) stripped the trailing newline — restore it, or the last registry
      # line is invisible to `while read` consumers.
      printf '%s\n' "$reg" > "$lmf" \
        && echo "  wrote $lmf ($(printf '%s' "$reg" | grep -c .) local model(s))"
    else
      rm -f "$lmf"
      echo "  (no local models detected — start the server and re-run, or register endpoints via LOCAL_MODELS in my-context.env)"
    fi
    fi
  else
    [ -n "$planning" ] || rm -f "$lmf"
    # Only remove OUR shim (marker check) — never a foreign `lm` binary.
    if [ -f "$HOME/.local/bin/lm" ] && grep -q 'agent-global-instructions' "$HOME/.local/bin/lm" 2>/dev/null; then
      pv_delete "$HOME/.local/bin/lm" "INC_LOCAL_MODELS=n" lm \
        && [ "$PV_ACTION" = removed ] && echo "  removed ~/.local/bin/lm (INC_LOCAL_MODELS=n)"
    fi
  fi
  # Swarm backlog shim: the shared task list for a run of parallel agents. Not
  # behind a section toggle: the playbooks that point at it (INC_TEAMS,
  # INC_ORCHESTRATION) can be switched off, but the shim is inert without them
  # — nothing runs it unless an agent is told to — so it is installed
  # regardless and there is no toggle-off removal here. uninstall.sh removes
  # it. Same protection as `lm`: a foreign `swarm` binary is never replaced.
  if [ -f "$DIR/swarm" ]; then
    [ -n "$planning" ] || mkdir -p "$HOME/.local/bin"
    if [ -e "$HOME/.local/bin/swarm" ] && ! grep -q 'agent-global-instructions' "$HOME/.local/bin/swarm" 2>/dev/null; then
      echo "  note: ~/.local/bin/swarm is not ours (no agent-global-instructions marker) — left alone"
    elif pv_write shim "$DIR/swarm" "$HOME/.local/bin/swarm" swarm; then
      case "$PV_ACTION" in
        current) echo "  ok ~/.local/bin/swarm (up to date)";;
        created|updated|replaced-custom)
          chmod 0755 "$HOME/.local/bin/swarm" 2>/dev/null || true
          echo "  wrote ~/.local/bin/swarm (swarm backlog shim)";;
      esac
    fi
    command -v swarm >/dev/null 2>&1 \
      || echo "  (note: ~/.local/bin is not on PATH — add it so 'swarm' is invocable)"
  fi
  # Model routing by kind: the model-pick resolver and the shared routing data
  # it reads (routing/strengths.json + observations.json → ~/.ai/routing/).
  # Not behind a toggle: inert until an agent runs it. The user's own
  # *.local.json overrides in ~/.ai/routing/ are never touched. Same marker
  # protection as swarm: a foreign `model-pick` is never replaced.
  if [ -f "$DIR/model-pick" ]; then
    [ -n "$planning" ] || mkdir -p "$HOME/.local/bin" "$HOME/.ai/routing"
    if [ -e "$HOME/.local/bin/model-pick" ] && ! grep -q 'agent-global-instructions' "$HOME/.local/bin/model-pick" 2>/dev/null; then
      echo "  note: ~/.local/bin/model-pick is not ours (no agent-global-instructions marker) — left alone"
    elif pv_write shim "$DIR/model-pick" "$HOME/.local/bin/model-pick" model-pick; then
      case "$PV_ACTION" in
        current) echo "  ok ~/.local/bin/model-pick (up to date)";;
        created|updated|replaced-custom)
          chmod 0755 "$HOME/.local/bin/model-pick" 2>/dev/null || true
          echo "  wrote ~/.local/bin/model-pick (model routing by kind)";;
      esac
    fi
    local rf
    for rf in strengths.json observations.json; do
      [ -f "$DIR/routing/$rf" ] || continue
      if pv_write routing "$DIR/routing/$rf" "$HOME/.ai/routing/$rf" "routing/$rf"; then
        case "$PV_ACTION" in
          current) echo "  ok ~/.ai/routing/$rf (up to date)";;
          created|updated|replaced-custom) chmod 644 "$HOME/.ai/routing/$rf" 2>/dev/null || true
            echo "  wrote ~/.ai/routing/$rf";;
        esac
      fi
    done
  fi
  # Record which AI CLIs exist right now, so sessions read one file instead of
  # re-probing every time (the cross-tool delegation roster). Regenerable
  # metadata — refreshed on every install/--global, left in place on uninstall.
  # Bare names only, one per line — no header, so `cat` output is pure roster
  # (a comment line would be fed to the model as if it were an entry).
  local mf="$HOME/.ai/clis" c
  if [ -n "$planning" ]; then :
  elif { for c in codex agy claude; do
         command -v "$c" >/dev/null 2>&1 && printf '%s\n' "$c"
       done
       # Cursor's CLI is now Grok Build, invoked as `grok` (it still answers to
       # `agent`; older installs only have `agent` or `cursor-agent`) — emit
       # whichever name this machine can invoke, newest first, once.
       for c in grok agent cursor-agent; do
         command -v "$c" >/dev/null 2>&1 && { printf '%s\n' "$c"; break; }
       done
       # Registered local models behind the `lm` shim count as one delegate.
       if [ -s "$lmf" ] && command -v lm >/dev/null 2>&1; then printf 'lm\n'; fi
     } > "$mf" 2>/dev/null; then
    echo "  wrote $mf (installed AI CLI roster)"
  else
    echo "  (could not write $mf — roster skipped)"
  fi
  # Each roster CLI's plan, so routing can rank a free pool behind a usable
  # one in the same tier (MODEL-ROUTING.md, "Rank by quota"). Free signals
  # only — no model call. A lockout can't be seen without one, so lockouts
  # come from probes and delegates, and a lock whose date hasn't passed
  # survives this rewrite. Regenerable, like the roster.
  local pf="$HOME/.ai/pools" pf_tmp
  if [ -z "$planning" ] && [ -s "$mf" ]; then
    # Same directory, then mv: a reader never sees a half-written file.
    pf_tmp="$(mktemp "$pf.XXXXXX")"; TMPFILES+=("$pf_tmp")
    while IFS= read -r c; do
      [ -n "$c" ] && printf '%s|%s|%s\n' "$c" "$(detect_pool_plan "$c")" "$(kept_pool_lock "$c" "$pf")"
    done < "$mf" > "$pf_tmp" \
      && mv -f "$pf_tmp" "$pf" && echo "  wrote $pf (each CLI's plan and any lockout)" \
      || echo "  (could not write $pf — pool plans skipped)"
  fi
  # The roster lived at ~/.ai-logs/ai-clis before ~/.ai/ existed; remove the
  # stale copy so nothing keeps reading the old path (old rendered instructions
  # fall back to `command -v` probing until their next re-render).
  [ -n "$planning" ] || rm -f "$HOME/.ai-logs/ai-clis"
  # Model routing — one file, two owners. Outside the generated markers is the
  # stable method, owned by the repo's MODEL-ROUTING.md. Inside them is this
  # machine's data (which models this account can reach, their tiers, prices),
  # owned by /update-model-routing and never committed. So install the repo's
  # stable sections and keep the machine's generated block. Markers count only
  # at the start of a line, exactly one of each, begin before end; anything
  # else (fresh machine, a pre-marker copy, a damaged block) gets the repo's
  # seed stub, and a non-empty file being replaced is backed up first.
  if [ -f "$DIR/MODEL-ROUTING.md" ]; then
    local mr_dst="$HOME/.ai/model-routing.md" mr_tmp mr_note
    mr_tmp="$(mktemp "${TMPDIR:-/tmp}/aigi.XXXXXX")"; TMPFILES+=("$mr_tmp")
    if [ -f "$mr_dst" ] && awk '
         /^<!-- generated:begin/ { nb++; if (!b) b = NR }
         /^<!-- generated:end/   { ne++; if (!e) e = NR }
         END { exit !(nb == 1 && ne == 1 && b < e) }' "$mr_dst"; then
      awk -v machine="$mr_dst" '
        /^<!-- generated:begin/ {
          while ((getline line < machine) > 0) {
            if (line ~ /^<!-- generated:begin/) keep = 1
            if (keep) print line
            if (keep && line ~ /^<!-- generated:end/) break
          }
          skip = 1; next
        }
        skip && /^<!-- generated:end/ { skip = 0; next }
        !skip { print }
      ' "$DIR/MODEL-ROUTING.md" > "$mr_tmp"
      mr_note="stable method from repo; this machine's generated data kept"
    else
      cp "$DIR/MODEL-ROUTING.md" "$mr_tmp"
      mr_note="seed stub; run /update-model-routing to generate this machine's data"
    fi
    # Through the ledger, compared outside the generated block (E6): the
    # block is /update-model-routing's, but an edit to the stable sections is
    # yours and is saved before it's replaced (it used to go to one fixed
    # .unmarked.bak.md, overwritten every time).
    if pv_write model-routing "$mr_tmp" "$mr_dst" MODEL-ROUTING.md; then
      case "$PV_ACTION" in
        current) echo "  ok ~/.ai/model-routing.md (up to date)";;
        created|updated|replaced-custom|appended) chmod 644 "$mr_dst"; echo "  wrote ~/.ai/model-routing.md ($mr_note)";;
      esac
    fi
    rm -f "$mr_tmp"
  fi
  # On-demand playbooks — the rendered instructions keep short resident rules
  # and point at these for the full contracts (orchestration, agent-team
  # mechanics per tool, verify/improve mechanics, web preview how-to), so
  # resident context stays small. Mirrored
  # like model-routing (repo copy is the source of truth, cmp-guarded); when a
  # playbook's section is toggled off, its file is removed, not left stale.
  local pb name gate
  for pb in "orchestration:$INC_ORCHESTRATION" \
            "agent-teams:$INC_TEAMS" \
            "quality-workflows:$INC_IMPROVE" \
            "web-preview:$INC_ARTIFACTS"; do
    name="${pb%%:*}"; gate="${pb##*:}"
    if [ "$gate" = "y" ] && [ -f "$DIR/playbooks/$name.md" ]; then
      # Through the ledger: a playbook you edited is saved before it's replaced.
      if pv_write playbook "$DIR/playbooks/$name.md" "$HOME/.ai/$name.md" "playbooks/$name.md"; then
        case "$PV_ACTION" in
          current) echo "  ok ~/.ai/$name.md (up to date)";;
          created|updated|replaced-custom|appended) echo "  wrote ~/.ai/$name.md (on-demand playbook)";;
        esac
      fi
    else
      # Section toggled off: remove it, but an edited copy is saved first.
      pv_delete "$HOME/.ai/$name.md" "section toggled off" "playbooks/$name.md" playbook || true
    fi
  done
  # The default /loop maintenance prompt for Claude Code — bare `/loop` runs it
  # instead of the tool's built-in one. Through the ledger like a playbook, so
  # it tracks the source: a copy this installer wrote (or one this repo once
  # shipped) is updated quietly, an edited one is saved to preserved/ before
  # it's replaced, and lines inside an aigi:preserved block are kept. (It was
  # seed-only once, and every seeded copy froze at its first version.)
  # Codex/Cursor need no file: a /goal takes its condition inline in every tool
  # that has one, and Cursor's /loop reads its prompt from the command line.
  if [ -f "$DIR/loop.md" ]; then
    if pv_write playbook "$DIR/loop.md" "$HOME/.claude/loop.md" "loop.md"; then
      case "$PV_ACTION" in
        current) echo "  ok ~/.claude/loop.md (up to date)";;
        created|updated|replaced-custom|appended) echo "  wrote ~/.claude/loop.md (default /loop prompt)";;
      esac
    fi
  fi
  [ -n "$planning" ] && return 0
  # Seed a Change Log into the global instruction folder so AI-made changes have a
  # machine-wide place to be logged. Seed-only: never overwrite an existing global
  # CHANGELOG.md, so accumulated entries survive re-installs.
  if [ -f "$DIR/CHANGELOG.md" ] && [ ! -f "$HOME/.claude/CHANGELOG.md" ]; then
    cp "$DIR/CHANGELOG.md" "$HOME/.claude/CHANGELOG.md" && echo "  seeded ~/.claude/CHANGELOG.md"
  fi
  # Run on its own (not under install.sh): ask about anything parked, report.
  pv_finish
}

# ---- prompt helpers (used by both the --global confirm and the interactive flow)
# ask:     free-text with a [default] shown; Enter returns the default.
# ask_one: a choice; pass the menu to display AND the real default separately,
#          so Enter returns the default (not the menu string). Reads from /dev/tty,
#          so with no terminal it returns the default (here "N" => safe abort).
ask()    { local v; read -r -p "$1 [$2]: " v </dev/tty || true; printf '%s' "${v:-$2}"; }
ask_one(){ local v; read -r -p "$1 [$3] ($2): " v </dev/tty || true; printf '%s' "${v:-$3}"; }

# ---- non-interactive paths --------------------------------------------------
# --yes/-y (any position) skips the --global confirmation, for scripted/zero-prompt re-runs.
ASSUME_YES=""
for _a in "$@"; do case "$_a" in -y|--yes) ASSUME_YES=1;; esac; done

case "${1:-}" in
  --print)    render; exit 0;;
  # Resolve whether the design command group is wanted, reusing the same
  # precedence as everything else (explicit INC_DESIGN wins, else the on-for-
  # everyone default — both already applied by normalize_inputs above).
  # install-commands.sh queries this so it never re-parses my-context.env. Prints y|n.
  --design-group) printf '%s\n' "$INC_DESIGN"; exit 0;;
  # Resolved autonomy posture (aggressive|balanced), same precedence as the
  # render. install-hooks.sh queries this to decide whether the SessionStart
  # autonomy-reminder hook gets wired, so it never re-parses my-context.env.
  --autonomy) printf '%s\n' "$AUTONOMY"; exit 0;;
  # install.sh's conflict policy and AI check, from the same precedence (env
  # beats my-context.env beats the default), so install.sh never parses the file.
  --on-conflict) printf '%s\n' "$INSTALL_ON_CONFLICT"; exit 0;;
  --ai-check) case "$INSTALL_AI_CHECK" in local|command) printf '%s\n' "$INSTALL_AI_CHECK";; *) echo off;; esac; exit 0;;
  --ai-check-cmd) printf '%s\n' "$INSTALL_AI_CHECK_CMD"; exit 0;;
  # Dry-run of local-model detection: print the registry lines that --global
  # would write to ~/.ai/local-models (nothing is written). For humans checking
  # what a machine would register, and for test.sh.
  --local-models) if [ "$INC_LOCAL_MODELS" = "y" ]; then detect_local_models; fi; exit 0;;
  --project)  write_project; exit 0;;
  --global)
    echo "This renders ~/AGENTS.md and points the per-tool files at it (any real"
    echo "file at those paths is backed up first):"
    echo "  ~/.claude/CLAUDE.md   -> imports ~/AGENTS.md (@import; your additions below it survive)"
    echo "  ~/.codex/AGENTS.md  ->  symlink to ~/AGENTS.md"
    # No terminal to answer on (an agent's `!` line, cron, CI) is unattended,
    # and an unattended run proceeds — the rule for every question nobody can
    # answer (D1). Only someone at a terminal is asked.
    if [ -z "$ASSUME_YES" ] && [ "${AIGI_UNATTENDED:-}" != 1 ] && (: </dev/tty) 2>/dev/null; then
      CONFIRM="$(ask_one 'Proceed?' "y/N" "N")"
      case "$CONFIRM" in [Yy]*) ;; *) echo "Aborted (pass --yes to skip this prompt)."; exit 0;; esac
    fi
    write_global; exit 0;;
  --scan-mcp) scan_mcp; exit 0;;
esac

# ---- prompts ----------------------------------------------------------------
echo "== Customize AI instructions =="
echo "(press Enter to accept the [default] in brackets)"
echo ""
echo "-- Who you are --"
NAME="$(ask 'Full name' "$NAME")"
CALL_ME="$(ask 'What to call you' "$CALL_ME")"
PRONOUNS="$(ask 'Pronouns' "$PRONOUNS")"
ROLE="$(ask 'Role / title' "$ROLE")"
PERSONA="$(ask_one 'Which describes you? (picks the agent team you start from)' "designer/design-engineer/design-manager" "$PERSONA")"
TIMEZONE="$(ask 'Timezone & location' "$TIMEZONE")"

echo ""
echo "-- How you preview / test web & HTML work --"
PREVIEW="$(ask_one 'Preview method' "tailscale/local/none" "$PREVIEW")"
case "$PREVIEW" in tail*) PREVIEW="tailscale";; non*) PREVIEW="none";; *) PREVIEW="local";; esac
if [ "$PREVIEW" = "tailscale" ]; then
  TS_HOST="$(ask 'Tailscale MagicDNS hostname' "$TS_HOST")"
fi

# Quick path: everything else has a good default (every section on, aggressive
# autonomy) — most people should press Enter here and be done. "customize"
# drops into the full question-by-question flow.
echo ""
echo "Everything else has a recommended default: every instruction section on, and"
echo "an autonomous assistant that finishes tasks without stopping to confirm."
QUICK="$(ask_one 'Use the recommended setup? (Enter accepts; type c to customize each option)' "Y/customize" "Y")"
case "$(lc "$QUICK")" in c*|n*) QUICK=customize;; *) QUICK=yes;; esac

if [ "$QUICK" = "customize" ]; then

echo ""
echo "-- About you (optional detail) --"
CARES="$(ask 'What you care about (one line)' "$CARES")"
ENVIRONMENT="$(ask 'Describe your environment (optional; e.g. headless Linux server, or MacBook with browser)' "$ENVIRONMENT")"

echo ""
echo "-- How you like work done --"
AUTONOMY="$(ask_one 'Autonomy posture' "aggressive/balanced" "$AUTONOMY")"
case "$AUTONOMY" in bal*) AUTONOMY="balanced";; *) AUTONOMY="aggressive";; esac

INC_TEAMS="$(ask_one 'Include "agent teams & subagents" section?' "y/n" "$INC_TEAMS")"; INC_TEAMS="${INC_TEAMS:0:1}"
if [ "$INC_TEAMS" = "y" ]; then
  TEAM_ROLES="$(ask 'Roles you draw from (comma-separated)' "$TEAM_ROLES")"
fi

INC_WORKTREES="$(ask_one 'Include "parallel AI models on one repo" (worktrees) section?' "y/n" "$INC_WORKTREES")"; INC_WORKTREES="${INC_WORKTREES:0:1}"

INC_ORCHESTRATION="$(ask_one 'Include "orchestrating other AI CLIs" section (cross-tool delegation + shared temp-context dir)?' "y/n" "$INC_ORCHESTRATION")"; INC_ORCHESTRATION="${INC_ORCHESTRATION:0:1}"

INC_LOCAL_MODELS="$(ask_one 'Include "local models as delegates" bullets (Ollama / llama.cpp / MLX behind the lm shim)?' "y/n" "$INC_LOCAL_MODELS")"; INC_LOCAL_MODELS="${INC_LOCAL_MODELS:0:1}"

INC_IMPROVE="$(ask_one 'Include "when to verify & improve" section?' "y/n" "$INC_IMPROVE")"; INC_IMPROVE="${INC_IMPROVE:0:1}"
INC_TOOLS="$(ask_one 'Include "tools & MCP servers" section?' "y/n" "$INC_TOOLS")"; INC_TOOLS="${INC_TOOLS:0:1}"
if [ "$INC_TOOLS" = "y" ]; then
  DO_SCAN="$(ask_one 'Scan this machine'\''s MCP servers and add usage rules?' "y/n" "n")"
  [ "${DO_SCAN:0:1}" = "y" ] && scan_mcp interactive
fi

echo ""
echo "-- Optional sections --"
INC_MEMORY="$(ask_one 'Include "look for a memory OS" section?' "y/n" "$INC_MEMORY")";       INC_MEMORY="${INC_MEMORY:0:1}"
if [ "$INC_MEMORY" = "y" ]; then
  echo "  Where does your memory / notes live? This tailors what the agent looks for."
  echo "    1) Local files or a memory OS on this machine (a folder of notes, an Obsidian vault, …)"
  echo "    2) A notes app via its MCP server (e.g. Notion, Obsidian)"
  echo "    3) Both a local store and a notes app"
  echo "    4) Generic — don't name a specific store"
  case "$(ask_one 'Memory backend' "1/2/3/4" "4")" in
    1) MEM_KIND=local; MEM_PATH="$(ask 'Path to your local memory store' "${MEM_PATH:-~/.ai-memory/}")";;
    2) MEM_KIND=mcp;   MEM_TOOL="$(ask 'Notes app name (as exposed by its MCP server)' "${MEM_TOOL:-Notion}")";;
    3) MEM_KIND=both;  MEM_PATH="$(ask 'Path to your local memory store' "${MEM_PATH:-~/.ai-memory/}")"
                       MEM_TOOL="$(ask 'Notes app name (as exposed by its MCP server)' "${MEM_TOOL:-Notion}")";;
    *) MEM_KIND=generic;;
  esac
fi
INC_PROPOSALS="$(ask_one 'Include "proposals, asks, and decisions" section (proposal vs confirmation, put the ask last, pre-fill what you can infer)?' "y/n" "$INC_PROPOSALS")"; INC_PROPOSALS="${INC_PROPOSALS:0:1}"
INC_PROSE="$(ask_one 'Include "how you write" section (claims name their evidence, never invent a specific, findings are not trimmed)?' "y/n" "$INC_PROSE")"; INC_PROSE="${INC_PROSE:0:1}"
INC_ARTIFACTS="$(ask_one 'Include "output artifacts" (HTML default) section?' "y/n" "$INC_ARTIFACTS")"; INC_ARTIFACTS="${INC_ARTIFACTS:0:1}"
# Design is on by default for everyone (everyone should design better); the
# typed answer wins over the default shown.
INC_DESIGN="$(ask_one 'Include "design system & UI" section (build to design tokens, stay on scales, design accessibly)?' "y/n" "${INC_DESIGN:-y}")"; INC_DESIGN="${INC_DESIGN:0:1}"
INC_PROJECT="$(ask_one 'Include "project-specific instructions" section (encourages keeping/updating per-project AGENTS.md/CLAUDE.md)?' "y/n" "$INC_PROJECT")"; INC_PROJECT="${INC_PROJECT:0:1}"
INC_DOCS="$(ask_one 'Include "documentation first" section (read official docs before using libraries; custom hacks as last resort)?' "y/n" "$INC_DOCS")";          INC_DOCS="${INC_DOCS:0:1}"
INC_CORRECTIONS="$(ask_one 'Include "when I say you did wrong" section (rules for capturing corrections/memories to prevent repeating mistakes)?' "y/n" "$INC_CORRECTIONS")"; INC_CORRECTIONS="${INC_CORRECTIONS:0:1}"
INC_CHANGELOG="$(ask_one 'Include "change log" section (tracks AI changes and the decisions behind them, proposes draft entry, requires approval before writing)?' "y/n" "$INC_CHANGELOG")"; INC_CHANGELOG="${INC_CHANGELOG:0:1}"

fi  # end of the "customize" branch — the quick path keeps every default above

# Canonicalize the answers just typed (so "Y", "Balanced", "Tailscale" all work).
normalize_inputs

# ---- output target ----------------------------------------------------------
echo ""
echo "Where should the finalized instructions be written?"
echo "  1) This project dir (AGENTS.md + CLAUDE.md)            [default]"
echo "  2) Global config on this machine (~/.claude, ~/AGENTS.md, ~/.codex)"
echo "  3) A custom file path"
echo "  4) Print to screen only"
TARGET="$(ask_one 'Choose' "1/2/3/4" "1")"

case "$TARGET" in
  2)
    echo ""; echo "This renders ~/AGENTS.md and points the per-tool files at it (any real"
    echo "file at those paths is backed up first):"
    echo "  ~/.claude/CLAUDE.md   -> imports ~/AGENTS.md (@import; your additions below it survive)"
    echo "  ~/.codex/AGENTS.md  ->  symlink to ~/AGENTS.md"
    CONFIRM="$(ask_one 'Proceed?' "y/N" "N")"
    case "$CONFIRM" in [Yy]*) ;; *) echo "Aborted."; exit 0;; esac
    write_global
    ;;
  3)
    OUT="$(ask 'Output file path' "$DIR/AGENTS.md")"; render_to "$OUT" && echo "  wrote $OUT";;
  4)
    echo ""; render;;
  *)
    write_project;;
esac

echo "Done."

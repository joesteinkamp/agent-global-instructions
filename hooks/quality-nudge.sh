#!/usr/bin/env bash
# Stop hook — emit at most one conservative, non-blocking quality advisory for a
# materially changed code diff. It never auto-continues the agent and never asks
# the agent to run /improve, or to continue the turn. (/verify on material work
# is a resident rule of its own; this hook neither triggers nor forbids it.) Documentation-only and
# artifact-only diffs stay quiet.
#
# Default materiality gate (either threshold qualifies):
#   QUALITY_MIN_FILES=4 code files
#   QUALITY_MIN_LINES=120 changed code lines
# UI guidance is included only when the diff is material, has at least
# QUALITY_UI_MIN_LINES=80 changed code lines, touches UI/route-ish paths, and has
# no fresh verify report or design eval run (~/.ai-context/<repo>-evals/runs/). Improve guidance is included at
# IMPROVE_MIN_FILES=8 or IMPROVE_MIN_LINES=200.
#
# A turn-end hook must stay fast in a tree with thousands of new files, so
# nothing here starts a process per file, and above QUALITY_MAX_UNTRACKED=500
# untracked code files their contents are not read: lines cover tracked changes
# only and the fingerprint follows file names, sizes and mtimes.
#
# State dir: $AI_NUDGE_STATE (default ~/.ai-logs). One advisory per distinct
# diff; `.nudge-skip-quality.<cwd-key>` suppresses and is consumed once.
set -u

PLATFORM="${HOOK_PLATFORM:-claude}"
input="$(cat)"
if ! command -v jq >/dev/null 2>&1 && [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then PATH="${PATH:+$PATH:}$HOME/.local/bin"; fi
command -v jq >/dev/null 2>&1 || exit 0

# Compatibility guard if a host invokes Stop again while handling a prior hook.
active="$(printf '%s' "$input" | jq -r '.stop_hook_active // .stopHookActive // false')"
[ "$active" = "true" ] && exit 0

cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"; [ -z "$cwd" ] && cwd="$PWD"
command -v git >/dev/null 2>&1 || exit 0
git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

# Keep generated evidence and prose-only work from creating quality pressure.
# A project can override this with QUALITY_EXCLUDE_RE.
exclude_re="${QUALITY_EXCLUDE_RE:-(^|/)(docs?|documentation|audits?|artifacts?|verify|screenshots?|reports?|api)/|(^|/)(README|CHANGELOG|CONTRIBUTING|CODE_OF_CONDUCT|SECURITY)(\.[^/]*)?$|\.(md|markdown|mdown|rst|txt|png|jpe?g|gif|webp|pdf)$}"
ui_re="${QUALITY_UI_RE:-\.(tsx?|jsx?|vue|svelte|astro|css|s[ac]ss|less|html?)$|(^|/)(components?|pages|routes|views|layouts|app|ui|styles?)/|(^|/)DESIGN\.json$}"

# Changed tracked + untracked paths. Newline-bearing filenames are rare and not
# worth making this advisory hook complex enough to risk blocking a turn.
untracked="$(git -C "$cwd" ls-files --others --exclude-standard 2>/dev/null)"
changed="$( { git -C "$cwd" diff --name-only HEAD 2>/dev/null; \
              printf '%s\n' "$untracked"; } | sed '/^$/d' | sort -u )"
[ -z "$changed" ] && exit 0
code_files="$(printf '%s\n' "$changed" | grep -Eiv "$exclude_re" || true)"
[ -z "$code_files" ] && exit 0
files="$(printf '%s\n' "$code_files" | grep -c .)"

# Count tracked diff lines only for non-excluded paths, then add untracked file
# line counts. Binary numstat values are '-' and contribute zero lines.
lines=0
shopt -s nocasematch
while IFS=$'\t' read -r add del path; do
  [ -n "$path" ] || continue
  [[ $path =~ $exclude_re ]] && continue
  case "$add" in ''|-) add=0;; esac
  case "$del" in ''|-) del=0;; esac
  lines=$(( lines + add + del ))
done < <(git -C "$cwd" diff --numstat HEAD 2>/dev/null)
shopt -u nocasematch

untracked_code="$(printf '%s\n' "$untracked" | sed '/^$/d' | grep -Eiv "$exclude_re" || true)"
max_untracked="${QUALITY_MAX_UNTRACKED:-500}"
read_untracked=1
[ "$(printf '%s\n' "$untracked_code" | grep -c .)" -gt "$max_untracked" ] && read_untracked=0

# NUL-separated regular files among the untracked code paths, for xargs.
untracked_regular() {
  while IFS= read -r path; do
    [ -n "$path" ] && [ -f "$cwd/$path" ] && printf '%s\0' "$cwd/$path"
  done <<EOF
$untracked_code
EOF
}
if [ "$read_untracked" -eq 1 ]; then
  n="$(untracked_regular | xargs -0 cat -- 2>/dev/null | wc -l | tr -d ' ')"
  lines=$(( lines + ${n:-0} ))
fi

min_files="${QUALITY_MIN_FILES:-4}"
min_lines="${QUALITY_MIN_LINES:-120}"
if [ "$files" -lt "$min_files" ] && [ "$lines" -lt "$min_lines" ]; then exit 0; fi

state_dir="${AI_NUDGE_STATE:-$HOME/.ai-logs}"; mkdir -p "$state_dir" 2>/dev/null || true
key="$(printf '%s' "$cwd" | cksum | cut -d' ' -f1)"
skip="$state_dir/.nudge-skip-quality.$key"
[ -f "$skip" ] && { rm -f "$skip" 2>/dev/null || true; exit 0; }

# Include untracked names + checksums so a changing new file produces a new
# fingerprint even though it is absent from `git diff HEAD`.
fp="$( {
  git -C "$cwd" diff HEAD 2>/dev/null
  if [ "$read_untracked" -eq 1 ]; then
    untracked_regular | xargs -0 cksum -- 2>/dev/null
  else
    # Size and mtime from one batched listing stand in for checksums.
    untracked_regular | xargs -0 ls -ln -- 2>/dev/null
  fi
} | cksum | tr -d ' ')-${files}-${lines}"
marker="$state_dir/.quality-nudge.$key"
[ -f "$marker" ] && [ "$(cat "$marker" 2>/dev/null)" = "$fp" ] && exit 0
printf '%s' "$fp" > "$marker" 2>/dev/null || true

notes=""

# UI evidence is worth mentioning only for a substantial UI diff and only when
# a newer verify report does not already cover every changed UI file.
ui_min_lines="${QUALITY_UI_MIN_LINES:-80}"
ui_files="$(printf '%s\n' "$code_files" | grep -Ei "$ui_re" || true)"
# A batch too large to read counts as material without a line total.
if [ -n "$ui_files" ] && { [ "$lines" -ge "$ui_min_lines" ] || [ "$read_untracked" -eq 0 ]; }; then
  # /verify writes reports outside the tree, keyed by the main checkout's name
  # so every worktree of a repo shares one report dir (skills/verify/SKILL.md).
  common="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  if [ -n "$common" ]; then repo_name="$(basename "${common%/.git}")"; else repo_name="$(basename "$cwd")"; fi
  report=""
  # A design eval run (~/.ai/task-eval, which /verify runs) counts as the same evidence.
  for r in "$HOME/.ai-context/$repo_name-verify"/*/report.html "$HOME/.ai-context/$repo_name-evals"/runs/*/verdict.json; do
    [ -e "$r" ] || continue
    # A blocked, failed, empty or unreadable eval run is not evidence the UI was checked.
    # The same bar as `task-eval receipt`: a passing top-level verdict (a grader's nested
    # verdict doesn't count), a valid contract, a grader that ran (not --gates-only), and a
    # capture of this tree (not an outside --base URL).
    case "$r" in *.json)
      [ -s "$r" ] && jq -e '(.verdict == "pass" or .verdict == "with-issues") and (.contractErrors // [] | length) == 0
             and .graderStatus != "not-run" and ((.repo.afterSource // "tree") == "tree")' "$r" >/dev/null 2>&1 || continue ;;
    esac
    if [ -z "$report" ] || [ "$r" -nt "$report" ]; then report="$r"; fi
  done
  stale=1
  if [ -n "$report" ]; then
    stale=0
    while IFS= read -r f; do
      [ -n "$f" ] && [ -e "$cwd/$f" ] && [ "$cwd/$f" -nt "$report" ] && { stale=1; break; }
    done <<EOF
$ui_files
EOF
  fi
  [ "$stale" -eq 1 ] && notes="${notes} Material UI/route files changed without a newer design eval: per the resident rules, run /verify before handing this off (it runs ~/.ai/task-eval run)."
fi

improve_files="${IMPROVE_MIN_FILES:-8}"
improve_lines="${IMPROVE_MIN_LINES:-200}"
if [ "$files" -ge "$improve_files" ] || [ "$lines" -ge "$improve_lines" ]; then
  notes="${notes} An improvement review may be useful because the code diff is large."
fi

counted="${lines} lines"
[ "$read_untracked" -eq 0 ] && counted="${lines} tracked lines; new files too many to read"
reason="Advisory only: material code change detected (${files} files, ${counted}).${notes} The Change Log approval gate may also apply: a draft entry should capture the decision behind the change — the original ask, why this approach, and what was rejected — not just the diff. Do not auto-run \$improve, and do not continue the turn because of this hook; mention only relevant optional follow-ups in the handoff. (Running \$verify on material work is the resident rule's call, not this hook's.)"

# Claude and Codex accept the common non-blocking Stop output shape. Cursor's stop
# hook injects via followup_message; install-hooks.sh wires loop_limit:1 and we
# honor loop_count so the advisory cannot chain into further auto-continues.
case "$PLATFORM" in
  claude|codex) jq -nc --arg m "$reason" '{continue:true,systemMessage:$m}';;
  cursor)
    loop_count="$(printf '%s' "$input" | jq -r '.loop_count // 0')"
    [ "$loop_count" -gt 0 ] && exit 0
    jq -nc --arg m "$reason" '{followup_message:$m}'
    ;;
  *)            printf '%s\n' "$reason" >&2;;
esac
exit 0

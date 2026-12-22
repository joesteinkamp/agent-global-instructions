# agent-global-instructions — project instructions

This repo *authors* the global AI instruction set. Your global rules already
apply; these are only the things that are true **here** and nowhere else.

## The one rule that matters most

**`template.md` is the only editable instruction surface.** Everything that
looks like instructions — `~/AGENTS.md`, `~/.claude/CLAUDE.md`, `examples/*.md`
— is rendered output. Hand-editing a render is silently discarded on the next
`./customize.sh`.

**Never render the globals into this checkout.** `customize.sh --project`
refuses to, by design: a render here is loaded a second time alongside
`~/AGENTS.md`, so every session in this repo would pay for the same ~6,600 words
twice. The file you are reading is the project instruction file, and it is
committed.

## Build, render, test

```sh
./customize.sh --print          # render to stdout (defaults + my-context.env)
AIGI_NO_USER_ENV=1 ./customize.sh --print   # reproducible render, no personal layer
./install.sh                    # writes the machine-wide files (--global only)
```

**After any `template.md` change, regenerate the committed examples or CI fails:**

```sh
for ex in examples/*.env; do b=$(basename "$ex" .env)
  ( set -a; . "$ex"; set +a; AIGI_NO_USER_ENV=1 ./customize.sh --print ) > "examples/$b.md"; done
```

The full CI matrix, runnable locally and in this order:

```sh
shellcheck --shell=bash ./*.sh swarm model-pick hooks/*.sh evals/*.sh evals/packs/*/goldens/*.sh lib/*.sh contracts/*.sh
./test.sh          # structure + pinned instruction text
./evals/run.sh     # every behaviour in evals/behaviours.md still has an anchor
./verify-skills.sh # vendored skill trees haven't drifted
```

**Locally, run what your change can affect; CI runs the whole suite.** A full
serial `./test.sh` is about ten minutes, almost all of it real installs into
throwaway homes. Before pushing:

```sh
./test.sh --changed -j 8   # only the sections the diff against origin/main can reach
./evals/run.sh             # seconds; always
```

`--changed` runs everything when it sees a change it can't place (a script no
section names, or test.sh's prelude), so it errs toward more, never less.
`./test.sh --list` names the sections; `--only <id or word>` runs a few. A
prose-only change to a skill, playbook or doc needs `./evals/run.sh` and
whatever `--changed` picks, not a full serial run: CI repeats it on Linux and
macOS for every PR anyway.

Not in CI (it needs Chromium): after touching `evals/task-eval.sh` or
`evals/packs/design/`, run `./evals/packs/design/goldens/run.sh` (gates only)
and, when the grader or its prompt changed, `--live`, which spends grader quota.

## What a cut or reword will break

`test.sh` pins **exact strings** from the render, and `evals/run.sh` greps one
anchor per behaviour in `evals/behaviours.md`. Every pinned string is a rule
*headline* — the bolded opening clause of a bullet. Rewording the prose under a
headline is cheap; changing a headline fails by name. Before removing a rule,
check `evals/behaviours.md` for its `origin:` field: several rules are long
because a terser version already failed in production, and the reason is
recorded there or in `CHANGELOG.md` rather than in the template.

Green CI is **not** proof that a cut was safe — the largest sections are the
least anchored. If you delete a rule, anchor it first or say plainly that it is
unprotected.

## Generated and personal files — never commit, never hand-author

| Path | Who writes it |
|---|---|
| `roles/codex/`, `roles/cursor/`, `roles/antigravity/` | `render-roles.sh` on every install |
| `my-context.env`, `extras.local.md`, `mcp-rules.local` | the person, locally |

Only `roles/*.md` (the canonical Claude dialect) is committed; the ports are
regenerated.

## Skills

The workflow shortcuts (`/pr`, `/sync`, `/verify`, …) are **skills only** —
`skills/<name>/SKILL.md` is the one source, written in a portable dialect every
tool reads (no `` !`cmd` `` injection, no `$ARGUMENTS`). There are no slash
commands any more: Cursor scans `~/.claude/skills` and `~/.codex/skills` as
well as its own, so a command beside a skill is a duplicate menu entry.

Vendored skill trees under `.agents/skills/` come from their own upstream repos
— improve them there and pull the update, never edit the vendored copy.
`install-skills.sh` installs skills by **symlink into the checkout it runs
from**, so a skill bump is only really installed once it lands on `main`; never
install from a temporary worktree.

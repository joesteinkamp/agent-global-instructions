# Task eval packs

`evals/behaviours.md` checks that the instructions still **say** something.
Packs check the **work** an agent produces for a kind of task. One engine
(`evals/task-eval.sh`, installed as `~/.ai/task-eval`), one pack per task type.

## The contract every pack meets

| Part | What it is | Where |
|---|---|---|
| Evidence | What is captured mechanically on every run, before and after | the pack's capture script |
| Gates | Deterministic checks; a failed hard gate fails the run. No model involved | the pack's gates script |
| Rubric | What a grader from **another model family** scores, with blockers. Advisory: it can lower a `pass` to `with-issues`, never to `fail` | `grade.md` |
| Goldens | A good change, a bad change and a blocked run, with the verdict and failing gates each must produce | `goldens/` |

Every run writes `verdict.json` (contract: `evals/verdict-v1.schema.json`,
validated by `evals/check-verdict.sh`), a `report.html`, and one last stdout
line:

```
TASK_EVAL pack=<name> verdict=pass|with-issues|fail|blocked gates=N/M screenshots=N score=…|none grader=…|not-run run=<dir>
```

`with-issues` never contains the substring `pass`, so a `/goal` condition
like `verdict=pass` can't false-match. Runs go to `~/.ai-context/<repo>-evals/runs/`
and never into the project. Exit codes: 0 pass or with-issues, 1 fail, 2
setup error, 3 blocked.

**Rules the engine and validator enforce:**
- No evidence means `blocked`, never a pass.
- A grader that fails the canary (an image with a random word it must read
  back) didn't look at the evidence, so its grade is discarded.
- A grader from the author's own family is skipped.
- A finding that cites no screenshot, gate or `file:line` is dropped and
  counted.

## Adding a pack

Drop files under `evals/packs/<name>/`. Adding a pack must not need an engine
change; if it does, fix the engine's seam first. Write the goldens **before**
the gates, so you can watch the bad golden fail for the right reason.

| Pack | State |
|---|---|
| `design` | Built: see `design/PACK.md` |
| `code`, `research`, `writing` | Stubs that name their evidence and gates; built when real work asks for them |

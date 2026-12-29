---
description: Show the status of a review run (read-only)
agent: review-orchestrator
---

Show the status of a review run: "$ARGUMENTS" (a run folder path, a set name such as `PROJ-142`, or
empty).

This command is READ-ONLY: launch no agent, run no `gh-publish`, create, edit or delete no file, and mark
no fix resolved.

1. Resolve the run: a path → that run; a set name → its newest run under `<data>/reviews/<set>/`; empty →
   the newest run across `<data>/reviews/*/*/` (`ls -1dt`), saying how it was selected. Ambiguous or
   none → list the candidates, ask the user to choose, then STOP. `<data>` comes from
   `.review-workflow/bin/review-paths.sh data`.
2. Report from the run's files:
   - `context.md`: set, targets (slug, type, role, state, own, publish), the Plan table with each unit's
     status.
   - `proposed-review.md`: whether it exists, and its summary and anchors lines; the `phase:` of
     `<run>/.scratch/gate.md` if present.
   - `final-review.md`: `- status:`, PR decisions, `## Publish results` lines.
   - Open fixes: `.review-workflow/bin/review-error.sh open <run>/context.md` and, when it exists,
     `<run>/final-review.md`.
3. Recommend the next step: approve the plan · re-run failed units (`/review-rerun <unit>`) ·
   consolidate · continue the gate · publish · nothing (published/closed).

If the status cannot be resolved safely, report `status: blocked` with what is missing.

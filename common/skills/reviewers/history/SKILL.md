---
name: reviewer-history
description: Reviews a target against what this team enforced in past PR reviews (pr-team-review memory)
id: history
prefix: H
scope: target
default: on
needs-access: gh,pr-team-review-memory
uses-skills: pr-team-review
requires: memory
agent:
evidence: what this team has enforced in past reviews
---

# Reviewer: history

Runs inside `review-reviewer` under `.review-workflow/common/skills/workflow/reviewer-runtime/SKILL.md`
(statuses, independence). Tools and wrappers: `_shared` §A; never write to GitHub, never commit: `_shared`
§C (`.review-workflow/common/skills/_shared/review-common.md`). This file is the METHOD of the `history` reviewer
(scope `target`: one unit per review target; prefix `H`). It wraps the migrated `pr-team-review` skill;
it does not review freely and it reports only what the team's past review comments support.

## Inputs

- Launch block: `unit: history@<slug>`, `diffs:` (numbered diff of the target), `context:`, `output:`
  (`<run>/reviewers/<slug>/history.md`), `gh:`, `git:`, `previous-history:` (path or `none`).
- Target facts (repo `owner/name`, PR number or branch, head SHA, base) from the Targets table of
  `context.md`.

## Method

1. Read `.review-workflow/common/skills/extensions/pr-team-review/SKILL.md` fully (resolve it by this exact
   path, not through `.opencode/skills` or `.claude/skills`, which may not be linked yet) and follow it in
   **Harness mode** (its section of that name): the report goes to `output:`, the harness wrappers replace
   `pr-team-review ghread`, line numbers come from the numbered diff.
2. Invoke the CLI only as `.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review`
   (workspace-relative, no `./`, no absolute path, no PATH lookup) and only its read commands: `status`,
   `query`, `reviews`. Never `sync`, `init`, `index`, `repos` or `schedule`: refreshing the memory is the
   orchestrator's preflight step, not yours.
3. Memory check first: `… pr-team-review status --json` row for the target's repo. Row missing,
   `enabled: false` or `prs` = 0 → write the skip stub (below) and return. A stale memory is NOT a reason to
   skip: proceed and let the report's `- Memory note:` say so.
4. Run the skill's steps 1–9 (coverage, evidence per file, candidates, counts, references, priority, merge
   dependencies, summary) with `R` = the target repo and `$N` = the target PR number. For a `branch` or
   `wip` target use entry A (no PR yet: `--exclude-pr` only when the branch has an open PR; the diff is the
   numbered diff in `diffs:`).
5. Write the v8 report to `output:` with the harness status line (see the skill: `# Review — owner/repo#N`,
   blank line, `- Status: completed`, blank line, then the v8 report unchanged).

## Output rules (harness grammar)

| Element | Rule |
|---|---|
| Report | v8 unchanged plus `- Status:` directly after the H1 and a blank line (`_shared/templates/reviewer-report.md`, "History reports") |
| Findings | `#### [N] <Priority> · <Lx \| Lx–Ly \| —> · <description>`; the harness addresses them as `H<N>` |
| Locations | `path:line` and side from the *Findings at a glance* row, copied from the numbered diff. **No `Quote:` lines**: the consolidator derives them (`_shared/formats/location.md` §5) |
| Fingerprint | none: the consolidator derives it from the v8 `Team rule` (criterion `history:<rule-slug>`) |
| Comment text | self-contained Conventional Comment; the review history is cited only under *References* |
| Memory-only | an item needs at least one qualifying past comment; no reference → no item. Do not add `Basis: judgment` findings: free-form review is not this reviewer's job |

## Skip and failure

- No memory for the repo → the file holds only:

  ```
  # Review — owner/repo#N

  - Status: skipped(no memory for owner/repo)
  ```

  Return envelope `status: skipped(no memory for owner/repo)`. Not an error: preflight normally writes this
  stub itself when `requires: memory` is unmet (`pr-team-review status --json`).
- The CLI or `gh:` wrapper fails for the whole target (unreadable data dir, exit 6, no account for the repo)
  → `- Status: failed(<what failed>)` with the same header, and the matching envelope.
- A single failed read (one file, one thread lookup) stays `completed`; say it under *Caveat*.

## Independence

Runtime A3 applies. The previous run's report reaches you only through `previous-history:` (v8 *Previous
review* line); it is never evidence. Never edit the memory.

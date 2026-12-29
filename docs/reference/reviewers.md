# Reviewers

A reviewer is **one folder** under `.review-workflow/common/skills/reviewers/<id>/` with a `SKILL.md`
whose frontmatter is the manifest. There is no registry to edit: `reviewer-registry.sh` discovers the folder.

## Shipped

| id | prefix | scope | Reviews | Needs |
|---|---|---|---|---|
| `history` | H | target | the PR against what this team enforced in past reviews (`pr-team-review` memory) | memory for the repo, else `skipped(no memory for <repo>)` |
| `skills` | S | target | the diff against the workspace skills that apply (React, framework, language rules…) | `diff` |
| `requirements` | R | set | code against the ticket's acceptance criteria, or the PR description | ticket or PR description |
| `sdd` | D | set | code against the SDD spec/design/tasks, and those against their source documents | an SDD change |
| `integration` | I | set | producer/consumer contracts across the PRs of the set | at least 2 targets |

`scope: target` runs once per review target; `scope: set` runs once for the whole set. Merged PRs count as
context for set-scope reviewers.

## Add a reviewer = add one folder

1. Create `common/skills/reviewers/<id>/SKILL.md` with the manifest (see [formats.md](formats.md) → `manifest.md`):

   ```yaml
   ---
   name: reviewer-<id>          # must equal reviewer-<folder>
   description: one line
   id: <id>                     # equals the folder name
   prefix: K                    # one capital letter, unique
   scope: target                # target | set
   default: on                  # on | off
   needs-access: gh             # comma list; may be empty
   uses-skills:                 # optional; skills this reviewer claims
   requires: diff               # inputs that must hold, else a stub skipped(reason)
   agent:                       # optional; review-<id> for a dedicated agent (file in BOTH agent dirs)
   evidence: one line describing what kind of evidence this reviewer produces
   ---
   ```

2. Write the method below the manifest. The shared runtime
   (`workflow/reviewer-runtime/SKILL.md`) defines the report contract, locations and fingerprints; do not restate it.
3. Run `.review-workflow/bin/reviewer-registry.sh`. Exit 0 = valid; exit 1 lists what is wrong under `## Invalid`.

The orchestrator picks the folder up on the next run. Nothing else changes. A dedicated agent
(`agent: review-<id>`) is only needed when the reviewer needs different permissions or tools.

Reviewers never write to GitHub, never read each other's reports, and write only their own report file.

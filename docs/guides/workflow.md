# Workflow

How a review runs, what you decide where, and the manual end-to-end checklist that proves a fresh
install (S1–S19). Placeholders only: `acme/api`, `acme/web`, `PROJ-142`, `@laura`, `@john`.

## 1. The flow

```mermaid
sequenceDiagram
  participant You
  participant O as review-orchestrator
  participant R as review-reviewer ×N
  participant C as review-consolidate
  participant P as review-publish
  You->>O: /review-start acme/web#87 PROJ-142 "context…"
  O->>O: preflight: targets, diffs at SHAs, accounts, access, plan
  O-->>You: plan table (STOP)
  You->>O: approve
  O->>R: one unit per reviewer and target (waves)
  R-->>O: reports under reviewers/
  O->>C: consolidate
  C-->>O: proposed-review.md (accounting + anchors checked)
  O-->>You: gate pass 1: decide each item
  O-->>You: gate pass 2: per-PR decision, confirm
  You->>O: yes
  O->>P: preview → (your explicit yes) → post
  P-->>You: results, errors with numbered fixes
```

| Stage | You see | You decide |
|---|---|---|
| Plan | targets, roles (review / context), reviewers and skills, access problems | approve, edit, or stop |
| Gate pass 1 | one short block per item: priority, locations with anchor state, proposed comment | `p` publish · `r` reply · `q` question · `e` edit · `d` discard · `f` defer · `u` follow-up · `t` todo · `👍` · `?` explain · `restore <unit>:<id>` |
| Gate pass 2 | summary by PR; anchors corrected or chosen; what will not be posted | per PR: Comment · Approve · Request changes · Don't post |
| Publish | preview of the exact payload | an explicit yes for that payload |

### Procedure skills and what they own

| Skill | Runs | Owns |
|---|---|---|
| `workflow/preflight` | inline in the orchestrator | targets, discovery, accounts, access, diffs, plan (with `evidence`), `context.md` |
| `workflow/gate` | inline in the orchestrator | pass 1 and 2, anchors, PR decisions, fix list, `final-review.md` |
| `workflow/reviewer-runtime` | `review-reviewer` | the report-writing contract |
| `workflow/consolidate` | `review-consolidate` | `proposed-review.md` (reads the Plan `evidence` column when triaging) |
| `workflow/publish` | `review-publish` | running `gh-publish build`, `preview`, `post` |

### Publish flow

The publish agent runs three commands and writes no JSON:

1. `gh-publish build <run>` writes `<run>/.scratch/payload.json` from your confirmed `final-review.md`
   (decisions, wording, target lines). It refuses, and records one error with `[you]` fixes, when the review
   is not confirmed, an item cannot be placed, or a visible text holds an internal reference (a reviewer id
   such as `S1`, an item number used as a reference, a fingerprint, a source reference).
2. `gh-publish preview <run> [--against <payload.<sha7>.json>]` shows exactly what would be posted, ending
   with `payload-sha256:`; it keeps the payload as `payload.<sha7>.json`. After an approved change the
   preview runs again with `--against`, so you only see what changed.
3. `gh-publish post <run> --sha <hex> [flags]` posts, only with the sha you confirmed. One atomic review per
   PR, then replies and reactions; a retry never posts twice.

**Head moved.** If the PR head changed since the review, `post` refuses and posts nothing. The orchestrator
asks whether to post against the reviewed commit; only your explicit yes relaunches `post` with
`--allow-moved`.

Anchor commands at the gate: `a <n> <line>` (pick a line), `ra <n>` (re-anchor), `pr <n>` (attach at PR
level), `m <n> single|per-place` (posting mode). Publishing is refused while any anchor is unresolved.

Files of a run, in `.reviews/reviews/<set>/<run>/`: `context.md`, `reviewers/**`, `proposed-review.md`,
`final-review.md` (written only when you confirm), `.scratch/` (transient; cleaned when the gate closes with
`review-paths.sh clean-scratch`, `gate.md` stays), `diff-<slug>.patch` (wip targets only).

Errors are always printed in one format (What · Why · Posted · Fix · Next) with numbered fixes tagged
`[auto]` or `[you]`. Say "fix 1,3" to apply auto-fixes; `[you]` fixes are never applied for you.

## 2. Manual end-to-end checklist (S1–S19)

Run after the install in [install.md](install.md). Use throwaway or low-risk PRs. Tick each line only
after you checked the stated outcome. "Nothing posted" means no GitHub write of any kind.

| # | Scenario | Do | Expect |
|---|---|---|---|
| S1 | Single PR with ticket | `/review-start acme/api#298 PROJ-142` | One set `PROJ-142`; requirements reviewer runs from the ticket; plan stops before fan-out |
| S2 | Single PR without ticket | `/review-start acme/api#298` | requirements runs on the PR description, or `skipped(reason)` if empty; set named from the PR |
| S3 | Ticket with PRs in several repos | `/review-start PROJ-142` where it links PRs in `acme/api` and `acme/web` | Both PRs are targets; `integration` runs; one report per target for target-scope reviewers |
| S4 | Re-run after new pushes | push a commit, `/review-start` the same PR | New run folder; previous final and threads are read; items marked carried over / fixed / new; user-discarded items are hidden |
| S5 | Own local branch | `/review-start` with a branch of a repo under the workspace | Diff vs the merge-base; role review; publish never; decisions limited to `u f d t ?` |
| S6 | wip (uncommitted) | uncommitted + untracked changes, then `/review-start` for that repo | `diff-<slug>.patch` persisted in the run; clean tree → "nothing to review" |
| S7 | Local work for a ticket in one or many repos | `/review-start "my work for PROJ-142"` | One wip/branch target per repo with changes; per-target `.patch` |
| S8 | Mixed set | local branch + a colleague's PR | Both targets in one plan; only the PR is publishable |
| S9 | Open PRs for a ticket via discovery | `/review-start "open PRs for PROJ-142"` | Discovery lists PRs with provenance (tracker / search); the plan marks unlinked ones; you confirm the list |
| S10 | Ticket grows | add a PR to the ticket, start again | The new PR is a target; previous finals of the others are found by target |
| S11 | PR reviewed alone first, then within the ticket | review `acme/api#298`, then `PROJ-142` | The second run finds the first run's final by target and classifies items |
| S12 | Stacked PRs in one repo | PR B based on PR A | B is reviewed against its own base; no findings from A's code |
| S13 | Repo not cloned locally | review a PR of a repo with no local clone | Diff via `gh-ro` (fallbacks if too large); `history` is `skipped(no memory for <repo>)` if no memory |
| S14 | Draft PR | review a draft PR | Warning at the gate; publishing needs your explicit choice (`--allow-draft` only when you chose it) |
| S15 | Merged or closed PR | review a merged PR together with an open one | Role `context`, publish disabled; problems in merged code get destination choices (fix in open PR / follow-up) |
| S16 | Merged PRs as context | merged PR + the PR that completes it | `requirements` and `integration` use the merged one as context |
| S17 | Free-text context | `/review-start acme/web#87 "this reverts acme/api#290"` | Text appears verbatim in `context.md` under User context and is passed to reviewers |
| S18 | Single repo vs umbrella workspace | run once in a single-repo root, once in a folder of repos | Data root is the nearest ancestor with `.review-workflow/`; in a git root `/.reviews/` is added to `.git/info/exclude`, `.gitignore` untouched |
| S19 | Several gh accounts | repos mapped to `acct-work` and `acct-personal` | `.reviews/config.json` fills itself; each repo's calls use its account; own-PR rule uses the mapped account only |

Cross-cutting checks (do them once, in any scenario):

- [ ] **Access error**: log out of one account, start a review. A numbered error record appears, and the run
      stops at the plan; "continue without" is recorded, never silent.
- [ ] **Failed reviewer**: interrupt one unit. It shows as `failed` (not "no findings"); `/review-rerun <unit>`
      re-runs only that unit.
- [ ] **Anchor**: an item whose quote is ambiguous shows `unresolved`, and confirmation is refused until you
      pick a line (`a <n> <line>`).
- [ ] **Own PR**: on a PR authored by the mapped account, Approve and Request changes are not offered.
- [ ] **Preview before post**: the preview shows the payload and its sha; any edit afterwards needs a new yes.
- [ ] **Rejection**: answer "no" at the preview. Nothing is posted and `final-review.md` stays unchanged.
- [ ] **Retry**: after a simulated timeout, rerunning `post` with the same sha creates no duplicate comment.
- [ ] **Head moved**: push a commit to the PR after the preview. `post` is refused with nothing posted; only
      your explicit choice posts against the reviewed commit.
- [ ] **Internal references**: write `S1` or `item 3` into a comment at the gate. `build` refuses and names it.
- [ ] **Cleanup**: after the gate closes, `.scratch/` holds only `gate.md`.
- [ ] **Privacy**: `git status` in the workspace root shows no `.reviews/` entry.
- [ ] **Nothing committed**: `git -C .review-workflow log` is empty until you commit.

`/review-status [run]` shows where a run stands at any time (read-only).

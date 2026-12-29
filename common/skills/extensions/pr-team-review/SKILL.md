---
name: pr-team-review
description: "Trigger: review a PR or pull request with team history, review colleague's PR #N, verify changes against past review comments, team review conventions, PR review memory. Queries local review history and cites repo#PR evidence; read-only."
license: MIT
metadata:
  version: "2.0"
---

## Activation Contract

Use this skill to review a change **only through the team's past PR review comments** (the local memory).

| Entry | When | Repo, files and diff from |
|---|---|---|
| A — current branch | Inside `sdd-verify`, or "check my branch against team review history" | `git remote get-url origin`; `git diff --name-only <base>...HEAD`; `git diff <base>...HEAD` |
| B — a PR | "review PR #N", "review colleague's PR #N" | `pr-team-review ghread --repo R -- pr view N --json number,title,author,state,baseRefName,headRefName,headRefOid,url,files,body,additions,deletions,updatedAt,reviews` and `… -- pr diff N`; inline threads: `… -- api repos/{owner}/{repo}/pulls/N/comments` (GET) — `pr view` omits them. All read-only |

Not for: free-form code review (this skill does not report the reviewer's own observations), creating PRs (`branch-pr`), splitting PRs (`chained-pr`), writing replies (`comment-writer`).

CLI: `pr-team-review` = `bin/pr-team-review` in this skill dir. If `status` exits 6 ("not initialized"), stop and point to `references/install.md`.

**GitHub reads:** every GitHub call is `pr-team-review ghread --repo R -- <gh args>` (never a bare `gh`): it runs the read-only allowlist with the token of the account mapped to `R` in `config.json` (exit 2 = refused, 4 = no account mapped for `R`). A repo that is not mapped (exit 4) is skipped and noted under *Caveat*. In **Harness mode** (below) the harness wrapper is used instead.

## Principles

1. **Memory-only reporting.** **Where to look is free:** candidates come from reading the diff and from past blocking comments on changed files. **What to report is memory-only:** an item needs ≥ 1 qualifying past comment as reference; an item with no reference does not exist. The reviewer's own observations are not reported — free-form review is not this skill's job.
2. **Structured, not prose.** Bullets, tables, one idea per line. No paragraphs.
3. **Self-contained comments.** The Conventional Comment never cites review history — past PRs, past reviews, "the team", report numbers; that appears only under *References*. It MAY name PRs that are part of this work (this PR's dependencies or dependents, from Merge dependencies): "merge after #788 is deployed".
4. **References are sources.** They let the reader open or cite the original comment.
5. **Global numbering.** `[1]..[N]` across the whole report; questions are items with priority `Question`.
6. **Read-only.** Never writes to GitHub or to curated docs. Under the data dir the skill writes **only inside `_reviews/`** (step 10) and runs `sync` only after the user says yes; everything else there is read-only, the CLI never writes `_reviews/`, and no scratch files go under `<data_dir>/<owner>/<repo>/`.

## Hard Rules

- Only `pr view`, `pr diff`, `pr list` and `api` reads, always through `pr-team-review ghread --repo R --`: GET (inline threads `…/pulls/N/comments`, base-branch `…/contents/<path>?ref=<base>`, `search/code`) and `api graphql` **queries** (the `reviewThreads` thread-state read, cookbook) — never mutations. No GitHub writes of any kind.
- Bounded reads only: never `cat`/`Read` `index.ndjson`, `prs/`, `raw/`. **Limits:** row queries `--limit` ≤ 10 per path and ≤ 20 repo-wide; the only exception is `--recurring … --limit 50`, which caps the per-PR `by_pr` list used for the tally (counts are always full).
- **Every `query` passes `--exclude-pr <N>`** (the PR under review; entry A: the branch's open PR, if any). The PR is in memory and must not be evidence for itself — not in counts, references, coverage or blocking lists. Exception: `--pr N` (inspecting one PR's thread, e.g. the retraction check) takes no `--exclude-pr`. A PR's own rows are only context.
- **No CI.** Never fetch CI or check status (`statusCheckRollup`, or the `checks` subcommand of `gh pr`) and never report it; the PR owner acts on CI.
- Quote at most one short line (≤ 1 line) of a past comment per reference.
- Never write `criteria.md` or any conventions file.

## Decision Gates

| Condition (`status --json`, row for `owner/name`) | Action |
|---|---|
| `freshness` = `fresh` | Proceed. |
| `stale` or `never` | Offer: "Memory last updated <as_of>. Run `pr-team-review sync --repo owner/name`?" |
| Declined, or `sync` exits ≠ 0 | Proceed; `Memory:` shows `as of <as_of>` (cursor date, or newest complete raw file when never synced) and an extra `- Memory note: …` bullet under **This review** says why. |
| `last_run` = `partial` | Proceed; add `- Memory note: last sync incomplete`. Never retry in a loop. |
| Repo missing / `enabled: false` | Say so; no items can exist. Suggest `repos enable` + `sync` (user's call). |

## Execution Steps

`$N` = PR number under review; `R` = `owner/name`. Add `--repo R --exclude-pr $N` to every query below.

1. **Resolve repo, files, diff** (entry A or B). Note head commit SHA (`headRefOid`, or `git rev-parse HEAD`) and the base branch name. Entry B: also read existing human reviews/approvals (`reviews`), inline threads (`pr-team-review ghread --repo R -- api …/pulls/N/comments`) and thread state (`isResolved`/`isOutdated`) with the one read-only `reviewThreads` GraphQL query (cookbook, Entry B); if it fails, fall back to memory (`query --pr N --repo R --json`) plus REST `position: null` → outdated, and word the line `state from memory as of <as_of>`. Entry A (no PR yet): none of this. **Previous review:** `pr-team-review reviews --pr $N --repo R --all --json` (newest first by the date/time segment of the name, not mtime); skip the report whose `sha7` equals the current head (the new report replaces it), take the first of the rest and read it; for A→B continuity also consider `<data_dir>/_reviews/<owner>/<repo>/branch-*-<sha7>.md` for the current head (kept, never deleted) when newer by date. Previous `sha7` = the parsed name segment, `n` = rows of its Findings table. It gets `- Previous review: <file> (head <sha7>, <n> items)` under **This review** (omit when none); items it had that the diff no longer has are not re-listed (no "fixed since" section); it is never evidence (not N/M, References, Coverage, Kind or priority).
2. **Freshness.** `pr-team-review status --json` → Decision Gates. Use `as_of`, `prs`, `comments` for the `Memory:` bullet; `generated_patterns` (effective globs) says which files are generated.
3. **Overview.** Read `<data_dir>/<owner>/<name>/summary.md` (label counts, blocking themes, hot spots).
4. **Coverage bookkeeping, once:** `pr-team-review query --coverage <file>... --exclude-pr $N --json` over all changed files → per file `on_file`, `on_dir`, `status` (`file`|`dir`|`none`|`generated`). k = files with `status` `file`; m excludes `generated` files (lockfiles, snapshots, `*.generated.*`: count them as n → `(n generated files excluded)`); they are not in *Blind spots*. Do not hand-count. Coverage `0 / m` is normal for new ground — continue the review.
   - **Generated files:** no `--file` history query. A finding may sit on one only when the team rule is about generated output itself ("never hand-edit, regenerate"); otherwise anchor it on the source that produces it.
5. **Evidence per file with history** (`status` `file`): `query --file <path> --limit 10 --json`. Do **not** query directory prefixes for evidence: in hot directories (`src/services/`) the newest 10 rows are unrelated. Use `--touched <dir-or-file>` (repeatable, deduped) only for Merge-dependencies detection and context.
   - **Mandatory candidates:** every past **blocking** comment on a changed file (`label` `blocking`) is evaluated against the diff and either reported as an item (the diff violates it) or listed under *Team rules satisfied* (the diff's changed lines/logic actively follow it). If the diff does not touch the commented lines/logic, report it nowhere — the file still counts in Coverage.
   - Repo-wide themes come from the `summary.md` blocking list (newest 50, i.e. all blocking comments in memory when fewer; the count differs per repo only for that reason). For a specific file or topic use `query --blocking --file <path>` — not a repo-wide `--since` scan.
6. **For each candidate item:**
   1. Formulate the **Team rule**: the generalized behaviour the team enforced, not this PR's problem.
   2. Count: `query --recurring "<tightest term>" --exclude-pr $N --json` → `prs` = N, `blocking_prs` = M. Read each `by_pr[].snippet`; if a PR matched on something else, tighten the term (phrase-level; bounded gaps `.{0,40}`, never greedy `.*`; see cookbook §3).
   3. Collect references: `query --text "<same term>" --exclude-pr $N --json --limit 10`; **drop rows with `evidence: false`** (comments by the PR's own author, and `praise`); newest first by `pr_date`; up to 5, then `+N more PRs`. Use `match_label` (label at the match) for "Raised as" when present.
   4. **Retraction check** before counting a blocking reference: read its thread (`query --pr <n> --json`, default limit, no `--since`; rows with the same `thread_id`; `resolved` is a hint, not proof). If a later comment retracts the block ("not blocking", "withdrawn"), count it as non-blocking: decrement M and mark the reference `Raised as: blocking (retracted in thread)`.
   5. **Conflicting evidence** (references point both ways, e.g. `issue` vs `praise` on the same pattern): drop the candidate; record it under *Caveat* (`Checked and dropped: <candidate> — <why>`, with both references) — or make it a `Question` item if this PR depends on the answer.
   6. **Confirm against base (optional):** only to confirm or rule out a candidate that already has references — `pr-team-review ghread --repo R -- api repos/{o}/{r}/contents/<path>?ref=<base>` or `… -- api search/code` (GET). The result may drop or keep the candidate, never create one; a dropped candidate with memory evidence goes under *Caveat* as `Checked and dropped: <candidate> — <why>` (max 3 lines, most counted PRs first; omit when none); if a lookup fails, say so under *Caveat*.
   7. No reference left → drop the item.
   7a. **Kind** (first rule that holds): `contradiction` (references contradict each other, or this PR follows what memory shows the team later rejected; unresolved → `Checked and dropped` or a `Question` item, both Kind `contradiction`) > `decision` (a reference states a choice with a reason reached in that PR's discussion and the item rests on it) > `reinforcement` (N ≥ `min_recurring`) > `precedent` (N < `min_recurring`). Descriptive only: never changes N/M, priority or verdict. A `Question` that is not a contradiction takes Kind by the last three rules.
   7b. **Previously raised on this PR** (Entry B): match a PR review/thread/comment to the item by same `path` and `line`/`originalLine` within the item's `Lx–Ly` ±5, or by the same rule (tightest term matches / clearly the same point); uncertain → omit; several → newest `(+n more)`. State: `resolved` = `isResolved`, else `outdated` = `isOutdated`, else `open` (review bodies and conversation comments → `open`). It is PR state, not evidence: never counts toward N/M, References, Kind, Coverage or priority and never grounds an item alone. `resolved` **and** the diff addresses it → not reported; *Caveat*: `Checked and dropped: <candidate> — already addressed (resolved thread <url>)`. Resolved-but-unfixed, open or outdated → reported with the line.
   8. **Priority** from how the team raised the rule: tally `by_pr[].labels` over all counted PRs (`--recurring … --limit 50 --json`; author comments and praise are already excluded; a retracted block counts as `issue`). Most frequent label wins, ties to the higher: `blocking` with N ≥ `min_recurring` → Blocking; `blocking` with N < `min_recurring` → Major; `issue` → Major; `suggestion` → Minor; `nitpick` → Nit; `question` → Question; other labels ignored — including review states (`changes-requested`, `approval`) and `note` — but a label embedded inside such a review (e.g. `Nit:`) counts (none left → Minor). **N = 1 → at most Minor** (Nit and Question unchanged). **Override** (still Blocking, whatever N): if merging the change as is breaks something concrete (e.g. a query fails validation until a dependency is deployed) → Blocking, and say so in *Why it matters*. A *Needs first* entry (step 7) with a stated consequence is that evidence for a **memory-backed** item on the consuming change (cite repo#N); a dependency alone never creates an item. The user may re-prioritise when selecting findings.
   9. Rules this PR **already follows** (its changed lines/logic exhibit the behaviour) → *Team rules satisfied* (≤ 5, not publishable).
7. **Merge dependencies.** Which **open** PRs must merge before this one, or wait on it:
   1. **Candidates:** `pr-team-review ghread --repo X -- pr list --repo X --search '"KEY-123"' --state open --json number,title,headRefName,body,url` (exact key in quotes) for every ticket key in title/branch/body, for X in every repo from `repos list` **and** every repo named in the PR body or its links (they may not be indexed); keep a result only if title, `headRefName` or body contains the key exactly, case-insensitive, not inside a longer key (`PAY-12` ≠ `PAY-123`), and discard fuzzy matches unopened (jq filter: cookbook). Add PR links from this PR's body and `query --touched <files> --exclude-pr $N --json --limit 5` rows with `pr_state` `OPEN`; re-check those with `pr-team-review ghread --repo X -- pr view n --repo X --json state` and keep only open ones (drafts count as open).
   2. **Concrete link required:** keep a candidate only if this PR's body names it with dependency wording ("after", "depends on", "requires", "blocked by", "before"), or an identifier this diff uses or provides (GraphQL field, route, endpoint path, event name) appears in its diff (`pr-team-review ghread --repo X -- pr diff n --repo X`, ≤ 5 candidates per repo). Epic siblings, ticket-only follow-ups, indirect relations and merged PRs are dropped.
   3. **Direction:** the candidate provides what this PR consumes → **Needs first**; it consumes what this PR provides → **Waiting on this**.
   4. **Render:** `- Needs first: [repo#N](url) open — <identifier; consequence if merged before>` / `- Waiting on this: [repo#N](url) open — <what it consumes>`; nothing → `**Merge dependencies:** none open (searched <keys>)`.
8. **Summary.** For / Change / Why / Source; key technical decisions (≤ 5); Merge dependencies (step 7).
9. **Write the report** (Output Contract). Anchor each item on the changed line that triggers the rule; if the real fix is outside the diff, name it under Suggested fix.
10. **Save.** `<data_dir>` from `status --json`. Name: `<pr>[-<ticket>]-<date>-<sha7>.md` (B) or `branch-<branch, every / → ->[-<ticket>]-<date>-<sha7>.md` (A); `<date>` = today `YYYY-MM-DD`, or `YYYY-MM-DDTHHMM` when another report of the same PR has today's date and a different sha7; `sha7` = first 7 chars of the `Commit:` SHA; ticket and unsafe characters: `references/report-format.md` (*Saved copy*). **One file per (PR, sha7):** delete any existing report with the same lead and sha7 (any date or ticket), then write; no other existing report is ever edited, renamed or marked superseded (the `Previous review:` line is the only link). `mkdir -p`; content = exactly the report as shown (no debug sections, no privacy note). End the chat answer with the saved path. To list or export reports by ticket: `pr-team-review reviews --ticket <KEY>` (cookbook).

Reading rows: any comment by the PR's own author is an author reply (`author_reply`, `evidence: false`) — never evidence; `note:` is usually such a reply and never a rule on its own. A row with `reply_to.author_kind` = `bot` is a human answer to a (hidden) bot, not an orphan. Bot comments stay hidden. `no results` (exit 0) is a valid answer. Row fields: `references/query-cookbook.md` §1.

## Output Contract

Full template, rules and a synthetic example: [`references/report-format.md`](references/report-format.md). Section order is fixed:

```markdown
# Review — owner/repo#N
**Verdict: <Request changes | Approve with comments | Approve>** — <n> Blocking · <n> Major · <n> Minor · <n> Nit · <n> Question
**Pull request**  — Title · Link · Author · State (approvals) · Branches · Commit (full 40-char SHA) · Size
**This review**   — Memory (as of, PRs/comments) · Coverage (k / m changed files have review history) [· Memory note] [· Previous review]

## Summary            (What this PR does: For/Change/Why/Source · Key technical decisions · Merge dependencies)
## Findings at a glance
| # | Priority | Kind | File | start_line | line | side | Description | Label |
## Review comments    (### path → #### [N] Priority · Lx–Ly · description)
## Team rules satisfied
## Blind spots
## Caveat
```

Per item (`#### [N] <Priority> · <Lx | Lx–Ly | —> · <short description>`):

- **Kind:** one of `reinforcement` · `precedent` · `contradiction` · `decision` (step 6.7a) — right after the header; repeated in the *Findings at a glance* `Kind` column.
- **Comment** — fenced Conventional Comment, self-contained: one sentence what, one or two why.
- **Why it matters** — `Business:` / `Technical:` lines that apply; never padded.
- **Suggested fix** — ≤ 3 concrete bullets.
- `**Team rule:** <rule> — raised in N past PRs (M as blocking)` — N, M from `--recurring --json`.
- **References** (past comments applying this rule) — `1. <pr_date> "<quote ≤ 1 line>"` with sub-bullets `Raised as: <label>`, `Author: @login`, `PR: [owner/repo#n](pr_url)`, `File: path#Lline` (path only when no line; omitted for PR-level), `Comment: <comment_url>` (only when present).
- Optional, after References (Entry B only): `**Previously raised on this PR:** @login|<bot> · YYYY-MM-DD · open|resolved|outdated · <url>` (step 6.7b).

| Priority | Label in the Comment |
|---|---|
| Blocking | `issue (blocking):` |
| Major | `issue:` |
| Minor | `suggestion (non-blocking):` |
| Nit | `nitpick:` |
| Question | `question:` |

- **Order:** the `### PR-level` group comes first in *Review comments* (before any file group), then files ordered by their highest-priority item, items by priority within a file. *Findings at a glance* lists PR-level rows first; global numbering `[1]..[N]` follows the rendered order.
- *Findings at a glance*: one row per item; `start_line` `—` for single-line items; `side` `RIGHT` (new file) or `LEFT` (deleted line); all anchors `—` for PR-level items.
- **Verdict** (capitalized, bold, first line): any `Blocking` → `Request changes`; else ≥ 1 `Major` → `Approve with comments`; else `Approve`.
- **State:** `no approvals yet` or `approved by @login[, …]` (or `changes requested by @login`) from existing human reviews (Entry B `reviews`). Their threads never count toward Coverage.
- **Commit:** the full 40-character head SHA at review time, never shortened.
- **Coverage** `k/m` = changed files with ≥ 1 human comment on the file itself from other PRs (`--coverage` `status` `file`). *Blind spots*, a partition of the other `m−k` files: bullet 1 "no comments in memory on the file itself nor its directory" (`none`); bullet 2 "no comments on the file itself; its directory has some (may be unrelated)" (`dir`).
- *Caveat* is last: memory records past discussions, not whether they still hold on `main`; verify a cited rule against current code before enforcing it. Optional extra bullets: `- Checked and dropped: <candidate> — <why>` for strong candidates (with memory evidence) ruled out by a base lookup or conflicting evidence — at most 3 lines, omitted when none — and a failed base lookup.
- Each item ≤ ~18 lines; Summary ≤ 20 lines.

Inside `sdd-verify` (entry A), append the report as a "Team review memory" section; do not change verify's pass/fail rules.

## Harness mode

Active when the launch block (`## Review unit`, from the review harness) has `output:`. Everything above applies, with these overrides:

- **CLI path:** invoke the CLI only as `.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review` from the workspace root (no `./`, absolute path, PATH or symlink form).
- **GitHub and git:** use the launch's wrappers, never `pr-team-review ghread` or bare `gh`/`git`: `<gh> R <args>` (e.g. `.review-workflow/bin/gh-ro acme/api pr view N --json …`) and `<git> <dir> <args>`.
- **Inputs:** the head SHA and PR fields come from the `context:` Targets table; existing reviews and review threads come from its `## Threads` section (the thread table plus the one-line note per existing review) — do not re-fetch them. Read the numbered diff in `diffs:` and **copy line numbers from it, never count**. Previous review = the `previous-history:` path (`none` → omit the line); skip the `reviews --pr` and `_reviews/` lookups.
- **Output:** write the v8 report to `output:` exactly (`reviewers/<slug>/history.md`), nothing else. Skip step 10 (`_reviews/` save) and the sync offer (preflight already asked): on `stale`/`never` proceed and say so in `- Memory note:`.
- **Status line:** directly after the H1 add a blank line and `- Status: completed`, then a blank line and the rest of v8 unchanged (`# Review — owner/repo#N`, blank, `- Status: completed`, blank, `**Verdict: …**`). No memory for `R` (row missing, `enabled: false` or `prs` = 0) → write only the H1 and `- Status: skipped(no memory for R)`. Fatal tool failure → `- Status: failed(<error>)`.
- **Findings:** keep `#### [N] <Priority> · <Lx | Lx–Ly | —> · <description>` and the *Findings at a glance* table; the harness addresses them as `H<N>`. Locations are `path:line` + side only: **no quotes** — the consolidator derives them from the numbered diff.

## Publishing on request

This skill never posts. When the user later says "publish findings 1, 3, 8", that is a **separate, explicit step** outside this skill. The report is its input contract:

- Anchors per item come from *Findings at a glance*: `path` (File), `start_line`, `line`, `side`; repo and PR number come from `Link:`, the commit (`commit_id`, full SHA) from `Commit:`. The table has no footer.
- The body is the item's **Comment** block verbatim (already self-contained).
- Items whose anchors are `—` are PR-level (review body, not inline).

Actual posting commands are out of this skill's scope and are not described here.

## References

- `references/report-format.md` — v8 report template, rules table, synthetic example.
- `references/query-cookbook.md` — every `query` flag, `--recurring` term choice, recipes.
- `references/schema.md` — data files, row fields, `--json` shapes.
- `references/runbook.md` — flow, `sync`/`status`/`schedule`, exit codes, troubleshooting.
- `references/install.md` — first-time setup.

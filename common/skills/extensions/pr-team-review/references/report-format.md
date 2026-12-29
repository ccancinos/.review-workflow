# Review report format (v8)

The report has two readers: (1) someone who does not know the business or the repo and must
decide fast which findings matter; (2) a later, separate publishing step that needs precise
anchors ("publish 1, 3") to post selected items as the user's own review comments.

Workflow: `pr-team-review sync` (periodic) → "review PR #N" → read report →
(optional, separate request, outside this skill) "publish findings 1, 3".

All names below are synthetic (`acme/widgets`, `alice`, `bob`).

## 1. Principles

- **Memory-only.** Every item is grounded in past team review comments from the memory. An item with no reference does not exist. The reviewer's own observations are not reported; free-form review is not this skill's job.
- **Structured, not prose.** Bullets, tables, one idea per line.
- **Self-contained comments.** The Conventional Comment never mentions past PRs, reviews, or "the team". Past reviews appear only under *References*.
- **References are sources**, so the reader can open or cite the original comment.
- **Global numbering** `[1]..[N]`; questions are items with priority `Question`.
- **Read-only.** Publishing is a separate explicit request.

## 2. Template

````markdown
# Review — owner/repo#N

**Verdict: <Request changes | Approve with comments | Approve>** — <n> Blocking · <n> Major · <n> Minor · <n> Nit · <n> Question

**Pull request**
- Title: <PR title>
- Link: [owner/repo#N](https://github.com/owner/repo/pull/N)
- Author: @author
- State: <open|merged|closed> · <no approvals yet | approved by @a, @b> · updated <YYYY-MM-DD>
- Branches: `base` ← `head`
- Commit: <full 40-char head SHA at review time>
- Size: <files> files · +<add> / −<del>

**This review**
- Memory: as of <YYYY-MM-DD> · <prs> PRs / <comments> comments
- Coverage: <k> / <m> changed files have review history[ (<n> generated files excluded)]
- Previous review: <file> (head <sha7>, <n> items)            ← optional, only when an earlier report exists
- Memory note: <only when memory is stale, the last sync was partial, or a sync was declined/failed>

## Summary

**What this PR does**
- For: <who is affected — users, internal team, system>
- Change: <what changes for them, one line>
- Why: <trigger — ticket, bug, compliance, dependency>
- Source: <PR body | ticket | inferred from code>

**Key technical decisions** (≤ 5, only if present)
- <API: new/changed endpoint or field>
- <Events: new/changed message>
- <Data: new table / field / migration>
- <Flags / config / dependencies>

**Merge dependencies** (open PRs with a concrete link only)
- Needs first: [owner/other#A](url) open — <concrete link: field / route / endpoint / event>; if merged before it: <consequence>
- Waiting on this: [owner/other#B](url) open — <what it consumes>

or, when nothing is open:

**Merge dependencies:** none open (searched <keys>)

## Findings at a glance

| # | Priority | Kind | File | start_line | line | side | Description | Label |
|---|---|---|---|---|---|---|---|---|
| 1 | Major | precedent | — | — | — | — | <short description> | issue (review body) |
| 2 | Blocking | reinforcement | src/path/to/file.ts | 42 | 58 | RIGHT | <short description> | issue (blocking) |
| 3 | Minor | decision | src/path/to/file.ts | — | 10 | RIGHT | <short description> | suggestion (non-blocking) |

## Review comments

### PR-level

#### [1] Major · — · <short description>
... same structure as a file item, no line anchor ...

### src/path/to/file.ts

#### [2] Blocking · L42–L58 · <short description>
**Kind:** reinforcement

**Comment**
```
issue (blocking): <what is wrong, one sentence>

<why it matters here, one or two sentences>
```
**Why it matters**
- Business: <effect on users / money / compliance> (omit if none)
- Technical: <effect on architecture / data / operations> (omit if none)

**Suggested fix**
- <1–3 bullets, optionally a tiny code sketch>

**Team rule:** <generalized rule> — raised in N past PRs (M as blocking)

**References** (past comments applying this rule)
1. <pr_date> "<quote or gist, ≤ 1 line>"
   - Raised as: <label>
   - Author: @<login>
   - PR: [owner/repo#n](<pr_url>)
   - File: `path#Lline`
   - Comment: <comment_url>

**Previously raised on this PR:** @erin · 2026-11-03 · open · <comment_url>      ← optional, Entry B only

#### [3] Minor · L10 · <short description>
... same structure ...

## Team rules satisfied
Rules the team has enforced before that this PR's changed lines/logic actively follow (memory-only; ≤ 5; nothing for rules on untouched code).
- <rule> — raised in <N> past PRs · e.g. [owner/repo#n](url) @<login>

## Blind spots
- no comments in memory on the file itself nor its directory
  - `path/a`, `path/b`
- no comments on the file itself; its directory has some (may be unrelated)
  - `path/c`

## Caveat
- Memory records past review discussions, not whether they still hold on `main`.
- Verify a cited rule against current code before enforcing it.
- <only when a base-branch lookup (`contents?ref=<base>` / `search/code`) was attempted for a candidate and failed: which candidate, and that it was kept or dropped without confirmation>
- Checked and dropped: <candidate> — <why>            ← optional, ≤ 3 lines, omitted when empty
````

## 3. Rules

| Topic | Rule |
|---|---|
| Heading | `# Review — owner/repo#N` only; the PR title goes in `Title:`. |
| Verdict | Bold line on top, capitalized: any `Blocking` → `Request changes`; else ≥ 1 `Major` → `Approve with comments`; else `Approve`; then the per-priority counts. |
| Header blocks | Two bullet blocks, fixed keys and order. **Pull request**: `Title`, `Link`, `Author`, `State`, `Branches`, `Commit`, `Size`. **This review**: `Memory`, `Coverage`, and `Memory note` when needed. |
| Commit | `Commit:` is the full 40-character head SHA at review time (publishing needs it as `commit_id`); never shortened. |
| Memory note | When memory is stale, the last sync was partial, or a sync was declined or failed: an extra bullet under **This review**, `- Memory note: <what>` (e.g. `stale, last sync 2026-11-01; sync declined`). Absent otherwise. |
| Priorities | Capitalized: `Blocking`, `Major`, `Minor`, `Nit`, `Question`. |
| Severity | Derived from how the team raised the rule (§3b), not from reviewer judgement. The user may re-prioritise when selecting findings. |
| Priority → label | Blocking → `issue (blocking):` · Major → `issue:` · Minor → `suggestion (non-blocking):` · Nit → `nitpick:` · Question → `question:` (labels lowercase, Conventional Comments). |
| File header | `### path/to/file.ts` — plain, no backticks. |
| Order | The `### PR-level` group comes first in *Review comments* (before any file group) and its rows come first in *Findings at a glance*; file groups follow, ordered by their highest-priority item, items by priority within a file. Global numbering `[1]..[N]` follows the rendered order. |
| Previous review | Optional bullet under **This review**: `- Previous review: <file> (head <sha7>, <n> items)`. The newest earlier saved report of the same PR, found **by name** (not mtime) with `pr-team-review reviews --pr <N> --repo <repo> --all --json`, excluding the report with the current head's sha7 (it is replaced by this one); or a `branch-*-<sha7>.md` with the current head's sha7 when newer by date. `sha7` is the parsed file-name segment, `n` the rows of its Findings table. Omitted when none. Items the earlier report had and the diff no longer has are not re-listed (no "fixed since" section); the earlier report is never evidence (not N/M, References, Coverage, Kind or priority). |
| Saved copy | After the report, the skill saves it as `<data_dir>/_reviews/<owner>/<repo>/<pr>[-<ticket>]-<date>-<sha7>.md` (Entry B) or `branch-<branch>[-<ticket>]-<date>-<sha7>.md` (Entry A, every `/` and other unsafe character → `-`). Examples: `753-WID-885-2026-11-12-f41b2a9.md`, `788-2026-11-12-ab12c3d.md`, `753-WID-885-2026-11-12T1530-c0ffee1.md`. `<date>` = review day (local) `YYYY-MM-DD`; `YYYY-MM-DDTHHMM` when another report of the same PR has the same date and a different sha7 (it sorts after the plain date). `sha7` = first 7 chars of `Commit:`. **One file per (PR, sha7)**: any existing report with the same lead and sha7 is deleted first, then the new one is written with today's date; no other report is edited. Content = exactly the report (no path inside it); the chat answer ends with the path. **Ticket** (first rule that gives a key; none → no segment, silently, no prompt): (1) a ticket named in the user's request; (2) the first `[A-Z][A-Z0-9]+-[0-9]+` in the PR title, then head branch, then body; (3) a GitHub-Issues closing keyword in the body `(close[sd]?\|fix(e[sd])?\|resolve[sd]?) #N` (case-insensitive) → `GH-N`. Entry A: request, then the branch name. Residual ambiguity: a branch name that ends in a ticket-like tail (`…-PAY-1`) is read as that ticket (the name keeps only one ticket tail; `reviews` skips `branch-*` reports). |
| Item header | `#### [N] <Priority> · <Lx \| Lx–Ly \| —> · <short description>` |
| Item layout | Header → `**Kind:**` → Comment → Why it matters → Suggested fix → Team rule → References → optional `Previously raised on this PR`. |
| Kind | Exactly one per item, first matching rule: `contradiction` (references contradict each other, or this PR follows what memory shows the team later rejected; unresolved → no item, `Checked and dropped` or a `Question` item, both Kind `contradiction`; resolved by the newer reference → the item applies the newer rule, both references listed) · `decision` (a reference states **a choice with a reason reached in that PR's discussion** — architecture, API/contract, tooling, ownership — and the item rests on it, at any N) · `reinforcement` (N ≥ `min_recurring`) · `precedent` (N < `min_recurring`, incl. N = 1). A `Question` that is not a contradiction takes Kind by the last three rules. Derived from N and the references only; **descriptive: never changes N/M, priority or verdict**. Repeated in the *Findings at a glance* `Kind` column. |
| Previously raised on this PR | Optional, Entry B only, after References: `**Previously raised on this PR:** <@author or bot> · <date> · <open\|resolved\|outdated> · <comment link>`. Source: the PR's own reviews, REST `pulls/N/comments` and the read-only `reviewThreads` GraphQL query (cookbook); bots are named. Match: same `path` and `line`/`originalLine` within the item's `Lx–Ly` ±5, or the same rule; uncertain → omit; several → newest `(+n more)`. State: `resolved` = `isResolved`, else `outdated` = `isOutdated`, else `open` (review bodies, conversation comments → `open`). PR state, not memory: never counts toward N/M, References, Kind, Coverage or priority, never grounds an item alone. Resolved **and** the diff addresses it → item not reported; *Caveat* gets `Checked and dropped: <candidate> — already addressed (resolved thread <link>)`. Resolved but unfixed, open, outdated → reported with the line (an outdated thread whose code moved is re-anchored on the current line). If the thread-state query failed: `state from memory as of <as_of>`. Entry A (no PR): line omitted. |
| Comment | Self-contained. One sentence what, one or two why. Never cites review history (no past `#PR` as evidence, no "the team", no report numbering). It MAY name PRs that are part of this work — this PR's dependencies or dependents from Merge dependencies (e.g. "merge after #788 is deployed"). |
| Why it matters | Only the lines that apply (Business / Technical). Never pad. |
| Suggested fix | Bullets; concrete; ≤ 3. |
| Team rule | One line above References: `**Team rule:** <rule> — raised in N past PRs (M as blocking)`. The rule is the behaviour the team enforced (generalized, not this PR's problem); references are past instances; the comment applies it here. N = `prs`, M = `blocking_prs` from `query --recurring "<tightest term>" --json`. |
| References | Ordered by `pr_date`, newest first. Up to 5; then `+N more PRs`. The PR under review is never a reference or part of N/M (`--exclude-pr`). Rows with `evidence: false` are never references and never count in N/M or the severity tally: any comment by the PR's own author (`author_reply`, thread reply or not) and `praise` (not evidence that a rule was enforced). Praise still counts as review history for Coverage; author comments do not. |
| Retracted blocks | A blocking comment retracted later in its thread counts as non-blocking: M is decremented and the reference shows `Raised as: blocking (retracted in thread)`. |
| Conflicting evidence | References that point both ways (e.g. `issue` vs `praise` on the same pattern): no item; record both references under *Caveat*, or raise a `Question` item if this PR depends on the answer. |
| Mandatory candidates | A past blocking comment on a changed file must be evaluated against the diff: violated → item; actively followed by the changed lines/logic → *Team rules satisfied*; the diff does not touch the commented lines/logic → reported nowhere (the file still counts in Coverage). |
| Base lookups | Optional, GET only (`pr-team-review ghread --repo R -- api repos/{o}/{r}/contents/<path>?ref=<base>`, `… -- api search/code`), and only to confirm or rule out a candidate that already has memory references; never to discover findings. A failed lookup is noted under *Caveat*. |
| CI | Not fetched, not reported (no `statusCheckRollup`, no `gh pr checks`). `State:` carries state, approvals and update date only. |
| State line | `State:` carries `no approvals yet` or `approved by @a, @b` (or `changes requested by @login`) from existing human reviews. Their threads do not count toward Coverage. |
| Reference item | `<pr_date> "<quote/gist>"` + sub-bullets `Raised as` (row `label`: blocking, issue, suggestion, question, nitpick, praise, thought, note, approval, changes-requested, review, comment), `Author`, `PR` (link from `pr_url`), `File` (`path#Lline` when `line` is known, `path` otherwise, omitted for PR-level comments), `Comment` (`comment_url`, only when present). |
| Memory-only | **Where to look is free** (candidates come from reading the diff and from past blocking comments on changed files); **what to report is memory-only**: an item needs ≥ 1 qualifying past comment as reference, otherwise it does not exist. Coverage `0 / m` is normal for new ground and does not stop the review. |
| Findings at a glance | Before Review comments; one row per item; doubles as the publish anchor table: `start_line` (`—` for single line), `line`, `side` (`RIGHT` = file after change, `LEFT` = deleted line); all `—` for PR-level items. No footer: the publishing step reads repo and PR number from `Link:` and the commit from `Commit:`. |
| Team rules satisfied | Rules this PR's **changed lines/logic actively follow** (not rules on untouched code). Memory-only, ≤ 5 bullets, each with count and one example link. Not publishable. |
| Coverage / Blind spots | `Coverage:` bullet under **This review**: `k/m` = changed files with ≥ 1 human comment on the file itself from other PRs (`query --coverage` → `status` `file`); the PR author's own comments never count, praise does. Files whose `--coverage` status is `generated` (lockfiles, snapshots, `*.generated.*`; `generated_patterns` in `status --json`) are excluded from `k` and `m` and from *Blind spots*; the bullet ends `(<n> generated files excluded)` when n > 0. *Blind spots* partitions the other `m−k` files: bullet 1 = nothing on the file nor its directory (`none`); bullet 2 = nothing on the file but its directory has comments, possibly unrelated (`dir`). Directory prefixes are never used as evidence (hot directories return unrelated rows). |
| Anchor | Anchor the item on the changed line that triggers the rule; if the real fix lies outside the diff, name it under *Suggested fix*. |
| Merge dependencies | Only **open** PRs (drafts included) with a concrete link to this PR (body link with dependency wording, or a field / route / endpoint / event this PR uses or provides, found in the candidate's diff). One line per entry: `Needs first` (with the consequence if merged before it) or `Waiting on this`. Merged PRs, epic siblings, indirect relations and ticket-only follow-ups are dropped. Nothing open → `**Merge dependencies:** none open (searched <keys>)`. A `Needs first` consequence is the "breaks on merge" evidence for a memory-backed item on the consuming change (→ Blocking, cite repo#N); a dependency alone never creates an item. |
| Checked and dropped | Optional bullet(s) at the end of *Caveat*: strong candidates (qualifying memory evidence, at most 3, most counted PRs first) ruled out by a base-branch lookup or by conflicting evidence. `Checked and dropped: <candidate> — <why>`; omitted when empty; never an item. Examples: `Checked and dropped: validate-at-handler — already present on base (src/handler.ts)`; `Checked and dropped: validate-at-handler — already addressed (resolved thread <link>)`; `Checked and dropped: cache TTL rule — references contradict (acme/widgets#11 issue vs acme/widgets#12 praise); Kind contradiction`. |
| Length | Each item ≤ ~18 lines. Summary ≤ 20 lines. |
| GitHub | Never written to by this skill. |

### 3b. Severity from team history

Tally the labels of the counted PRs (`--recurring … --limit 50 --json` → every `by_pr[].labels`; author replies are already excluded; a block retracted in its thread counts as `issue`). The most frequent label decides; ties resolve to the higher row.

| Most frequent label | N vs `min_recurring` | Priority |
|---|---|---|
| `blocking` | N ≥ `min_recurring` | Blocking |
| `blocking` | N < `min_recurring` | Major |
| `issue` | any | Major |
| `suggestion` | any | Minor |
| `nitpick` | any | Nit |
| `question` | any | Question |

**Single reference:** when the rule has exactly one qualifying past PR (N = 1), the derived priority is capped at **Minor** (Blocking/Major → Minor; Nit and Question unchanged). The breakage override below still yields Blocking.

Tie-break order: blocking > issue > suggestion > nitpick. Labels outside the table (`comment`, `note`, `thought`, `praise`, review states) are ignored; with none left the item is Minor.

**Override:** if merging the change as is would break something concrete (for example a query fails validation until a dependency is deployed), the item is **Blocking** whatever the history says, and *Why it matters* states the breakage.

Priority maps to the Comment label (`Blocking → issue (blocking):` …); a `Question` item is a `question:` comment whatever the tally.

## 4. Where each value comes from

| Report value | Source |
|---|---|
| `Memory:` as of, PRs, comments | `status --json` → `as_of`, `prs`, `comments` |
| Coverage `k/m`, Blind spots | `query --coverage <files…> --exclude-pr N --json` → `on_file`, `on_dir`, `status` |
| Team rule N (M) | `query --recurring "<term>" --exclude-pr N --json` → `prs`, `blocking_prs`; `by_pr[].snippet` shows what matched |
| Reference date, quote, label, author, links, file/line | `query --text "<term>" --exclude-pr N --json` rows (skip `author_reply: true`) → `pr_date`, `body`, `match_label` (else `label`), `author`, `pr_url`, `comment_url`, `path`, `line` |
| Merge dependencies | `pr-team-review ghread --repo R -- pr list --search '"<KEY>"' --state open --json number,title,headRefName,body,url` in every config repo and every repo named in the PR body (exact-key filter); PR links in the body; `query --touched` rows with `pr_state` OPEN; `… -- pr view n --json state`; `… -- pr diff n` for the concrete-link check |
| Existing approvals | `pr-team-review ghread --repo R -- pr view N --json reviews` (state `APPROVED`, human authors) |
| `Commit:` | `pr-team-review ghread --repo R -- pr view N --json headRefOid` (entry B) or `git rev-parse HEAD` (entry A); full SHA |
| `State:`, `Size:`, `Branches:` | `pr-team-review ghread --repo R -- pr view N --json state,updatedAt,reviews,additions,deletions,files,baseRefName,headRefName` |

## 5. Synthetic example (one item)

````markdown
#### [1] Blocking · L42–L58 · input saved before validation
**Kind:** precedent

**Comment**
```
issue (blocking): `saveWidget` persists the payload before `validateWidget` runs.

An invalid widget is stored and later breaks the nightly export.
```
**Why it matters**
- Technical: invalid rows reach storage; the export job fails on them

**Suggested fix**
- Call `validateWidget(payload)` first and return 400 on failure

**Team rule:** Validate the payload at the handler before persisting — raised in 2 past PRs (1 as blocking)

**References** (past comments applying this rule)
1. 2026-09-20 "issue (blocking): validate input before saving"
   - Raised as: blocking
   - Author: @alice
   - PR: [acme/widgets#11](https://github.com/acme/widgets/pull/11)
   - File: `src/cache/store.ts#L10`
   - Comment: https://github.com/acme/widgets/pull/11#discussion_r105
2. 2026-09-12 "suggestion: run the schema check in the handler, not in the store"
   - Raised as: suggestion
   - Author: @bob
   - PR: [acme/widgets#12](https://github.com/acme/widgets/pull/12)

**Previously raised on this PR:** @erin · 2026-11-03 · open · https://github.com/acme/widgets/pull/20#discussion_r301
````

## 6. Harness mode (review harness only)

When the skill runs as the harness `history` reviewer (`SKILL.md`, *Harness mode*) the report is the same v8 report, saved to the run folder as `reviewers/<slug>/history.md`, with ONE addition: a status line directly after the H1.

```markdown
# Review — acme/api#298

- Status: completed

**Verdict: …**
```

`- Status:` is `completed`, `skipped(no memory for <repo>)` (then the file holds only the H1 and this line) or `failed(<error>)`. Findings keep the `#### [N] <Priority> · …` headers (the harness addresses them as `H<N>`) and locations stay `path:line` + side with no quotes. Outside the harness no `- Status:` line is written.

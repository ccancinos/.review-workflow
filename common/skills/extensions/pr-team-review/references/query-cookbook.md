# pr-team-review query cookbook

`query` is offline, read-only, and bounded. It streams the local index and stops after `--limit` rows. Run `pr-team-review query --help` for the flag list.

## 1. Flags

All filters combine with AND. Bot comments are excluded unless `--bots`.

| Flag | Matches | Notes |
|---|---|---|
| `--repo <owner/name\|name>` | exact `owner/name`, or a bare `name` (matches that repo under any owner) | Always pass it in a review (`--repo acme/widgets`). No longer a substring match |
| `--pr <n>` | one PR number | Inspect one PR's thread (e.g. the retraction check; default limit, no `--since`). Exempt from the "always pass `--exclude-pr`" rule |
| `--exclude-pr <n>` | drops PR n from every mode: rows, `--recurring` counts, `--coverage` | **Always pass the PR under review**: it is in memory and would count as evidence for itself |
| `--ticket <id>` | PR title, head branch, or body contains id (case-insensitive) | e.g. `--ticket ABC-123`. Returns rows only for PRs with human comments; for open dependent PRs use `pr-team-review ghread --repo R -- pr list --search` (§4, Merge dependencies) |
| `--touched <substr>` | the PR changed a file whose path contains substr (a file or a directory prefix such as `src/views/Tax/`) | All comments of those PRs, wherever they were made. Repeat the flag to OR several (`--touched a.ts --touched b/`); each comment is returned once. Use it for Merge-dependencies detection and context, not as per-file evidence |
| `--file <substr>` | inline comment path contains substr | Only comments anchored on that file/dir; case-sensitive |
| `--blocking` | Conventional Comments with `(blocking)` decoration | `(non-blocking)` never matches |
| `--label <l>` | `issue suggestion nitpick question thought praise note todo chore typo polish` | `nit` = `nitpick`; also matches labels embedded in review summaries (`labels[]`) |
| `--text <regex>` | comment body, case-insensitive regex (jq syntax) | Invalid regex → exit 2 |
| `--author <login>` | comment author, case-insensitive exact | |
| `--since <date>` | comment time `at` ≥ date (`YYYY-MM-DD`, ISO, or `Nd Nw Nm Ny`) | Compares the comment's own `at`; falls back to the PR's `pr_date` only when `at` is null (legacy imports). It does not select "comments of PRs updated since" |
| `--recurring <term>` | counts **distinct PRs** with human comments matching term (regex), and how many of them as blocking | Changes the output; see §3 |
| `--coverage <file>...` | per file: human comments **on the file itself** vs **under its directory** (excluding the file) | Takes every following non-`--` word as a file; other filters apply (`--repo`, `--exclude-pr`, `--since`, `--bots`); `--file`, `--text`, `--limit` ignored; cannot combine with `--recurring`. See §3b |
| `--bots` | include bot comments | Rarely useful in a review |
| `--limit <n>` | max rows (default 30) | Text output ≤ limit × 3 lines |
| `--json` | JSON array instead of text; full row, body never clipped | Row shape below. Use it when building a report |

No results print `no results` and exit 0.

**`--json` row fields** (one row per comment; `jq` examples: the PR number is `.number`, not `.pr`):

| Field | Meaning |
|---|---|
| `id` | comment id |
| `repo`, `number`, `pr_title`, `pr_state`, `pr_date`, `pr_url` (`url` = same) | the PR; `pr_date` = merged_at else updated_at |
| `comment_url` | link to the comment (null on legacy imports) |
| `kind` | `inline` · `review` · `issue` |
| `label` | "Raised as": `blocking`, else `cc_label`, else review state (`approval`, `changes-requested`, `review`), else `comment` |
| `cc_label`, `decoration[]`, `blocking` | parsed label; `Blocker:`/`High:`-style prefixes are mapped (§2) |
| `state` | review state for `review` rows |
| `author`, `author_kind` | login; `human` or `bot` |
| `pr_author`, `author_reply` | PR author's login; `author_reply` = the comment or review was written by the PR's own author (`author` = `pr_author`), thread reply or not — e.g. the author quoting a reviewer and answering "done". Never evidence |
| `evidence` | `true` unless the row is an author comment or its `match_label` is `praise` (praise is not evidence that a rule was enforced). `evidence` is judged on the label at the `--text` match (without `--text`, on the row's own label). **Use only `evidence: true` rows as references.** Praise and author rows are still returned by `--label praise` / `--text` / `--pr` so you can read them |
| `labels[]`, `blocking_source` | review summaries only: labels embedded in the body, `{cc_label, decoration, blocking, offset}`; `blocking_source` = `label` (first line) \| `embedded` \| null |
| `match_label` | label at the first `--text` match: for a review summary with embedded labels, the label of the segment holding the match; otherwise = `label` |
| `path`, `line` | inline anchor (outdated threads: original line); null otherwise |
| `thread_id`, `resolved` | review thread and whether it is resolved (inline rows) |
| `reply_to` | `{id, author, author_kind, inferred}` or null: parent of a reply (§2) |
| `at`, `body` | time; full text |

## 2. Reading text output

```
acme/widgets#131 · issue(blocking) · alice · src/foo.ts:42
  issue (blocking): validate input before saving

acme/widgets#88 · suggestion · bob · (review)
  suggestion: reuse the retry helper from src/net/retry.ts
```

- Line 1: `repo#PR` · `cc_label(decoration)` (omitted when the comment has no label) · author · `path:line` for inline comments, or `(review)` / `(issue)` for review summaries and conversation comments.
- Line 2: the body, collapsed to one line and clipped to 300 code points.
- Cite the `repo#PR`, not the body. For a report, use `--json`: it adds the links, `pr_date`, and the `label` used as "Raised as" (`blocking`, `issue`, `suggestion`, `question`, `nitpick`, `praise`, `thought`, `note`, `approval`, `changes-requested`, `review`, `comment`).

How to weigh a row:

- `issue(blocking)` from a human reviewer is the strongest single signal.
- **`note:` is usually the PR author's reply**, explaining or deferring — not the reviewer's objection. Never cite a `note` alone as a team rule; look at the comment it answers (`--pr <n> --file <path>`).
- `praise:` tells you what the team likes; useful for "keep doing X", not for findings.
- An unlabelled comment is still evidence; classify it by reading it.
- One row is one discussion. It becomes a convention only through `--recurring` (§3).
- **`label` vs `match_label`.** `label` is row-level: a review with an `issue (blocking):` item anywhere has `label: blocking`. `match_label` is the label of the segment that holds the `--text` match. `--recurring` N/M and the severity tally use the segment labels (every match of the term, not only the first); `summary.md`'s blocking list is row-level (it answers "which comments contained a blocking item"). Example: a review "1. issue (blocking): validate input / 2. note: keep the helper name" has `label: blocking`, `match_label: note` for `helper name` — for that term it counts toward N, not M. Embedded labels inside a `changes-requested` review (a `Nit:` line) reach `by_pr[].labels` even when the term also appears earlier in the opening sentence.
- **Label parsing.** `label (dec1) (dec2):` keeps every decoration (`issue (non-blocking) (observability):` → `issue`, not blocking). Severity prefixes without a Conventional Comments label are mapped: `Blocker:`/`Blocking:`/`Critical:` → `issue`, blocking; `High:`/`Major:` → `issue` (decoration `high`, blocking not asserted); `Medium:`/`Moderate:` → `suggestion` (`medium`); `Low:`/`Minor:` → `suggestion` (`low`, not blocking). Bold forms (`**High:**`) work.
- **`reply_to`.** Inline replies point to the first comment of their thread (`inferred: false`). A PR author's conversation comment or review that follows a bot comment points to it (`inferred: true`; GitHub has no parent link there). Text rows print `reply to bot` / `resolved`. A `reply_to.author_kind` of `bot` explains a human row that looks orphaned because bots are hidden.
- **Retractions.** `resolved` and `label: blocking` do not prove a block still stands. Before counting a blocking reference, read its thread (`query --pr <n> --json`, same `thread_id`) for a later "not blocking" / "withdrawn".

## 3. `--recurring`: Team rule counts

```bash
pr-team-review query --repo acme/widgets --exclude-pr 42 --recurring "validat(e|ion) .{0,30}before (sav|persist)"
```
```
recurring "validat(e|ion) .{0,30}before (sav|persist)": 5 distinct PRs, 2 as blocking (min_recurring 4)
evidence (newest first):
  acme/widgets#207 · 2026-10-01 · blocking · "…validate the payload before persisting it, otherwise…"
  acme/widgets#188 · 2026-09-20 · suggestion · "…validation before saving keeps the export job…"
  (+3 more)
likely team convention: 5 distinct PRs >= 4
```

- Counts **distinct PRs**, not comments: ten comments in one PR count as 1.
- `M as blocking` = PRs where the matched term sits under a blocking label: the comment's own `label`, or — in a review summary with embedded labels (`1. issue (blocking): …`) — the label of the segment that holds the match. A multi-item review whose blocking item is about something else counts toward N, not M.
- Author replies (the PR author answering a reviewer) never count toward N, M, `by_pr`, `labels` or snippets.
- Human comments only (`--bots` is ignored here).
- The last line appears only when `prs ≥ min_recurring` (config, default 4).
- In a report this gives the Team rule line: `— raised in N past PRs (M as blocking)` (`--json` → `prs`, `blocking_prs`; `by_pr` lists PRs newest first by `pr_date`).
- Other filters narrow the count: `--file src/api/`, `--since 12m`, `--label issue`, and **`--exclude-pr <n>`** (always, in a review).
- Each `by_pr` entry (text and `--json`) carries **one matched snippet** (±40 characters around the first match, taken from a blocking hit when the PR has one) and `snippet_label`. Read them: if a counted PR matched on something unrelated, tighten the term.
- `--limit` caps the evidence list / `by_pr`, not the counts. In a review, `--recurring … --limit 50` is the one place a limit above 20 is allowed: it lists every counted PR so the severity tally sees all labels (§5).
- Author comments (`author` = PR author) and `praise` matches never count toward N, M, `by_pr` or `labels`; for a review summary, praise is judged on the item under the match (a praise item and an issue item in one summary count only when the term sits under the issue item).

**Pick the tightest term that matches the rule.** The term is a case-insensitive regex over comment bodies.

- Broad stems inflate counts: `test` or `valid` match comments about anything, so N stops measuring the rule.
- Write the term from the rule's wording and the references you will cite: a phrase or alternation (`"not deployed|only deployed|until .* reachable"`), not a single common word.
- Check it: run `--text "<term>" --json --limit 10` and read the rows; every row should apply the rule. If not, tighten the term and re-count.
- Use the same term for the count and for collecting references, so N and the reference list agree.
- Zero hits for a tight term is a valid answer; try at most one or two synonyms, do not fish.
- Regex pitfalls: `.` is a metacharacter (`no .invalidate` matches any char; escape as `\.`); backticks in bodies are literal characters; a greedy `.*` spans the whole body — use a bounded gap `.{0,40}`.

## 3b. `--coverage`: history per changed file

```bash
pr-team-review query --repo acme/widgets --exclude-pr 42 --coverage src/a/x.ts src/a/y.ts top.ts
```
```
FILE        ON_FILE    ON_DIR      STATUS
src/a/x.ts  3 (2 PRs)  0 (0 PRs)   file
src/a/y.ts  0 (0 PRs)  3 (2 PRs)   dir
top.ts      0 (0 PRs)  0 (0 PRs)   none
history on the file itself: 1/3 files
```

- `on_file`: human comments anchored on exactly that path. `on_dir`: comments under its directory (any depth, excluding the file; root files: other root files).
- `status`: `file` (on_file > 0), `dir` (only on_dir > 0), `none`, or `generated` (path matches `generated_patterns` — lockfiles, snapshots, `*.generated.*` by default; no history computed). `--json` returns `[{file, dir, on_file, on_file_prs, on_dir, on_dir_prs, status}]`.
- Text footer: `history on the file itself: k/m files` plus ` (n generated files excluded)` when n > 0; generated files are in neither k nor m.
- Report: Coverage `k / m` = files with status `file` / all non-generated files; Blind spots bullet 1 = `none`, bullet 2 = `dir`; generated files appear in neither bullet.
- Do not use `--file <dir>/` for this: in hot directories it returns the newest unrelated rows.

## 4. Recipes

### Entry A — self-review of the current branch

```bash
git diff --name-only main...HEAD                                    # touched files
pr-team-review status --json                                         # freshness for acme/widgets
pr-team-review query --repo acme/widgets --coverage src/foo.ts src/bar.ts                # history per file
pr-team-review query --repo acme/widgets --file src/foo.ts --limit 10 --json              # evidence (files with status "file")
pr-team-review query --repo acme/widgets --blocking --file src/foo.ts --json              # mandatory candidates
pr-team-review query --repo acme/widgets --recurring "validate .{0,30}before saving"
```
(Add `--exclude-pr <N>` to every command when the branch already has an open PR #N.)

### Merge dependencies (both entries)

Which **open** PRs must merge before this one (*Needs first*) or wait on it (*Waiting on this*). Read-only, GET/list/view/diff only, always through `pr-team-review ghread --repo R --` (mapped account; never mutations: they are refused with exit 2).

```bash
# 1. candidates: exact quoted key, open PRs; the jq keeps only exact-key matches (title, branch or body)
pr-team-review ghread --repo acme/widgets -- pr list --repo acme/widgets --search '"ABC-123"' --state open \
  --json number,title,headRefName,body,url \
| jq --arg k "ABC-123" '[.[] | select(((.title // "") + "\n" + (.headRefName // "") + "\n" + (.body // "")) | test("(?<![A-Za-z0-9])" + ($k | gsub("(?<c>[^A-Za-z0-9])"; "\\" + .c)) + "(?![0-9])"; "i"))]'
pr-team-review query --repo acme/widgets --exclude-pr 42 --touched src/foo.ts --touched src/api/ --json --limit 5   # rows with pr_state OPEN
pr-team-review ghread --repo acme/web -- pr view 90 --repo acme/web --json state   # re-check state of body links / memory rows; keep open (drafts count)
# 2. concrete link: does the candidate's diff contain an identifier this PR uses or provides?
pr-team-review ghread --repo acme/web -- pr diff 90 --repo acme/web | grep -c 'taxId'   # <= 5 candidates per repo
```

1. Candidates: the quoted-key search above in every repo from `repos list` **and** every repo named in the PR body or its links (it may not be indexed), PR links in this PR's body, `--touched` rows. The key must appear exactly (case-insensitive) and not inside a longer key (`PAY-12` ≠ `PAY-123`, `XPAY-12` ≠ `PAY-12`); fuzzy matches are discarded without opening them.
2. Keep a candidate only with a **concrete link**: this PR's body names it with dependency wording ("after", "depends on", "requires", "blocked by", "before"), or an identifier this diff uses or provides (GraphQL field, route, endpoint path, event name) appears in the candidate's diff. Epic siblings, ticket-only follow-ups, indirect relations and merged PRs are dropped.
3. Direction: it provides what this PR consumes → *Needs first* (state the identifier and what breaks if merged before); it consumes what this PR provides → *Waiting on this*.
4. Nothing left: `**Merge dependencies:** none open (searched <keys>)`. `--ticket` (memory only, empty for PRs with bot-only comments) is not used for this.

### Entry B — colleague's PR #42

```bash
pr-team-review ghread --repo acme/widgets -- pr view 42 --json files,headRefName,baseRefName,url --jq '.files[].path'   # read-only
pr-team-review ghread --repo acme/widgets -- pr diff 42   # read-only
pr-team-review query --repo acme/widgets --exclude-pr 42 --coverage src/api/a.ts src/api/b.ts
pr-team-review query --repo acme/widgets --exclude-pr 42 --file src/api/a.ts --limit 10 --json
pr-team-review ghread --repo acme/widgets -- api repos/acme/widgets/pulls/42/comments   # inline review threads (GET)
pr-team-review query --repo acme/widgets --exclude-pr 42 --blocking --file src/api/a.ts --json
```

**Thread state of the PR under review** (one read-only GraphQL *query*, never a mutation) — REST has no `isResolved`/`isOutdated`:

```bash
pr-team-review ghread --repo acme/widgets -- api graphql -f query='query($owner:String!,$name:String!,$n:Int!){repository(owner:$owner,name:$name){pullRequest(number:$n){reviewThreads(first:100){nodes{isResolved isOutdated path line originalLine comments(first:1){nodes{author{login} createdAt url body}}}}}}}' \
  -f owner=acme -f name=widgets -F n=42 \
| jq -r '.data.repository.pullRequest.reviewThreads.nodes[] | (.comments.nodes[0]) as $c
    | "\($c.author.login) · \($c.createdAt[0:10]) · \(if .isResolved then "resolved" elif .isOutdated then "outdated" else "open" end) · \($c.url) · \(.path):\(.line // .originalLine)"'
```

- State: `resolved` = `isResolved`, else `outdated` = `isOutdated`, else `open`. Review bodies and conversation comments have no thread → `open`.
- Match a thread to an item by the same `path` and `line` (else `originalLine`) within the item's `Lx–Ly` ±5 lines, or by the same rule; uncertain → no line; several → newest, `(+n more)`.
- Fallback when the query fails: `query --pr 42 --repo acme/widgets --json` (`resolved`; `--pr` ignores `--exclude-pr` rules) and REST `position: null` → outdated; word the line `state from memory as of <as_of>`.
- Entry A (no PR): skip all of this.

### Saved reports: `reviews`

Offline, reads `<data_dir>/_reviews/` only (see `schema.md` for the file names).

```bash
pr-team-review reviews --ticket WID-885                 # latest report per PR, all repos
pr-team-review reviews --ticket WID-885 --all --json    # every version
pr-team-review reviews --ticket WID-885 --export ~/reports/WID-885   # flat copies: <repo>-<pr>-<ticket>-<date>.md
pr-team-review reviews --pr 42 --repo widgets --all --json   # versions of one PR, newest first (previous-review lookup)
```

`--ticket` is an exact match (`ABC-1` ≠ `ABC-12`). `--export` refuses a directory inside the data dir and aborts (writing nothing) if two reports would get the same export name — add `--all` (keeps `-<sha7>`) or `--repo`. An export copies private review content out of the data dir.

### Other useful questions

| Question | Command |
|---|---|
| What blocks merges in this repo lately? | `query --repo acme/widgets --blocking --since 6m --limit 20` |
| What did the team say on this ticket's earlier PRs? | `query --repo acme/widgets --ticket ABC-123 --limit 20` |
| What does a given reviewer push for? | `query --repo acme/widgets --author alice --label issue --limit 15` |
| Was this exact topic discussed? | `query --repo acme/widgets --text "feature flag" --limit 10` |
| Everything on one PR | `query --pr 131 --repo acme/widgets --limit 20` |
| Machine-readable rows | add `--json` (pipe to `jq`) |

## 5. Budget rules for AI use

- Limits: `--limit` ≤ 10 per path and ≤ 20 repo-wide. The single exception is `--recurring … --limit 50` (caps only the per-PR `by_pr` list used for the severity tally; counts are always full). Never raise a limit to "see everything".
- With many touched files, one `--coverage` call replaces the per-file bookkeeping; fetch evidence only for files with status `file`.
- Prefer one targeted query over several broad ones; do not page through results.
- Never read `index.ndjson`, `prs/`, or `raw/` directly.
- Empty results are information: the file goes to the report's *Blind spots* (`--coverage` status `none` or `dir`). No reference → no item.

# pr-team-review data schema

All files are local and gitignored. Examples use synthetic names (`acme/widgets`, `alice`).

## 1. Layout

```
<config dir>/                      <ROOT>/.reviews/knowledge/history/ (override, tests: $PR_TEAM_REVIEW_DIR)
├── config.json
└── (data_dir, default = config dir)
    ├── sync.log                   append-only run log (see runbook §7)
    ├── launchd.out, launchd.err   only when `schedule install` is used
    ├── <owner>/<repo>/            one dir per repo, e.g. acme/widgets/ (GitHub names as-is)
    │   ├── cursor                 last complete sync (one ISO line)
    │   ├── raw/<runId>.json       immutable complete run (GraphQL pages verbatim)
    │   ├── raw/<runId>.partial.json   incomplete run, never merged
    │   ├── prs/<number>.json      canonical PR record, one compact JSON line
    │   ├── index.ndjson           all prs/*.json, one PR per line, newest number first
    │   ├── stats.json             derived counts (input of summary.md)
    │   └── summary.md             human/AI overview
    ├── _reviews/<owner>/<repo>/   saved review reports written by the skill (never by the CLI):
    │   └── <pr>[-<ticket>]-<date>-<sha7>.md   `branch-<branch>[-<ticket>]-<date>-<sha7>.md` for a branch without a PR
    └── _fixtures/<dir>/           only from `index --rebuild --fixtures` (ignored by query/status)
```

Report file names: `<pr>[-<ticket>]-<date>-<sha7>.md`, e.g. `753-WID-885-2026-11-12-f41b2a9.md`; `<date>` is `YYYY-MM-DD` (or `YYYY-MM-DDTHHMM` for a same-day second head); `<ticket>` is `[A-Z][A-Z0-9]+-<digits>` or `GH-<digits>`; one file per (PR, sha7). `pr-team-review reviews` parses names right to left and ignores anything that is not a PR report (branch reports, junk). `reviews --json` rows: `{owner, repo, pr (number), ticket (string|null), date, sha7, path (absolute), exported_to?}`.

Only `<owner>/<repo>/` dirs holding `index.ndjson` (or `raw/`) are repos. Top-level dirs starting with `_` (`_reviews`, `_fixtures`) or `.` are never repos; owner names (GitHub logins) cannot start with `_`. A top-level dir whose name contains `__` is the **legacy flat layout** (`<owner>__<repo>/`, older versions): every command ignores it and `status` reports it (`legacy_dirs`); migration: `runbook.md` §Migration.

Source of truth: `raw/` → `prs/` → derived (`index.ndjson`, `stats.json`, `summary.md`). Everything except `raw/` and `cursor` can be regenerated with `index --rebuild`.

## 2. `config.json`

```json
{
  "repos": [
    {"name": "widgets", "owner": "acme", "path": ".", "account": "alice", "enabled": true}
  ],
  "bots": ["ci-helper"],
  "backfill_months": 6,
  "since": null,
  "threshold": 3,
  "min_recurring": 4,
  "staleness_hours": 24,
  "data_dir": null,
  "schedule": {"times": ["10:00", "18:00"]}
}
```

| Field | Type | Notes |
|---|---|---|
| `repos[].name` / `.owner` | string | From `git remote get-url origin`; must match `^[A-Za-z0-9_.-]+$` |
| `repos[].path` | string | Clone path, absolute or ROOT-relative |
| `repos[].account` | string \| null | `gh` login used for this repo; `null` = no account could read it |
| `repos[].enabled` | bool | `sync` processes enabled repos only |
| `generated_patterns` | string[] (optional) | Globs of generated files; replaces the defaults, `[]` disables, `init` never writes it. Effective list in `status --json` |
| other keys | — | Defaults and meaning: `runbook.md` §3 |

The CLI writes the file jq-formatted (2-space indent) and preserves key order of existing entries.

## 3. `cursor` and run ids

- `cursor`: one line, ISO UTC with colons, e.g. `2026-11-05T13:00:02Z` = start time of the last **complete** run. Written last, atomically (`tmp` + `mv`).
- `runId`: the run start time without colons, e.g. `2026-11-05T130002Z`. Raw files sort chronologically by name.

## 4. Raw envelope (`raw/<runId>.json`)

```json
{"schema": 1, "run_id": "2026-11-05T130002Z", "repo": "acme/widgets",
 "window": {"from": "2026-11-04T13:00:00Z", "to": "2026-11-05T13:00:02Z"},
 "chunks": [{"from": "…", "to": "…", "issueCount": 14, "collected": 14, "pages": 1,
             "cost": 18, "overflow": false, "pages_data": ["…search pages verbatim…"]}],
 "followups": [{"number": 131, "connection": "reviewThreads", "pages": ["…"]}],
 "complete": true}
```

- `pages_data` / `pages` hold GraphQL responses unchanged (bodies and diff hunks are **not** clipped here).
- No config values are copied into raw files.
- `*.partial.json` has the same shape with `"complete": false`.
- A complete run with 0 PRs writes no raw file (the cursor still advances).

## 5. PR record (`prs/<number>.json`)

```json
{"repo": "acme/widgets", "number": 131, "title": "Validate widget input", "url": "https://github.com/acme/widgets/pull/131",
 "state": "MERGED", "draft": false, "author": "dave", "base": "main", "head": "feat/validate",
 "created_at": "…", "updated_at": "…", "merged_at": "…",
 "body": "<≤ 6000 code points>", "diff_stat": {"additions": 12, "deletions": 1, "changed_files": 1},
 "files": ["src/foo.ts"], "first_seen_run": "…", "last_seen_run": "…",
 "comments": [
   {"id": "PRRC_…", "comment_url": "https://github.com/acme/widgets/pull/131#discussion_r1",
    "kind": "inline", "author": "alice", "author_kind": "human", "at": "…",
    "state": null, "thread_id": "PRRT_…", "path": "src/foo.ts", "line": 42, "resolved": false,
    "cc_label": "issue", "decoration": ["blocking"], "blocking": true, "label": "blocking",
    "reply_to": null,
    "body": "issue (blocking): validate input before saving", "diff_hunk": "<≤ 1200 code points>"}
 ],
 "pr_date": "…",
 "human_comment_count": 3}
```

| Comment field | Values |
|---|---|
| `kind` | `inline` (review thread comment on a file), `review` (review summary body), `issue` (PR conversation comment) |
| `comment_url` | GitHub URL of the review, thread comment or conversation comment (GraphQL `url`); `null` for legacy prototype imports |
| `line` | Inline only: the thread's current `line`; for outdated threads (`line` null) the thread's `originalLine`; `null` otherwise |
| `author_kind` | `bot` when GraphQL type is `Bot`, login ends in `[bot]`, or login is in `config.bots`; else `human` |
| `state` | review state (`APPROVED`, `CHANGES_REQUESTED`, `COMMENTED`, …) for `review`; else `null` |
| `resolved` | thread resolution for `inline`; else `null` |
| `cc_label` | Conventional Comments label: `issue suggestion nitpick question thought praise note todo chore typo polish` (`nit` → `nitpick`); also set by severity prefixes (below); `null` when absent or for bots |
| `decoration` | lowercased list from `label (a, b) (c):` (several parenthesised groups are merged), or `null` |
| `blocking` | `true` when decoration has `blocking` and not `non-blocking`; `false` when decorated without `blocking`; `null` when undecorated |
| `labels` | Human `review` comments: every Conventional Comments label found at the start of a body line (optionally behind a list marker `-`, `*`, `+`, `1.`, `1)`), `[{cc_label, decoration, blocking, offset}]` in body order; `offset` = code-point offset of the line start. Lines inside fenced code blocks and `>` quotes are skipped; severity prefixes (`High:`) are not scanned inside bodies. `[]` for other kinds |
| `blocking_source` | Where `blocking: true` came from: `label` (the body's first-line label or severity prefix) \| `embedded` (an embedded label in `labels[]`) \| `null`. An embedded blocking label widens `blocking` and so `label` to `blocking`; `cc_label`/`decoration` stay first-line only |
| `reply_to` | `{id, author, author_kind, inferred}` or `null`. Inline comment that is not first in its thread → the thread's first comment (`inferred: false`). Review/conversation comment by the PR author whose nearest earlier comment by someone else is a bot → that bot comment (`inferred: true`; GitHub has no parent link there). Lets a reader tell a reply to a hidden bot from an orphan comment |
| `resolved` | for inline comments, whether the review thread is resolved (GraphQL `isResolved`); not proof that a block was retracted |
| `label` | Report label ("Raised as"): `blocking` when `blocking` is true; else `cc_label`; else for reviews `approval` (APPROVED), `changes-requested` (CHANGES_REQUESTED) or `review`; else `comment` |

Severity prefixes (no Conventional Comments label; the label parser maps them when the body starts with them, bold allowed):

| Prefix | `cc_label` | `decoration` | `blocking` |
|---|---|---|---|
| `Blocker:` `Blocking:` `Critical:` | `issue` | `["blocking"]` | `true` |
| `High:` `Major:` | `issue` | `["high"]` | `null` |
| `Medium:` `Moderate:` | `suggestion` | `["medium"]` | `null` |
| `Low:` `Minor:` | `suggestion` | `["low"]` | `false` |

PR-level `pr_date` = `merged_at` when merged, else `updated_at`. It orders references (newest first); merge time is used because `updated_at` keeps moving with later activity.

Merge rules: PR scalars come from the newest run; comments are a union by `id`, newest run wins on conflict (captures `resolved` flips and edits seen later). `first_seen_run` is kept. Comments with an empty body are dropped.

## 6. `index.ndjson`

One PR record (§5) per line, ordered by PR number descending. It is a derived concatenation of `prs/*.json`. `query` streams it; never read it whole into an AI context.

## 7. `stats.json` and `summary.md`

`stats.json`:

```json
{"repo": "acme/widgets", "cursor": "2026-11-05T13:00:02Z",
 "as_of": "2026-11-05T13:00:02Z", "as_of_source": "cursor",
 "generated_from": {"prs": 2, "comments": 6},
 "totals": {"prs": 2, "human_comments": 5, "bot_comments": 1, "active_prs": 1, "threshold": 3},
 "labels": [{"label": "issue", "count": 1}],
 "blocking": [{"repo": "acme/widgets", "number": 5, "id": "…", "author": "alice", "path": null, "at": "…", "cc_label": "issue", "body": "…"}],
 "hot_spots": [{"path": "src/foo.ts", "human_comments": 1, "prs": 1}]}
```

`blocking` = newest 50 blocking comments; `hot_spots` = top 30 paths by human inline comments. `as_of` = memory date (§8 `status --json`).

`summary.md` sections, always in this order, no timestamps except the cursor (byte-identical for identical data):

1. `# PR review memory: <owner/repo>` + cursor, `Memory as of`, and generated-from counts
2. `## Totals`
3. `## Conventional Comments labels`
4. `## Blocking comments (newest N)`
5. `## Hot spots (paths by human inline comments)`

## 8. `--json` outputs

`status --json`:

```json
{"data_dir": "/abs/path", "staleness_hours": 24,
 "generated_patterns": ["*.generated.*", "package-lock.json", "…"],
 "legacy_dirs": [],
 "repos": [{"repo": "acme/widgets", "enabled": true, "account": "alice",
            "cursor": "2026-11-05T13:00:02Z", "last_sync": "2026-11-05T13:00:02Z",
            "as_of": "2026-11-05T13:00:02Z", "as_of_source": "cursor",
            "last_run": "complete", "last_partial": null,
            "prs": 14, "comments": 52, "freshness": "fresh"}]}
```

`last_run`: `complete | partial | none`. `freshness`: `fresh | stale | never`. `last_partial`: runId of the newest `.partial.json` or `null`.
`as_of`: the cursor when set (`as_of_source: "cursor"`); when the cursor is `never` but complete raw files exist (e.g. after an offline `index --rebuild`), the run id of the newest complete raw file as ISO (`as_of_source: "raw"`); `null` when there is no data. `freshness` stays `never` until a `sync` completes.

`repos list --json`: `[{"repo": "acme/widgets", "enabled": true, "account": "alice", "cursor": null}]`

`query --json`: one JSON array, at most `--limit` rows (`[]` when nothing matches; when no repo has synced data, also a `no results … run: pr-team-review sync` hint on stderr). One row per comment; **`body` is the full stored body, never clipped** (text output clips to 300 code points):

```json
[{"repo": "acme/widgets", "number": 5, "url": "https://github.com/acme/widgets/pull/5",
  "id": "PRR_…", "pr_url": "https://github.com/acme/widgets/pull/5", "pr_date": "2026-08-02T09:00:00Z",
  "pr_state": "MERGED", "pr_title": "Validate widget input",
  "comment_url": "https://github.com/acme/widgets/pull/5#pullrequestreview-1", "label": "blocking",
  "author": "alice", "author_kind": "human", "kind": "review", "state": "COMMENTED",
  "cc_label": "issue", "decoration": ["blocking"], "blocking": true,
  "path": null, "line": null, "thread_id": null, "resolved": null, "reply_to": null,
  "at": "…", "body": "issue (blocking): validate input before saving"}]
```

Rows add, derived at query time: `pr_author` (the PR's author), `author_reply` (`author` = `pr_author`: any comment or review by the PR's own author, thread reply or not), `evidence` (`false` for author comments and when `match_label` is `praise`; derived at query time, so no `index --rebuild` is needed), and `match_label` (label at the first `--text` match: the segment label inside a review summary with embedded labels, else = `label`).

`label` is row-level; `match_label` is term-level. A row with `label: blocking` and `match_label: note` is a review with a blocking item elsewhere: for that term it counts as `note` (toward N, not M). `--recurring` and the severity tally use segment labels at **every** match of the term (`by_pr[].labels` = distinct non-praise segment labels); `summary.md`'s blocking list is row-level. `--since` compares the comment's `at`, falling back to `pr_date` only when `at` is null.

`url` = `pr_url` (kept for compatibility). The PR number is `number`. A comment appears once per query even if its PR record is duplicated in the index. Rows from data indexed before these fields existed derive `label`/`pr_date` on the fly; `comment_url` stays `null` until the PR is fetched again (`sync`) and `index --rebuild` cannot add it to old raw files.

`query --recurring <term> --json`:

```json
{"term": "validat", "prs": 5, "blocking_prs": 2, "min_recurring": 4, "convention": true,
 "by_pr": [{"repo": "acme/widgets", "number": 207, "pr_url": "https://github.com/acme/widgets/pull/207",
            "pr_date": "2026-10-01T09:00:00Z", "pr_state": "MERGED", "hits": 2, "blocking": true,
            "labels": ["blocking", "suggestion"],
            "snippet": "…validate the payload before persisting it, otherwise…", "snippet_label": "blocking"}]}
```

`snippet` = ±40 code points around the first match (from a blocking hit when the PR has one), `snippet_label` = the label at the match (that comment's `label`, or for a review summary with embedded labels the label of the segment holding the match). Author replies never count. `blocking_prs` counts a PR only when a match sits under a blocking label. `labels` in `by_pr` = the distinct segment labels of the PR's matches (input of the severity tally). `--exclude-pr <n>` removes PR n from `prs`, `blocking_prs` and `by_pr`.

`prs` = distinct PRs with a matching human comment; `blocking_prs` = those where a matching comment has `label` `blocking`; `convention` = `prs ≥ min_recurring`. `by_pr` is ordered by `pr_date` newest first and capped at `--limit`; the counts are always full.

`query --coverage <file>... --json`: one object per file, in argument order:

```json
[{"file": "src/a/y.ts", "dir": "src/a", "on_file": 0, "on_file_prs": 0,
  "on_dir": 3, "on_dir_prs": 2, "status": "dir"}]
```

`status` is `generated` for paths matching `generated_patterns` (no counts computed; excluded from k and m).

`on_file` = human comments anchored on exactly `file`; `on_dir` = human comments under `dir/` at any depth excluding the file (root files: other root files). `status`: `file` (`on_file > 0`) · `dir` · `none`. Other filters (`--repo`, `--exclude-pr`, `--since`, `--bots`) apply.

## 9. Legacy prototype imports (fixture-only)

Raw files in the prototype shape (`index --rebuild` over copied legacy raw) are supported for tests and offline evaluation only: `repo` is the bare repo name (so `--repo owner/name` matches nothing — use `--repo name`), many dates and all inline `line`s are `null`, and there are no `comment_url`s. Live `sync` data has none of these gaps.

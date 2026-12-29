# pr-team-review runbook

Operator guide: how the two steps fit together, the day-to-day commands, and what to do when something goes wrong. First-time setup is in `install.md`; file shapes are in `schema.md`; query recipes are in `query-cookbook.md`.

## 1. The flow at a glance

Step 1 downloads and persists review history (deterministic, bash + jq + gh). Step 2 is the AI review, which only reads.

```mermaid
flowchart TB
  subgraph S1["Step 1 — Download and persist (bash 3.2 + jq + gh)"]
    direction TB
    TM[/"Trigger: manual"/] --> SYNC
    TL[/"Trigger: launchd (optional, schedule install)"/] --> SYNC
    TS[/"Trigger: skill staleness check"/] --> SYNC
    INIT["pr-team-review init (idempotent)
    detect repos: single → enabled, umbrella → disabled
    detect account per repo"] --> CFG[("config.json
    repos list / enable / disable")]
    CFG --> SYNC["pr-team-review sync (enabled repos only)
    GH_TOKEN per account
    gh api graphql, chunked windows, rateLimit + backoff"]
    SYNC --> RAW[("raw/{runId}.json (immutable)")]
    RAW --> GATE{"completeness gate
    collected == issueCount
    nested totalCount satisfied"}
    GATE -- "no" --> PART["raw/{runId}.partial.json
    cursor unchanged, loud log line"]
    GATE -- "yes" --> CUR[("cursor (atomic mv)")]
    CUR --> PRS[("prs/{n}.json
    merge by comment id, CC labels, bots tagged")]
    PRS --> IDX[("index.ndjson (one PR per line)")]
    PRS --> SUM[("summary.md + stats.json")]
  end

  subgraph S2["Step 2 — Use (SKILL.md, read-only on data dir)"]
    direction TB
    EA[/"Entry A: ad-hoc inside sdd-verify"/] --> DA["git diff --name-only base...HEAD"]
    EB[/"Entry B: review colleague's PR #N"/] --> DB["gh pr view N --json files"]
    DA --> ST["pr-team-review status
    older than staleness_hours?"]
    DB --> ST
    ST --> RS["read summary.md"]
    RS --> Q["bounded query on touched files
    --coverage / --file / --recurring (always --exclude-pr N)"]
    Q --> RULE["per candidate item: Team rule
    --recurring tightest term → N PRs (M as blocking)
    references newest first by pr_date"]
    Q --> BS["files without history → Blind spots"]
    RULE --> SEQ["Merge dependencies: open PRs, quoted-key gh pr list, body links, concrete link"]
    SEQ --> REV["report v8 (local, read-only)
    Findings at a glance (publish anchors) → Review comments
    memory-only: no reference, no item
    Team rules satisfied · Blind spots · Caveat last"]
    BS --> REV
  end

  ST -. "stale → offer sync; if impossible, proceed with memory-as-of date" .-> SYNC
  SUM --> RS
  IDX --> Q
```

Write order inside one `sync` of one repo: raw file → merge into `prs/` → `index.ndjson` → `stats.json` + `summary.md` → **cursor last**. A crash before the cursor write loses nothing: the next `sync` first replays complete raw files newer than the cursor, then fetches.

## 2. Commands

`pr-team-review help` prints the same list; `<command> --help` prints one usage line (`query --help` lists all filters; `schedule` prints its usage as an exit-2 error).

| Command | What it does | Writes |
|---|---|---|
| `init [--gitignore\|--no-gitignore]` | Discover repos and `gh` accounts; write or extend `config.json` | `config.json`, optionally `<ROOT>/.gitignore` |
| `repos list [--json]` | Name, enabled, account, cursor per repo | — |
| `repos enable <name>` / `repos disable <name>` | Toggle one entry (`name` or `owner/name`) | `config.json` |
| `sync [--repo <name>] [--since <date>]` | Fetch new review activity for enabled repos | repo data dir, `sync.log` |
| `index --rebuild [--repo <name>] [--fixtures <raw dir>]` | Rebuild `prs/` and derived files from complete raw files | repo data dir |
| `status [--json]` | Freshness, last run, PR/comment counts per repo | — |
| `query [filters] [--limit N] [--json]` | Bounded search over the local index | — |
| `reviews --ticket <KEY> \| --pr <n> --repo <name> [--all] [--export <dir>] [--json]` | List saved review reports (`_reviews/`): latest per PR, `--all` every version; `--export` copies them flat to `<dir>` as `<repo>-<pr>-<ticket>-<date>.md` (`--all`: `-<sha7>` kept) | only the files copied by `--export` (never inside the data dir) |
| `schedule install [--at HH:MM,...] [--dry-run]` | Install the launchd job | plist in `~/Library/LaunchAgents/`, `schedule.times` in config when `--at` is given |
| `schedule uninstall [--dry-run]` | Remove the launchd job | removes the plist |

Notes:

- `sync` without `--repo` processes every enabled repo; disabled repos are logged as `SKIP reason=disabled`.
- `sync --since` accepts `YYYY-MM-DD`, full ISO, or relative `Nd|Nw|Nm|Ny`. It **overrides the cursor for that run** (use it to re-fetch a range; merge by comment id makes re-fetching harmless).
- Window without `--since`: from the cursor; on the first run from config `since`, else `now − backfill_months`.
- Memory date (`as_of` in `status --json`, `Memory as of` in `summary.md`): the cursor; when the cursor is `never` but complete raw files exist (raw copied in and `index --rebuild` run offline), the run id of the newest complete raw file (`as_of_source: raw`). `freshness` stays `never` until a `sync` completes.
- Re-indexing derives everything from raw, so `index --rebuild` (no network) is enough to pick up parser or index changes (label parsing, `reply_to`, `resolved`). Only fields that were never fetched (`comment_url` on data older than that change) need `sync --since <date>`.
- Every fetched review, thread comment and conversation comment carries its GitHub `url` (`comment_url`); inline comments of outdated threads keep the thread's `originalLine` as `line`. Data synced by an older version lacks `comment_url`: re-fetch with `sync --since <date>` (merge by id fills it in).
- `index --rebuild --fixtures <dir>` rebuilds a raw dir that is not a configured repo into `<data_dir>/_fixtures/<dirname>/` (used by tests; ignored by `query`).
- `schedule install` defaults to 10:00 and 18:00 local time; label `com.pr-team-review.<root-basename>`; logs to `<data_dir>/launchd.{out,err}`. Re-installing is idempotent. The plist embeds the absolute CLI path and the data dir, so after moving the skill (for example from the `.sdd-workflow/` copy to this one) run `schedule uninstall` with the OLD copy first, then `schedule install` with the NEW one (`install.md` §4).
- `ghread --repo <owner/name> -- <gh args>` is the read-only passthrough the skill uses for every GitHub read: allowlist (`pr view|diff|list`, `issue view|list`, `search prs|issues|code`, `repo view`, `api` GET, `api graphql` queries without `mutation`), token of the repo's `account` from `config.json`, never exported or logged. Exit `2` = refused, `4` = no account mapped for the repo or identity mismatch, otherwise gh's own code. The `account` field of `assets/config.example.json` therefore feeds both `sync` and `ghread`.

## 3. Configuration (`config.json`)

Defaults are applied at read time, so a trimmed config still works. Full shape: `schema.md`; example: `assets/config.example.json`.

| Field | Default | Meaning |
|---|---|---|
| `repos[]` | from `init` | `{name, owner, path, account, enabled}` per repo |
| `bots` | `[]` | Extra logins treated as bots (in addition to `Bot` type and `*[bot]` logins) |
| `backfill_months` | `6` | First-sync window when `since` is null |
| `since` | `null` | Fixed first-sync start (`YYYY-MM-DD` or relative) instead of `backfill_months` |
| `threshold` | `3` | Human comments for a PR to count as "active" in `summary.md` |
| `min_recurring` | `4` | Distinct PRs needed before `--recurring` reports "likely team convention" |
| `staleness_hours` | `24` | `status` reports `stale` when the cursor is older than this |
| `data_dir` | `null` | Relocate repo data and logs (absolute, or relative to the config dir) |
| `schedule.times` | `["10:00","18:00"]` | launchd slots used by `schedule install` |
| `generated_patterns` | `["*.generated.*","package-lock.json","bun.lock","bun.lockb","yarn.lock","pnpm-lock.yaml","Cargo.lock","poetry.lock","__snapshots__/"]` | Globs of generated files: `query --coverage` marks them `generated` (excluded from k/m); listed in `status --json`. A configured list **replaces** the defaults (`[]` disables); `init` never writes it. Glob rules: `*` within a segment, `**` any depth, `?` one char; trailing `/` = directory anywhere; no `/` = basename; inner `/` = anchored path |

Edit by hand with care (valid JSON). Prefer `repos enable|disable` for toggling.

## 4. Exit codes

| Code | Meaning | Typical fix |
|---|---|---|
| 0 | OK (also: `query` with no results) | — |
| 1 | Unexpected error (GraphQL failure, merge failure) | Read `sync.log`; re-run |
| 2 | Usage error (unknown flag, bad date, invalid owner/repo name) | Fix the command or config entry |
| 3 | Missing dependency | `brew install gh` / `brew install jq` |
| 4 | Auth / identity (no account, login mismatch) | `gh auth login` with the right account; re-run `init` |
| 5 | Incomplete run (some repo partial) | See §5 |
| 6 | Config / data (not initialized, unknown repo) | `init`; check `repos list` |

`sync` returns the **highest** code across repos, so one bad repo is visible to scripts and launchd.

## 5. Incomplete runs and `.partial.json`

A run is complete only when every date chunk collected exactly `issueCount` PRs and every nested connection (files, reviews, comments, threads) was fully paginated. Otherwise:

- the fetched pages are saved as `raw/<runId>.partial.json` (never merged);
- the cursor is **not** moved, so the next `sync` covers the same window again;
- `sync.log` gets an `INCOMPLETE` line with `bad_chunks=` and `missing=` details;
- `status` shows `last_run: partial`.

What to do: re-run `sync` (most causes are transient). If it keeps failing, check the `INCOMPLETE` line: `day_window_over_cap` means one single day has ≥ 1,000 updated PRs (see §8). Partial files are kept as evidence; delete them by hand once a later complete run covers their window.

`index --rebuild` reads only complete `raw/*.json` files and skips `*.partial.json`.

## 6. Accounts and tokens

Each repo has one `account` (a `gh` login). For every call `sync` uses `GH_TOKEN="$(gh auth token --user <account>)"` as a per-command prefix — no `gh auth switch`, nothing written to disk, tokens never logged. Before fetching, it checks that the token really belongs to `<account>` (`gh api user`); a mismatch is `AUTH-FAIL` and exit `4`, and nothing is written.

To change the account of a repo: edit `account` in `config.json`, or set it to `null` and re-run `init` to re-probe.

## 7. Logging

All `sync` output goes to stderr and is appended to `<data_dir>/sync.log`:

```
2026-11-05T13:00:05Z INFO acme/widgets chunks=3 issueCount=14 collected=14 prs=14 pages=3 followups=0 cost=18 from=… to=… result=complete cursor=…
2026-11-05T13:00:05Z SKIP acme/gadgets reason=disabled
2026-11-05T13:00:06Z AUTH-FAIL acme/secret reason=login_mismatch expected=alice got=bob
```

Levels: `INFO`, `SKIP`, `WARN` (rate-limit waits, network retries), `INCOMPLETE`, `AUTH-FAIL`, `ERROR`.

Primary rate limit (GitHub budget exhausted): `sync` reads the reset time from `gh api rate_limit`, logs `WARN <repo> primary_rate_limit resource=graphql reset=<ISO> wait=<s>s try=1/2`, sleeps until reset + margin, retries, then logs `INFO <repo> rate_limit_resumed`. If the wait exceeds the cap (`ERROR … rate_limit_wait_exceeds_cap wait=<s>s cap=<s>s`) or the limit does not lift after 2 waits (`primary_rate_limit_retries_exhausted`), the repo fails as before: cursor unchanged, next run resumes. If the reset time cannot be read, the secondary backoff is used. Tunables (env): `PTR_RATE_MAX_WAIT` (default 3900 s), `PTR_PRIMARY_TRIES` (2), `PTR_RATE_MARGIN` (5 s). Secondary limits (`secondary rate limit`, `abuse detection`, `HTTP 429`) keep the 3 × 60 s backoff (`PTR_SECONDARY_TRIES`, `PTR_SECONDARY_WAIT`). launchd runs also write `launchd.out` / `launchd.err` in the data dir.

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| A repo shows 0 new PRs on a busy day | Wrong account: GitHub search returns an empty result instead of an error for repos you cannot read | The identity check catches token/login mismatch; for access, run `gh api repos/<owner>/<repo> --silent` with that account, then fix `account` |
| `ERROR: jq is required: brew install jq` (exit 3) | Dependency missing, or launchd's `PATH` lacks Homebrew | Install; re-run `schedule install` from a shell where `which jq` works |
| `day_window_over_cap` / exit 5 | GitHub search returns at most 1,000 results per query; windows are split month → week → day, and one day still exceeds it | Rare. The run stays partial and the cursor does not move; nothing is lost, but that day cannot be fully collected through search. To move past it: `sync --repo <name> --since <the next day>` |
| Comment counts lower than expected on a busy PR | Should not happen: nested connections are paginated per PR when `totalCount` exceeds the first page | If `INCOMPLETE ... missing=<PR>/<connection>` appears, a single thread has > 100 comments; it stays partial |
| `WARN rate_limit_low wait=…` | GraphQL points nearly exhausted | Wait; `sync` sleeps until reset (capped at `PTR_RATE_MAX_WAIT`) |
| `WARN primary_rate_limit …` then `INFO rate_limit_resumed` | Budget was exhausted mid-run; `sync` waited for the reset | Nothing; a launchd run may take up to ~65 min per exhaustion |
| `ERROR rate_limit_wait_exceeds_cap` | Reset is further away than `PTR_RATE_MAX_WAIT` | Re-run later (cursor unchanged) or raise the cap |
| `status` says `stale` right after `sync` | `sync` exited ≠ 0 for that repo | Check `sync.log` and §4 |
| `not initialized` (exit 6) | No `config.json` at the resolved location | Run `init` from inside the workspace, or set `PR_TEAM_REVIEW_DIR` consistently |

Repair path: `pr-team-review index --rebuild [--repo <name>]` regenerates `prs/`, `index.ndjson`, `stats.json`, `summary.md` from the immutable raw files. Safe to run any time.

## 9. Known limitations

- **Edits and deletions** of comments after they were fetched are not tracked unless the PR is updated again inside a later window.
- **github.com only**; no Enterprise hosts.
- **Raw data is sensitive**: it holds comment bodies and diff hunks verbatim. Keep the data dir out of git and do not paste bulk content into shared docs.
- Memory records **discussions**, not whether a rule still holds on `main`.
- Blank-body comments (for example bare approvals) are dropped.
- `schedule` is macOS launchd only.
- Legacy prototype raw files (fixture-only, via `index --rebuild`): bare repo names (`--repo owner/name` matches nothing; use `--repo name`), many `null` dates and lines, no comment URLs. See `schema.md` §9.

## 10. Maintenance and tests

```bash
/bin/bash tests/check.sh            # offline: lint, jq units, CLI (fake gh in tests/fake-gh)
/bin/bash tests/check.sh --perf     # also tests/synth.sh (16x synthetic scale timings)
PTR_PARITY_RAW=<legacy raw dir> PTR_PARITY_INDEX=<legacy index dir> /bin/bash tests/check.sh
                                    # optional parity: <raw>/<repo>/*.json vs <index>/<repo>.json counts
/bin/bash tests/synth.sh            # timings only; PTR_SYNTH_KEEP=1 keeps the temp dir
```

### Migration from the flat layout (`<owner>__<repo>/`)

Older versions stored each repo in `<data_dir>/<owner>__<repo>/`; the layout is now `<data_dir>/<owner>/<repo>/`. There is **no automatic migration**, and every command ignores the old dirs. `status` prints `legacy layout — delete and re-sync: <owner>__<repo>` per old dir (`status --json`: `legacy_dirs`). To migrate:

```bash
rm -rf "<data_dir>"/*__*          # old flat dirs only (never touches _reviews/ or owner dirs)
pr-team-review sync               # rebuilds <data_dir>/<owner>/<repo>/; cursor restarts from `since` / `backfill_months`
```

`_reviews/` (saved reports) can be deleted at any time; deleting the whole data dir also deletes the reports. Checksum of the memory without the reports: `find <data_dir> -path '<data_dir>/_reviews' -prune -o -type f -exec shasum {} + | sort | shasum`.

**Export warning:** `reviews --export` copies private review content (code excerpts, names) out of the gitignored data dir; keep `<dir>` out of any repository you share.

Rollback: `schedule uninstall`, delete the data dir and the `.gitignore` line, delete the skill dir (with the harness, re-run `link.sh` + `skill-registry.sh`).

## 11. Verification checklist

One row per success criterion of the change. Run in a scratch workspace unless noted.

| # | Criterion | Command | Expected |
|---|---|---|---|
| 1 | `init` detects both layouts, writes `account` per repo; aborts when no account has access | `init` in a single-repo ROOT; `init` in an umbrella ROOT; `init` in a repo no account can read | `enabled: true` / all `enabled: false`; last one exits `4` naming the repo and accounts tried |
| 2 | `init` re-run keeps edits, appends new clones disabled | Hand-edit one entry, clone one more repo, `cp config.json c1.json && init` | New repo appended `enabled: false`; edited entry identical (`jq` diff of that entry empty) |
| 3 | `repos` toggling; `sync` skips disabled | `repos enable X`, `repos disable Y`, `repos list`, `sync` | Only X/Y flip; `sync.log` has `SKIP Y reason=disabled` |
| 4 | Rebuild parity; live sync ≥ fixtures | `PTR_PARITY_RAW=… PTR_PARITY_INDEX=… /bin/bash tests/check.sh`; then live `sync --since <fixture window start>` | Parity rows pass; live counts ≥ fixture counts, differences visible in `sync.log` |
| 5 | Incomplete run keeps cursor | `/bin/bash tests/check.sh` (section "sync guards") | `.partial.json` written, cursor unchanged, exit `5`, `INCOMPLETE` line |
| 6 | 16× scale budgets | `/bin/bash tests/synth.sh` | delta ≤ 1 s / ≤ 10 MB; rebuild ≤ 12 s / ≤ 500 MB; `query --file`, `--text` ≤ 1 s |
| 7 | `query` bounded; JSON row fields | `query --limit 5 \| wc -l`; `query --limit 5 --json \| jq '.[0] \| keys'` | ≤ 15 lines; keys include `repo number url author kind cc_label decoration blocking path body` |
| 8 | bash 3.2 only; dependency hints | `grep -rE 'declare -A\|mapfile\|readarray\|\$\{[A-Za-z_]+(,,\|\^\^)' bin/`; run with `jq` hidden from `PATH` | No matches; `jq is required: brew install jq`, exit `3` |
| 9 | Data-dir name defined once | `grep -rcF '.reviews/knowledge/history' bin/ \| awk -F: '{s+=$2} END {print s}'` | `1` |
| 10 | Registry entry | `.review-workflow/bin/link.sh && .review-workflow/bin/skill-registry.sh`; read `.review-workflow/.skill-registry.md` | Symlinks exist; `pr-team-review` row with review / PR / pull request / verify triggers |
| 11 | Skill review on a colleague PR, read-only | Checksum data dir (`find <data_dir> -type f -exec shasum {} + \| sort \| shasum`), ask "review PR #N", checksum again | Report matches `report-format.md` (v8): header blocks (Pull request / This review), Findings at a glance (no footer), every item has a Team rule line and ≥ 1 reference, Caveat last; checksums equal; nothing posted on the PR |
| 12 | No evidence for touched paths | Review a change touching only paths with no comments | No items for those files; they are listed under *Blind spots* and counted in *Coverage* |
| 13 | Staleness | Set `staleness_hours: 0`, `status`; decline `sync` during a review | `freshness: stale`; `Memory:` shows `as of <cursor>` plus a `Memory note` bullet |
| 14 | Data never in git | `git status --porcelain --ignored` at a single-repo ROOT after `init --gitignore` + `sync` | No tracked or untracked entries under `.reviews/knowledge/history/` (only shown as ignored) |
| 15 | Iteration 4 checks | `/bin/bash tests/check.sh`; `/bin/bash tests/synth.sh`; `pr-team-review help \| cmp - tests/fixtures/help.golden`; privacy grep over the skill dir | 0 failed; within budget; identical; 0 hits |
| 16 | Embedded labels after a rebuild | `pr-team-review index --rebuild` (offline); `query --json --blocking` on a review whose summary has `1. issue (blocking): …` | Row has `label: blocking`, `blocking_source: embedded`, `labels[]` with offsets; `status --json` lists `generated_patterns` |
| 17 | Recurring counts | `query --recurring "<term>" --exclude-pr N --json` | Author replies absent from `prs`/`by_pr`; rows carry `pr_author`/`author_reply`; `blocking_prs` counts a PR only when the match is under a blocking label |
| 18 | Rate-limit waits (offline) | `/bin/bash tests/check.sh` section "primary rate limit" | Checks pass: wait for reset, cap exceeded → cursor unchanged, secondary unchanged |
| 19 | Iteration 5 checks | `/bin/bash tests/check.sh`; `/bin/bash tests/synth.sh`; `pr-team-review help \| cmp - tests/fixtures/help.golden`; privacy grep over the skill dir | 0 failed; within budget (`--recurring`/`--coverage` not > 20 % slower than iteration 4); identical; 0 hits |
| 20 | Author comments and praise are not evidence | No rebuild needed. `query --json --text "<term>"` and `query --recurring "<term>" --exclude-pr N --json` on the real data dir | Rows carry `author_reply` (any comment by `pr_author`) and `evidence` (false for praise/author); `by_pr[].labels` has no `praise`; praise-only and author-only PRs absent from `prs`/`by_pr`; `--label praise` still returns praise rows |
| 21 | Coverage ignores author comments | `query --exclude-pr N --coverage <changed files…>` | A file whose only history is the PR author's comments is `none` (or `dir`); praise on a file still gives `file`; `k` follows |
| 22 | End-to-end re-review | Fresh agent re-reviews a PR with the updated skill | PR-level group first and numbered first; N = 1 rules capped at Minor; no praise/author replies in References or N/M; Merge dependencies = open PRs with a concrete link (Needs first / Waiting on this, or `none open (searched …)`); base lookups GET-only and only on candidates with references |
| 23 | Iteration 6 checks | `/bin/bash tests/check.sh`; `/bin/bash tests/synth.sh`; `pr-team-review help \| cmp - tests/fixtures/help.golden`; privacy grep over the skill dir | 0 failed; within budget (`--recurring` not > 20 % slower than iteration 5); identical; 0 hits |
| 24 | Labels embedded in reviews | `query --repo <r> --pr <N> --json \| jq '[.[] \| select(.kind=="review") \| .labels]'`; then `query --recurring "<term>" --json` | `labels` non-empty for a review with a `Nit:` line (empty → run `index --rebuild` once); the review whose opening sentence holds the term before its `Nit:` line shows `nitpick` in `by_pr[].labels`; `blocking_prs` unchanged unless a blocking label sits under a match |
| 25 | `--since` semantics | `query --pr <N> --since <date> --json` | Only comments whose own `at` is on/after the date |
| 26 | End-to-end re-review | Fresh agent re-reviews a PR with the updated skill | Summary has **Merge dependencies** (open PRs with a concrete link, `Needs first` / `Waiting on this`, or `none open (searched <keys>)`); candidates may come from the diff but only memory-backed items are reported; optional `Checked and dropped` lines in *Caveat*; `--pr` used without `--exclude-pr` for thread checks |
| 27 | Iteration 7 checks | `/bin/bash tests/check.sh`; `pr-team-review help \| cmp - tests/fixtures/help.golden`; privacy grep over the skill dir | 0 failed; identical; 0 hits (no `bin/`, `assets/jq` or index change) |
| 28 | Thread-state recipe | Run the cookbook `reviewThreads` GraphQL query (`gh api graphql -f query=…`, query only) on a PR with threads | Nodes carry `isResolved`, `isOutdated`, `path`, `line`, `originalLine`, first comment `author`/`createdAt`/`url` |
| 29 | End-to-end re-review | Fresh agent re-reviews a PR with prior bot/human threads | Every item has `**Kind:**` (one of four) and the `Kind` column matches; ≥ 1 `Previously raised on this PR` line (author or bot, date, state, link) or a `Checked and dropped … already addressed`; no GitHub writes |
| 30 | Entry A sanity | Review a branch without a PR | Kind on every item; no `Previously raised on this PR` line |
| 31 | Iteration 8 checks | `/bin/bash tests/check.sh`; `/bin/bash tests/synth.sh`; `pr-team-review help \| cmp - tests/fixtures/help.golden`; `grep -rhoF '.reviews/knowledge/history' bin/ \| wc -l` (= 1); privacy grep | 0 failed; within budget; identical; 1; 0 hits |
| 32 | Legacy dirs reported | Before migrating: `pr-team-review status` and `status --json` | One `legacy layout — delete and re-sync: <owner>__<repo>` line per old dir; `legacy_dirs` lists them; `query`/`index --rebuild` ignore them |
| 33 | Migration | `rm -rf "<data_dir>"/*__*` then `pr-team-review sync` | Data only under `<data_dir>/<owner>/<repo>/`; cursor restarted from `since`/`backfill_months`; `legacy_dirs: []`; counts sane |
| 34 | `_reviews/` is not a repo | Create `<data_dir>/_reviews/<owner>/<repo>/x.md`; `status`, `index --rebuild`, `query`; `query --repo <name>` and `--repo owner/name`; `query --help` | No `_reviews` repo listed; both `--repo` forms select the nested repo; help shows `--repo <owner/name\|name>` |
| 35 | Saved report | Entry B review of a PR; checksum excluding `_reviews/` before/after (see §Migration) | `<data_dir>/_reviews/<owner>/<repo>/<pr>[-<ticket>]-<date>-<sha7>.md` identical to the chat report, chat ends with its path; no `Previous review` bullet on a first review; checksums equal; nothing posted |
| 36 | Previous review | Review the same PR again; review a branch without a PR, then open a PR at that head and review it | Same head: old file removed, new file with today's date, no second file for that (PR, sha7); new head the same day: second file with `THHMM`; found by name via `reviews --pr … --all --json`; `- Previous review: <file> (head <sha7>, <n> items)` with `n` = Findings rows; no "fixed since"; branch report named as previous for the PR at the same head |
| 37 | Iteration 9 checks | `/bin/bash tests/check.sh`; `/bin/bash tests/synth.sh` (rebuild budget now **12 s** / 500 MB; the measured value is printed); `pr-team-review help \| cmp - tests/fixtures/help.golden`; `git diff tests/fixtures/help.golden`; privacy grep | 0 failed; within budget; identical; only the two `reviews` lines added; 0 hits |
| 38 | `reviews` list/export | Hand-made `_reviews/<owner>/<repo>/` files (ticket, none, `GH-N`, `THHMM`, a `branch-…` file, a junk `.md`): `reviews --ticket <KEY>` (+ `--all`, `--json`, `--export /tmp/out`), `reviews --pr <N> --repo <name>`; checksum before/after without `--export` | One line per PR (latest), branch/junk absent, `no reports for <KEY>` exit 0 when empty; export names `<repo>-<pr>-<ticket>-<date>.md`; same-name collision or export inside the data dir fails (non-zero / 2) with nothing written; `--ticket` + `--pr`, no selector, `--pr` without `--repo` exit 2; `--pr 7` never matches `75-…`; checksum unchanged |
| 39 | Ticket-named reports end to end | Entry B reviews of an accessible PR with a ticket, again at the same head, again at a new head the same day, then `reviews --ticket <KEY> --export <dir>` | `<pr>-<ticket>-<date>-<sha7>.md` identical to the chat report; same head replaces; new head adds a `THHMM` file; `Previous review` found by name; export has one renamed file per PR (blocked until the user can run it) |


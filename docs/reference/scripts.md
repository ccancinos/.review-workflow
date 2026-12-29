# Scripts reference

Every command lives in `.review-workflow/bin/`. Agents call them as `.review-workflow/bin/<name> …` from
ROOT (workspace-relative, no leading `./`; see `common/skills/_shared/review-common.md` §A). This page is
the reference for people; agents read the rules they need from `_shared` and from their procedure skill.

## `--help` and usage errors

Every executable in `bin/` follows one convention, implemented by `rw_usage` in `bin/lib/rw-common.sh`:

- The script's leading comment block (the contiguous `#` lines after the shebang) IS its help text.
  Nothing hard-codes line ranges, so editing the header is enough.
- `-h` / `--help` prints that block to stdout and exits 0, without any side effect.
- A usage error (unknown option, missing value, missing argument) writes its reason to stderr, followed by
  the same block when the script calls `rw_usage 2` (`rw_require_value OPT "$#"` does), and exits 2.

## Exit codes

Constants: `RW_EXIT_OK=0`, `RW_EXIT_FAIL=1`, `RW_EXIT_USAGE=2`. Codes 3 and above are script specific.

| Script | Exit codes |
|---|---|
| `gh-ro` | 0 ok · 2 refused (not on the allowlist) or usage · 4 no account or token for the repo · else gh's own code |
| `git-ro` | 0 ok · 2 refused or usage · else git's own code |
| `gh-publish build` | 0 payload written · 2 refused (not confirmed, a problem in the review, an internal reference in a text) · usage → 2 |
| `gh-publish preview` | 0 · 2 refused by a static guard (nothing is posted either way) |
| `gh-publish post` | 0 everything posted · 2 refused by a guard (nothing posted) · 5 some element failed |
| `review-diff.sh` | 0 ok · 2 usage or IO · 3 empty wip diff · 4 diff unavailable after every fallback |
| `review-anchor.sh resolve` | 0 (the state is in the TSV line) · 2 usage or IO |
| `review-anchor.sh check` | 0 consistent and nothing pending · 1 a recorded `Anchor:` disagrees with re-resolution · 2 usage or IO · 3 an `unresolved` or undecided `outside-diff` location on an item that is, or could be, published |
| `review-accounting.sh inventory` | 0 · 2 usage or IO |
| `review-accounting.sh check` | 0 · 1 problems listed as `missing:`, `unknown:`, `unsourced:`, then `dropped:` / `downgraded:` · 2 usage or IO |
| `review-accounting.sh fp` | 0 prints `fp-xxxxxxxx` · 2 usage or empty key |
| `review-error.sh`, `review-paths.sh` | 0 · 2 usage, validation or IO |
| `reviewer-registry.sh` | 0 every manifest valid · 1 at least one invalid · 2 usage |
| `skill-registry.sh` | 0 · 2 usage |
| `link.sh`, `unlink.sh` | 0 · 1 error |
| `tests/run-all.sh` | 0 every file passed · 1 a file failed or none ran · 2 usage or `/usr/bin/jq` missing |

## Command signatures

```
gh-ro <owner/repo> <gh args…>                  reads only; extra modes: --accounts · --probe <owner/repo> · --login <owner/repo>
git-ro <repo-dir> <subcommand> [args…]         read-only git; <repo-dir> must resolve under ROOT
gh-publish build   <run>
gh-publish preview <run> [--against <payload.<sha7>.json>]
gh-publish post    <run> --sha <hex> [--allow-draft] [--allow-closed] [--allow-moved]
review-diff.sh pr     <owner/repo> <base-sha> <head-sha> <out.patch> [--repo-dir <dir>]
review-diff.sh branch <repo-dir> <branch> <base-ref|auto> <out.patch>
review-diff.sh wip    …                         working-tree diff of a local target
review-diff.sh number <in.patch> <out.num.patch> [--slug S --base SHA --head SHA]
review-anchor.sh resolve --patch <raw.patch> --path <file> --side RIGHT|LEFT --line <n>[-<m>] --quote-file <file> [--repo <owner/repo>] [--sha <sha40>]
review-anchor.sh check   <run> <proposed-review.md|final-review.md>
review-error.sh append FILE --kind K --scope S --what T (--why T | --raw T) [--posted T] [--fix auto:T|you:T]… [--next T]
review-error.sh open FILE · review-error.sh resolve FILE N [--note T]
review-paths.sh root · data · init-run <set> · slug … · finals <slug> · history-prev <slug> [--exclude <run>] · clean-scratch <run>
review-accounting.sh inventory <run> · check <run> · fp "<key>"
reviewer-registry.sh · skill-registry.sh · link.sh [--opencode|--claude|--persona] · unlink.sh
```

The payload is always `<run>/.scratch/payload.json`; `preview` also keeps `payload.<sha7>.json` (the first
seven hex characters of its sha256), which is the file `--against` takes and the version the user confirms.
`preview` always rebuilds the payload from `final-review.md`; there is no separate rebuild mode.

### `review-diff.sh` and the large-diff ladder

On a size or limit rejection of the compare diff (HTTP 406 or 422 "too large" / "exceeded", or a
truncated answer), `review-diff.sh pr` tries in order:

1. the local clone: `git-ro <dir> cat-file -e` for both SHAs, then `git-ro <dir> diff <base>...<head>`;
2. the paged compare JSON (`per_page=100`), reassembled into a unified diff; files GitHub returns without
   a `patch` are listed one per line in `<out>.unavailable` and appear as `patch unavailable` in the
   numbered diff;
3. both fail → exit 4 with the cause.

Preflight turns `.unavailable` (and exit 4) into an error record of kind `preflight` with `[you]` fixes;
reviewers list those files as "Not evaluated". `branch … auto` means the merge base with the remote default
branch.

## Publish retries

A failure is transient when there is no HTTP status (network, timeout), a 5xx, a 429, or a 403 with
rate-limit headers or message. A transient failure is retried up to `publish_max_attempts` times in total,
waiting `retry-after` or the reset time when GitHub gives one, else the `publish_backoff_seconds` list
(`2,8`: the wait before attempt 2, then before attempt 3). A wait longer than `publish_max_wait_seconds`
stops the run with an `[auto]` fix (wait, then retry). A 4xx, including 422, is never retried. Before every
retry the element's hidden marker is looked up and an element already there is not posted again:

- reviews: `GET …/pulls/{n}/reviews`; line comments and replies: `GET …/pulls/{n}/comments`; the body must
  contain the marker AND the author must be the mapped account;
- reactions (no body): `GET …/pulls/comments/{id}/reactions`; the same `content` by the account counts as posted.

The three keys live in `defaults.conf` and are read with `rw_conf_get`. Waits run through `sleep` from `PATH`.

## Test-only environment

Production code has no hook that swaps an executable or skips a wait. Tests put stubs first on `PATH`
instead. The only test-only variables are:

| Variable | Used by | Meaning |
|---|---|---|
| `RW_NOW` | `rw_now` | clock, `YYYY-MM-DDTHH:MM` (run ids, timestamps) |
| `FAKE_GH_LOG`, `FAKE_GH_STATE`, `FAKE_GH_ACCOUNTS`, `FAKE_GH_SCRIPT` | `tests/stubs/gh` | call log, state folder, logged-in accounts, replay script |
| `STUB_SLEEP_LOG` | `tests/stubs/sleep` | file that receives the requested seconds, one line per call |

### Stubs and the runner

- `tests/lib.sh` sets `PATH=tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin` and nothing else, so a test sees
  only the macOS tools and the stubs. The real `gh` is never reachable from a test.
- `tests/stubs/gh` replays scripted answers (`match`, `status`, `headers`, `body`, `mode:
  post-then-timeout`, `times`); its grammar is the header of the file. Built-ins: `--version`, `auth
  status [--json hosts]`, `auth token --user X` (→ `tok-X`), `api user [--jq .login]`. An unscripted call
  exits 1. The call log line is `<n>|<args>|tok=<GH_TOKEN|->|input=<file|stdin|->`; request bodies sent with
  `--input` are copied to `$FAKE_GH_LOG.bodies/<n>`.
- `tests/stubs/sleep` appends the requested seconds to `$STUB_SLEEP_LOG` and returns at once.
- `tests/run-all.sh [-v] [TEST_FILE…]` runs every `tests/test-*.sh` and then the pr-team-review check, each as
  `env -i HOME TMPDIR PATH=tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin /bin/bash FILE`. The pr-team-review
  check runs without `tests/stubs` (it has its own gh stand-in and needs the real `sleep`). A missing
  `/usr/bin/jq` stops the run.

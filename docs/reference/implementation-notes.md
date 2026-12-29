# Implementation notes (maintainers)

Material that scripts and tests depend on but that agents never need. The runtime rules are in
`common/skills/_shared/review-common.md`; the formats are in `common/skills/_shared/formats/`.

## Shell and awk libraries

`bin/lib/rw-common.sh` is sourced, prints nothing, sets no shell option and runs on `/bin/bash` 3.2.

| Function | Purpose |
|---|---|
| `rw_find_root [START]`, `rw_harness_dir`, `rw_data_dir` | ROOT discovery (nearest `.review-workflow/` ancestor, else git toplevel, else the folder itself); harness path from the library's own location; `<ROOT>/.reviews` |
| `rw_conf_get KEY [DEFAULT]` | value from `defaults.conf` |
| `rw_config_account OWNER/REPO`, `rw_config_set_account OWNER/REPO ACCOUNT` | the `config.json` mapping (`{"version":1,"repos":{…}}`, nothing else is kept) |
| `rw_gh_token ACCOUNT` | token on stdout via `gh auth token --user`; only for `$(…)` |
| `rw_slug_pr`, `rw_slug_branch`, `rw_slug_wip` | slug forms |
| `rw_sha256 [FILE\|-]`, `rw_fp_hash KEY…` | hashes; `rw_fp_hash` normalizes (lowercase, trim, collapse whitespace) then takes 8 hex of the sha1 |
| `rw_lower STR…` | lower-casing |
| `rw_now`, `rw_marker RUN WHAT` | clock (honors `RW_NOW`), hidden marker |
| `rw_valid_repo`, `rw_valid_sha` (40 hex), `rw_valid_sha256` (64 hex), `rw_valid_slug`, `rw_valid_run_id` | validators, return 0 or 1, print nothing |
| `rw_usage [EXIT]`, `rw_require_value OPT COUNT` | help text from the script header; option value check |
| `rw_die MSG [CODE]`, `rw_warn MSG` | messages on stderr |
| `rw_is_harness_link PATH` | live symlink resolving into the harness (a dangling link is false) |
| `rw_frontmatter FILE` | `key<TAB>value` pairs of a flat frontmatter |
| `rw_awk PROGRAM args…` | runs `bin/awk/PROGRAM` after `bin/awk/lib-md.awk`, with `LC_ALL=C` |

Functions starting with `_rw_` are private to the library. Other libraries use their own namespace
(`rw_diff_`, `rw_error_`, `rw_publish_`).

`bin/awk/lib-md.awk` holds the line parsers for the markdown documents of the harness (functions only,
POSIX and macOS awk). Programs that need a format use it; no script keeps its own copy of a parser.

| Function | Parses |
|---|---|
| `md_fence(line)` | code fence delimiters; state in `MD_IN_FENCE`, `MD_FENCE_INDENT`, `MD_FENCE_LENGTH`. Inside a fence only a line of backticks alone, at least as long as the opening run, closes it |
| `md_section`, `md_status` | `## name`; `- Status:` / `- status:` |
| `md_report_finding(line, F)` | `### S1 · Major · …` and the history form `#### [2] Major · …` (id `H2`) |
| `md_location(line, L)`, `md_quote`, `md_anchor` | `- Location:` / `- Also at:`, `  - Quote:`, `  - Anchor:` (states, values, note) |
| `md_body_open`, `md_body_inline` | `- Body:` at any indent → expected fence indent, inline text |
| `md_proposed_item(line, I)` | `#### <n> · finding\|systemic\|conflict …` |
| `md_final_item(line, I)`, `md_pr_decision(line, P)`, `md_target(line, T)` | `final-review.md` item, PR decision and target lines |
| `md_tsv(text)` | escapes backslash, tab and newline for one TSV field |
| `md_trim`, `md_indent`, `md_segment_head`, `md_segment_tail` | small helpers (the segment helpers split on ` · ` and give the same answer in byte and character locales) |

`bin/awk/frontmatter.awk` prints the flat frontmatter of a file as `key<TAB>value` (first occurrence of a
key wins, quotes removed, nothing printed when the closing `---` is missing).

## Registries

- `skill-registry.sh` scans, in this order: `<ROOT>/.claude/skills/`, `<ROOT>/.opencode/skills/`, then
  `.review-workflow/common/skills/extensions/`. The first skill name wins and duplicates are dropped. A link
  in the first two folders that points into this harness is skipped there, because step three lists that
  skill. `workflow/`, `reviewers/`, `trackers/` and `_shared/` are never scanned. It reads `name` and
  `description` from each frontmatter and writes `.skill-registry.md`.
- `reviewer-registry.sh` reads the manifest of every `common/skills/reviewers/*/SKILL.md` and
  `common/skills/trackers/*/SKILL.md`, validates them (`formats/manifest.md`) and writes
  `.reviewer-registry.md`, with the `evidence` column filled from the manifests.
- Both registries are generated and git-ignored.

## Anchor resolver and fingerprints

- The resolver normalizes both sides of a quote comparison per line (CR removed, trim, whitespace runs
  collapsed) and matches consecutive lines of one side inside one file. `corrected` needs exactly one match;
  the search order is the same file and side first, then the whole target diff.
- Fingerprint hash vectors live in `tests/fixtures/fp/vectors.tsv` (key, normalized key, expected output).
- Error records: `review-error.sh` is a thin CLI over `bin/lib/rw-error.sh` (`rw_error_append`,
  `rw_error_open`, `rw_error_resolve`). `--raw` goes on its own nested `  - Raw:` line under `Why`; `Posted`
  defaults to `n/a`; fix numbers and `E<n>` are never reused, so "fix 3" is unambiguous for the whole life
  of a file.

## Contract notes

- When two sources disagree, the later decision wins; the formats under `_shared` always describe the
  current behavior.
- `review-diff.sh` signatures are the ones in `scripts.md` (they include the exit codes 3 and 4).
- The machine token for an auto-corrected anchor is `corrected`.
- The history reviewer keeps its own report format. Its findings are `#### [N] <Severity> · …` addressed as
  `H<N>`, and harness mode adds a `- Status:` line directly after the H1.
- Unit names for promoted skills use the slugified skill name: `skill-<name>@<slug>`.
- `rw_find_root` takes an optional start folder; `t_workspace` takes `--git`; the test kit has the helpers
  `t_pass`, `t_fail`, `t_ok`, `t_fake_gh_init`, `t_fake_gh_reset`, `t_gh_calls`.
- Known false positive of the permission rules: `"* gh *": deny` also matches a text that merely contains
  ` gh ` (for example a search argument); rephrase the text.

## Harness repository

The harness is its own git repository, and its `.gitignore` lists the generated files:

```
.link-manifest
.skill-registry.md
.reviewer-registry.md
```

`review-paths.sh init-run` keeps `.reviews/` out of the workspace repository by appending `/.reviews/`
(and `/.review-workflow/` when the harness sits inside that repository) to `info/exclude`. It never edits the
team's `.gitignore`. A workspace root without git skips this step.

## Coding standard summary (for scripts of this harness)

`#!/bin/bash` and `set -uo pipefail` in every executable; one contiguous header comment (purpose, usage,
exit codes) that `--help` prints; top level holds only constants, `source` lines and functions, and
`main "$@"` is the last line; functions of about 40 lines at most with `local` variables; full-word names;
awk or jq programs longer than about ten lines live in `bin/awk/*.awk` or `bin/jq/*.jq`; one parser per
document format; validators, lower-casing and hashing come from `rw-common.sh`; quote every expansion, use
`mktemp` and `trap … EXIT`, never put data into a regex; no test hook in production code.

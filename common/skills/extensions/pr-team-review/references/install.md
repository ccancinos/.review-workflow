# Install pr-team-review

The skill is one self-contained directory. Nothing outside it is needed at runtime except `gh` and `jq`.

## 1. Prerequisites

| Tool | Version | Check | Install (macOS) |
|---|---|---|---|
| bash | stock `/bin/bash` 3.2 is enough | `/bin/bash --version` | built in |
| gh | ≥ 2.102 | `gh --version` | `brew install gh` |
| jq | ≥ 1.7 | `jq --version` | `brew install jq` |

You also need at least one `gh` account with **read** access to each repo you want to sync:

```bash
gh auth login              # once per account; several accounts are fine
gh auth status             # lists the logged-in accounts on github.com
```

Only github.com is supported (no GitHub Enterprise hosts). If `gh` or `jq` is missing, every command exits `3` with a `brew install …` hint.

## 2. Standalone install (no review harness)

1. Copy the directory anywhere:
   ```bash
   cp -r pr-team-review ~/tools/pr-team-review
   ```
2. Make the CLI callable — pick one:
   ```bash
   export PATH="$HOME/tools/pr-team-review/bin:$PATH"            # in ~/.zshrc
   ln -s ~/tools/pr-team-review/bin/pr-team-review /usr/local/bin/  # symlinks are resolved
   ~/tools/pr-team-review/bin/pr-team-review help                # or call it by absolute path
   ```
3. Point your AI tool at `SKILL.md` (for example copy or symlink the directory into the tool's skills folder, such as `.claude/skills/` or `.opencode/skills/`).

The CLI finds its own `lib/` and `assets/` from the script location, so it works from any directory.

## 3. Initialize a workspace

Run from anywhere inside the workspace. ROOT is the nearest parent containing `.review-workflow/`, else the git toplevel, else the current directory.

```bash
pr-team-review init              # asks before touching .gitignore (interactive terminal only)
pr-team-review init --gitignore  # append .reviews/knowledge/history/ to <ROOT>/.gitignore without asking
pr-team-review init --no-gitignore
```

| Layout | Detected when | Result |
|---|---|---|
| Single repo | ROOT itself is a git repo | Its `origin` is added with `enabled: true`. Aborts with exit `4` if no `gh` account can read it. |
| Umbrella | ROOT holds several clones (`ROOT/*/.git`) | Every clone is added with `enabled: false`. A repo no account can read gets `account: null` and a warning. |

`init` is idempotent: re-running it appends newly cloned repos (disabled), re-probes only entries with `account: null`, and never changes values you edited.

In an umbrella, enable the repos you work on:

```bash
pr-team-review repos list
pr-team-review repos enable widgets          # or acme/widgets when names are ambiguous
```

Then download history (first run back-fills `backfill_months`, default 6):

```bash
pr-team-review sync
pr-team-review status
```

### Keep the data out of git

The data dir contains internal code excerpts and names. It must never be committed:

```gitignore
# <ROOT>/.gitignore
.reviews/knowledge/history/
```

`init --gitignore` adds exactly this line (inside the review harness use `init --no-gitignore`: its `review-paths.sh` already excludes `/.reviews/` through `.git/info/exclude`). If you relocate data with `PR_TEAM_REVIEW_DIR` or `data_dir`, keep that location out of any repo too.

### Where data lives

Layout: `<data dir>/<owner>/<repo>/` per repo (`raw/`, `prs/`, `index.ndjson`, `summary.md`, `cursor`), `<data dir>/_reviews/<owner>/<repo>/` for saved review reports (`<pr>[-<ticket>]-<date>-<sha7>.md`, listed by `pr-team-review reviews`), `config.json` and `sync.log` at the top. Upgrading from the old flat `<owner>__<repo>/` dirs: `runbook.md` §Migration (delete them and `sync`).

| Setting | Effect |
|---|---|
| default | `<ROOT>/.reviews/knowledge/history/` (config and data) |
| `PR_TEAM_REVIEW_DIR=/path` | override, meant for tests: config **and** data in `/path` |
| `"data_dir": "/big/disk/ptr"` in `config.json` | config stays put; repo data, `sync.log`, launchd logs move |

Optional: `pr-team-review schedule install` runs `sync` twice a day via launchd (see `runbook.md`).

## 4. With the review harness (`.review-workflow/`)

This copy lives in `.review-workflow/common/skills/extensions/pr-team-review/` and is the harness `history` reviewer (`reviewers/history/SKILL.md`).

```bash
.review-workflow/bin/link.sh            # symlinks the whole skill dir into .opencode/skills and .claude/skills
.review-workflow/bin/skill-registry.sh  # adds pr-team-review to the skill registry (claimed by `history`)
```

The CLI is then at `.opencode/skills/pr-team-review/bin/pr-team-review` (or the `.claude/` equivalent); inside the harness agents call it by its exact path `.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review`.

**Migration note: moving from the copy under `.sdd-workflow/`** (the old copy is never edited by this change). Do the steps in this order:

1. With the OLD copy: `pr-team-review schedule uninstall` (the launchd job points at the old path and data dir).
2. Delete the old skill folder `.sdd-workflow/common/skills/extensions/pr-team-review/`; its link slot is then dangling.
3. `.review-workflow/bin/link.sh` replaces the dangling slot with a link to this copy and reports it. Re-run the other harness's `link.sh` afterwards so its manifest drops the entry.
4. Old data is not converted: move or keep it by hand under `<ROOT>/.reviews/knowledge/history/` (same format, no conversion needed).
5. With the NEW copy: `pr-team-review schedule install` (the plist embeds the CLI path and the data dir, so it must be reinstalled).

## 5. Uninstall

1. `pr-team-review schedule uninstall` (if you installed the schedule).
2. Delete the data dir (`<ROOT>/.reviews/knowledge/history/` or your override) and the `.gitignore` line.
3. Delete the skill directory. With the harness, re-run `.review-workflow/bin/link.sh` and `.review-workflow/bin/skill-registry.sh` afterwards.

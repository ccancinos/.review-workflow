# pr-team-review — quick reference

Review PRs the way *your team* reviews them. A bash CLI downloads each repo's review
history into a local, gitignored memory; the `SKILL.md` tells the AI how to use it as
evidence when reviewing your changes or a colleague's PR.

Two steps, always: **1. `sync` the data (bash, deterministic) → 2. ask the AI to review.**

Deeper docs: [install](references/install.md) · [runbook](references/runbook.md) ·
[schema](references/schema.md) · [query cookbook](references/query-cookbook.md) ·
[report format](references/report-format.md).

---

## 1. Install (once per machine)

```bash
brew install gh jq        # stock /bin/bash 3.2 is enough
gh auth login             # once per GitHub account you use
```

Make the CLI callable — pick one:

```bash
# with the review harness (this copy lives in .review-workflow/)
.review-workflow/bin/link.sh && .review-workflow/bin/skill-registry.sh
export PATH="$PWD/.opencode/skills/pr-team-review/bin:$PATH"

# standalone: copy this directory anywhere and
export PATH="/path/to/pr-team-review/bin:$PATH"
# then point your AI tool at SKILL.md (symlink the dir into .claude/skills/ or .opencode/skills/)
```

## 2. First time in a workspace

Run from anywhere inside the project (single repo) or the umbrella directory (many clones).

```bash
pr-team-review init --gitignore   # detects layout + gh account per repo; gitignores .reviews/knowledge/history/
pr-team-review repos list         # umbrella: everything starts DISABLED
pr-team-review repos enable <repo>  # umbrella only: enable the ones you work on
pr-team-review sync               # first run backfills 6 months (--since 2m for less)
pr-team-review status             # counts, cursor, freshness
```

Single repo → enabled automatically. Data lives in `<ROOT>/.reviews/knowledge/history/`
(ROOT = nearest parent holding `.review-workflow/`, else the git toplevel, else the current directory).
Inside the review harness use `init --no-gitignore`: the harness already excludes `/.reviews/` through
`.git/info/exclude`. `PR_TEAM_REVIEW_DIR=/path` overrides the location (meant for tests).

## 3. Every other time

```bash
pr-team-review status   # stale after 24 h (staleness_hours in config.json)
pr-team-review sync     # incremental, enabled repos only
```

Then ask the AI (the skill loads on these phrases):

| You say | It does |
|---|---|
| "review my changes against team review history" | diff vs base → queries touched paths → report: Findings at a glance, Conventional Comments, Team rule (N PRs, M as blocking), References with links |
| "before I open this PR, what will reviewers push back on?" | same flow, framed as a pre-PR self-check |
| "review PR #123 with the team review history" | same, reading the PR with `pr-team-review ghread --repo R -- pr view` (read-only, the repo's mapped account); output stays local, you decide what to post |
| "how does this team review? / onboard me to `<repo>`" | reads `.reviews/knowledge/history/<owner>/<repo>/summary.md`: who blocks, top labels, hot paths — or `cat` it yourself before your first PR there |

The report is **memory-only**: no past comment, no item (files without history are listed
under *Blind spots*). It is local; "publish findings 1, 3" is a separate step the skill
never performs. Format: [report-format](references/report-format.md).

Repo not enabled or never synced? There is nothing to cite — `repos enable <repo>` + `sync` first.

Same repo opened from several workspaces? Share one memory by pointing
`PR_TEAM_REVIEW_DIR` at one folder (config + data move there).

Optional, hands-off: `pr-team-review schedule install` (launchd, 10:00 + 18:00; `--at HH:MM,HH:MM`).

## 4. Repos change in the umbrella

| Event | Do |
|---|---|
| Cloned a new repo | `pr-team-review init` (idempotent: appends it **disabled**, keeps your edits) → `repos enable <repo>` → `sync` |
| Stop caring about a repo | `pr-team-review repos disable <repo>` (data kept, no more syncing) |
| Removed a repo from disk | `repos disable <repo>`; delete `.reviews/knowledge/history/<owner>/<repo>/` if you want the data gone; drop the entry from `config.json` by hand |
| Switched gh account / lost access | `repos list` shows `account`; fix with `gh auth login`, then `init` re-probes entries with `account: null` |

## 5. Look things up yourself

```bash
pr-team-review query --blocking                 # the team's hard rules
pr-team-review query --file src/foo             # comments ON that path
pr-team-review query --touched src/foo          # PRs that CHANGED that path
pr-team-review query --recurring "mutation"     # distinct PRs, M as blocking → convention if ≥ 4
pr-team-review query --file src/foo --json      # full bodies + comment/PR links, pr_date, label
pr-team-review query --coverage src/a.ts src/b.ts   # history on each file vs its directory
pr-team-review reviews --ticket ABC-123 --export ./out   # saved review reports for a ticket, copied flat
pr-team-review query --exclude-pr 123 --recurring "x"   # leave the PR under review out of the counts
pr-team-review query --text "kill switch" --pr 123 --author alice
```

## 6. When something is off

| Symptom | Meaning | Fix |
|---|---|---|
| exit `3` | gh or jq missing | brew install |
| exit `4` / sync finds 0 PRs on an active repo | wrong or missing gh account | `gh auth status`, `repos list`, `init` |
| exit `5`, `last_run: partial` | incomplete run; cursor NOT moved, `.partial.json` kept | re-run `sync` |
| index looks wrong | — | `pr-team-review index --rebuild` (safe, from immutable raw) |
| uninstall | — | `schedule uninstall`, delete `.reviews/knowledge/history/`, delete this dir |

Remember: the memory records what was *discussed*, not whether it still holds on `main`.
Nothing here ever writes to GitHub.

## 7. Read-only GitHub access and the review harness

`pr-team-review ghread --repo <owner/name> -- <gh args>` runs an allowlisted **read** (`pr view|diff|list`,
`issue view|list`, `search prs|issues|code`, `repo view`, `api` GET, `api graphql` queries) with the token
of the account mapped to that repo in `config.json`; anything else exits `2`, an unmapped repo exits `4`.
Inside the review harness the skill is the `history` reviewer: it writes its v8 report to the run folder
and uses the harness wrappers instead (`SKILL.md`, *Harness mode*).

**Migration note (from the copy under `.sdd-workflow/`).** Do these in order: run `schedule uninstall`
with the OLD copy; remove the old skill folder; run the harness `link.sh`; move your old data by hand to
`<ROOT>/.reviews/knowledge/history/`; run `schedule install` with the NEW copy. Details: `references/install.md` §4.

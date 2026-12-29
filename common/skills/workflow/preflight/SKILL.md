---
name: review-preflight
description: "Preflight, fan-out and re-run procedure of the review orchestrator. Trigger: /review-start, /review-rerun, 'review PR #N', 'review the open PRs for PROJ-142'. Internal procedure skill, run inline by review-orchestrator."
---

# Preflight, fan-out and re-run (runs inline in `review-orchestrator`)

You are the orchestrator. Do this yourself; only reviewer units are delegated (fan-out). Shared rules
are in `.review-workflow/common/skills/_shared/review-common.md`: tools and wrappers (§A), launch
blocks (§D), errors (§E), formats index (§G). This file is the procedure. Preflight ends with
`context.md` written and a **STOP** for the user's approval.

## Rules

- Every error is an error record of the kinds in `_shared` §E, written into `<run>/context.md` and
  shown verbatim, with numbered fixes tagged `[auto]` / `[you]`.
- `context.md` is built in place: create it once from `_shared/templates/context.md`, then change one
  section at a time with Edit. **Never retype or rewrite the `## Errors` section.**
- `<run>` is the path printed by `review-paths.sh init-run`. Target data lives only in `context.md`.
- Reviewers never start before the plan is approved.

## Resuming

If the user names an existing run (path, or set name = newest run): read its `context.md`,
`proposed-review.md`, `final-review.md` and `<run>/.scratch/gate.md`, and continue at the matching
phase: no approved plan → step 9; reports missing → fan-out; no `proposed-review.md` → consolidate; no
`final-review.md` → the gate; confirmed → publish (see `workflow/gate/SKILL.md`).

## Step 0 — Setup

1. `review-paths.sh root` → ROOT; `review-paths.sh data` → data dir. Work from ROOT.
2. Read `.review-workflow/defaults.conf` (`concurrency_cap`, `history_stale_days`, `skills_exclude`).
3. Registries: read `.review-workflow/.reviewer-registry.md` and `.review-workflow/.skill-registry.md`.
   If one is missing, run `reviewer-registry.sh` / `skill-registry.sh` (they write the file next to
   `defaults.conf`). `reviewer-registry.sh` exit 1 = some manifests are invalid: the valid ones are
   listed; show the `## Invalid` lines to the user as a warning and continue with the valid reviewers.
4. Read `<data>/config.json` if it exists.

## Step 1 — Parse the input

Split what the user gave into: PR references (`acme/api#298`, `https://github.com/acme/api/pull/298`,
`#298` plus a repo hint), ticket ids (match every `id-pattern` of the registry's `## Trackers` table,
whole token only), local branches (`branch acme/web feat/x`), wip (`wip`, "my uncommitted changes", a
repo dir), the intent ("review the open PRs for PROJ-142", "review my work for PROJ-142") and **free
text context** ("this PR reverts the change in acme/api#290"). Free text is recorded verbatim in
`## Set → User context` so every reviewer sees it. Ask only for what you cannot infer (e.g. a repo for a
bare `#298`).

## Step 2 — Discovery and tracker adapters

Discovery is the **union** of three sources. Known repos = keys of `config.json` ∪ git repos under ROOT
(depth ≤ 2: `ls -d .git */.git */*/.git`, then `git-ro <dir> remote get-url origin`) ∪ repos named by
tracker links or the user.

1. **Tracker.** For each ticket id: pick the adapter whose `id-pattern` matches, read its `SKILL.md`
   (path from the registry) and run its procedures inline: `probe`, `recognize(text)`,
   `linked-prs(id)`, `content(id)` (`_shared/formats/manifest.md` §4). Run `recognize` also on the user
   text and on PR titles/branches/bodies found later (a PR that names a ticket names the set). No
   adapter matches → continue as ticketless and note the reason in `## Notes`. An adapter failure is
   an `access` error record (step 8), not a silent skip.
2. **GitHub search** in each known repo with its mapped account (step 3):
   `gh-ro <repo> pr list --state all --search "<ID> in:title,body" --limit 50 --json number,title,state,isDraft,headRefName,url,author`
   and `gh-ro <repo> pr list --state open --limit 100 --json …` filtered by branch name. Keep only exact
   matches of the id (not inside a longer key: `PROJ-1420`, `XPROJ-142` do not match; filter with
   `jq`).
3. **Local branches** whose name contains the id: `git-ro <dir> for-each-ref refs/heads --format=%(refname:short)`.
   wip targets are added only when the user asked for them (or for "my work/uncommitted changes");
   check `git-ro <dir> status --porcelain`.

Merge on repo + PR number; a local branch equal to a PR's `headRefName` becomes that PR target. Set the
**provenance** of every target: `tracker+search` · `search only ⚠ not linked` ·
`tracker only ⚠ repo not in workspace` · `user` (named by the user) · `local`. Explicit user input
always wins over discovery. Show candidates for confirmation in the plan (step 9); the user may add or
remove targets, change roles, add context and sources.

## Step 3 — Accounts, set name, run folder

Whenever a repo is seen for the first time (also during step 2):

1. Mapped in `config.json` → use it; never overwrite a user-edited mapping.
2. Not mapped → `gh-ro --probe <owner/repo> --all` prints every logged-in account that can read it, the
   first being the default (exit 4 = none). Write the first one into `<data>/config.json` with the
   Write/Edit tools, keeping the exact shape of `_shared` §A and every existing entry. If more than one
   account can read the repo, show the alternatives next to the mapping in the plan ("also works:
   acct-personal"); the user can edit `config.json`.
3. No account → access error record (step 8), repo unavailable until fixed.
4. Own-PR detection: `gh-ro --login <owner/repo>` prints the login of the mapped account only; a PR is
   `own yes` **only** when its author login equals it. The user's other accounts are `own no`.

When discovery is done and targets are provisional:

- **Set name:** the ticket id (`PROJ-142`), else the `<owner>-<repo>-<pr>` slug for a single PR
  (`review-paths.sh slug <owner/repo> pr <N>`), else ask the user for a name. A PR that references a
  ticket makes the ticket the set name.
- `review-paths.sh init-run <set>` → prints `<run>` (creates `reviewers/`, handles same-minute
  suffixes and the git exclude; it never touches `.gitignore`).
- Create `<run>/context.md` from the template (empty sections, `## Errors` last) and
  `<run>/.scratch/gate.md` containing `# Gate state — <set> · <run>` and `phase: preflight` (this also
  creates `.scratch/`). Replay any error you had to hold in memory with `review-error.sh append`.

Slugs: `review-paths.sh slug <owner/repo> pr <N> | branch <b> | wip <b>`.

## Step 4 — Per-target data and diffs

For each target, in this order. Record everything in `context.md` (Targets table, Sources, Threads).

**PR targets**
1. `gh-ro <repo> pr view <N> --json number,title,body,state,isDraft,author,baseRefName,baseRefOid,headRefName,headRefOid,url,reviews,mergeCommit`
   → base sha = `baseRefOid`, head sha = `headRefOid` (stacked PRs use their own base), `state`
   open/merged/closed + draft, author, `own` (step 3.4), PR description (first 500 chars into Sources).
2. Threads (all reviews and threads, including coworkers' and resolved ones). One read-only GraphQL
   query per PR (no mutation text):
   `gh-ro <repo> api graphql -f query='query($owner:String!,$name:String!,$n:Int!,$after:String){repository(owner:$owner,name:$name){pullRequest(number:$n){reviewThreads(first:100,after:$after){pageInfo{hasNextPage endCursor} nodes{id isResolved isOutdated path line comments(first:20){nodes{databaseId author{login} body url}}}}}}}' -F owner=<o> -F name=<r> -F n=<N>`
   (repeat with `-F after=<endCursor>` while `hasNextPage`). Fill the Threads table:
   `thread-id` = node id, `first-comment-id` = first comment `databaseId`, `path:line`, state
   `open|resolved|outdated`, author, body ≤ 300 chars, url. Add the `reviews` bodies of
   other reviewers as a one-line note per review.
3. Diff at the reviewed SHAs, once: `review-diff.sh pr <repo> <base> <head> <run>/.scratch/<slug>.patch [--repo-dir <dir>]`
   (pass `--repo-dir` when a local clone of the repo exists under ROOT; the repo does **not** have to be
   cloned). For a merged PR whose patch comes out empty (the base branch already contains the head),
   retry with base = the first parent of `mergeCommit.oid`
   (`gh-ro <repo> api repos/<repo>/commits/<oid> | jq -r '.parents[0].sha'`) and head = `mergeCommit.oid`;
   record the SHAs actually used and a Notes line.

**Branch targets**: `review-diff.sh branch <repo-dir> <branch> auto <run>/.scratch/<slug>.patch`
(`auto` = merge-base with the remote default branch; unpushed branches work). It prints
`base=<sha40> head=<sha40>`: record both.

**wip targets**: `review-diff.sh wip <repo-dir> <run>/diff-<slug>.patch` — persisted next to
`context.md`, one file per wip target (not reproducible from SHAs). It prints `base=<sha> head=<sha>`.
**Exit 3** = empty wip → the target is `skipped(empty)`: keep its Targets row (`state` `empty`), write
stub reports `skipped(empty)` for its units (step 9), tell the user.

**Numbered diff for every target** (also wip): `review-diff.sh number <raw patch> <run>/.scratch/<slug>.num.patch --slug <slug> --base <base sha> --head <head sha>`.
The `diff` column holds `.scratch/<slug>.patch` or `diff-<slug>.patch`. Reviewers read the numbered diff
and copy line numbers (`_shared/formats/numbered-diff.md`).

**Diff failures.** `review-diff.sh` exit 4 = diff unavailable after every fallback; a non-empty
`<out>.unavailable` = files whose patch GitHub did not return. Either → error record kind `preflight`:
`review-error.sh append <run>/context.md --kind preflight --scope <slug> --what "…" --why "…" --raw "<status> <message>" --fix "you:Re-run preflight after cloning <repo> under the workspace root (local diff fallback)" --fix "you:Continue without the diff / without these files (reviewers list them under Not evaluated)" --next "…"`.
Exit 2 (usage / IO) → `preflight` record with the script's stderr as `--raw`.

## Step 5 — Roles and publish flags

| Situation | role | publish |
|---|---|---|
| open PR | `review` | `enabled` |
| open draft PR | `review` | `warn-draft` |
| merged or closed PR | `context` | `disabled(merged)` / `disabled(closed)` |
| local branch / wip | `review` | `never` |

Per-target reviewers never run on `context` targets; set-scope reviewers use them. The user can mark any
other target `context` at the plan. When every review target is merged/closed, publishing is disabled
by default and the gate offers follow-up destinations.

## Step 6 — Previous final reviews

For every target: `review-paths.sh finals <slug>` (newest first, across all sets and runs). Ignore the
current run. Read the newest (and mention how many exist); record in `## Previous finals`:
`- <slug>: <path> — fp-… · <decision> · <body first line>` per decided item. The consolidator receives
all paths (`previous:`).

## Step 7 — History memory freshness

For each repo of a `review` PR target planned for `history`:
`.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review status --json` and read the row
for `<owner/repo>`. No row, or `enabled: false` → no memory: the `history` unit for that target is
`skipped(no memory for <owner/repo>)` (stub, step 9). Otherwise compare `as_of` with `history_stale_days`
from the defaults (**not** pr-team-review's own threshold). Older → ask the user **once** in the plan
"history memory for <repo> is <n> days old — sync now? (yes/no)". Never force it. On yes run
`.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review sync --repo <owner/repo>`;
on a non-zero exit record a `preflight` error record (`[you]`: run it by hand / continue with the old
memory). Record `## History` as in the template. Sub-agents never prompt.

## Step 8 — Access checks

For every `needs-access` token of every planned reviewer and tracker adapter (registry columns), decide
first whether the set **references** that source, then check it **before** fan-out and record a row in
`## Access` (`source | needed by | result | remediation | decision`). An unreferenced optional source
gets the row `<source> | <reviewer> | not needed (set does not reference it) | - | -`, **no probe and no
error record** (never a `[you]` fix, never "continue without"):

| Token | Probed when | Check |
|---|---|---|
| `gh` | always (a planned reviewer or step 3 needs it) | a mapped account exists for each repo (`gh-ro --probe` succeeded or config mapping reads the repo) |
| `pr-team-review-memory` | always when `history` is planned | step 7 result |
| `jira`, `network` (tracker adapter tokens) | only when step 2.1 recognized at least one ticket id for that adapter (its `id-pattern` matched the user text, a PR title/branch/body, or a given id) | the tracker adapter's `probe` |
| `figma-mcp` and other MCP sources | only when `## Sources` (ticket content, PR descriptions, user context) holds a link to that source, e.g. a Figma URL or PRD link | a harmless read call to that MCP; unauthenticated → fail |

A ticketless set with no Figma/PRD links therefore plans `requirements` (from PR descriptions) with
every optional token `not needed`. A referenced source that fails its probe is an `access` error.

Each failure → `review-error.sh append <run>/context.md --kind access --scope <source> --what "…" --why "…" [--raw "<status> <message>"] --fix "you:<remediation>" --fix "you:Continue without <source> (recorded; the affected report lists it under Not evaluated)" --next 'reply "fix 1" after you fixed access, or "fix 2" to continue without'`.
For a transient failure (timeout, network, 5xx) add `--fix "auto:AF-5: re-probe <source> (transient failure)"`
(catalogue in `_shared/formats/error-record.md` §4); applying it means re-running the probe and
re-validating. Show the record verbatim; **never** continue without a source silently: the user's
choice is written to the `decision` column and `## Notes`.

**Skills candidates.** From `.skill-registry.md` take rows with Status `candidate` (claimed and
`excluded:defaults` skills are not candidates). Per review target, keep those that apply to the diff
(language, framework, file types in `.scratch/<slug>.patch`, the skill's trigger/description); drop the
rest. Result = the per-target skill list shown in the plan. No applicable skill → `skills@<slug>` is
`skipped(no applicable skills)`. Promotion: if the user promotes skill `Y`, add unit
`skill-<Y slugified>@<slug>` (output `reviewers/<slug>/skill-<Y>.md`, skills = `[Y]`) and remove `Y`
from that target's `skills` unit (`_shared/formats/manifest.md` §3).

## Step 9 — Plan, `context.md`, STOP

**Units.** Per registry reviewer with `default: on` (reviewers with `off` are listed as available):

- `scope: target` → one unit `<id>@<slug>` per target with role `review` and a usable diff.
- `scope: set` → one unit `<id>` for the set.
- dedicated agent: the registry `agent` cell `review-<id>` → Plan `agent` = that name, else `review-reviewer`.
- `requires` unmet → **stub** report `skipped(<reason>)`, never launched:

| requires | satisfied when | skipped reason |
|---|---|---|
| `diff` | the target (set: some target) has a non-empty diff | `skipped(empty)` / `skipped(no diff)` |
| `pr-meta` | PR targets exist | `skipped(no PR target)` |
| `ticket\|pr-description` | tracker content, or a non-empty PR description / linked issue | `skipped(no ticket or PR description)` |
| `sdd-change` | an SDD change is found (`openspec/changes/<name>/` matching the set or named by the user; ask when ambiguous) | `skipped(no SDD change)` |
| `memory` | step 7 found memory for the repo | `skipped(no memory for <owner/repo>)` |
| `targets>=2` | review + context targets with diffs ≥ 2 | `skipped(needs at least 2 targets)` |

`integration` is therefore skipped for a single target and `sdd` without an SDD change. Stub report =
`_shared/templates/reviewer-report.md` skeleton with `- Status: skipped(<reason>)`, `## Coverage` naming
the reason and `## Findings` empty, written to the unit's output path (set scope
`<run>/reviewers/<id>.md`, target scope `<run>/reviewers/<slug>/<id>.md`).

**Plan table** `| unit | agent | skills | evidence | output | status |`, one row per unit:
`evidence` is copied verbatim from the `evidence` cell of that reviewer in `.reviewer-registry.md`
(promoted skill units: the `skills` reviewer's); stub and skipped rows get `-`. `status` is `planned`,
or `skipped(<reason>)` for a stub. The consolidator reads `evidence` to compare each finding's Evidence
with what the reviewer declared; it is never a rank.

**Write `context.md`** (Edit section by section, keep `## Errors` untouched): Set (name, ticket,
tracker, verbatim user context) · Targets table (exact header of the template; `own`, `provenance`,
`account`, `publish`, `diff`) · Sources · Threads · Previous finals · History · Access · Plan · Notes.

**STOP.** Present an L0 summary (≤ ~15 lines) and the path of `context.md`:

- targets: slug, type, role, state, own, provenance, publish
- accounts (and other logged-in accounts, step 3.2)
- reviewers per target / set, skills per target, skipped units with reasons
- access results with any open fixes (`review-error.sh open <run>/context.md`) and the history sync question
- notes/assumptions

Ask: approve, or correct (add/remove targets, change roles or the set, add context/sources, enable or
disable reviewers, promote skills, answer fix questions). Apply corrections to `context.md` (re-run the
affected steps 4–8 for new targets) and show only what changed. **Loop until the user approves.** If the
user wants a different set name, start a new run. When approved: set `phase: fan-out` in `gate.md`.

## Fan-out

1. **Planned units only.** Build the unit list from the Plan table (`planned` rows). Waves of at most
   `concurrency_cap` units: launch every unit of a wave in ONE message (several task calls), wait, then
   the next wave. The agent is the Plan row's `agent`.
2. **Launch block** per unit: the `## Review unit` block of `_shared` §D, filled in from the Plan row
   and the registry: `reviewer-skill` = the reviewer's `path`; `diffs` = the target's
   `.scratch/<slug>.num.patch` (set scope: the `.num.patch` of every review and context target, one per
   line); `output` = the Plan row's output under `<run>/`; `skills:` = the `SKILL.md` paths from
   `.skill-registry.md` (skills and promoted units only; a promoted unit uses the `skills`
   reviewer-skill with the one promoted path); `previous-history:` =
   `review-paths.sh history-prev <slug> --exclude <run>` (history only; omit the line when empty).
3. **Check every envelope** (`_shared` §D): Read the first lines of the report at `output`; its
   `- Status:` line must equal the envelope status. Missing file, no status line or a mismatch →
   `failed(no report)`. A report that exists but violates the grammar (no finding headers where
   findings are claimed, wrong header shape) → record kind `template`. Update the unit's Plan row
   (`completed` / `skipped(<reason>)` / `failed(<error>)`) with Edit.
4. **Failures** → one record each:
   `review-error.sh append <run>/context.md --kind reviewer --scope <unit> --what "<unit> failed" --why "<cause>" [--raw "<status> <message>"] --fix "auto:AF-3: re-run <unit> (transient failure)" --next 'reply "fix what you can" or "fix <n>"'`
   — `[auto]` only for transient causes (timeout, network, 5xx, rate limit); anything else gets
   `--fix "you:<remediation>"`. A `failed` unit is never reported as "no findings" and never as
   `skipped` (`_shared` §B).
5. **After the last wave**, if any unit failed: show the records (`review-error.sh open <run>/context.md`)
   and ask: "fix what you can" (re-run the `[auto]` units), re-run by hand, or consolidate anyway. Never
   consolidate over a failed unit without telling the user.

## Consolidate

Launch `review-consolidate` once with the `## Consolidate` block of `_shared` §D: `mode: full`,
`reports: <run>/reviewers/`, `numbered-diffs: <run>/.scratch/`, `output: <run>/proposed-review.md`,
`previous:` = the paths of "Previous finals", one per line, or `none`.

When it returns, **you** re-run both guards before the gate (the consolidator's own pass is not trusted):

1. `review-accounting.sh check <run>` — exit 0 required. Exit 1 = accounting problems, printed as
   `missing:` / `unknown:` / `unsourced:` lines (findings neither cited nor discarded, unknown refs,
   items without sources) and `dropped:` / `downgraded:` lines (the consolidator lost a line-level
   place of a cited finding, or kept it only at file/PR level) →
   `review-error.sh append <run>/context.md --kind accounting --scope proposed-review --what "<n> findings are neither cited nor discarded | <n> finding places were dropped or downgraded" --why "<the tool's lists>" --fix "you:Re-run the consolidation (mode full)" --next …` (use the `--what` that matches the lines printed; both when both appear); show it; do not enter the gate until it passes (offer the re-run).
2. `review-anchor.sh check <run> <run>/proposed-review.md` — exit 0 or 3 are accepted (3 = pending
   `unresolved`/`outside-diff` anchors, handled at the gate). Exit 1 (a recorded anchor disagrees) →
   record kind `anchor` listing the mismatching items with
   `--fix "you:Ask the consolidator to re-anchor items <n,…>"`. Exit 2 → record and stop.

Then set `phase: pass1` in `gate.md` and continue with `.review-workflow/common/skills/workflow/gate/SKILL.md`.

## Re-run one unit (`/review-rerun <unit> [run]`)

1. Resolve the run: the argument, else the newest run (`ls -1dt <data>/reviews/*/*/`, first line; ask if
   ambiguous). Read its `context.md` Plan table; the unit must exist there.
2. Launch the same unit block again (same output path, overwritten) with the same agent. Check the
   envelope as in fan-out; update the Plan row; resolve the matching open error fix:
   `review-error.sh resolve <run>/context.md <n> --note "re-run completed"`.
3. If `proposed-review.md` already exists: tell the user the consolidation is outdated and offer to
   re-consolidate (mode `full`); the gate then shows **only the items that changed** compared to the
   previous proposal (keep the old decisions of unchanged items from `gate.md`).
4. Never re-run a `skipped` stub (its reason is a fact); say so.

## Output discipline

L0 summaries only: counts, statuses, paths. No pasted reports. Errors verbatim. When a step needs the
user, say exactly what you need and why, then stop.

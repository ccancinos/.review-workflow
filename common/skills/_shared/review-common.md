# Review harness — common rules (shared by every agent and procedure skill)

Agents and skills cite a section as "`_shared` §X" and never restate it. Formats and templates sit next
to this file (§G). Examples use placeholders only: `acme/api`, `acme/web`, `PROJ-142`, `@laura`,
`@john`, accounts `acct-work`, `acct-personal`.

## A. Paths and tools

| Thing | Value |
|---|---|
| ROOT | nearest ancestor holding a `.review-workflow/` folder; else the git toplevel; else the current folder |
| Harness | `<ROOT>/.review-workflow/` — its own git repo; nothing inside it reads another harness |
| Data root | `<ROOT>/.reviews/` — never committed |
| Config | `<ROOT>/.reviews/config.json` — only `{"version":1,"repos":{"acme/api":{"account":"acct-work"}}}` |
| Defaults | `<harness>/defaults.conf` (`key=value`) |
| Run folder | `<data>/reviews/<TICKET or set-name>/<run-id>/` |
| Run id | `YYYY-MM-DDTHHMM`; a suffix `-2`, `-3`… when that minute already exists in the set |
| History memory | `<data>/knowledge/history/` |
| Reviewer knowledge | `<data>/knowledge/<reviewer>/` |

```
<run>/
  context.md  proposed-review.md  final-review.md
  diff-<slug>.patch                 one per wip target only (not reproducible from SHAs)
  reviewers/
    <reviewer>.md                   set-scope reports (requirements, sdd, integration)
    <slug>/<reviewer>.md            target-scope reports (history, skills, skill-<name>)
  .scratch/                         transient: <slug>.patch, <slug>.num.patch, payload*.json, gate.md
```

**Slugs** name targets: lowercase, every character outside `[a-z0-9]` becomes `-`, runs collapsed, ends
trimmed — `acme-api-298` (PR), `acme-web-branch-feat-x` (branch), `acme-web-wip-main` (working tree). A
set is named by its ticket id (`PROJ-142`), else by the `<owner>-<repo>-<pr>` slug, else by a name the
user gives.

**Invocation.** Call harness scripts only as `.review-workflow/bin/<name> …`: workspace-relative, no
leading `./`, no absolute path, run from ROOT. The history CLI is
`.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review`, called the same way.
Permission rules allow exactly these strings; any other spelling is denied.

**Wrappers only.** Every git read goes through `.review-workflow/bin/git-ro <repo-dir> <subcommand> …`.
Every GitHub read goes through `.review-workflow/bin/gh-ro <owner/repo> <gh args…>` (reads only: `pr
view|diff|list`, `issue view|list`, `search`, `repo view`, `api` GET, GraphQL queries without mutations).
`.review-workflow/bin/gh-publish` is the only writer to GitHub. Never write these forms: a bare `gh` or
`git`, `git -C`, `GH_TOKEN=…`, `gh auth …`, `bash -c`, `sh -c`, `node -e`, `python -c`, `env …`, `eval`.
A refusal (exit 2) means the call is not allowed: do not look for another way around it.

## B. Statuses, severities, decisions

- **Report status** (the `- Status:` line and the envelope): `completed` · `skipped(<reason>)` ·
  `failed(<error>)`. `skipped` is never `failed`, and `failed` is never presented as "no findings". A
  unit whose inputs are unmet gets a stub report `skipped(<reason>)` written by preflight.
- **Severity**: `Blocking > Major > Minor > Nit`. `Question` is outside the scale (a question to the
  author).
- **Basis** of a finding, each with a strength `strong|moderate|weak`: `skill `x` "<rule>"` · `ticket
  AC-n` · `spec R3` · `history` · `contract` · `judgment`. A `judgment` finding starts at lower
  confidence and gets stricter scrutiny.
- **Confidence** of an item (consolidator): `low|medium|high`, separate from severity. `disputed:
  <lowest> … <highest>` only when the contributing severities are two or more levels apart.
- **Decision per PR**: `COMMENT` (summary optional) · `APPROVE` · `REQUEST_CHANGES` (non-empty visible
  summary) · `SKIP` (post nothing). On the user's own PR (author equals the login of the account mapped
  to that repo) only `COMMENT` and `SKIP` exist.
- **Suggested decision**: any Blocking item → Request changes; items but no Blocking → Comment; no items
  → Approve; own PR → Comment or don't post.

## C. Absolute rules

1. Reviewers never write to GitHub. Only `review-publish`, through `gh-publish`, writes — after a
   confirmed `final-review.md`, an unchanged payload hash and an explicit user "yes".
2. Never commit, push or `add`, and never edit the user's `.gitignore`. The user commits.
3. Placeholders only in every artifact, example and fixture: no real repository, person, ticket or
   account names.
4. No dependency on another harness: never read, source or run files of one.
5. Files are state. Agents exchange paths, not content. Findings live only in `reviewers/`, target data
   only in `context.md`, "What this PR does" only in `proposed-review.md`.
6. Never silently change where a comment goes: a line comment is never turned into a file or PR
   comment by the harness (`formats/location.md`).
7. **Published text never contains internal references**: reviewer finding ids, item numbers,
   fingerprints, source references or decision/design ids. The only hidden content allowed is the
   duplicate marker. `gh-publish` refuses text that does.
8. Runtime files cite no traceability ids and no design documents.

## D. Launch blocks and envelope

Agents exchange paths. The orchestrator sends one block per launch.

**Review unit** (to `review-reviewer`, or the dedicated `review-<id>`):

```
## Review unit
unit: skills@acme-api-298            # <reviewer>@<slug> | <reviewer> (set scope)
reviewer-skill: .review-workflow/common/skills/reviewers/skills/SKILL.md
runtime-skill: .review-workflow/common/skills/workflow/reviewer-runtime/SKILL.md
template: .review-workflow/common/skills/_shared/templates/reviewer-report.md
context: <run>/context.md
diffs: <run>/.scratch/acme-api-298.num.patch   # numbered; set scope: every review and context target
output: <run>/reviewers/acme-api-298/skills.md
gh: .review-workflow/bin/gh-ro
git: .review-workflow/bin/git-ro
skills: <SKILL.md paths>             # skills unit only
previous-history: <path>             # history only, from review-paths.sh history-prev
```

**Consolidate** (to `review-consolidate`):

```
## Consolidate
run: <run>
skill: .review-workflow/common/skills/workflow/consolidate/SKILL.md
context: <run>/context.md
reports: <run>/reviewers/                    # every report of the run
numbered-diffs: <run>/.scratch/              # <slug>.num.patch (+ <slug>.patch for anchor checks)
previous: <path of the previous final-review.md, one per line> | none
output: <run>/proposed-review.md
mode: full | reanchor
items: <display numbers, comma list>         # reanchor mode only: the items to rewrite
```

**Publish** (to `review-publish`):

```
## Publish
run: <run>
skill: .review-workflow/common/skills/workflow/publish/SKILL.md
mode: preview | post
against: <run>/.scratch/payload.<sha7>.json | none   # preview only: the previously shown payload
sha: <sha256 hex of the payload>                     # post only: the hash the user confirmed
flags: --allow-draft --allow-closed --allow-moved    # post only: just the ones the user chose; usually empty
```

**Return envelope** (every launch): `unit` (or `mode` for consolidate and publish), `status`
(`completed|skipped(<reason>)|failed(<error>)`), `output` (a path), counts (findings by severity; items;
accounting; posted and failed elements) and `notes`. The orchestrator checks that a report's
`- Status:` line equals the envelope status; a missing or mismatched report is `failed(no report)` and
gets an error record of kind `reviewer`.

## E. Errors

Every harness error uses one format — What · Why · Posted · Fix · Next (`formats/error-record.md`) —
and is written only through `.review-workflow/bin/review-error.sh`, never by hand. Kinds: `publish`,
`preflight`, `access`, `reviewer`, `template`, `accounting`, `anchor`. Records of kind `publish` go to
`final-review.md`; every other kind goes to `context.md`, under `## Errors`.

Show a record to the user verbatim. Fixes are tagged `[auto]` (mechanical, one correct answer) or
`[you]` (needs the user's judgment, never applied automatically). The user answers "fix what you can"
(every open `[auto]` fix), "fix 1,3" (exactly those), or answers the `[you]` items. Fix numbers and
`E<n>` numbers are never reused within a file.

## F. Ids and names

| Name | Form | Example |
|---|---|---|
| Reviewer id | `^[a-z][a-z0-9-]*$`, equals its folder name | `history`, `skills`, `requirements`, `sdd`, `integration` |
| Finding prefix | one capital letter, unique per reviewer | `H` history · `S` skills · `R` requirements · `D` sdd · `I` integration |
| Finding id | prefix + number, local to one report | `S1`, `H3` |
| Unit | target scope `<reviewer>@<slug>`; set scope `<reviewer>`; promoted skill `skill-<name>@<slug>` | `skills@acme-api-298`, `integration`, `skill-react-19@acme-web-87` |
| Source reference | `<unit>:<finding-id>` | `skills@acme-api-298:S1` |
| Display number | `1..N` across the whole `proposed-review.md` of a run | `#### 3 · finding · …` |
| Fingerprint | `fp-` + 8 hex; content identity of a finding or item across runs, computed by `review-accounting.sh fp "<key>"`, never by the model (`formats/location.md`) | `fp-1a2b3c4d` |
| Fix and error ids | `E<n>` error record, `<n>` fix number | `E2`, fix `4` |
| Marker | `<!-- rw:<run-id>:<what> -->`, hidden at the end of every posted body | `<!-- rw:2026-12-08T1030:item-3:1 -->` |

## G. Formats index

| Topic | File |
|---|---|
| Reviewer manifest, registries, skill claiming, tracker adapters | `_shared/formats/manifest.md` |
| Locations, quotes, anchors, fingerprints | `_shared/formats/location.md` |
| Numbered diff | `_shared/formats/numbered-diff.md` |
| Error records, fix list, auto-fix catalogue | `_shared/formats/error-record.md` |
| Publish payload, markers, guards, results | `_shared/formats/publish-payload.md` |
| `context.md` | `_shared/templates/context.md` |
| Reviewer report | `_shared/templates/reviewer-report.md` |
| `proposed-review.md` | `_shared/templates/proposed-review.md` |
| `final-review.md` | `_shared/templates/final-review.md` |

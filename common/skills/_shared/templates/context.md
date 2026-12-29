# Template — context.md (`<run>/context.md`)

The shared input of every reviewer and the ONLY place target data lives: target SHAs, descriptions and
threads appear nowhere else. Written by preflight, corrected at the plan gate, extended with error
records. Sections, in this order, with these exact headings:

## Skeleton

````markdown
# Context — <set name> · run <run-id>
## Set
- Name: <TICKET | set-name>
- Ticket: <PROJ-142 | none> · Tracker: <jira | github-issues | none>
- User context: <verbatim free text from the user, or none>
## Targets
| slug | type | repo | ref | base sha | head sha | role | state | author | own | provenance | account | publish | diff |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| acme-web-87 | pr | acme/web | #87 | <sha40> | <sha40> | review | open (draft) | @john | no | tracker+search | acct-work | warn-draft | .scratch/acme-web-87.patch |
| acme-api-298 | pr | acme/api | #298 | <sha40> | <sha40> | context | merged | @laura | no | search only ⚠ not linked | acct-work | disabled(merged) | .scratch/acme-api-298.patch |
| acme-web-wip-main | wip | acme/web | main | <sha40> | <sha40> | review | local | - | - | local | acct-work | never | diff-acme-web-wip-main.patch |
## Sources
- Tracker content (PROJ-142): Summary … · AC-1 … · AC-2 … · Links … · Comments …
- PR descriptions: <slug>: <text or first 500 chars>
- SDD change: <path | none> · Figma/other links: <urls | none>
## Threads
### acme-web-87
| thread-id | first-comment-id | path:line | state | author | body (≤300 chars) | url |
| --- | --- | --- | --- | --- | --- | --- |
| PRRT_… | 123456 | src/x.ts:58 | open | @laura | <text> | <url> |
## Previous finals
- <slug>: <path to previous final-review.md> — `fp-… · <decision> · <body first line>`
## History
- Memory: <repo>: as of <date> · stale threshold <history_stale_days> days · sync: asked → declined | synced | not needed
## Access
| source | needed by | result | remediation | decision |
| --- | --- | --- | --- | --- |
| jira | requirements | ok | - | - |
## Plan
| unit | agent | skills | evidence | output | status |
| --- | --- | --- | --- | --- | --- |
| history@acme-web-87 | review-reviewer | - | what this team has enforced in past reviews | reviewers/acme-web-87/history.md | planned |
| skills@acme-web-87 | review-reviewer | react-19, typescript | the rules of the selected skills | reviewers/acme-web-87/skills.md | planned |
| sdd | - | - | - | reviewers/sdd.md | skipped(no SDD change) |
## Notes
- <corrections from the user at the plan gate, decisions to continue without a source, …>
## Errors
````

## Rules

- `slug`: the slug forms of `_shared` §A (`acme-web-87`, `acme-web-branch-feat-x`, `acme-web-wip-main`).
- `type`: `pr` · `branch` · `wip`. `role`: `review` · `context`. `head sha` is the full 40-hex SHA
  reviewed (local targets: the HEAD at preflight). Line numbers of the numbered diff correspond to it.
- `own`: `yes` only when the PR author equals the login of the gh account mapped to that repo
  (`gh-ro --login <repo>`); the user's other accounts count as `no`.
- `publish`: `enabled` · `disabled(<reason>)` (merged or closed) · `warn-draft` · `never` (local targets).
- `diff`: `.scratch/<slug>.patch` (transient, raw) or `diff-<slug>.patch` (wip, persisted). The numbered
  view is `.scratch/<slug>.num.patch`.
- `Plan.evidence`: copied by preflight from the `evidence` cell of the reviewer in `.reviewer-registry.md`
  (the manifest key of the same name); `-` for a stub or skipped row. It tells the consolidator what
  kind of evidence the reviewer declared; it is never a rank.
- `Plan.status`: `planned` → `completed` · `skipped(<reason>)` · `failed(<error>)`. Every unit has a row
  and a report (stubs for skipped units).
- `## Errors` holds non-publish error records (kinds `access`, `preflight`, `reviewer`, `template`,
  `accounting`, `anchor`), written ONLY by `review-error.sh` (`formats/error-record.md`).

## Machine-parsed grammar

| Element | Rule |
|---|---|
| Targets table | the header row above, exactly; `review-anchor.sh check` reads `slug`, `repo`, `head sha` and `diff`; `review-diff.sh` and `review-paths.sh` do not parse it |
| Plan table | `\| unit \| agent \| skills \| evidence \| output \| status \|` |
| Error records | the `## Errors` section; record grammar in `formats/error-record.md` |

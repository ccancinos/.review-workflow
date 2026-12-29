# review-workflow

A standalone, tool-neutral harness for **multi-reviewer pull-request reviews** in OpenCode and Claude Code.
You give it PRs, a ticket, a local branch or uncommitted work. Independent reviewers read the code, one
consolidator turns their reports into a single curated review, **you decide** every item and each PR's
review decision, and only then a guarded publisher posts to GitHub.

Nothing is posted without your explicit yes, and nothing is ever committed for you.

## Flow

```mermaid
flowchart LR
  U([You: /review-start]) --> P[Preflight<br/>targets, context, plan]
  P -->|you approve the plan| R[Reviewers<br/>history · skills · requirements · sdd · integration]
  R --> C[Consolidate<br/>one curated review]
  C --> G[Gate<br/>you decide every item]
  G -->|explicit yes| X[Publish<br/>preview, then post]
  X --> GH[(GitHub)]
```

| Step | Who | Writes |
|---|---|---|
| Preflight (inline) | `review-orchestrator` | `.reviews/reviews/<set>/<run>/context.md` |
| Reviewers (parallel) | `review-reviewer` (one unit each) | `<run>/reviewers/**.md` |
| Consolidate | `review-consolidate` | `<run>/proposed-review.md` |
| Gate (inline) | `review-orchestrator` + you | `<run>/final-review.md` |
| Publish | `review-publish` (the only GitHub writer) | results appended to `final-review.md` |

Commands: `/review-start`, `/review-rerun`, `/review-status`.

## Install

```bash
.review-workflow/bin/link.sh                # wires agents, commands and the pr-team-review skill (OpenCode + Claude)
.review-workflow/bin/reviewer-registry.sh   # validates reviewer manifests
.review-workflow/bin/skill-registry.sh      # lists the workspace skills the `skills` reviewer can apply
```

Then set each OpenCode agent's `model:` line by hand ([docs/reference/models.md](docs/reference/models.md)).
Needs macOS defaults only (`/bin/bash` 3.2, `awk`, `git`, `jq`) plus `gh`; `jq` ships with macOS 15 and later.

Details, the migration order and the manual end-to-end checklist: [docs/guides/install.md](docs/guides/install.md)
and [docs/guides/workflow.md](docs/guides/workflow.md).

## Layout

```
.review-workflow/                 its own git repo (you commit it)
├── opencode/agents/  claude/agents/   review-orchestrator · -reviewer · -consolidate · -publish
├── common/commands/                   /review-start /review-rerun /review-status
├── common/skills/
│   ├── _shared/       review-common.md (rules A–G), formats/* (5), templates/* (4)   (single source)
│   ├── workflow/      preflight · gate · consolidate · publish · reviewer-runtime
│   ├── reviewers/     history · skills · requirements · sdd · integration   (one folder each)
│   ├── trackers/      jira · github-issues
│   └── extensions/    pr-team-review   (review-history memory; linked as a skill)
├── bin/               gh-ro · git-ro · gh-publish · review-*.sh · link/unlink/registries; lib/ awk/ jq/
├── docs/              guides/ and reference/
└── tests/             run-all.sh, test-*.sh (incl. hygiene, permissions), check-wiring.sh, stubs/
```

Run data lives outside the harness, in `<ROOT>/.reviews/` (reviews, history memory, `config.json`).

## Safety in one paragraph

Reviewers read GitHub only through `gh-ro` and git only through `git-ro`; both refuse anything that writes.
`gh-publish` is the single writer: it builds the payload from your confirmed `final-review.md`, refuses
internal references in published text, checks the live PR state (open, head unmoved), anchors and your
own-PR rule, posts one atomic review per PR, and never posts twice after a timeout. What
the permission model does and does not guarantee (including the accepted v1 risk) is in
[docs/reference/permissions.md](docs/reference/permissions.md).

## Rules for this repo

- **Never commit for the user.** The harness repo and `.reviews/` stay uncommitted until you commit.
- **Privacy.** `.reviews/` is never committed (excluded through `.git/info/exclude`, `.gitignore` is not
  touched). Every example in this repo uses placeholders (`acme/api`, `acme/web`, `PROJ-142`, `@laura`,
  `@john`). Do not write real repository, person, ticket or account names into any file here.
- **Standalone.** Nothing in this repo sources, runs or reads another harness. It coexists with others
  and never overwrites a link it does not own.

## Tests

```bash
/bin/bash .review-workflow/tests/run-all.sh        # all tests, system-only PATH (+ the history CLI's own checks)
/bin/bash .review-workflow/tests/check-wiring.sh   # paths, manifests, evidence column, signatures, cross-package calls
```

Reference: [permissions](docs/reference/permissions.md) · [models](docs/reference/models.md) ·
[reviewers](docs/reference/reviewers.md) · [formats](docs/reference/formats.md).

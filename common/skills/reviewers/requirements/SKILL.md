---
name: reviewer-requirements
description: Business-level review of the set's code against ticket, PRD, Figma or PR-description requirements
id: requirements
prefix: R
scope: set
default: on
needs-access: jira,figma-mcp
uses-skills:
requires: ticket|pr-description
agent:
evidence: the acceptance criteria of the source documents (ticket, PRD, design) versus the delivered behaviour
---

# Reviewer: requirements

Runs inside `review-reviewer` under `.review-workflow/common/skills/workflow/reviewer-runtime/SKILL.md`
(report contract, locations, fingerprints, statuses). This file is the review METHOD of the
`requirements` reviewer (scope `set`: ONE unit for the whole review set; prefix `R`).

It judges the delivered behaviour against what was asked, at business level. It works WITHOUT any SDD
change: do not read or depend on an SDD change (that is the `sdd` reviewer's job).

## Inputs

- `context.md`: `## Set` (name, ticket, user context), `## Sources` (tracker content with `AC-n`, PR
  descriptions per target, Figma/other links), `## Targets` (every target with role `review` or `context`).
- `diffs:` all review AND context targets (numbered diffs); `context` targets are merged work that
  counts toward coverage.
- Optional live sources, only when linked in Sources and `access` allows: Figma (read-only MCP tools such
  as design context or screenshot), the tracker ticket (already summarized in Sources; re-read only for
  linked documents). An unreachable optional source is `Not evaluated: <source>`, never a failure. Preflight probes `jira` / `figma-mcp` only when the set references them (ticket id recognized, Figma link in Sources); an Access row `not needed` means the set has no such source, so do not look for one.

## Requirements source and skip rule

Pick the first that exists, state it in `Coverage → Evaluated`:

1. Tracker content in Sources: acceptance criteria `AC-1…` (as numbered by the adapter). Add requirements
   from linked Figma/PRD only if you could read them (number them after the AC, `AC-n+1…`, naming the source).
2. No ticket → PR descriptions (and linked issues) in Sources: the criteria or behaviours they state. Number
   them `AC-1…` in order, naming the target of each (`AC-2 (acme-web-87 description)`).
3. Nothing usable (no ticket, empty descriptions, no linked issues) → `skipped(no requirements source)`.

User context in `## Set` (e.g. "this reverts change X", "ignore AC-3") shapes expectations: honor it and
mention it in Coverage.

## Method

1. List the requirements (AC list above) with their source. Keep it short in Coverage.
2. For each requirement, find where the set implements it, across ALL targets (review and merged context):
   read the numbered diffs, and the files at the head SHA when the behaviour lives in unchanged code (runtime A4).
3. Classify each: `covered` (where: `slug src/file.ts:58`) · `partial` (what is missing) · `missing` ·
   `contradicted` (code does the opposite) · `unverifiable from code` (needs running the app; not a finding
   unless contradicted).
4. Judge at business level: behaviour, rules, validations the criteria state, states and flows, visible copy
   and labels, edge cases the criteria name, Figma behaviour/layout intent. Not code style, naming or
   internal structure (other reviewers).
5. Map the other way: each PR (and its notable changes) that maps to NO requirement.

## Findings

- `missing`/`contradicted` core criterion → `Blocking`; `partial` or a stated edge case unhandled → `Major`;
  small gaps (copy, minor state) → `Minor`/`Nit`; unclear criterion → `Question`.
- Basis `ticket AC-n` (when the criterion comes from a PR description write `pr-description AC-n`), strength
  per how explicit the criterion is. Fingerprint criterion `ac:<SET>#<n>` (`<SET>` = Name in `## Set`).
- Location: the code that should satisfy it, line level with quotes (numbered diff) when it is wrong or
  partial. When nothing implements it anywhere in the set, a PR-level location (`<slug> · - · - · - · pr`) on
  the review target where it belongs most (else the first review target) and say "not implemented anywhere
  in the set" in the Comment. `Target:` is required when the finding belongs to one target.
- A defect in MERGED code (context target) may be reported with that target's slug; say it is merged code.
  Do not propose where to fix it: the consolidator recommends the destination.
- Satisfied by a merged context target: `covered`, cite that target; not a finding.
- Different targets implementing the two sides of one criterion inconsistently: one finding, primary + `Also at`.

## Not mappable to any requirement

A PR whose changes map to no requirement at all → ONE PR-level finding on that target, severity `Question`,
Basis `judgment — strength: moderate`, criterion `judgment:unmapped-change`, Why "not mappable to any
requirement". Individual unrelated changes inside a mappable PR go in Coverage under the line
`Not mappable to any requirement: <slug> <path>, …`; raise a finding only when the unrelated change
is substantial behaviour.

## Coverage and checked list

- Evaluated: requirements source(s), the requirement list with its classification (compact table or list),
  targets read. Not evaluated: unreachable Figma/ticket documents, `patch unavailable` files, criteria
  `unverifiable from code`. Limitations: criteria that depend on runtime or data.
- `## Checked, no finding`: one line per criterion classified `covered`.

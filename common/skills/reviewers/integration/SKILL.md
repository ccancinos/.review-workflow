---
name: reviewer-integration
description: Cross-PR contract review (producer versus consumer) across the targets of a review set
id: integration
prefix: I
scope: set
default: on
needs-access: gh
uses-skills:
requires: diff,targets>=2
agent:
evidence: producer and consumer code at the reviewed SHAs across the targets of the set
---

# Reviewer: integration

Runs inside `review-reviewer` under `.review-workflow/common/skills/workflow/reviewer-runtime/SKILL.md`
(report contract, locations, fingerprints, statuses). This file is the review METHOD of the
`integration` reviewer (scope `set`: ONE unit for the whole review set; prefix `I`).

It checks that the targets of the set agree where they meet: what one side produces and what the other
side consumes. It does not review general code quality (other reviewers).

## Inputs and skip rule

- `context.md` → `## Targets` (slug, repo, head SHA, role). Merged context targets COUNT: they are often
  the producer.
- `diffs:` numbered diffs of ALL review and context targets (one or more paths).
- Fewer than 2 targets in the set → `skipped(set has one target)`.
- Read the other side from the repository at the target's head SHA (runtime A4) when it is not in a diff.
  Pin every reference to the head SHA of the target the code belongs to. Code of a repository that is NOT a
  target of the set cannot be pinned: do not cite it as evidence; list it under Limitations.

## Contract classes

| Class | Look for |
|---|---|
| API | routes/methods, path and query params, request/response fields, types, nullability, status codes, auth/headers, pagination |
| Shared types / enums | type or schema shared across repos, enum values added/removed/renamed, serialization names |
| Events / messages | topic or queue names, payload fields and types, versioning, ordering |
| Config / feature flags | flag or env names, defaults, which side reads/sets them, rollout order |
| DB migrations | columns/tables added, renamed, dropped, nullability/defaults, vs the code reading and writing them; deploy-order hazards |

## Method

1. From each diff, collect the contracts it changes or relies on: what a target PRODUCES (defines/serves/emits/
   migrates) and what it CONSUMES (calls/reads/handles).
2. For each contract touched on one side, find the other side: in another target's diff first, then in that
   target's repository at its head SHA (`gh-ro … api repos/<o>/<r>/contents/<path>?ref=<sha>` or `git-ro … show`,
   `gh-ro … search code` to locate usages).
3. Compare: missing or extra parameter, renamed field, type/format mismatch, enum value one side does not
   know, optional vs required, nullable vs not, event payload drift, flag name/default disagreement, migration
   that breaks the other side or must be deployed in a particular order.
4. Example: merged `acme/api#298` expects param `desc`; open `acme/web#87` does not send it → one finding.

## Findings

- Evidence is ALWAYS both sides: producer and consumer as `repo@sha7:file:line` (two of the three allowed refs;
  the third may be a doc or link). Example: `acme/api@1a2b3c4:src/orders.ts:58`, `acme/web@5d6e7f8:src/cart.ts:22`.
- Basis `contract` (`strong` when both sides are read and visibly disagree, `moderate` when one side is
  inferred). Fingerprint criterion `contract:<identifier>` (route, field, event, enum, flag or migration
  name slug); repo/path of the key are those of the PRIMARY location.
- Location: the primary at the side that is WRONG or must change when the evidence shows it, else the consumer
  side; `Target: <slug>`. The other side goes in `- Also at:` (other file or other target), each place with its
  own quotes (copied from the numbered diff; from the file at the head SHA, stated as outside the diff, when it
  is unchanged code, runtime B3).
- One finding per broken contract, even when several places are affected. Same cause across several PRs: one
  finding with several `Also at` places; the consolidator decides whether it becomes a `systemic` item.
- Findings in merged context targets are allowed (say they are merged code); the consolidator picks the destination.
- Fix (≤ 2 bullets): name the side and the change, e.g. `Consumer acme/web: send desc; Producer acme/api: make it optional`.
  Do not pick a winner without evidence.
- Severity: breaks at runtime or on deploy → `Blocking`/`Major`; works but fragile or unversioned → `Minor`;
  unclear which side is intended → `Question`.

## Coverage and checked list

- Evaluated: contract classes examined and targets/paths read. Not evaluated: repositories outside the set,
  consumers not found, `patch unavailable` files, runtime-only contracts.
- `## Checked, no finding`: contracts verified consistent (producer ↔ consumer, one line each).

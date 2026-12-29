---
name: reviewer-sdd
description: Reviews code against the SDD change (spec, design, tasks) and the SDD decisions against the source documents
id: sdd
prefix: D
scope: set
default: on
needs-access:
uses-skills:
requires: sdd-change
agent:
evidence: the SDD change artifacts (spec, design, tasks, recorded decisions) versus the code and the source documents
---

# Reviewer: sdd

Runs inside `review-reviewer` under `.review-workflow/common/skills/workflow/reviewer-runtime/SKILL.md`
(report contract, locations, fingerprints, statuses). This file is the review METHOD of the `sdd`
reviewer (scope `set`: ONE unit for the whole review set; prefix `D`).

It checks two things: (a) the code against the SDD change, and (b) the SDD change against the source
documents. It is read-only: never edit an SDD file.

## Inputs and skip rule

- `context.md` → `## Sources` → `SDD change: <path | none>`; the path is workspace-relative (a change folder
  such as `openspec/changes/<name>/`). Also read `## Set`, `## Targets`, tracker content/PR descriptions in Sources.
- `diffs:` numbered diffs of all review and context targets.
- Read the change folder with the Read/Grep/Glob tools: `proposal.md`, `spec.md` or `specs/**`, `design.md`,
  `tasks.md`, and any decisions/notes files in it. Never read archived changes or other changes.
- `none`, a missing folder, or a folder with no spec/design/tasks → `skipped(no SDD change)`. Not an error.

## Scope = the ticket

The source documents (ticket acceptance criteria, PRD, Figma, PR descriptions) define the scope. A spec or
design requirement that cannot be traced to them is **out of scope, not missing**: list it in Coverage as
`Out of scope (not traced to the ticket): <req>`; never report it as unimplemented. With no ticket, the
scope is the PR descriptions; with neither, the SDD proposal's stated intent (say so under Limitations).

## Method A — code vs spec/design/tasks

1. List the spec requirements/scenarios and design decisions in scope (id or short name, e.g. `R3`).
2. Check each against the code in the diffs (read unchanged code at the head SHA when needed, runtime A4):
   - **unimplemented**: an in-scope requirement or scenario with no implementation in any target;
   - **deviation**: code contradicts a requirement or a design decision (different behaviour, structure,
     contract, data model);
   - **false completion**: a task marked `[x]` with no corresponding code, or code for a task still `[ ]`
     (report the latter only when it indicates scope drift; otherwise note it in Coverage);
   - **untraced code**: substantial behaviour in the diff that no spec/design/task mentions (a
     `Question` unless it contradicts something).
3. Findings go on the code (line level with quotes) when the code is wrong; PR-level on the most related
   review target when something is missing. Basis `spec R3` (or `spec "<requirement name>"` when it has no
   id); criterion `spec:<req-slug>`.

## Method B — SDD decisions vs source documents

The source documents are the truth unless a recorded decision overrides them. Compare every SDD statement
that differs from them (ticket AC, PRD, Figma, PR descriptions). Report **every override**, one finding each:

- **Override with rationale**: state what the source says, what the SDD says, and the rationale + provenance
  (design note, decision id, call transcript: `path:line`, repo-relative). Write the Why as
  `override — rationale: <…> · provenance: <path:line>`. The consolidator resolves it but warns (e.g. the ticket
  was not updated). Typical severity `Minor` (or higher when the override changes the delivered behaviour
  materially).
- **Override without rationale**: nothing recorded explains the difference. Write the Why as
  `unexplained override — no recorded rationale`. The consolidator turns it into a conflict for the user.
  Typical severity `Major`; `Question` when it may only be loose wording.
- Never decide the winner yourself and never treat an SDD statement as superseding the source documents
  without a recorded rationale.

Location: PR-level on the most related review target (`<slug> · - · - · - · pr`), with the SDD file as an
Evidence ref (`openspec/changes/<name>/design.md:42`). Basis `spec R3`; fingerprint criterion `spec:<req-slug>`.

## Findings

- Same severity scale and shape as every report (runtime B2). A finding states which side is wrong only when
  the evidence shows it; otherwise it states the divergence and asks.
- Merged context targets count as delivered code: an in-scope requirement met by a merged target is
  implemented (cite it).
- Do not duplicate the `requirements` reviewer: it judges code against the source documents; you judge code
  against the SDD change and the SDD change against the source documents.

## Coverage and checked list

- Evaluated: the SDD change read (files), requirements and decisions checked, in-scope vs out-of-scope split.
  Not evaluated: unreadable SDD files, `patch unavailable` files, scope that could not be traced.
- `## Checked, no finding`: requirements/decisions confirmed implemented and consistent with the sources.

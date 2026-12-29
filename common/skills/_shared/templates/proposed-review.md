# Template — proposed-review.md (`<run>/proposed-review.md`)

Written by `review-consolidate`. One entry per **item** (`finding`, `systemic`, `conflict`); target data
is NOT repeated (one-line header only, details in `context.md`); finding bodies live in `reviewers/` and
are cited through Sources. "What this PR does" (3 lines) lives only here.

## Skeleton

````markdown
# Proposed review — PROJ-142 · run 2026-12-08T1030
Targets: acme-api-298 (review) · acme-web-87 (review, draft) · acme-api-290 (context) — see context.md
Reviewers: history ✓ · skills ✓ · requirements ✓ · sdd skipped(no SDD change) · integration ✓
Summary: 9 items (1 B · 4 M · 2 m · 1 n · 1 Q) · 6 discarded · previous: 2 fixed, 1 carried
Anchors: 11 valid · 1 corrected · 1 unresolved · 1 outside-diff  — review-anchor.sh
Previous items: fixed in code — fp-… <one line> · fp-… <one line>   (optional; only previous items with no current finding)
Suggested decisions: acme-web-87 → Request changes (1 Blocking) · acme-api-298 → Comment (own PR)
## Reviewer status
- ⚠ FAILED integration — failed(timeout) · re-run: /review-rerun integration · NOT "no findings"
- skipped sdd — skipped(no SDD change)
## Set — PROJ-142
#### 1 · systemic · Major · confidence: high
- fp: fp-… · Root cause: … · Covers: 3, 5 · Recommendation: rewrite|strategy|widen|narrow scope
- Posting: per-PR comments cross-referencing acme-api-298 · acme-web-87
- Sources: skills@acme-web-87:S2, integration:I1
#### 2 · conflict · disputed: Nit … Major
- fp: fp-…
- Positions: sdd:D2 ↔ requirements:R1 · Resolution: unresolved | resolved-deviation ⚠ <warning>
- Sources: sdd:D2, requirements:R1
## Target — acme-web-87 (review)
What this PR does: <3 lines>
#### 3 · finding · Major · confidence: medium
- fp: fp-… (also: fp-…)
- Location: acme-web-87 · src/x.ts · RIGHT · 58-60 · line
  - Quote: …
  - Fix: …
  - Anchor: corrected 58 → 61
- Also at: acme-web-87 · src/y.ts · RIGHT · 12 · line
  - Quote: …
  - Fix: …
  - Anchor: unresolved (candidates: 12, 40)
- Posting: per-place (suggested: fixes differ) | single
- Thread: new | covered by @laura — no action <url> | add to thread <url> — delta: … | reply to author <url>
- Previous: new | carried over (run …, #4) | author explained: sufficient/insufficient | author disagreed | fixed
- Destination: (merged code only) fix in acme-web-87 | follow-up PR|ticket — draft: …
- Comment: ```issue: …```
- Why: …
- Sources: history@acme-web-87:H3, skills@acme-web-87:S1
## Hidden — previously discarded by user
- <unit>:<id> — previously discarded by user in run <run> · <fp>
## Discarded
- skills@acme-api-298:S4 — not introduced by this PR (present at base) · restore: restore skills@acme-api-298:S4
## Accounting
Accounting: 15/15 findings cited or discarded · 0 unknown · review-accounting.sh
````

## Rules

- Display numbers `1..N` run across ALL sections; Sources cite reviewer-local ids (`<unit>:<id>`);
  identity across runs is the fingerprint (`formats/location.md` §7).
- Every reviewer finding appears as a source of some item or in `## Discarded` with a reason. Nothing is
  silently dropped, nothing invented. `review-accounting.sh check` must exit 0. It also fails
  (`dropped:` / `downgraded:`) when an item no longer carries a line-level place of a source it cites,
  or keeps it only at file or PR level.
- Priority is the consolidator's judgment; `disputed: <low> … <high>` only when contributing severities
  are two or more levels apart; `confidence: low|medium|high` is separate from severity. Originals stay
  in the reviewer reports. No reviewer ranking.
- `Posting:` is a suggestion (`single` = one comment at the primary listing every place; the default when
  fixes are equal; `per-place` = one comment per place; the default when fixes differ). Identical
  per-location fixes are written once: `- Fix (applies to all N places): …` under the primary location.
- `Thread:` and `Previous:` record how the item relates to existing threads and to the previous run
  (covered, add a delta, reply; fixed, explained, disagreed, carried over, previously discarded →
  `## Hidden`). `Destination:` only for problems in merged code.
- Quotes for `history` locations are derived from the numbered diff, never invented
  (`formats/location.md` §5).
- `Anchors:` counts come from `review-anchor.sh`; the `Anchor:` states are the resolver's, never guessed.
- A `failed` reviewer is shown prominently under `## Reviewer status` with a re-run offer; `skipped`
  reviewers are listed with their reason.
- Suggested PR decision per review target: any Blocking → Request changes; items but no Blocking →
  Comment; no items → Approve; own PR → Comment or don't post.

## Machine-parsed grammar

| Element | Regex / rule |
|---|---|
| Item header | `^#### ([0-9]+) · (finding\|systemic\|conflict)( · .*)?$` — group 1 is the display number |
| Item fingerprint | `^- fp: (fp-[0-9a-f]{8})( \(also: fp-[0-9a-f]{8}(, fp-[0-9a-f]{8})*\))?( · .*)?$` |
| Sources line | `^- Sources: (<ref>)(, <ref>)*$` with `<ref>` = `<unit>:<id>`, `<unit>` = `[a-z][a-z0-9-]*(@[a-z0-9][a-z0-9-]*)?`, `<id>` = `[A-Z][0-9]+` |
| Discarded line (under `## Discarded` and `## Hidden`) | `^- <unit>:<id> — <reason>( · .*)?$` |
| Accounting line | `^Accounting: ([0-9]+)/([0-9]+) findings cited or discarded · ([0-9]+) unknown( · .*)?$` — the first number is cited + discarded, the second the total findings |
| Location / Quote / Fix / Anchor | `formats/location.md` |
| Section headings | `## Reviewer status`, `## Set — <set>`, `## Target — <slug> (<role>)`, `## Hidden — previously discarded by user`, `## Discarded`, `## Accounting` |

An item with no `Sources:` line is "unsourced" and fails the accounting check.

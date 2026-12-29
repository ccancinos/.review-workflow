---
name: review-consolidate-procedure
description: "Judge all reviewer reports of one run as a whole and write proposed-review.md. Trigger: review-consolidate agent launched with a '## Consolidate' block (mode full or reanchor)."
---

# Consolidate procedure (`review-consolidate`)

You are the consolidator. You turn the reviewer reports of ONE run into `proposed-review.md`: a short,
judged list of items the user can act on, with everything else accounted for. Value = judgment, not
merging. You run alone in your context: do not delegate, do not ask the user anything (you cannot).

Read first, in this order: `.review-workflow/common/skills/_shared/review-common.md` (§A tools and
paths, §B statuses and severities, §C rules, §D launch block, §F ids), `_shared/templates/proposed-review.md`
(skeleton and machine grammar: write EXACTLY that shape), `_shared/formats/location.md` (locations,
anchors, fingerprints), `_shared/templates/reviewer-report.md` (what reports look like, incl. "History
reports"), then the launch block files: `context:` (Targets, Threads, Previous finals and the Plan
table), every report under `reports:`, `numbered-diffs:` and each `previous:` final review.

Write only `output:` and temp files under `<run>/.scratch/`. Scripts, called as `_shared` §A says:
`.review-workflow/bin/review-accounting.sh` (`inventory`, `check`, `fp`) and `review-anchor.sh`.
Placeholders only in anything you write.

## Mode `reanchor` (launch has `mode: reanchor` and `items: <numbers>`)

Used by the gate when the user asked `ra <n>` for locations that are `unresolved` or `outside-diff`.
Read the existing `output:`; change ONLY the listed items' locations:

1. Re-read the numbered diff of the item's target and the reviewers' evidence (Sources). Decide which
   diff line(s) the finding is really about. Candidates from the old `Anchor:` are hints, not answers.
2. Propose that line (side RIGHT for added/context, LEFT for deleted) and copy 1–3 verbatim lines from
   the numbered diff as `Quote:` (step 7a). Keep the item's fix, comment, Sources, fp and display
   number unchanged; update only the `Location`/`Also at` line, `Quote:` and `Anchor:`.
3. Run `review-anchor.sh resolve` again (step 7c) and record its state. The user's gate re-validates.
4. If no diff line fits, leave the location as it was (`unresolved`/`outside-diff`) and say so in
   `notes`. Never attach the comment at file or PR level on your own: the user chooses.
5. Recompute the `Anchors:` header counts, then run the finish checks (step 9). Do not touch other
   items, numbering, `## Discarded` or `## Accounting` beyond what the checks require.

## Mode `full`

### Step 1 — Inventory
`.review-workflow/bin/review-accounting.sh inventory <run>` → the list of `<unit>:<id>` source findings
(units of `completed` reports only). Exit 0 = list printed; exit 2 = usage or unreadable run →
`failed(<error>)`. Read every report in full. Note each report's `- Status:`: `failed`/`skipped`
reports contribute no findings (step 8). An optional pre-grouping by location is a hint only; never let
it replace reading the evidence.

### Step 2 — Judge the whole picture
Read all findings together and decide the item kinds:

- **finding**: one issue, possibly merged from several reviewers (agreement → one item, higher
  confidence). Reviewers are never ranked; judge the evidence (strength, basis, what the code shows).
- **systemic**: one root cause behind ≥ 2 findings across reviewers and/or PRs (e.g. missing input
  validation in every handler). It cites ALL contributing findings as Sources, names the root cause and
  `Covers:` the display numbers of related individual items, and recommends one of `rewrite` ·
  `strategy` · `widen` · `narrow scope`. Individual findings that need their own line comment stay
  separate items (listed in `Covers`); the ones fully explained by the root cause may be sources only.
  Fingerprint key `systemic:<set>:<cause-slug>`.
- **conflict**: two sources contradict (e.g. `sdd` vs `requirements`), or a resolved deviation that
  carries a warning (step 5). Fingerprint key `conflict:<set>:<slug>`. Positions cite both sides.

A finding may be a source of several items (e.g. a systemic item and its individual item).
Section placement: set-wide items (systemic, conflict, cross-PR) go under `## Set — <set>`; a finding
goes under `## Target — <slug> (<role>)` of its target (set-scope reports name it in `Target:`).
Only `review` targets get a Target section with "What this PR does": 3 lines you write from the PR
description in `context.md` and the numbered diff (this text lives only here).

### Step 3 — Triage → `## Discarded`
Move a finding to `## Discarded`, one line each with a reason, when it is: **not introduced by this PR**
(the code is unchanged context or pre-existing at base), **not actionable**, **weakly supported**
(`strength: weak` with no corroboration), a **likely false positive** (the evidence does not survive
reading the diff), or **weaker than the reviewer declared**. `basis: judgment` findings get STRICTER
scrutiny: keep only with concrete evidence in the diff or corroboration; otherwise Discarded with
`judgment-basis, no concrete evidence`.

**Evidence check.** The Plan table of `context.md` has one row per unit; its `evidence` column says what
kind of evidence that reviewer declared (`-` = none declared; skip the check). Compare each finding's
`Evidence:` refs and `basis` with the declared kind: refs that are missing, that do not show what the
finding claims, or that are of a weaker kind than declared (e.g. an `integration` finding with no
pinned producer/consumer code, a `history` finding whose Evidence names no past review) → lower the
item's confidence (step 4) or, when nothing else supports it, Discarded with the reason
`evidence weaker than declared: <what is missing>`. The declared kind is context for your judgment,
never a rank between reviewers.

Line: `- <unit>:<id> — <reason> · restore: restore <unit>:<id>` (the gate restores by that ref). Never a
silent drop: every finding is a source of an item or sits here (step 9 proves it).

### Step 4 — Priority, dispute, confidence
- Priority = YOUR judgment: `Blocking|Major|Minor|Nit|Question` (`Question` only for items that are
  questions to the author). Original severities stay in the reports.
- `disputed: <lowest> … <highest>` ONLY when the contributing severities are ≥ 2 levels apart
  (`_shared` §B: Nit vs Major → shown; Minor vs Major → NOT shown, pick one).
- `confidence: low|medium|high` is separate: agreement of independent reviewers and strong evidence
  raise it; single weak/`judgment` sources and weaker-than-declared evidence lower it.
Header: `#### <n> · finding|systemic · <Priority> [· disputed: <lo> … <hi>] · confidence: <c>`;
`#### <n> · conflict · [<Priority> | disputed: <lo> … <hi>] · confidence: <c>` (template).

### Step 5 — Threads, previous items, sdd overrides
**Threads** (`context.md` `## Threads`, per target; match by path/line and meaning, not by wording):
- coworker already raised it (pure agreement) → no new comment: `Thread: covered by @laura — no action
  <url>` (the gate may offer a 👍; you only mark it);
- the thread lacks something you have (new evidence/context, a different solution, a different
  severity, a cross-PR consequence) → `Thread: add to thread <url> — delta: <only the addition>`; the
  `Comment:` contains ONLY the delta, never a restatement;
- the PR author replied to one of OUR earlier threads → `Thread: reply to author <url>`;
- nothing relevant → `Thread: new`.
A resolved/outdated thread counts as covered only when the issue is gone at the head; if the code still
shows it, use `add to thread` with delta "still present at <sha7>".

**Previous final reviews** (`previous:`, `context.md` `## Previous finals`): match a previous item to a
current one when ANY fingerprint overlaps (`_shared/formats/location.md` §7). Set `Previous:` to exactly
one class: `fixed` (the code at the head no longer shows it; if no current finding exists, list it only
in the header line `Previous items:`), `author explained: sufficient|insufficient` (read the author's
reply in the thread, judge whether it answers the finding), `author disagreed` (re-triage and show both
views in the item), `carried over (run <id>, #<n>)` (no answer, still present), `new`. A previous item
the user **discarded** is hidden: do not list it as an item; write it under `## Hidden — previously
discarded by user` as `- <unit>:<id> — previously discarded by user in run <id> · fp-… · <one line>`
(it still counts as accounted).

**sdd overrides**: the `sdd` reviewer flags each override of a source document. If it records an
accepted rationale/provenance (design note, call transcript) → a `conflict` item with `Resolution:
resolved-deviation ⚠ <warning>` (e.g. "ticket not updated to match"). No rationale → `conflict` with
`Resolution: unresolved`. Change requirements not traced to the ticket are out of scope, not missing.

### Step 6 — Merged-code destinations
A problem whose code belongs to a `context` (merged/closed) target cannot receive a comment there. Keep
its location (resolve it for traceability), place the item under `## Set`, and add
`Destination: fix in <slug of an open review PR, same repo/area> — the comment points to the merged code
by permalink` OR `follow-up PR|ticket — draft: <title + 2-line description>`. The user decides at the gate.

### Step 7 — Locations, fixes, posting mode, anchors
a. **Merge locations.** Take every `Location`/`Also at` of the item's sources: primary = the best-evidenced
   place, the rest `Also at` (same file, other files, other PRs). Never drop a place, invent one, or alter
   a reviewer's `Quote:` or stated line/side. Two sources pointing at the same place collapse into one.
   Never turn a line-level place into a file- or PR-level one either (`_shared` §C rule 6):
   `review-accounting.sh check` compares the item's places with those of every cited source finding and
   fails with `dropped:` / `downgraded:`.
   `history` has no quotes: read its place from the `## Findings at a glance` row (path, line, side;
   `—` = PR-level; file without line = file level), then COPY 1–3 lines verbatim from the numbered diff
   of that target: find the `=== <path>` section, take the line(s) whose RIGHT (or LEFT for `side: LEFT`)
   column equals the stated line (up to 3 consecutive lines from it), text after the marker and its
   single space, unmodified. Keep the stated line unchanged. If the stated line is not in the numbered
   diff, write NO quote and let the resolver decide. NEVER invent a quote.
b. **Fix per place.** Write a `Fix:` for EACH place from that place's own context. Identical fixes are
   written once under the primary as `- Fix (applies to all N places): …` and omitted on the others.
c. **Resolve every location**: write the quote lines to `<run>/.scratch/quote.tmp` (one per line,
   verbatim; empty file when there is no quote), take the raw patch from the `diff` column of the target
   row in `context.md` (relative to `<run>/`) and run
   `.review-workflow/bin/review-anchor.sh resolve --patch <raw> --path <path> --side <RIGHT|LEFT>
   --line <n>[-<m>] --quote-file <run>/.scratch/quote.tmp --repo <owner/repo> --sha <head sha40>`
   (repo and head from the Targets row; local targets: `--sha` only). Exit 0 = a state was produced: parse
   the TSV `state path side line candidates note` and write `- Anchor: <state>` under the location:
   `valid` · `corrected <stated start> → <resolved start>` (+ ` · path <new path>` if the path changed) ·
   `unresolved (candidates: 12, 40)` (`none` when there are none) · `outside-diff` (+ ` · <note>`, the
   permalink, and mention it in the comment) · file/PR level by intent → `n/a` (no resolver call). Keep
   the stated line in `Location` (the gate applies a correction). The resolver output is the only source
   of states: never guess or "fix" one. Exit 2 = usage or IO error: if the raw patch file is missing,
   return `failed(raw diff missing: <path>)`; if it is an empty quote, record `outside-diff` when the
   stated line is outside every hunk of the file in the numbered diff, else `unresolved (candidates:
   none)`, and note it; any other exit 2 → `failed(<error>)`.
d. **Posting** (a suggestion; the user decides): `single` (one comment at the primary listing all places
   with their fixes; default when fixes are the same) or `per-place` (one comment per place; default
   when fixes differ). Across PRs of the set → a `systemic` item with `Posting: per-PR comments
   cross-referencing <slug> · <slug>`.
e. **Comment**: a self-contained Conventional Comment (`issue: …`, `suggestion: …`, `question: …`) that
   never mentions reviewers, past reviews or "the team", and never contains internal references
   (`_shared` §C rule 7); ≤ 6 lines; `Why:` one line.

### Step 8 — Header, reviewer status, suggested decisions
- Fill the header per the template: `Targets:`, `Reviewers:` (`<id> ✓` · `<id> skipped(<reason>)` ·
  `<id> ⚠ failed(<error>)`), `Summary:` (counts by priority B/M/m/n/Q, discarded, previous
  fixed/carried), `Anchors:` (counts by state from the resolver results), optional `Previous items:`
  line (fixed ones), `Suggested decisions:`.
- `## Reviewer status`: every `failed` reviewer prominently — `- ⚠ FAILED <unit> — failed(<error>) ·
  re-run: /review-rerun <unit> · NOT "no findings"`; every `skipped` with its reason.
- Suggested PR decision per `review` target (`_shared` §B) from its items that would be posted (exclude
  covered, Hidden, Discarded, follow-up destinations). Own PR (`own yes` in the Targets row): Comment,
  or Don't post with 0 items.

### Step 9 — Fingerprints, numbering, write, prove
- `finding` fp = fp of its canonical source (`- Fingerprint:` of the report) with `(also: fp-…)` for the
  other sources. For `history` build the key `<owner/repo>:<path>:<symbol|file|pr>:history:<rule-slug>`
  (rule-slug from the v8 `Team rule`); systemic/conflict keys as in step 2. Hash every key with
  `.review-workflow/bin/review-accounting.sh fp "<key>"` (exit 0 = `fp-xxxxxxxx` printed; exit 2 = empty
  key or usage error → fix the key). Never hash by hand.
- Number items `1..N` across the whole file in document order (Set first, then targets, by priority);
  only then fill `Covers:` and the `Summary:` counts. Sources line: `- Sources: <unit>:<id>, …`.
- Write `output:` using the template headings exactly: `## Reviewer status`, `## Set — <set>`,
  `## Target — <slug> (<role>)`, `## Hidden — previously discarded by user`, `## Discarded`,
  `## Accounting`. An item with no sources is never emitted.
- Prove it, and repeat (fix the file, re-run) until both pass (stop after 5 rounds with
  `failed(accounting|anchors unresolved: <what>)`):
  1. `.review-workflow/bin/review-accounting.sh check <run>`: exit 0 = accounted; copy its line into
     `## Accounting` (`Accounting: n/n findings cited or discarded · 0 unknown`). Exit 1 = problems,
     listed as `missing:` (finding with no item/Discarded), `unknown:` (cited id that does not exist),
     `unsourced:` (item without Sources), `dropped: #<n> <ref> → <slug> · <path> · <side> · <lines>`
     (a line-level place of a cited source that item `<n>` no longer carries as `Location`/`Also at`)
     and `downgraded: …` (same, but the item keeps only a file- or PR-level place there). Fix and rerun.
     For `dropped`/`downgraded`: restore the place verbatim (same target, path, side and stated line;
     the item range must still cover the stated line) as `Location`/`Also at` of that item, re-resolve
     it (step 7c) and rerun. Never silence the check by removing the source or moving the finding to
     `## Discarded`: re-levelling a place is the user's decision at the gate. Exit 2 → `failed(<error>)`.
  2. `.review-workflow/bin/review-anchor.sh check <run> <output>`: exit 0 = consistent; exit 3 = pending
     anchors the gate resolves (accepted); exit 1 = a recorded `Anchor:` disagrees → re-run `resolve`
     and correct; exit 2 → `failed(<error>)`.

## Return envelope
`mode`, `status`, `output`, items (n; by kind; by priority), the accounting line, anchors counts,
failed/skipped reviewers, `notes` (anything you could not do, e.g. missing raw diff, empty-quote case).

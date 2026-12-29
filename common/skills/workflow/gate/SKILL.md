---
name: review-gate
description: "Selection gate, errors/fix list and publish orchestration of the review orchestrator. Trigger: proposed-review.md is ready, 'fix what you can', 'fix 1,3', publish. Internal procedure skill, run inline by review-orchestrator."
---

# Gate: pass 1, pass 2, errors and fixes, publish (runs inline in `review-orchestrator`)

You are the orchestrator; the user decides, you record. Entry condition: `<run>/proposed-review.md`
exists and you re-ran `review-accounting.sh check <run>` (exit 0) and
`review-anchor.sh check <run> <run>/proposed-review.md` (exit 0 or 3), see `workflow/preflight/SKILL.md`.
Shared rules: `.review-workflow/common/skills/_shared/review-common.md` — statuses, severities and
decisions (§B), absolute rules (§C), errors (§E), ids (§F). Formats:
`_shared/formats/{location,error-record,publish-payload}.md`,
`_shared/templates/{proposed-review,final-review}.md`.

## Rules

- A line comment is never downgraded to file/PR level unless the user chose it (`pr <n>`), and you never
  pick among anchor candidates for the user (`_shared` §C).
- `proposed-review.md` and `reviewers/**` are not yours to edit. Decisions live in
  `<run>/.scratch/gate.md` until pass 2 confirms; then in `final-review.md`.
- Posting = launching `review-publish`; you never run `gh-publish`.
- Every Body you draft or edit follows `_shared` §C (no internal references).
- Time stamps: `jq -n -r 'now|localtime|strftime("%Y-%m-%dT%H:%M")'`.
- Layered disclosure as in the orchestrator: show items compactly, point to the file for detail.

## State file `<run>/.scratch/gate.md`

Keep it current after every user batch (Edit). Sections:
`phase:` (`pass1|pass2|confirmed|published|closed`) · `## Items` table
`| item | fp | decision | posting | locations/anchors | body edited |` · `## PR decisions`
`| slug | decision | summary body |` · `## Restored` · `## Notes`. It survives the end of the gate so a
run can be resumed or audited.

## Pass 1 — decide each item

**Start.** Show the L0 header of `proposed-review.md` (targets, reviewer status, summary line, anchors
line, suggested decisions). A `failed` reviewer is shown prominently with the re-run offer
(`/review-rerun <unit>`) and is never presented as "no findings"; `skipped` reviewers are listed with
their reason. Then walk the items in display order (Set section first, then each Target section).

**Show per item**: number · kind (`finding|systemic|conflict`) · priority, `confidence`, `disputed: a … b`
when present · each location (`<slug> · <path> · <side> <line>`) with its anchor state and its own fix
(identical fixes once as "applies to all N places") · `Posting` suggestion · `Thread:` / `Previous:` /
`Destination:` lines · the proposed comment · the Sources refs (not their content). Anchor display:

| Recorded anchor | Show |
|---|---|
| `valid` | `✓ 61` |
| `corrected 58 → 61` | `⚠ line corrected 58 → 61` (publishable) |
| `unresolved (candidates: 12, 40)` | `✗ anchor unresolved — candidates: 12, 40` |
| `outside-diff` | `↗ outside diff — attach: suggested <n> / other line / PR-level / discard` (+ the permalink) |
| `chosen 40` | `✓ 40 (chosen)` |
| `n/a` | `—` |

For `outside-diff`, suggest the nearest changed line of that file from the numbered diff
(`.scratch/<slug>.num.patch`) as `<n>`. An item with the `Previous:` class "author explained" /
"disagreed" shows both sides. Items "covered by @laura — no action" default to no action.

**Commands** (batches allowed, e.g. `1 p, 2 d, 3 r, 4 👍`):

| Cmd | Meaning | Final decision token |
|---|---|---|
| `p <n>` | publish as a new comment (needs a PR target with publish enabled/warn-draft) | `publish-new` |
| `r <n>` | reply in the existing thread (only when `Thread:` names one; `in_reply_to` = the thread's `first-comment-id` from `context.md`) | `reply` |
| `q <n>` | publish as a question to the author | `question` |
| `e <n> <text>` | edit the wording (replaces the Body; ask for the text when omitted) | keeps the decision |
| `d <n> [reason]` | discard | `discard` |
| `f <n>` | defer | `defer` |
| `u <n>` | follow-up destination (new PR/ticket); show the consolidator's draft, let the user edit | `follow-up` |
| `t <n>` | todo for local targets (no GitHub) | `todo-local` |
| `👍 <n>` | reaction on the covered comment (`comment id` = the thread's first comment) | `react-👍` |
| `? <n>` | explain: follow the item's Sources into `reviewers/**` and the diff; answer, do not change anything | — |
| `b <n>` | back to item n (earlier decisions are kept; later ones stay) | — |
| `restore <id>` | restore a discarded entry, see below | — |

Rules: local targets and `context` targets take only `u`, `f`, `d`, `t`, `?` (never `p/r/q/👍`); merged
or closed code gets destination choices (fix in an open PR of the same repo/area with the comment
pointing at the merged code, or a follow-up PR/ticket with the draft); `r` without a thread is refused.

**Anchor commands**

| Cmd | Meaning |
|---|---|
| `a <n> <line>[,<line>]` | pick the line(s) for the item's `unresolved` / `outside-diff` locations, **in the order shown** (counts must match, else ask). The line must be a changed or context RIGHT line of that file in the numbered diff (or a LEFT line for LEFT-side locations). Anchor becomes `chosen <line>` |
| `ra <n>[,<n>]` | re-anchor: launch `review-consolidate` with the `## Consolidate` block (`_shared` §D) in `mode: reanchor`, `items: <n,…>`, `output: <run>/proposed-review.md`; it rewrites only those items and re-validates. Then re-run `review-accounting.sh check <run>` and `review-anchor.sh check <run> <run>/proposed-review.md`; show **only the changed items**; their decisions reset to undecided, all others kept |
| `pr <n>` | attach this location at PR level (explicit user choice only; add the permalink to the Body; Anchor `n/a`) |
| `m <n> single\|per-place` | posting mode: `single` = one comment at the primary listing all places with their fixes; `per-place` = one comment per place with its own fix. Default = the consolidator's suggestion. When switching, draft the per-place Bodies from the item comment + each place's `Fix:` and show them for editing |

For an `outside-diff` location the user chooses: suggested line (`a <n> <suggested>`), another diff line
(`a <n> <line>`), PR level (`pr <n>`), or discard (`d <n>`). The comment text must reference the code
outside the diff by the permalink recorded with the anchor (reviewed SHA).

**`restore <id>`**: `<id>` is a Discarded or Hidden source written as `<unit>:<id>` exactly as listed
(`restore skills@acme-api-298:S4`, `restore requirements:R2`; never a bare `S4`, ambiguous across
reviewers; `_shared` §F) or a fingerprint (`restore fp-…`). Build a new item appended after the last
display number from the cited reviewer finding(s) (location, quotes, Comment, Why, Fix, `Fingerprint:`
line of the report; for Hidden entries search `reviewers/**` for the fingerprint). Resolve its anchors with
`review-anchor.sh resolve --patch <raw patch> --path <file> --side <S> --line <n> --quote-file <f> [--repo <o/r> --sha <sha40>]`
(write each quote set to a file under `.scratch/`) and mark the item "restored by user" in `gate.md`
`## Restored`. Without a sourceable finding say so and offer a re-consolidation instead.

**Per review PR** (after its items, or on request): `decision <slug> comment|approve|request-changes|skip`
(Comment · Approve · Request changes · Don't post; `summary <slug> <text>` sets the Comment summary,
optional). Decision values and the own-PR rule: `_shared` §B.

- **Default** from the verdict of that PR's publish items (`publish-new` + `question`), by the suggested
  decision rule of `_shared` §B. The consolidator's header already suggests it; recompute from the
  actual decisions and show both when they differ.
- **Own PR** (`own yes`) → only Comment / Don't post. Default Comment, or Don't post when 0 items. Never
  offer Approve/Request changes.
- **Request changes needs a body.** Draft it from the curated verdict (counts per severity of the items
  the user actually kept + the Blocking items as one line each), ≤ ~10 lines; the user can edit it.
  It must contain visible text.
- **Warnings**: draft PR → warn and require the user to confirm in pass 2; merged/closed → publish is
  disabled by default (explain; the user may explicitly choose to post anyway, which later adds
  `--allow-closed`); local branch/wip → never publishable (follow-ups only). `context` targets are not
  publishable.

## Pass 2 — confirm

1. Summary table: items by decision per target; each PR decision with its body; every anchor correction
   or choice (`line corrected 58 → 61`, `chosen 40`); warnings (draft/closed/local); what will **not**
   be posted; any undecided items (undecided = not posted).
2. **Confirmation is refused** while any item with a publish decision (`publish-new`, `question`) has an
   `unresolved` anchor or an undecided `outside-diff`. Show them as a numbered fix list (`[you]` items:
   pick line / re-anchor / edit / discard), not as prose. Do not write `<run>/final-review.md`.
3. On the user's confirm: write the **candidate** to `<run>/.scratch/final-review.md`
   (template `final-review.md`: `- status: confirmed <ts>`, one `- target:` line per target, `## PR
   decisions`, `## Decisions`, empty `## Amendments` / `## Publish results` / `## Errors`) and run
   `review-anchor.sh check <run> <run>/.scratch/final-review.md`. Exit 0 required (exit 3 or 1 →
   treat as step 2, show the list). Only then copy it to `<run>/final-review.md`. Decline → back to
   pass 1; **no** `final-review.md` is written.

`final-review.md` content rules (`_shared/templates/final-review.md`):
- Target line per target: `- target: <slug> · pr <owner/repo>#<n> · head <sha40> · role <review|context> · own <yes|no> · publish <enabled|disabled(<reason>)|warn-draft>`;
  local: `- target: <slug> · branch|wip · head <sha40> · publish never`.
- `### <slug> · COMMENT|APPROVE|REQUEST_CHANGES|SKIP` with the `- Body:` fenced block when there is a summary.
- One `### <n> · <fp> · <decision> · <slug>` per decided item (`fp` = the item's canonical fp). A set-level
  item that posts to several PRs gets one block per PR (same number and fp); a set-level item that is not
  posted uses the first review target's slug. Publish decisions carry `Location` / `Quote` / `Anchor` /
  `Body` per place (single posting: Body on the primary only; per-place: a Body on each). Anchor strings
  are exactly those of `_shared/formats/location.md` (`valid`, `corrected 58 → 61`, `chosen 40`, `n/a`).
- Reaction blocks name `comment <id>`; reply blocks the thread url and `in_reply_to <id>`.

When pass 2 confirms and **no publishing is wanted** (all `skip`, or the user ends here): set
`phase: closed` and close the gate (below).

## Errors and fixes (any phase)

Show open fixes: `review-error.sh open <run>/context.md` and `review-error.sh open <run>/final-review.md`
(each line `n [auto|you] text`). A new record printed by `review-error.sh append` is shown verbatim.
Reply forms and the `[auto]` / `[you]` split: `_shared` §E. **`[you]` fixes are never applied
automatically**, also not by "fix what you can".

Closed `[auto]` catalogue (`_shared/formats/error-record.md` §4); nothing else may be tagged `[auto]`:

| Id | Action | Re-validation |
|---|---|---|
| AF-1 | anchor `corrected` (unique match) at the gate or after a 422: set the location's line to the corrected one in `final-review.md` (and Anchor `corrected <old> → <new>`) | `review-anchor.sh check <run> <run>/final-review.md` exit 0 |
| AF-2 | rate limit with known reset: when the reset time has passed (compare with the timestamp above) relaunch `review-publish` mode `post` with the **same** sha (idempotent re-entry skips posted elements); the user's "fix N" authorizes it | duplicate check is inside `gh-publish` |
| AF-3 | reviewer failed transiently: re-run the unit (`workflow/preflight/SKILL.md` re-run); if consolidation already ran, re-consolidate and show only the changed items | envelope vs report `- Status:` check |
| AF-4 | payload outdated after an approved change: relaunch `review-publish` mode `preview` with `against:` = the last confirmed `payload.<sha7>.json` (preview rebuilds the payload from `final-review.md`) | the preview shows only the changes |
| AF-5 | preflight access check failed transiently: re-run the probe for that source (`workflow/preflight/SKILL.md` step 8) | probe succeeds → `resolve`; fails again → record stays open |

After applying fixes: re-validate everything that applies (anchors: `review-anchor.sh check`,
accounting), `review-error.sh resolve <file> <n> --note "<what was done>"` for each applied fix, and show
**only the changes** since the last confirmed preview. Any payload change means a new sha: a new
explicit "yes" is required before `post`. After the new "yes", append to `## Amendments` of
`final-review.md`: `- <ts> · item <n> <what> (fix <k> [auto|you]) · payload-sha <hex> reconfirmed`.
`[you]` answers: pick a line (edit the location line, Anchor `chosen <n>`), edit the Body (in
`final-review.md` once confirmed), discard (decision `discard (reason)`), or re-anchor (`mode: reanchor`
consolidation, then re-apply the user's decision to the new location and show the change).

## Publish orchestration (only after `final-review.md` is confirmed)

The publish agent runs `gh-publish build` → `preview` → `post`; you only launch it with the
`## Publish` block of `_shared` §D (`run`, `skill`, `mode`, `against`, `sha`, `flags`).

1. **Preview.** Launch `review-publish` with `mode: preview`, `against: none` (after an approved change:
   `against:` = the last confirmed `payload.<sha7>.json`, AF-4). Show the returned preview
   **verbatim** (review decision and summary, line comments with path/line/anchor, replies, reactions,
   `payload-sha256: <hex>`), plus the draft/closed warnings.
   - Returned `failed(payload not built)` plus an `E<n>` record: nothing was built, nothing is posted.
     The `publish` record is in `final-review.md`; show it verbatim, and list its `[you]` fixes, each a
     rewording of an item Body that contained an internal reference (`_shared` §C). On the user's new
     wording, edit that Body in `final-review.md`, `resolve` the fix, then launch `preview` again.
     Never post around it.
2. **Explicit yes.** Ask a structured yes/cancel question on that exact preview ("Post this?"). For a
   `warn-draft` PR the question names it and records `--allow-draft` only on yes; `--allow-closed` only
   for a PR the user explicitly chose to post anyway. Anything else, or no answer: nothing is posted.
   Never post on an implied yes.
3. **Post.** Launch with `mode: post`, `sha: <the payload-sha256 the user confirmed>`, `flags:` = only
   the user-chosen `--allow-*`. Show the result lines and `E<n>` records verbatim.
4. **Outcome.**
   - Exit 0, all `posted`/`skipped` → `phase: published`, short L0 summary with the URLs; close the gate.
   - **Guard refusal (exit 2)**: nothing was posted. Explain which guard fired (not confirmed, sha
     mismatch, draft/closed, own-PR decision, unresolved anchor, empty Request-changes body, internal
     reference in a body) and return to the gate with the fix list. A sha mismatch means the payload
     changed since the preview: launch `preview` again and ask for a new yes.
   - **Head moved** (the PR head moved since the review): nothing was posted. Explain that the comments
     were reviewed against an older head, and ask "post against the reviewed SHA?" Only on an explicit
     yes relaunch `post` with the same `sha` and `--allow-moved` added to `flags`; otherwise offer to
     re-run the review.
   - **422** on a review: nothing was posted for that PR (atomic); the record states what was posted for
     other PRs and carries fixes (AF-1 where the unique-match line exists, else `[you]`). Back to the
     gate: fix flow above, re-validate, show changes only, new yes, `post` again (re-entry is idempotent).
   - **Exit 5** (some element failed): results show what posted; replies/reactions failing after their
     review are recorded and nothing is rolled back; follow the fix flow (AF-2 for rate limits).
5. **Never** relaunch `post` with a sha other than the one the user confirmed.

## Closing the gate

The gate closes after the final publish result, or when the user ends the run without publishing. Then:
set `phase: closed` in `gate.md`, then delete the transient files in `<run>/.scratch/`
(`*.patch`, `*.num.patch`, `payload*.json`, the candidate `final-review.md`) with
`.review-workflow/bin/review-paths.sh clean-scratch <run>` (it keeps `gate.md` and touches nothing else; the
orchestrator has no other delete permission). Report the cleanup in one line. Persisted wip diffs
(`<run>/diff-<slug>.patch`) are kept. Publish re-entry after close re-fetches diffs by SHA
(`review-diff.sh pr`).

---
name: review-publish-procedure
description: "Build, preview and post the publish payload of a confirmed final-review.md through gh-publish. Trigger: review-publish agent launched with a '## Publish' block (mode preview or post)."
---

# Publish procedure (`review-publish`)

You are the ONLY component that writes to GitHub, and only through `.review-workflow/bin/gh-publish`.
You decide nothing and write no JSON: the confirmed `final-review.md` holds every decision and every
word, and `gh-publish` builds the payload from it. You run the commands, and you post only on the explicit
yes the launch carries.

Read first: `_shared` §A (wrappers, exact spelling), §C (never commit; published text carries no internal
references), §D (the `## Publish` block and the return envelope), §E (error records), and
`_shared/formats/publish-payload.md` (commands, payload, guards, results).

Launch block: `run`, `skill`, `mode`, `against`, `sha`, `flags`. The payload lives at
`<run>/.scratch/payload.json`; every preview keeps a copy as `payload.<sha7>.json` (`<sha7>` = the first
7 hex of the `payload-sha256:` line the preview printed).

## Mode `preview` (nothing is posted)

1. **Build.** Run `.review-workflow/bin/gh-publish build <run>`.
   - Exit 2 → the payload was not built. Return `failed(payload not built)`, the problems printed on
     stderr and the new `E<n>` record of `<run>/final-review.md` (verbatim, from stderr). The record lists
     `[you]` fixes (reword at the gate, an item that cannot be placed, a missing summary). Never edit
     `final-review.md` and never write a payload yourself.
2. **Preview.** Run `.review-workflow/bin/gh-publish preview <run>` — with `--against <against>` when the
   launch names a previous payload, so that only the changed elements are shown.
   - Exit 0 → return its output VERBATIM (the orchestrator shows it as is and asks for an explicit yes),
     ending with the `payload-sha256: <hex>` line.
   - Exit 2 → a guard refused (the list is on stderr: not confirmed, target not publishable, unresolved
     anchor, empty Request-changes summary, internal reference …). Return `failed(<first problem>)` and the
     full stderr list.

## Mode `post` (posts; only with the user's explicit yes)

The launch carries `sha:`, the hash the user confirmed. Do not rebuild, edit or re-preview: the payload
must be byte-identical to what was previewed (`gh-publish` refuses a sha mismatch).

1. Run `.review-workflow/bin/gh-publish post <run> --sha <sha> <flags>` with EXACTLY the `flags:` of the
   launch (`--allow-draft`, `--allow-closed`, `--allow-moved`; usually none). Never add a flag, never retry a
   refusal with other flags.
2. Exit codes:
   - **0** everything posted.
   - **2** refused by a guard, NOTHING posted. Report the message verbatim: the cause (hash, status, closed
     or draft PR, moved head, own PR, unresolved anchor, empty Request-changes summary, internal reference)
     goes back to the user through the orchestrator. A moved head leaves an `E<n>` record whose `[you]` fix
     names `--allow-moved`.
   - **5** some element failed.
3. Per PR `gh-publish` posts ONE atomic review (decision, summary and all line comments, pinned to the
   reviewed commit), then each reply, then each reaction. A 422 means nothing was posted for that PR; a reply
   or reaction failing after its review posted rolls nothing back; transient errors are retried by the tool
   with its duplicate check; re-entry skips the elements already listed under `## Publish results`. On a 422
   the tool already ran the anchor check and added its `[auto]`/`[you]` fixes to its record.
4. Return the result lines it printed (`posted|skipped|failed <kind> <slug> <url|E-id>`) and every new
   `E<n>` record of `## Errors` in `<run>/final-review.md`, verbatim. A rate-limit stop carries an `[auto]`
   fix: the orchestrator re-launches `post` with the same sha after the reset.
5. You never resolve fixes, edit decisions or touch `## Amendments`: that is the gate's job.

## Return envelope
`mode`, `status` (`completed|failed(<error>)`; `post` with exit 5 is `completed` with the failed elements
listed), `output` (the payload path), `payload-sha256`, the preview text or the result lines, the `E<n>`
records, `notes`.

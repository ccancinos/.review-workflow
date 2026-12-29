# Template — final-review.md (`<run>/final-review.md`)

The review actually made: the user's decisions and final wording, written ONLY after the pass-2
confirmation (`status: confirmed`), then extended by `gh-publish` (`## Publish results`, `## Errors`)
and by the fix flow (`## Amendments`). Stored for future runs: later runs look it up **by target**
(`review-paths.sh finals <slug>` matches the `- target: <slug>` lines).

## Skeleton

````markdown
# Final review — PROJ-142 · run 2026-12-08T1030
- status: confirmed 2026-12-08T11:02
- target: acme-web-87 · pr acme/web#87 · head <sha40> · role review · own no · publish warn-draft
- target: acme-web-branch-feat-x · branch · head <sha40> · publish never
## PR decisions
### acme-web-87 · REQUEST_CHANGES  (suggested REQUEST_CHANGES: 1 Blocking)
- Body:
  ```
  <summary written from the curated verdict>
  ```
### acme-api-298 · COMMENT  (own PR: Approve/Request changes unavailable)
## Decisions
### 3 · fp-1a2b3c4d · publish-new · acme-web-87 · posting per-place
- Priority: Major · Sources: skills@acme-web-87:S1, history@acme-web-87:H3
- Location: acme-web-87 · src/x.ts · RIGHT · 61 · line
  - Quote: …
  - Anchor: corrected 58 → 61
  - Body:
    ```
    issue: …
    ```
- Also at: acme-web-87 · src/y.ts · RIGHT · 40 · line
  - Quote: …
  - Anchor: chosen 40
  - Body:
    ```
    …
    ```
### 4 · fp-5e6f7a8b · reply · acme-web-87 · thread <url> · in_reply_to 123456
- Body:
  ```
  …
  ```
### 5 · fp-9c0d1e2f · react-👍 · acme-web-87 · comment 123999
### 6 · fp-0a1b2c3d · discard · acme-web-87 · reason: not actionable
## Amendments
- 2026-12-08T11:07 · item 3 line 58 → 61 (fix 1 [auto]) · payload-sha <hex> reconfirmed
## Publish results
- 2026-12-08T11:05 · acme-web-87 · review <url> · REQUEST_CHANGES · 3 comments · commit <sha7>
- 2026-12-08T11:05 · acme-web-87 · reply item 4 <url>
- 2026-12-08T11:05 · acme-api-298 · FAILED review · see E1
## Errors
````

## Rules

- `status: confirmed <timestamp>` is the guard `gh-publish` checks; nothing is posted without it.
- One `- target:` line per target of the run: `<slug> · pr <owner/repo>#<n> | branch | wip · head <sha40> ·
  role <review|context> · own <yes|no> · publish <enabled|disabled(<reason>)|warn-draft|never>` (local
  targets: `<slug> · branch|wip · head <sha40> · publish never`).
- `## PR decisions`: one `###` per PR with a decision: `COMMENT` (optional summary) · `APPROVE` ·
  `REQUEST_CHANGES` (a non-empty visible summary is required) · `SKIP`. Own PR → only `COMMENT`/`SKIP`.
- `## Decisions`: one `###` per item the user acted on. Decision tokens: `publish-new` · `reply` ·
  `question` · `react-👍` · `discard` · `defer` · `follow-up` · `todo-local`. Publish decisions
  (`publish-new`, `question`) carry the Location, Quote, Anchor and Body grammar of `formats/location.md`
  with the final wording in `  - Body:` (single posting mode: the Body sits on the primary location only).
- `reply` carries the thread url and `in_reply_to`; `react-👍` carries the target `comment <id>`.
- The published text must not contain internal references (`_shared` §C): the user rewords it at the
  gate when the build refuses it.
- `## Amendments`: one line per applied fix, with the reconfirmed payload hash.
- `## Publish results` and `## Errors`: appended by `gh-publish` (grammar in `formats/publish-payload.md`
  and `formats/error-record.md`).
- No finding bodies are copied here beyond the final wording; everything else is by reference.

## Machine-parsed grammar

| Element | Regex / rule |
|---|---|
| Status line | `^- status: confirmed ([0-9T:-]+)$` (any other `- status:` value means not confirmed) |
| Target line | `^- target: ([a-z0-9-]+) · (.*)$` — group 1 is the slug that `review-paths.sh finals <slug>` matches |
| PR decision header | `^### ([a-z0-9-]+) · (COMMENT\|APPROVE\|REQUEST_CHANGES\|SKIP)( .*)?$` (under `## PR decisions`) |
| Item decision header | `^### ([0-9]+) · (fp-[0-9a-f]{8}) · (publish-new\|reply\|question\|react-.+\|discard\|defer\|follow-up\|todo-local) · ([a-z0-9-]+)( · .*)?$` (under `## Decisions`) |
| Location / Quote / Anchor / Body | `formats/location.md` (Body = a fenced block nested under the location, or directly under the item for a reply and under a PR decision) |
| Section headings | `## PR decisions`, `## Decisions`, `## Amendments`, `## Publish results`, `## Errors` |

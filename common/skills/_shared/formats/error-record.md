# Error records and the fix list

Every harness error (publish rejection, preflight access failure, reviewer failure, template violation,
accounting failure, anchor failure) uses ONE format: **What · Why · Posted · Fix · Next**. It is shown
verbatim in chat and recorded in `final-review.md` (kind `publish`) or in `context.md` (every other
kind), under `## Errors`. Records are written ONLY through `.review-workflow/bin/review-error.sh`, never
by hand.

## 1. Record

```
## Errors

### E1 · publish · acme-api-298 · 2026-12-08T11:05
- What: GitHub rejected the review — nothing was posted for acme-api-298
- Why: HTTP 422 "Validation Failed: pull_request_review_thread.line must be part of the diff"
  - Raw: 422 Validation Failed: pull_request_review_thread.line must be part of the diff
- Posted: acme-api-298 nothing · acme-web-87 review https://example.test/r/1 + 1 reply
- Fix:
  - [ ] 1 [auto] Item 3: line 58 → 61 (unique quote match)
  - [ ] 2 [you] Item 5: quote not found — pick line / re-anchor / edit / discard
- Next: reply "fix what you can", "fix 1,2", or answer the [you] items; I re-validate and show only the changes
```

| Field | Rule |
|---|---|
| Heading | `### E<n> · <kind> · <scope> · <timestamp>`; `<n>` is sequential per file; `<scope>` is a slug, unit, source (`jira`) or file; timestamp `YYYY-MM-DDTHH:MM` |
| Kinds | `publish` `preflight` `access` `reviewer` `template` `accounting` `anchor` (anything else is refused) |
| What | one line: what happened and its effect |
| Why | one line. A raw GitHub (or tool) status and message is kept **verbatim** on the nested `  - Raw: <status> <message>` line; with no explicit Why the raw text is the Why |
| Posted | whenever publishing is involved: what WAS and what was NOT posted, per PR and element (a partial state such as "review posted, a reply failed"). Default `n/a` |
| Fix | numbered checkboxes `  - [ ] <n> [auto\|you] <text>`; `none` when nothing can be fixed |
| Next | one line: how to reply. The default is generated from the fix numbers |

Fix numbers are sequential per FILE and **never reused** (a resolved fix keeps its number), so "fix 3"
is unambiguous for the life of the file. Resolved fixes read
`  - [x] 1 [auto] … — resolved 2026-12-08T11:07: <note>`. Newlines inside any value fold into a single
space. The section is created at the end of the file when missing; an existing `## Errors` section is
extended at its end (before the next `## ` heading).

Machine-parsed grammar: record heading
`^### E([0-9]+) · (publish|preflight|access|reviewer|template|accounting|anchor) · (.+) · ([0-9T:-]+)$`;
fix line `^  - \[( |x)\] ([0-9]+) \[(auto|you)\] (.*)$`.

## 2. Command (`.review-workflow/bin/review-error.sh`)

```
review-error.sh append FILE --kind K --scope S --what "…" (--why "…" | --raw "<status> <message>")
                      [--posted "…"] [--fix "auto:<text>"]… [--fix "you:<text>"]… [--next "…"]
review-error.sh open FILE                    # unresolved fixes: "<n> [auto|you] <text>"
review-error.sh resolve FILE N [--note "…"]  # mark fix N done
```

Exit 0 ok; 2 usage, validation or IO error (nothing written). `resolve` of an unknown or already
resolved fix is exit 2.

## 3. Presenting and applying fixes (any phase)

The orchestrator shows the open fixes (`review-error.sh open`). The user replies:

- **"fix what you can"** → apply every open `[auto]` fix; `[you]` items stay open.
- **"fix 1,3"** → apply exactly those fixes.
- answers to the `[you]` items (pick a line, edit, discard, re-anchor, continue without a source…).

`[auto]` = mechanical with ONE correct answer (the closed catalogue below). `[you]` = needs judgment and
is **never** applied automatically. After fixes: re-validate everything, `resolve` the applied fixes,
append an `## Amendments` line to `final-review.md`, and show only what changed for re-confirmation. Any
payload change gives a new hash, so `gh-publish` needs a new explicit "yes".

## 4. Auto-fix catalogue (closed list)

| Id | Trigger | Action | Re-validation |
|---|---|---|---|
| AF-1 | anchor `corrected` (unique match) at the gate, or after a 422 | apply the corrected line to the location | `review-anchor.sh check` |
| AF-2 | rate limit with a known reset | wait until the reset, retry the failed element | duplicate check (marker lookup) |
| AF-3 | reviewer failed transiently (timeout, network, 5xx) | re-run the unit | report and envelope check; if consolidation already ran → re-consolidate, the gate shows changed items only |
| AF-4 | payload outdated after an approved change | re-launch publish `preview` with `against` set to the previous payload (preview rebuilds the payload from `final-review.md`) | the preview shows only the changes |
| AF-5 | preflight `access` check failed transiently (timeout, network, 5xx) | re-run the probe for that source (`gh-ro --probe`, the tracker's `probe`, the MCP read) | the probe succeeds → resolve the record; it fails again → keep it open, `[you]` fixes remain |

Everything else is `[you]`. The tag in the record is just `[auto]` or `[you]`; when an `[auto]` fix
belongs to the catalogue, its text starts with what it does (e.g. `AF-2: wait until 11:09, then retry
reply item 4`).

## 5. Examples by kind

```
### E1 · access · jira · 2026-12-08T10:31          (context.md)
- What: Jira is unreachable; requirement sources are missing
- Why: network timeout after 30s
- Posted: n/a
- Fix:
  - [ ] 1 [you] Check VPN / Atlassian login, then re-run preflight
  - [ ] 2 [you] Continue without Jira (requirements runs on the PR description only; recorded in the plan)
- Next: reply "fix 1" after you fixed access, or "fix 2" to continue without Jira

### E2 · reviewer · skills@acme-web-87 · 2026-12-08T10:44      (context.md)
- What: skills@acme-web-87 produced no report (failed(no report))
- Why: unit timed out
- Posted: n/a
- Fix:
  - [ ] 3 [auto] AF-3: re-run skills@acme-web-87 (transient failure)
- Next: reply "fix what you can" or "fix 3"
```

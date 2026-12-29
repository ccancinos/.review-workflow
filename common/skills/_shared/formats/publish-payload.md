# Publish payload, markers and publish rules

`.review-workflow/bin/gh-publish` is the ONLY GitHub writer. It builds a **payload** from the confirmed
`final-review.md`; the user confirms the **preview** of it; `post` posts exactly that payload, guarded by
its sha256. Reviewers and every other agent never write to GitHub.

## 1. Commands

```
gh-publish build   <run>                       → <run>/.scratch/payload.json; prints `payload: <path>` and `payload-sha256: <hex>`
gh-publish preview <run> [--against <file>]    → preview text ending in `payload-sha256: <hex>`; keeps <run>/.scratch/payload.<sha7>.json
gh-publish post    <run> --sha <hex> [--allow-draft] [--allow-closed] [--allow-moved]
```

- `build` reads `final-review.md` (decisions, wording, target lines), the Targets table of `context.md`
  (`account`, `author`) and `config.json`. The payload path is always `<run>/.scratch/payload.json`.
- `preview` builds the payload again, then prints the human preview: new threads, replies and reactions,
  the decision, the body and each comment with path, line and anchor. With `--against <file>` (a kept
  `payload.<sha7>.json`) it shows only the elements that changed. The last line is
  `payload-sha256: <64 hex>`; the user confirms that hash.
- `post` posts the payload whose hash equals `--sha`, appends `## Publish results` and `## Errors` to
  `<run>/final-review.md` (errors of kind `publish`, written through `review-error.sh`), and prints one
  line per element: `posted|skipped|failed <kind> <slug> <url|E-id>` with kind `review|reply|react`.
- Exit **0** everything posted · **2** refused by a guard or a build problem (nothing posted) · **5** some
  element failed (`post` only).

## 2. Payload (`<run>/.scratch/payload.json`)

```json
{"version":1,"run":"<run-id>","prs":[{
  "repo":"acme/web","number":87,"slug":"acme-web-87","commit_id":"<sha40>",
  "account":"acct-work","author":"<login>","own":false,
  "decision":"COMMENT|APPROVE|REQUEST_CHANGES|SKIP",
  "body":"…<!-- rw:<run-id>:acme-web-87:review -->",
  "comments":[{"item":3,"path":"src/x.ts","side":"RIGHT","line":61,"start_line":null,
               "anchor":"corrected","body":"…<!-- rw:<run-id>:item-3:1 -->"}],
  "replies":[{"item":4,"in_reply_to":123456,"body":"…<!-- rw:<run-id>:item-4 -->"}],
  "reactions":[{"item":5,"comment_id":123999,"content":"+1"}]}]}
```

| Field | Rule |
|---|---|
| `version` | `1`; anything else is refused |
| `run` | the run id |
| `prs[]` | one entry per review PR with a decision; local targets are never included |
| `repo` `number` `slug` | target identity; `slug` as in `context.md` |
| `commit_id` | the REVIEWED head sha (40 hex); comments are placed against it |
| `account` | the gh account mapped to `repo`; used for every call and every duplicate check |
| `author` | PR author login at preflight; `own` = `author` equals the mapped account's login |
| `decision` | `COMMENT` · `APPROVE` · `REQUEST_CHANGES` · `SKIP` (nothing posted for that PR) |
| `body` | the review summary: visible text + hidden marker. `COMMENT` may have an empty visible summary (marker only); `REQUEST_CHANGES` needs a non-empty VISIBLE body |
| `comments[]` | line comments inside the atomic review. `anchor` is the state token (`valid` · `corrected` · `chosen`). `start_line` is `null` for a single line. `side` is `RIGHT` or `LEFT` |
| `replies[]` | `in_reply_to` = id of the first comment of the existing thread |
| `reactions[]` | `comment_id` = existing review comment; `content` a GitHub reaction; no body, no marker |

## 3. From `final-review.md` to the payload

Per `## PR decisions` entry, in file order. The slug must be a `pr` target with role `review`, otherwise
the build is refused. `decision` is the header token and the summary is the entry's `- Body:`; the items
of that slug follow in display-number order:

| Item decision | Produces |
|---|---|
| `publish-new`, `question` | per location, primary first and then `Also at`. Level `line`: posting `single` → one comment at the primary with the primary's Body; `per-place` → one comment per line-level place with its own Body; `Anchor: chosen a, b` → one comment per chosen line with the same Body. A range `a-b` → `start_line a`, `line b`. Level `file` → a bullet `` `path` — <Body> `` in the review summary; level `pr` → a bullet `<Body>`. With `single`, a file- or PR-level primary turns the whole item into one bullet |
| `reply` | an entry in `replies[]`: `in_reply_to`, Body |
| `react-<emoji>` | an entry in `reactions[]`: 👍 `+1` · 👎 `-1` · 😄 `laugh` · 😕 `confused` · ❤️ `heart` · 🎉 `hooray` · 🚀 `rocket` · 👀 `eyes`; any other emoji is refused |
| `discard`, `defer`, `follow-up`, `todo-local` | nothing |

An item whose slug has no PR decision is refused. The review `body` = the summary, then (blank line and)
the bullets, then a blank line and the review marker. With no visible text the body is the marker alone.
`SKIP` produces an entry with empty arrays.

## 4. Markers

Format `<!-- rw:<run-id>:<what> -->`, appended after the visible text with a blank line between (a
marker alone when there is no visible text):

| Element | `<what>` |
|---|---|
| review summary | `<slug>:review` → `<!-- rw:2026-12-08T1030:acme-web-87:review -->` |
| line comment | `item-<n>:<k>`, `k` = 1-based index among the item's comments → `<!-- rw:2026-12-08T1030:item-3:1 -->` |
| thread reply | `item-<n>` → `<!-- rw:2026-12-08T1030:item-4 -->` |
| reaction | none (no body) |

The run id is part of the marker, so a later run never collides with an earlier one. A body is "visible"
after every `<!-- rw:… -->` marker is removed and whitespace trimmed.

## 5. Guards (exit 2, NOTHING posted)

Static, in `preview` and `post`:

1. `final-review.md` has `- status: confirmed <timestamp>`.
4. No comment has anchor `unresolved` or `outside-diff`.
6. `REQUEST_CHANGES` has a non-empty visible body.
8. The payload is well formed: version, a marker in every body, a mapped account.
9. **No internal references** in any visible text (published text is read by people):
   - always refused: a fingerprint (`fp-` + 8 hex), a source reference (`<unit>:<id>`), wording such as
     "item 3", a design, decision or requirement id (a capital-letter prefix, a dash and a number), an
     `AF-n` id, a stray `<!--`;
   - refused only when it matches this run: a reviewer finding id (`S1`, `H3`) that is the id of a
     finding of this run, and a bare `#n` where `n` is a display number of this run;
   - always allowed: `owner/repo#n` references, permalinks, look-alikes such as "S3 bucket", and the
     hidden duplicate marker.

   A refusal lists every problem and, for `build`, adds one `publish` error record whose `[you]` fixes
   say what to reword. An identical problem set is recorded once while its fixes are open.

Live, in `post` only:

2. `--sha` equals the sha256 of the payload that was previewed.
3. Every PR is open and has role `review`, checked live with the mapped account (`--allow-draft` for a
   draft, `--allow-closed` for closed or merged — only when the user chose it); no local targets.
5. Own-PR rule: when the live author equals the login of the mapped account, `APPROVE` and
   `REQUEST_CHANGES` are refused. An author who is a different logged-in account → `own: false`.
7. Head unmoved: refused when the PR head moved since the reviewed SHA. With `--allow-moved`, which the
   user chooses only by explicitly agreeing to "post against the reviewed SHA", comments stay pinned to
   `commit_id`, the reviewed SHA. Otherwise the user re-runs the review.

On a 422 from GitHub, `post` runs `review-anchor.sh check` itself and adds the matching fixes (a
corrected line as `[auto]`, an unresolved quote as `[you]`) to its error record.

## 6. Posting order (per PR)

1. ONE atomic review: `POST /repos/{o}/{r}/pulls/{n}/reviews` with `event`, `body`, `comments[]`,
   `commit_id`. A 422 means nothing was posted for that PR.
2. After it succeeds, each reply: `POST /repos/{o}/{r}/pulls/{n}/comments/{id}/replies`.
3. Then each reaction: `POST /repos/{o}/{r}/pulls/comments/{id}/reactions` (same confirmation, duplicate
   check and result recording as replies).

A reply or reaction failing after its review posted is recorded as such (an error record); nothing is
rolled back. Transient failures are retried and every retry first looks for the element's marker, so
nothing is posted twice. The token is a per-command `GH_TOKEN` and never appears in output, logs or run
files.

## 7. Results

`## Publish results` lines in `final-review.md`:

```
- 2026-12-08T11:05 · acme-web-87 · review <url> · REQUEST_CHANGES · 3 comments · commit <sha7>
- 2026-12-08T11:05 · acme-web-87 · reply item 4 <url>
- 2026-12-08T11:05 · acme-web-87 · react item 5 <url>
- 2026-12-08T11:05 · acme-api-298 · FAILED review · see E1
- 2026-12-08T11:05 · acme-web-87 · FAILED reply item 4 · see E2
- 2026-12-08T11:05 · acme-api-298 · skipped (decision SKIP)
```

Re-entry is idempotent: an element already listed (not FAILED) is skipped.

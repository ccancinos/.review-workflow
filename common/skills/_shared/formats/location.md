# Locations, quotes, anchors and fingerprints

A finding says WHERE it applies with a **location**: target, file, side, line(s) and 1–3 verbatim quoted
lines. `.review-workflow/bin/review-anchor.sh` resolves each location against the diff at the reviewed
SHA and records exactly one **anchor state**. The harness NEVER downgrades a line comment to file or PR
level on its own, and never chooses among several candidates.

## 1. Grammar

```
- Location: <slug> · <path> · RIGHT|LEFT · <line>[-<end>] · line       # primary
  - Quote: <verbatim source line>        # 1–3 consecutive lines, text after "Quote: " to end of line
  - Fix: <per-location fix>              # optional; written by the consolidator, one per place
  - Anchor: <state>                      # consolidator and gate only, never reviewers
- Also at: <same grammar>                # 0..n: other places, other files, other targets of the set
```

| Level | Written as | Quotes | Anchor |
|---|---|---|---|
| `line` | `<slug> · <path> · RIGHT\|LEFT · <line>[-<end>] · line` | 1–3 (required) | resolved |
| `file` | `<slug> · <path> · - · - · file` | none | `n/a` |
| `pr` | `<slug> · - · - · - · pr` | none | `n/a` |

`file` and `pr` level are **intended by the reviewer from the start** (not a downgrade): `Anchor: n/a`.
`RIGHT` = the file after the change (added and context lines, new numbering); `LEFT` = deleted lines
(old numbering). Paths are repo-relative. `<slug>` is the target the place belongs to (`acme-web-87`);
set-scope reviewers may point at several targets.

Report finding header (third segment): `### S1 · Major · src/orders.ts:58-60` (line level),
`### S2 · Minor · src/orders.ts` (file level) or `### S3 · Nit · PR-level`.

Machine-parsed grammar (`review-anchor.sh`, `review-accounting.sh`):

| Line | Regex |
|---|---|
| location | `^- (Location\|Also at): ([a-z0-9-]+) · (.+) · (RIGHT\|LEFT\|-) · ([0-9]+(-[0-9]+)?\|-) · (line\|file\|pr)$` |
| quote | `^  - Quote: (.*)$` (one per quoted line, in order) |
| fix | `^  - Fix: (.*)$` |
| anchor | `^  - Anchor: (valid\|corrected [0-9]+ → [0-9]+\|unresolved \(candidates: (none\|[0-9]+(, [0-9]+)*)\)\|outside-diff\|chosen [0-9]+(, [0-9]+)*\|n/a)( · .*)?$` |

## 2. Quote matching

Both sides of a comparison are normalized per line: trailing CR removed, leading and trailing
whitespace trimmed, inner whitespace runs collapsed to one space. A multi-line quote matches
**consecutive lines of one side within one file**. A quoted line is the text after the marker and its
single separator space in the numbered diff (`numbered-diff.md`).

## 3. Resolver — `review-anchor.sh resolve`

```
review-anchor.sh resolve --patch <raw.patch> --path <file> --side RIGHT|LEFT --line <n>[-<m>] \
                         --quote-file <file> [--repo <owner/repo>] [--sha <sha40>]
```

Output: ONE tab-separated line `state  path  side  line  candidates  note`; an empty field is `-`.
`line` is the resolved line or span; `candidates` is a comma list of lines, or `none`. `--repo` plus
`--sha` give a GitHub permalink in `note`; `--sha` alone gives the local form `<path>@<sha7>:<a>-<b>`;
neither → `-`. Exit 0 whenever a state was produced, 2 on a usage or IO error.

| State | Rule | Gate shows |
|---|---|---|
| `valid` | the quote matches at the stated line and side | `✓ 61` |
| `corrected` | not at the stated line, but exactly **one** match: first in the same file and side, else (no match in that file) in the target's whole diff. The resolved `line` (and `path`, if it changed) replace the stated ones | `⚠ line corrected 58 → 61` |
| `unresolved` | the stated line is inside a hunk of the file and the quote has no match, or has two or more matches (candidates = the match lines, or `none`). The resolver picks none | `✗ anchor unresolved — candidates: 12, 40` |
| `outside-diff` | no match anywhere in the diff AND the stated line is outside every hunk of that file (or the file is not in the diff). `note` = permalink `https://github.com/<o>/<r>/blob/<sha40>/<path>#L<a>-L<b>`, local targets `<path>@<sha7>:<a>-<b>` | `↗ outside diff — attach: suggested <n> / other line / PR-level / discard` |
| `chosen <n>` | line(s) picked by the user at the gate; `check` verifies they lie inside the diff | `✓ 40 (chosen)` |
| `n/a` | file or PR level by intent | `—` |

The `Anchor:` strings recorded in `proposed-review.md` and `final-review.md` are: `valid` ·
`corrected 58 → 61` · `unresolved (candidates: 12, 40)` (`candidates: none` when there are none) ·
`outside-diff` · `chosen 40` · `n/a`. The resolver never produces `chosen` or `n/a`.

## 4. Check — `review-anchor.sh check <run> <proposed-review.md|final-review.md>`

Re-resolves every location of the file against its diff and compares it with the recorded `Anchor:`.
The diff comes from the `diff` column of the Targets table in `context.md`; a missing scratch diff is
fetched again at the recorded SHAs.

| Exit | Meaning |
|---|---|
| 0 | every recorded anchor is consistent and nothing is pending |
| 1 | a recorded `Anchor:` disagrees with the re-resolution (the mismatching items are listed) |
| 2 | usage or IO error |
| 3 | an `unresolved`, or an undecided `outside-diff`, location on an item that is (or, in `proposed-review.md`, could be) published |

Scope of exit 3: in `proposed-review.md` any `unresolved` / `outside-diff` counts; in `final-review.md`
only items whose decision is `publish-new` or `question`. Publishing and confirmation stay blocked
while exit 3 is the result.

## 5. History locations

`history` keeps its own report format: it supplies only `path`, `line` or `start_line`, and `side`, and
no quotes. The consolidator writes the 1–3 `Quote:` lines by **copying them verbatim from the numbered
diff at the stated line and side** (stated line unchanged), then runs `review-anchor.sh resolve` like
for any other location. If the stated line is not in the numbered diff, no quote is written and the
resolver state (`outside-diff` or `unresolved`) is recorded. A quote is never invented.

## 6. Multiple locations

A finding may have a primary `Location` plus `Also at` places (same file, other files, other PRs of the
set), each with its own quote, anchor and `Fix:`. Identical fixes are written once under the primary as
`- Fix (applies to all N places): …`. The item's `Posting:` is `single` (one comment at the primary
listing every place; the default when fixes are equal) or `per-place` (one comment per place; the default
when fixes differ). Across PRs it is usually a `systemic` item: one comment per PR cross-referencing
the others.

## 7. Fingerprint

A fingerprint is the content-based identity of a finding or item across re-runs. It does NOT depend on
line numbers, so an issue keeps its identity when lines shift after a push.

**Hashing.** `.review-workflow/bin/review-accounting.sh fp "<key>"` prints `fp-` + 8 hex characters. The
key is normalized first (lowercase, trimmed, whitespace runs collapsed to one space); an empty key is a
usage error. The script computes the hash, never the model.

**Finding key** (built by the reviewer):

```
<owner/repo>:<path>:<symbol|file|pr>:<criterion>
```

- `<owner/repo>` is the target's repository. `<path>` is the repo-relative path (`-` for PR level).
- The third part is the enclosing symbol (function, class, constant) when there is one; else `file`;
  else `pr` for PR-level findings. Never a line number.
- `<criterion>` is the rule the finding rests on:

| Criterion form | Used by |
|---|---|
| `skill:<name>/<rule-slug>` | `skills` unit (and promoted skills) |
| `ac:<TICKET>#<n>` | `requirements` (ticket acceptance criterion `AC-n`) |
| `spec:<req-slug>` | `sdd` |
| `history:<rule-slug>` | `history` |
| `contract:<identifier>` | `integration` (API route, field, event, enum, flag, migration name) |
| `judgment:<slug>` | any reviewer, `basis: judgment` |

Slugs are lowercase `[a-z0-9-]`. A reviewer records the result on the finding:
`- Fingerprint: fp-1a2b3c4d  (key: acme/api:src/orders.ts:createOrder:skill:x/rule)`.

**Item fingerprint** (built by the consolidator):

- `finding` item: the fingerprint of its canonical source finding, plus the other sources':
  `- fp: fp-1a2b3c4d (also: fp-5e6f7a8b, fp-9c0d1e2f)`.
- `systemic` item: key `systemic:<set>:<cause-slug>`, hashed with `review-accounting.sh fp`.
- `conflict` item: key `conflict:<set>:<slug>`, hashed the same way.
- `<set>` is the set name (`PROJ-142`, or the `<owner>-<repo>-<pr>` slug).

**Matching across runs.** A previous item matches a current item when **any** fingerprint of one
(canonical or `also:`) equals **any** fingerprint of the other. The match sets the item's `Previous:`
class and the "previously discarded by user" hiding.

Machine-parsed grammar:

| Where | Regex |
|---|---|
| reviewer report | `^- Fingerprint: (fp-[0-9a-f]{8})( .*)?$` |
| proposed or final item | `^- fp: (fp-[0-9a-f]{8})( \(also: fp-[0-9a-f]{8}(, fp-[0-9a-f]{8})*\))?( · .*)?$` |
| final-review decision header | `### <n> · fp-<8 hex> · <decision> · <slug> …` |

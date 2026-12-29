# Template — reviewer report (`<run>/reviewers/…/<reviewer>.md`)

One report per unit (also for units preflight skips: a stub with `Status: skipped(<reason>)`).
Human-shareable markdown, **repo-relative paths only**, the shortest version that answers: what is it,
is it real, why does it matter, how to fix it. Copy the skeleton below; replace every `<…>`. Omit a
block when it does not apply (never leave placeholders).

## Skeleton

````markdown
# <reviewer> review — <slug | set PROJ-142>
- Status: completed | skipped(<reason>) | failed(<error>)
- Run: <run-id> · Heads: <slug>@<sha7>, …   [· Skills applied: a, b]
## Coverage
- Evaluated: … · Not evaluated: … · Limitations: … (unreadable sources, patch unavailable files)
## Findings
### S1 · Major · src/orders.ts:58-60
- Target: acme-api-298
- Basis: skill `x` "<rule>" | ticket AC-2 | spec R3 | history | contract | judgment — strength: strong|moderate|weak
- Location: acme-api-298 · src/orders.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
  - Quote: return total;
- Also at: acme-web-87 · src/cart.ts · RIGHT · 22 · line
  - Quote: return items.reduce(sum, 0);
- Evidence: acme/api@<sha7>:src/orders.ts:58, <link>
- Fingerprint: fp-1a2b3c4d  (key: acme/api:src/orders.ts:createOrder:skill:x/rule)
- Comment: ```issue: <self-contained Conventional Comment>```
- Why: <1 line>
- Fix: <bullet 1>; <bullet 2>
## Checked, no finding
- <one-liner>
````

## Rules

- **Finding shape**: a reviewer-local id (`<prefix><n>`, prefix from the manifest), a severity
  `Blocking|Major|Minor|Nit|Question`, a Basis with strength, at most 3 Evidence refs, a self-contained
  Conventional Comment (never mentions other reviewers, past reviews or "the team"), a 1-line Why, at
  most 2 Fix bullets, and a fingerprint from `.review-workflow/bin/review-accounting.sh fp "<key>"`
  (`formats/location.md` §7).
- **Locations** follow `formats/location.md`: copy line numbers and quotes from the NUMBERED diff, never
  count. `Anchor:` lines are never written by reviewers. `Target:` is required in set-scope reports for
  a finding that belongs to one target.
- **`basis: judgment`** findings are allowed, at lower strength.
- **Status**: `completed` (all inputs read), `skipped(<reason>)` (inputs unmet or no source; no
  findings, not an error), `failed(<error>)` (could not complete; never reads as "no findings").
- **Coverage / Not evaluated**: list unreadable sources and `patch unavailable` files there.
- No GitHub writes of any kind; every read goes through `.review-workflow/bin/gh-ro` or `git-ro`.

## Machine-parsed grammar

`review-accounting.sh`, the orchestrator's envelope check and the consolidator rely on exactly this.

| Element | Regex / rule |
|---|---|
| Status line (first `- Status:` line of the file) | `^- Status: (completed\|skipped\(.+\)\|failed\(.+\))$` |
| Finding header (inside `## Findings`) | `^### ([A-Z][0-9]+) · (Blocking\|Major\|Minor\|Nit\|Question)( · .*)?$` — group 1 is the finding id; the third segment is `path:lines`, `path` or `PR-level` |
| Unit of a report | from its path: `reviewers/<slug>/<reviewer>.md` → `<reviewer>@<slug>` (`skill-<name>.md` → `skill-<name>@<slug>`); `reviewers/<reviewer>.md` → `<reviewer>` |
| Source ref | `<unit>:<id>` (e.g. `skills@acme-api-298:S1`) |
| Findings of a `skipped` or `failed` report | none: they contribute nothing to accounting |
| Location / Quote / Anchor lines | `formats/location.md` |
| Fingerprint line | `^- Fingerprint: (fp-[0-9a-f]{8})( .*)?$` |

Units: `<reviewer>@<slug>` for target scope, `<reviewer>` for set scope, `skill-<name>@<slug>` for a
promoted skill (`<name>` slugified).

## History reports

`history` keeps its own report format (`pr-team-review` `references/report-format.md`) with ONE
addition so every report is parsed the same way: a status line immediately after the H1 and a blank line:

```
# Review — acme/api#298

- Status: completed

**Verdict: …**
```

The same status regex applies. Stub reports for `skipped` and `failed` use the skeleton above.

| Element | Regex / rule |
|---|---|
| History finding header | `^#### \[([0-9]+)\] (Blocking\|Major\|Minor\|Nit\|Question) · (.*)$` → finding id `H<N>` (prefix `H` from the manifest), severity group 2 |
| Location of a history finding | the row `\| N \| <Priority> \| <Kind> \| <File> \| <start_line> \| <line> \| <side> \| … \|` of its `## Findings at a glance` table; `—` in File and line means PR level, a File without a line means file level. There are no quotes (the consolidator derives them, `formats/location.md` §5) |
| Fingerprint | derived by the consolidator from the `Team rule` of the finding (criterion `history:<rule-slug>`); history reports carry none |

Because the item id in a history report is `[N]` and in the harness it is `H<N>`, Sources always cite
`history@<slug>:H<N>`.

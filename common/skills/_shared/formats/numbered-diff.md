# Numbered diff

A read-only view of a unified diff in which **every line carries its line number**, so reviewers copy
numbers and never count. Produced by `.review-workflow/bin/review-diff.sh number <in.patch>
<out.num.patch> [--slug S --base SHA --head SHA]` (a flag left out → `-`). Anchoring
(`review-anchor.sh`) always resolves against the RAW patch at the reviewed SHA; the numbered file is only
for reading.

Files: `<run>/.scratch/<slug>.patch` (raw) and `<run>/.scratch/<slug>.num.patch` (numbered); wip targets
keep the raw patch as `<run>/diff-<slug>.patch`.

## Layout

```
# numbered-diff v1 · <slug> · base <sha7> · head <sha7>
=== <path>  (<kind>)
@@ -a,b +c,d @@ <section>
<left> <right> |<marker> <text>
```

| Part | Exact rule |
|---|---|
| Header | one line: `# numbered-diff v1 · <slug> · base <sha7> · head <sha7>`; an unknown value is `-` |
| File marker | `=== <path>  (<kind>)` — two spaces before `(`. Renames: `=== <old> → <new>  (renamed)` |
| Kinds | `modified` · `added` · `deleted` · `renamed` · `binary — no lines` |
| Patch unavailable | `=== <path>  (<kind>, patch unavailable)` — the file is in the diff but GitHub returned no patch (size limit). No hunks follow; reviewers list it under "Not evaluated" |
| Hunk header | the original `@@ -a,b +c,d @@ <section>` line, verbatim |
| Line | `printf '%6s %6s \|%s %s'` = LEFT (old) line number right-aligned in 6 columns, one space, RIGHT (new) line number right-aligned in 6 columns, ` \|`, the marker (` ` context, `-` deleted, `+` added), one space, then the source text verbatim (tabs, trailing spaces and CR untouched) |
| Blank column | 6 spaces |
| Deleted line | LEFT only (cite side `LEFT`); RIGHT blank |
| Added line | RIGHT only (cite side `RIGHT`); LEFT blank |
| Context line | both numbers (cite side `RIGHT`) |
| No newline marker | `\ No newline at end of file` is copied verbatim after ` \|` with both columns blank |
| Pure rename, mode-only change, empty added file | marker line only, no hunks |

Numbering: LEFT starts at `-a` of the hunk header and advances on context and deleted lines; RIGHT
starts at `+c` and advances on context and added lines. Hunk and file marker lines start in column 0
with `@@` or `===`, so they never collide with a numbered line (which starts with a space or a digit).

Machine-parsed grammar:

| Line | Regex |
|---|---|
| header | `^# numbered-diff v1 · ([^ ]+) · base ([^ ]+) · head ([^ ]+)$` |
| file marker | `^=== (.+)  \((modified\|added\|deleted\|renamed\|binary — no lines)(, patch unavailable)?\)$` |
| numbered line | `^( {6}\|[ 0-9]{5}[0-9]) ( {6}\|[ 0-9]{5}[0-9]) \|(.*)$` |

## Example

```
# numbered-diff v1 · acme-api-298 · base 1a2b3c4 · head 5d6e7f8
=== src/orders.ts  (modified)
@@ -40,5 +40,7 @@ createOrder
    40     40 |  const a = 1;
    41        |- const b = 2;
           41 |+ const b = 3;
           42 |+ const c = 4;
           43 |+ const d = 5;
    42     44 |  const e = 6;
=== src/big.ts  (modified, patch unavailable)
```

## Citing from a numbered diff

Copy the number from the RIGHT column for added and context lines (`RIGHT`), from the LEFT column for
deleted lines (`LEFT`). Copy the line text as the verbatim `Quote:` (the text after `|<marker> `). See
`location.md`.

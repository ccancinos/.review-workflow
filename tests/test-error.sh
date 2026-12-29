#!/bin/bash
# tests/test-error.sh — error records and the fix list (lib/rw-error.sh and bin/review-error.sh).
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-error

LIB="$T_HARNESS/bin/lib/rw-error.sh"
CLI="$T_HARNESS/bin/review-error.sh"

[ -f "$LIB" ] || { t_fail "T-ERR-0 bin/lib/rw-error.sh exists"; t_done; }
[ -f "$CLI" ] || { t_fail "T-ERR-0 bin/review-error.sh exists"; t_done; }

# rwe FN ARGS… : source the library in a fresh bash (fixed clock) and call FN.
rwe() { t_run -- env RW_NOW="${CLOCK:-2026-12-08T11:05}" /bin/bash -c '. "$0" && "$@"' "$LIB" "$@"; }
# cli ARGS… : run the CLI (fixed clock).
cli() { t_run -- env RW_NOW="${CLOCK:-2026-12-08T11:05}" /bin/bash "$CLI" "$@"; }

W="$(t_tmp)"
F="$W/final-review.md"

# ---- sourcing is silent ---------------------------------------------------------------------
t_run -- /bin/bash -c '. "$0"' "$LIB"
t_eq "T-ERR-1 sourcing rw-error.sh prints nothing" "" "$T_OUT$T_ERR"

# ---- record format ----------------------------------------------------------------------------
rwe rw_error_append "$F" --kind publish --scope acme-api-298 \
  --what "GitHub rejected the review — nothing was posted for acme-api-298" \
  --why 'HTTP 422 "Validation Failed: line must be part of the diff"' \
  --posted "acme-api-298 nothing · acme-web-87 review https://example.test/r/1 + 1 reply" \
  --fix "auto:Item 3: line 58 → 61 (unique quote match)" \
  --fix "you:Item 5: quote not found — pick line / re-anchor / edit / discard" \
  --next 'reply "fix what you can", "fix 1,2", or answer the [you] items'
t_rc "T-ERR-2 append to a new file succeeds" 0
expected_record='### E1 · publish · acme-api-298 · 2026-12-08T11:05
- What: GitHub rejected the review — nothing was posted for acme-api-298
- Why: HTTP 422 "Validation Failed: line must be part of the diff"
- Posted: acme-api-298 nothing · acme-web-87 review https://example.test/r/1 + 1 reply
- Fix:
  - [ ] 1 [auto] Item 3: line 58 → 61 (unique quote match)
  - [ ] 2 [you] Item 5: quote not found — pick line / re-anchor / edit / discard
- Next: reply "fix what you can", "fix 1,2", or answer the [you] items'
t_eq "T-ERR-2 record is printed (What/Why/Posted/Fix/Next, [auto]/[you] tags)" "$expected_record" "$T_OUT"
t_eq "T-ERR-2 file = '## Errors' heading + the same record" "## Errors

$expected_record" "$(cat "$F")"

# ---- raw message kept verbatim ----------------------------------------------------------------
RAW='422 Validation Failed: pull_request_review_thread.line "x" must be part of the diff \ & [1] $HOME `id`'
rwe rw_error_append "$F" --kind publish --scope acme-web-87 --what "GitHub rejected the review" \
  --why "A comment position is outside the diff" --raw "$RAW" --posted "nothing" \
  --fix "you:Re-anchor item 7" --next "answer the [you] item"
t_rc "T-ERR-3 append with --raw succeeds" 0
if grep -qxF -- "  - Raw: $RAW" "$F"; then t_pass "T-ERR-3 --raw kept verbatim on its own line"; else t_fail "T-ERR-3 --raw kept verbatim on its own line"; fi
t_contains "T-ERR-3 Why line still present" "$(cat "$F")" "- Why: A comment position is outside the diff"

# ---- ids and sequential fix numbers -----------------------------------------------------------
t_contains "T-ERR-4 second record is E2" "$(cat "$F")" "### E2 · publish · acme-web-87 · 2026-12-08T11:05"
t_eq "T-ERR-4 fix numbers are sequential per file (3 after 1,2)" "3" "$(grep -E '^  - \[ \] [0-9]+ ' "$F" | sed -E 's/^  - \[ \] ([0-9]+) .*/\1/' | tail -1)"
t_eq "T-ERR-4 only one '## Errors' heading" "1" "$(grep -cx '## Errors' "$F")"

# ---- open ---------------------------------------------------------------------------------------
rwe rw_error_open "$F"
t_rc "T-ERR-5 open succeeds" 0
t_eq "T-ERR-5 open lists 'n [tag] text' for every open fix" "1 [auto] Item 3: line 58 → 61 (unique quote match)
2 [you] Item 5: quote not found — pick line / re-anchor / edit / discard
3 [you] Re-anchor item 7" "$T_OUT"

# ---- resolve ----------------------------------------------------------------------------------
CLOCK=2026-12-08T11:07 rwe rw_error_resolve "$F" 1 --note "applied via review-anchor.sh"
t_rc "T-ERR-6 resolve fix 1" 0
t_contains "T-ERR-6 fix marked done with stamp and note" "$(cat "$F")" \
  "  - [x] 1 [auto] Item 3: line 58 → 61 (unique quote match) — resolved 2026-12-08T11:07: applied via review-anchor.sh"
rwe rw_error_open "$F"
t_eq "T-ERR-6 open no longer lists the resolved fix" "2 [you] Item 5: quote not found — pick line / re-anchor / edit / discard
3 [you] Re-anchor item 7" "$T_OUT"
rwe rw_error_resolve "$F" 3
t_rc "T-ERR-6 resolve a fix of another record, no note" 0
t_contains "T-ERR-6 stamp without note" "$(cat "$F")" "  - [x] 3 [you] Re-anchor item 7 — resolved 2026-12-08T11:05"
rwe rw_error_resolve "$F" 1
t_rc "T-ERR-6 resolving an already resolved fix → exit 2" 2
rwe rw_error_resolve "$F" 99
t_rc "T-ERR-6 resolving an unknown fix → exit 2" 2
rwe rw_error_resolve "$F" abc
t_rc "T-ERR-6 non-numeric fix number → exit 2" 2

# numbers are never reused, even after resolution
rwe rw_error_append "$F" --kind anchor --scope acme-web-87 --what "Anchor changed" --why "quote moved" \
  --fix "auto:Item 3: line 61 → 63" --next "fix 5"
t_contains "T-ERR-7 fix numbers keep counting after resolutions" "$(cat "$F")" "  - [ ] 4 [auto] Item 3: line 61 → 63"
t_contains "T-ERR-7 third record is E3" "$(cat "$F")" "### E3 · anchor · acme-web-87 · 2026-12-08T11:05"

# ---- placement under '## Errors' --------------------------------------------------------------
F2="$W/context.md"
cat >"$F2" <<'EOF'
# Context — PROJ-142
## Plan
| unit | agent |
## Errors
## Notes
keep me
EOF
rwe rw_error_append "$F2" --kind access --scope jira --what "Jira unreachable" --why "network timeout" \
  --fix "you:continue without Jira" --next "reply with your choice"
t_rc "T-ERR-8 append into an existing file" 0
t_eq "T-ERR-8 record inserted under '## Errors', before the next '## ' section" "# Context — PROJ-142
## Plan
| unit | agent |
## Errors

### E1 · access · jira · 2026-12-08T11:05
- What: Jira unreachable
- Why: network timeout
- Posted: n/a
- Fix:
  - [ ] 1 [you] continue without Jira
- Next: reply with your choice
## Notes
keep me" "$(cat "$F2")"

F3="$W/plain.md"
printf '# Final review\n- status: confirmed\n' >"$F3"
rwe rw_error_append "$F3" --kind template --scope reviewers/skills.md --what "Report breaks the template" --why "missing Status line"
t_rc "T-ERR-9 file without '## Errors' gets the heading appended" 0
t_eq "T-ERR-9 heading added once, original text intact, no fixes → 'Fix: none'" "# Final review
- status: confirmed

## Errors

### E1 · template · reviewers/skills.md · 2026-12-08T11:05
- What: Report breaks the template
- Why: missing Status line
- Posted: n/a
- Fix: none
- Next: none — no fix available" "$(cat "$F3")"

# ---- kinds and validation ---------------------------------------------------------------------
for k in publish preflight access reviewer template accounting anchor; do
  rwe rw_error_append "$W/kinds.md" --kind "$k" --scope s --what w --why y
  t_rc "T-ERR-10 kind '$k' accepted" 0
done
t_eq "T-ERR-10 seven records written" "7" "$(grep -c '^### E' "$W/kinds.md")"

NF="$W/never.md"
rwe rw_error_append "$NF" --kind bogus --scope s --what w --why y
t_rc "T-ERR-11 unknown kind → exit 2" 2
t_ok "T-ERR-11 file not created on a refused append" test ! -e "$NF"
rwe rw_error_append "$NF" --kind publish --scope s --what w --why y --fix "maybe:x"
t_rc "T-ERR-11 fix tag other than auto/you → exit 2" 2
rwe rw_error_append "$NF" --kind publish --scope s --why y
t_rc "T-ERR-11 missing --what → exit 2" 2
rwe rw_error_append "$NF" --kind publish --what w --why y
t_rc "T-ERR-11 missing --scope → exit 2" 2
rwe rw_error_append "$NF" --kind publish --scope s --what w
t_rc "T-ERR-11 missing --why and --raw → exit 2" 2
rwe rw_error_append "$NF" --kind publish --scope s --what w --why y --nope z
t_rc "T-ERR-11 unknown option → exit 2" 2
rwe rw_error_append "$NF" --kind publish --scope s --what w --why y --fix "autofix"
t_rc "T-ERR-11 fix without a tag prefix → exit 2" 2
t_ok "T-ERR-11 file still absent after all refused appends" test ! -e "$NF"

rwe rw_error_append "$W/rawonly.md" --kind publish --scope s --what w --raw "502 Bad Gateway"
t_rc "T-ERR-12 --raw alone is enough for Why" 0
t_contains "T-ERR-12 Why falls back to the raw text" "$(cat "$W/rawonly.md")" "- Why: 502 Bad Gateway"

rwe rw_error_append "$W/fold.md" --kind reviewer --scope history@acme-api-298 --what "line one
line two" --why "y" --raw "500 first
second"
t_contains "T-ERR-12 newlines in values are folded to one space (what)" "$(cat "$W/fold.md")" "- What: line one line two"
t_contains "T-ERR-12 newlines in values are folded to one space (raw)" "$(cat "$W/fold.md")" "  - Raw: 500 first second"

rwe rw_error_open "$W/missing.md"
t_rc "T-ERR-13 open on a missing file → exit 2" 2
rwe rw_error_open "$F3"
t_rc "T-ERR-13 open on a file with no open fixes → exit 0" 0
t_eq "T-ERR-13 open prints nothing when no fix is open" "" "$T_OUT"
rwe rw_error_resolve "$W/missing.md" 1
t_rc "T-ERR-13 resolve on a missing file → exit 2" 2

# ---- CLI --------------------------------------------------------------------------------------
C="$W/cli.md"
cli append "$C" --kind anchor --scope acme-web-87 --what "Anchor moved" --why "quote found once elsewhere" \
  --posted "nothing" --fix "auto:Item 2: 58 → 61" --fix "you:Item 4: pick a line" --next "fix what you can"
t_rc "T-ERR-14 CLI append" 0
t_contains "T-ERR-14 CLI append prints the record" "$T_OUT" "### E1 · anchor · acme-web-87 · 2026-12-08T11:05"
cli open "$C"
t_rc "T-ERR-14 CLI open" 0
t_eq "T-ERR-14 CLI open output" "1 [auto] Item 2: 58 → 61
2 [you] Item 4: pick a line" "$T_OUT"
cli resolve "$C" 1 --note done
t_rc "T-ERR-14 CLI resolve" 0
cli open "$C"
t_eq "T-ERR-14 CLI open after resolve" "2 [you] Item 4: pick a line" "$T_OUT"
cli resolve "$C" 1
t_rc "T-ERR-14 CLI resolve of a resolved fix → 2" 2
cli
t_rc "T-ERR-14 CLI without a subcommand → 2" 2
t_contains "T-ERR-14 CLI usage on stderr" "$T_ERR" "usage"
cli frobnicate "$C"
t_rc "T-ERR-14 CLI unknown subcommand → 2" 2
cli append "$C" --kind nope --scope s --what w --why y
t_rc "T-ERR-14 CLI propagates exit 2 for an unknown kind" 2

# The CLI must be callable by the harness-relative path from ROOT (conventions: exact-path rule).
ws="$(t_workspace)"
cd "$ws"
printf '# ctx\n' >"$ws/ctx.md"
t_run -- env RW_NOW=2026-12-08T11:05 .review-workflow/bin/review-error.sh append ctx.md --kind access --scope jira --what w --why y
t_rc "T-ERR-15 .review-workflow/bin/review-error.sh works from ROOT" 0
t_contains "T-ERR-15 record written" "$(cat "$ws/ctx.md")" "### E1 · access · jira"
cd "$HERE"

# ---- help and CLI usage errors ----------------------------------------------------------------
cli --help
t_rc "T-ERR-17 --help exits 0" 0
t_contains "T-ERR-17 --help prints the header on stdout" "$T_OUT" "review-error.sh resolve FILE N"
t_contains "T-ERR-17 --help names the kinds" "$T_OUT" "template accounting anchor"
t_not_contains "T-ERR-17 --help does not print the shebang" "$T_OUT" "#!/bin/bash"
t_eq "T-ERR-17 --help prints nothing on stderr" "" "$T_ERR"
cli -h
t_rc "T-ERR-17 -h exits 0" 0
cli append
t_rc "T-ERR-17 append without a file → 2" 2
t_contains "T-ERR-17 a usage error prints the header on stderr" "$T_ERR" "review-error.sh open"
t_eq "T-ERR-17 a usage error prints nothing on stdout" "" "$T_OUT"
cli open
t_rc "T-ERR-17 open without a file → 2" 2
cli open "$C" extra
t_rc "T-ERR-17 open with two arguments → 2" 2
cli resolve "$C"
t_rc "T-ERR-17 resolve without a fix number → 2" 2
cli frobnicate "$C"
t_contains "T-ERR-17 an unknown subcommand is named on stderr" "$T_ERR" "unknown subcommand 'frobnicate'"
cli open "$W/missing.md"
t_rc "T-ERR-17 open of a missing file → 2" 2

# ---- resolve: unknown and repeated fix numbers (CLI), file untouched on refusal ----------------
R1="$W/resolve.md"
cli append "$R1" --kind reviewer --scope history@acme-api-298 --what "Report broken" --why "no Status" \
  --fix "auto:Re-run history" --fix "you:Check the memory path"
before="$(shasum "$R1" | awk '{print $1}')"
cli resolve "$R1" 7
t_rc "T-ERR-18 resolve of an unknown fix number → 2" 2
t_contains "T-ERR-18 …and the error says the fix is not open" "$T_ERR" "fix 7 is not open"
cli resolve "$R1" 1 --note x
cli resolve "$R1" 1
t_rc "T-ERR-18 resolve twice → 2" 2
t_contains "T-ERR-18 …and the error says the fix is not open" "$T_ERR" "fix 1 is not open"
after_once="$(shasum "$R1" | awk '{print $1}')"
cli resolve "$R1" 1 --note again
t_eq "T-ERR-18 the refused second resolve leaves the file as it was" "$after_once" "$(shasum "$R1" | awk '{print $1}')"
if [ "$before" != "$after_once" ]; then t_pass "T-ERR-18 the first resolve did change the file"; else t_fail "T-ERR-18 the first resolve did change the file"; fi
cli resolve "$R1" 2 --bogus
t_rc "T-ERR-18 resolve with an unknown option → 2" 2
cli resolve "$R1" 2 --note
t_rc "T-ERR-18 resolve with --note and no value → 2" 2
cli resolve "$R1" 0
t_rc "T-ERR-18 fix number 0 is never open → 2" 2
cli resolve "$R1" -1
t_rc "T-ERR-18 a negative fix number → 2" 2
t_eq "T-ERR-18 the open list still holds only fix 2" "2 [you] Check the memory path" "$(cli open "$R1" >/dev/null; printf '%s' "$T_OUT")"

# a note with backslashes, ampersands and quotes is written verbatim
cli resolve "$R1" 2 --note 'kept \n as-is & "quoted" \\ done'
t_rc "T-ERR-19 resolve with a hostile note → 0" 0
t_contains "T-ERR-19 the note is verbatim (no escape processing, no & expansion)" "$(cat "$R1")" '— resolved 2026-12-08T11:05: kept \n as-is & "quoted" \\ done'

# ---- numbering across kinds, and the default Next line ----------------------------------------
N="$W/numbering.md"
cli append "$N" --kind preflight --scope jira --what "Jira down" --why "timeout"
t_contains "T-ERR-20 no fix → Next says no fix is available" "$T_OUT" "- Next: none — no fix available"
t_contains "T-ERR-20 no fix → 'Fix: none'" "$T_OUT" "- Fix: none"
cli append "$N" --kind access --scope acme-api-298 --what "No account" --why "gh not logged in" --fix "you:Log in"
t_contains "T-ERR-20 one fix → default Next names fix 1 only" "$T_OUT" '- Next: reply "fix what you can", "fix 1", or answer the [you] items; I re-validate and show only the changes'
t_contains "T-ERR-20 record numbers continue across kinds (E2)" "$T_OUT" "### E2 · access · acme-api-298"
cli append "$N" --kind anchor --scope acme-web-87 --what "Moved" --why "quote moved" --fix "auto:A" --fix "auto:B" --fix "you:C"
t_contains "T-ERR-20 three fixes → default Next names the first two (2,3)" "$T_OUT" '"fix 2,3"'
t_contains "T-ERR-20 fix numbers continue across kinds (2, 3, 4)" "$T_OUT" "  - [ ] 4 [you] C"
t_eq "T-ERR-20 three records in the file" "3" "$(grep -c '^### E' "$N")"
t_eq "T-ERR-20 open lists the fixes of every kind in order" "1 [you] Log in
2 [auto] A
3 [auto] B
4 [you] C" "$(cli open "$N" >/dev/null; printf '%s' "$T_OUT")"
cli append "$N" --kind template --scope s --what w --why y --fix "you:D" --next ""
t_contains "T-ERR-20 an explicit empty --next is kept as given" "$T_OUT" "- Next: "
t_not_contains "T-ERR-20 …and the default text is not added" "$T_OUT" "fix what you can"
cli append "$N" --kind template --scope s --what w --why y --fix "you:multi
line fix"
t_contains "T-ERR-20 a fix text is folded to one line" "$T_OUT" "[you] multi line fix"

# ---- option errors ----------------------------------------------------------------------------
NF2="$W/never2.md"
for option in --kind --scope --what --why --raw --posted --next --fix; do
  cli append "$NF2" --kind publish --scope s --what w --why y "$option"
  t_rc "T-ERR-21 append: $option without a value → 2" 2
done
t_ok "T-ERR-21 nothing was written by the refused appends" test ! -e "$NF2"
mkdir "$W/adir"
cli append "$W/adir" --kind publish --scope s --what w --why y
t_rc "T-ERR-21 append to a directory → 2" 2
t_contains "T-ERR-21 …and the error says it is not a regular file" "$T_ERR" "not a regular file"
rwe rw_error_append
t_rc "T-ERR-21 the library: append without a file → 2" 2
rwe rw_error_resolve "$R1"
t_rc "T-ERR-21 the library: resolve without a fix number → 2" 2

# ---- placement: existing files ----------------------------------------------------------------
E1="$W/no-newline.md"
printf '# Context' >"$E1"
cli append "$E1" --kind access --scope jira --what w --why y
t_eq "T-ERR-22 a file without a trailing newline gets the section on its own line" "# Context

## Errors

$(printf '%s' "$T_OUT")" "$(cat "$E1")"
E2="$W/empty.md"
: >"$E2"
cli append "$E2" --kind access --scope jira --what w --why y
t_rc "T-ERR-22 append to an empty existing file → 0" 0
t_eq "T-ERR-22 an empty file gets one '## Errors' heading" "1" "$(grep -cx '## Errors' "$E2")"
E3="$W/fenced.md"
cat >"$E3" <<'EOF'
# Final review
```
## Errors
### E9 · publish · x · 2026-01-01T00:00
  - [ ] 9 [you] example inside a fence
```
EOF
cli append "$E3" --kind access --scope jira --what w --why y --fix "you:real fix"
t_contains "T-ERR-23 a fenced '### E9' does not move the numbering (E1)" "$T_OUT" "### E1 · access · jira"
t_contains "T-ERR-23 a fenced fix number does not move the fix numbering (1)" "$T_OUT" "  - [ ] 1 [you] real fix"
t_eq "T-ERR-23 a fenced '## Errors' is not the section: a real heading is appended" "2" "$(grep -cx '## Errors' "$E3")"
cli open "$E3"
t_eq "T-ERR-23 open ignores fenced fix lines" "1 [you] real fix" "$T_OUT"
cli resolve "$E3" 9
t_rc "T-ERR-23 resolve does not see a fenced fix → 2" 2

# ---- temp files -------------------------------------------------------------------------------
tmp_root="$(t_tmp)"
t_run -- env TMPDIR="$tmp_root" RW_NOW=2026-12-08T11:05 /bin/bash "$CLI" append "$W/tmpcheck.md" --kind access --scope jira --what w --why y --fix "you:x"
t_rc "T-ERR-24 append with its own TMPDIR → 0" 0
t_run -- env TMPDIR="$tmp_root" RW_NOW=2026-12-08T11:05 /bin/bash "$CLI" append "$W/tmpcheck.md" --kind access --scope jira --what w --why y
t_run -- env TMPDIR="$tmp_root" RW_NOW=2026-12-08T11:05 /bin/bash "$CLI" resolve "$W/tmpcheck.md" 1
t_rc "T-ERR-24 resolve with its own TMPDIR → 0" 0
t_eq "T-ERR-24 append and resolve leave no temp file behind" "" "$(ls -A "$tmp_root")"

# ---- lint -------------------------------------------------------------------------------------
hits="$(grep -nE 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\[\[ -v ' "$LIB" "$CLI" | wc -l | tr -d ' ')"
t_eq "T-ERR-16 no bash>3.2 constructs" "0" "$hits"
t_run -- /bin/bash -n "$LIB"
t_rc "T-ERR-16 rw-error.sh parses" 0
t_run -- /bin/bash -n "$CLI"
t_rc "T-ERR-16 review-error.sh parses" 0

t_done

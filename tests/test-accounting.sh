#!/bin/bash
# tests/test-accounting.sh — bin/review-accounting.sh inventory and check (the fp subcommand: test-fp.sh).
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-accounting

RA="$T_HARNESS/bin/review-accounting.sh"
FIX="$T_TESTS/fixtures/accounting/run-ok"
[ -f "$RA" ] || { t_fail "T-ACC-0 bin/review-accounting.sh exists"; t_done; }

# ---- help -------------------------------------------------------------------------------------
t_run -- "$RA" --help
t_rc "T-ACC-21 --help exits 0" 0
t_contains "T-ACC-21 --help prints the header on stdout (inventory)" "$T_OUT" "review-accounting.sh inventory <run>"
t_contains "T-ACC-21 --help names the check subcommand" "$T_OUT" "review-accounting.sh check <run>"
t_contains "T-ACC-21 --help names the fp subcommand" "$T_OUT" "review-accounting.sh fp"
t_not_contains "T-ACC-21 --help does not print the shebang" "$T_OUT" "#!/bin/bash"
t_eq "T-ACC-21 --help prints nothing on stderr" "" "$T_ERR"
t_run -- "$RA" -h
t_rc "T-ACC-21 -h exits 0" 0
t_run -- "$RA" bogus
t_rc "T-ACC-21 an unknown subcommand is a usage error → 2" 2
t_contains "T-ACC-21 a usage error prints the header on stderr" "$T_ERR" "review-accounting.sh check <run>"
t_eq "T-ACC-21 a usage error prints nothing on stdout" "" "$T_OUT"

# fresh copy of the fixture run: newrun → prints its path
newrun() {
  local d
  d="$(t_tmp)" || return 1
  cp -R "$FIX/." "$d/"
  printf '%s\n' "$d"
}

# ---- inventory --------------------------------------------------------------------------------
run="$(newrun)"
t_run -- "$RA" inventory "$run"
t_rc "T-ACC-1 inventory exits 0" 0
inv_sorted="$(printf '%s\n' "$T_OUT" | LC_ALL=C sort)"
exp="history@acme-api-298:H1
history@acme-api-298:H2
history@acme-api-298:H3
requirements:R1
requirements:R2
sdd:D1
skill-react-19@acme-web-87:S1
skills@acme-api-298:S1
skills@acme-api-298:S2
skills@acme-api-298:S3
skills@acme-web-87:S1
skills@acme-web-87:S2"
t_eq "T-ACC-1 inventory = target-scope, set-scope, promoted-skill and v8 (H<N>) units" "$exp" "$inv_sorted"
t_not_contains "T-ACC-2 failed report contributes no findings" "$T_OUT" "integration"
t_not_contains "T-ACC-3 finding headers inside code fences are ignored (S9)" "$T_OUT" ":S9"
t_not_contains "T-ACC-3 v8 headers inside code fences are ignored (H9)" "$T_OUT" ":H9"
t_eq "T-ACC-1 inventory has no duplicates" "12" "$(printf '%s\n' "$T_OUT" | LC_ALL=C sort -u | wc -l | tr -d ' ')"

t_run -- "$RA" inventory "$run/nope"
t_rc "T-ACC-1 inventory of a missing run → 2" 2
t_run -- "$RA" inventory
t_rc "T-ACC-1 inventory without a run → 2" 2
t_run -- "$RA" inventory "$run" extra
t_rc "T-ACC-22 inventory with two arguments → 2" 2
t_run -- "$RA" inventory "$(t_tmp)"
t_rc "T-ACC-22 inventory of a folder without reviewers/ → 2" 2
t_contains "T-ACC-22 …and says which folder lacks it" "$T_ERR" "no reviewers/ folder"
t_run -- "$RA" inventory "$run/nope"
t_contains "T-ACC-22 a missing run folder is named in the error" "$T_ERR" "run folder not found"

# empty reviewers/: nothing to list, still exit 0
empty_run="$(t_tmp)"
mkdir -p "$empty_run/reviewers"
t_run -- "$RA" inventory "$empty_run"
t_rc "T-ACC-23 inventory of an empty reviewers/ → 0" 0
t_eq "T-ACC-23 …and prints nothing" "" "$T_OUT"

# a duplicate finding id inside one report is listed once and warned about
dup_run="$(t_tmp)"
mkdir -p "$dup_run/reviewers"
printf '# skills review\n- Status: completed\n## Findings\n### S1 · Minor · a.ts:1\n### S1 · Major · a.ts:2\n### S2 · Nit · a.ts:3\n' >"$dup_run/reviewers/skills.md"
t_run -- "$RA" inventory "$dup_run"
t_eq "T-ACC-24 duplicate id listed once" "skills:S1
skills:S2" "$T_OUT"
t_contains "T-ACC-24 duplicate id warns on stderr" "$T_ERR" "duplicate finding id S1"

# CRLF reports are read like LF reports; only reviewers/*.md and reviewers/*/*.md are reports
crlf_run="$(t_tmp)"
mkdir -p "$crlf_run/reviewers/acme-api-298" "$crlf_run/reviewers/acme-api-298/deep"
printf '# skills review\r\n- Status: completed\r\n## Findings\r\n### S1 · Minor · a.ts:1\r\n' >"$crlf_run/reviewers/skills.md"
printf '# note\n- Status: completed\n## Findings\n### S9 · Minor · a.ts:1\n' >"$crlf_run/reviewers/notes.txt"
printf '# deep\n- Status: completed\n## Findings\n### S8 · Minor · a.ts:1\n' >"$crlf_run/reviewers/acme-api-298/deep/x.md"
printf '# history\n- Status: completed\n#### [1] Major · x\n' >"$crlf_run/reviewers/acme-api-298/history.md"
t_run -- "$RA" inventory "$crlf_run"
t_eq "T-ACC-25 CRLF report read; .txt and deeper folders are not reports; order = sorted paths" "history@acme-api-298:H1
skills:S1" "$T_OUT"
t_eq "T-ACC-25 a CRLF Status line is a completed status (no warning)" "" "$T_ERR"

# skipped stub with a body that mentions findings: nothing counted
printf '# sdd review — set PROJ-142\n- Status: skipped(no SDD change)\n## Findings\n### D7 · Minor · x\n' >"$run/reviewers/sdd.md"
t_run -- "$RA" inventory "$run"
t_not_contains "T-ACC-2 skipped report contributes no findings" "$T_OUT" "sdd:"
# set-scope stub files and empty findings
printf '# integration review — set PROJ-142\n- Status: skipped(1 target)\n## Findings\n' >"$run/reviewers/integration.md"
t_rc "T-ACC-2 skipped stubs are fine" 0

# a report with no Status line: findings still counted (never silently dropped) + warning
printf '# sdd review — set PROJ-142\n## Findings\n### D1 · Minor · src/cart.ts:22\n' >"$run/reviewers/sdd.md"
t_run -- "$RA" inventory "$run"
t_contains "T-ACC-2 missing status counts as completed" "$T_OUT" "sdd:D1"
t_contains "T-ACC-2 missing status warns on stderr" "$T_ERR" "Status"

# ---- check: all accounted ---------------------------------------------------------------------
run="$(newrun)"
t_run -- "$RA" check "$run"
t_rc "T-ACC-4 12 findings all sourced or discarded → 0" 0
t_eq "T-ACC-4 Accounting line" "Accounting: 12/12 findings cited or discarded · 0 unknown" "$T_OUT"

# ---- missing ----------------------------------------------------------------------------------
run="$(newrun)"
grep -v 'skills@acme-api-298:S3' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-5 a finding neither cited nor discarded → 1" 1
t_contains "T-ACC-5 missing: lists it" "$T_OUT" "missing: skills@acme-api-298:S3"
t_contains "T-ACC-5 Accounting line counts 11/12" "$T_OUT" "Accounting: 11/12 findings cited or discarded · 0 unknown"
t_not_contains "T-ACC-5 no unknown/unsourced noise" "$T_OUT" "unknown:"

# ---- unknown ----------------------------------------------------------------------------------
run="$(newrun)"
sed 's/^- Sources: skills@acme-web-87:S2$/- Sources: skills@acme-web-87:S2, skills@acme-web-87:S7/' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-6 unknown cited id → 1" 1
t_contains "T-ACC-6 unknown: lists it" "$T_OUT" "unknown: skills@acme-web-87:S7"
t_contains "T-ACC-6 Accounting line shows 1 unknown" "$T_OUT" "· 1 unknown"
# an id cited from a failed reviewer is unknown too (it has no findings)
run="$(newrun)"
sed 's/^- Sources: sdd:D1, history@acme-api-298:H3$/- Sources: sdd:D1, history@acme-api-298:H3, integration:I1/' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_contains "T-ACC-6 citing a finding of a failed report → unknown" "$T_OUT" "unknown: integration:I1"
# unknown in Discarded
run="$(newrun)"
sed 's/^## Discarded$/&\n- skills@acme-api-298:S8 — made up/' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_contains "T-ACC-6 unknown ref under Discarded → unknown" "$T_OUT" "unknown: skills@acme-api-298:S8"
t_rc "T-ACC-6 …exit 1" 1

# ---- unsourced --------------------------------------------------------------------------------
run="$(newrun)"
grep -v '^- Sources: history@acme-api-298:H2$' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-7 item without Sources → 1" 1
t_contains "T-ACC-7 unsourced: lists the item number" "$T_OUT" "unsourced: 3"
t_contains "T-ACC-7 its finding is also missing" "$T_OUT" "missing: history@acme-api-298:H2"
# empty Sources line
run="$(newrun)"
sed 's/^- Sources: history@acme-api-298:H2$/- Sources: /' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_contains "T-ACC-7 empty Sources line is unsourced" "$T_OUT" "unsourced: 3"
# invented item with sources of nothing at all
run="$(newrun)"
{
  sed '/^## Hidden/,$d' "$run/proposed-review.md"
  printf '#### 6 · finding · Major · confidence: low\n- fp: fp-dddddddd\n- Comment: ```issue: invented```\n'
  sed -n '/^## Hidden/,$p' "$run/proposed-review.md"
} >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_contains "T-ACC-7 invented item (no Sources) → unsourced: 6" "$T_OUT" "unsourced: 6"
t_rc "T-ACC-7 …exit 1" 1

# ---- Sources inside fences and Hidden section -------------------------------------------------
run="$(newrun)"
sed 's/^- Sources: skills@acme-web-87:S2$/- Sources: skills@acme-web-87:S2\n- Comment:\n  ```\n  - Sources: skills@acme-web-87:S9\n  ```/' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-8 Sources text inside a code fence is ignored" 0
run="$(newrun)"
grep -v 'requirements:R2 — ' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
sed 's/^## Hidden — previously discarded by user$/&\n- requirements:R2 — previously discarded by user in run 2026-12-01T0900/' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-8 a finding listed under Hidden counts as accounted" 0

# ---- locations: dropped / downgraded by the consolidator (D-FU-25) ----------------------------
# mut RUN SED-EXPR: edit proposed-review.md in place
mut() { sed "$2" "$1/proposed-review.md" >"$1/p.tmp" && mv "$1/p.tmp" "$1/proposed-review.md"; }
# del_loc RUN REGEX: delete one `- Location:`/`- Also at:` line (regex on the whole line) and its nested lines
del_loc() {
  awk -v re="$2" '
    skip && /^  - / { next }
    { skip = 0 }
    $0 ~ re { skip = 1; next }
    { print }' "$1/proposed-review.md" >"$1/p.tmp" && mv "$1/p.tmp" "$1/proposed-review.md"
}
# set_locs RUN ITEM [LINE…]: replace every Location/Also at block of an item by the given lines
set_locs() {
  local run="$1" item="$2" lines
  shift 2
  lines="$(printf '%s\n' "$@")"
  awk -v item="$item" -v lines="$lines" '
    $0 ~ "^#### " item " · " { i = 1; done = 0; print; next }
    /^#### / { i = 0 }
    i && /^- (Location|Also at): / { skip = 1; if (!done) { if (lines != "") print lines; done = 1 } ; next }
    skip && /^  - / { next }
    { skip = 0; print }' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
}

run="$(newrun)"
t_run -- "$RA" check "$run"
t_rc "T-ACC-11 baseline: line-level places kept (primary, Also at, history row, collapse), file-level and discarded sources never flagged → 0" 0
t_not_contains "T-ACC-11 baseline prints no dropped:" "$T_OUT" "dropped:"
t_not_contains "T-ACC-11 baseline prints no downgraded:" "$T_OUT" "downgraded:"

# primary location removed from item 2 (sources H1 history row + S1 report) → dropped
run="$(newrun)"
set_locs "$run" 2
t_run -- "$RA" check "$run"
t_rc "T-ACC-12 item loses its line-level location → 1" 1
t_contains "T-ACC-12 dropped: names the item, the history finding (glance row) and the place" "$T_OUT" "dropped: #2 history@acme-api-298:H1 → acme-api-298 · src/orders.ts · RIGHT · 58-60"
t_contains "T-ACC-12 …and the report finding (Location line), comma-separated" "$T_OUT" ", #2 skills@acme-api-298:S1 → acme-api-298 · src/orders.ts · RIGHT · 58-60"
t_not_contains "T-ACC-12 not reported as downgraded" "$T_OUT" "downgraded:"
first="$(printf '%s\n' "$T_OUT" | sed -n 1p)"
t_eq "T-ACC-12 summary line stays first and unchanged" "Accounting: 12/12 findings cited or discarded · 0 unknown" "$first"

# line → file level
run="$(newrun)"
set_locs "$run" 2 "- Location: acme-api-298 · src/orders.ts · - · - · file"
t_run -- "$RA" check "$run"
t_rc "T-ACC-13 line-level place turned into file level on item 2 → 1" 1
t_contains "T-ACC-13 downgraded: names item, finding and original place" "$T_OUT" "downgraded: #2 "
t_contains "T-ACC-13 …with the original line-level place" "$T_OUT" "→ acme-api-298 · src/orders.ts · RIGHT · 58-60"
t_not_contains "T-ACC-13 not reported as dropped" "$T_OUT" "dropped:"

# line → PR level; the place of the other target has no PR-level stand-in → dropped
run="$(newrun)"
set_locs "$run" 1 "- Location: acme-api-298 · - · - · - · pr"
t_run -- "$RA" check "$run"
t_rc "T-ACC-14 places of a systemic item replaced by one PR-level place → 1" 1
t_contains "T-ACC-14 downgraded: lists the requirements finding" "$T_OUT" "downgraded: #1 requirements:R1 → acme-api-298 · src/orders.ts · RIGHT · 58-60"
t_contains "T-ACC-14 the other target place is dropped" "$T_OUT" "dropped: #1 skills@acme-web-87:S1 → acme-web-87 · src/x.ts · RIGHT · 58"

# 'Also at' removed (item 1)
run="$(newrun)"
del_loc "$run" '^- Also at: acme-web-87 · src/x.ts · RIGHT · 58 · line$'
t_run -- "$RA" check "$run"
t_rc "T-ACC-15 an 'Also at' place disappears → 1" 1
t_contains "T-ACC-15 dropped: names the lost place" "$T_OUT" "dropped: #1 skills@acme-web-87:S1 → acme-web-87 · src/x.ts · RIGHT · 58"
t_not_contains "T-ACC-15 only the lost place is listed" "$T_OUT" "requirements:R1 →"

# history row place missing on item 4 (v8 has no Location lines: compared via the glance row)
run="$(newrun)"
del_loc "$run" '^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$'
t_run -- "$RA" check "$run"
t_rc "T-ACC-16 history finding place missing on its item → 1" 1
t_contains "T-ACC-16 dropped: uses the glance row (path, side, line)" "$T_OUT" "dropped: #4 history@acme-api-298:H3 → acme-api-298 · src/cart.ts · RIGHT · 10"
# the same place under a wrong side or a different line is a drop, not a match
run="$(newrun)"
mut "$run" 's|^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$|- Location: acme-api-298 · src/cart.ts · LEFT · 10 · line|'
t_run -- "$RA" check "$run"
t_contains "T-ACC-17 wrong side → dropped" "$T_OUT" "dropped: #4 history@acme-api-298:H3"
run="$(newrun)"
mut "$run" 's|^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$|- Location: acme-api-298 · src/cart.ts · RIGHT · 99 · line|'
t_run -- "$RA" check "$run"
t_contains "T-ACC-17 stated line altered → dropped" "$T_OUT" "dropped: #4 history@acme-api-298:H3"
t_rc "T-ACC-17 …exit 1" 1
# a range that still covers the stated line is kept
run="$(newrun)"
mut "$run" 's|^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$|- Location: acme-api-298 · src/cart.ts · RIGHT · 9-12 · line|'
t_run -- "$RA" check "$run"
t_rc "T-ACC-17 an item range covering the stated line is fine → 0" 0
# the same path on another target is not the place
run="$(newrun)"
mut "$run" 's|^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$|- Location: acme-web-87 · src/cart.ts · RIGHT · 10 · line|'
t_run -- "$RA" check "$run"
t_contains "T-ACC-17 same path on another target → dropped" "$T_OUT" "dropped: #4 history@acme-api-298:H3"

# a Location line shown inside a code fence is not a place
run="$(newrun)"
del_loc "$run" '^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$'
mut "$run" 's|^- Sources: sdd:D1, history@acme-api-298:H3$|- Comment:\n  ```\n  - Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line\n  ```\n&|'
t_run -- "$RA" check "$run"
t_contains "T-ACC-18 a fenced Location line does not count" "$T_OUT" "dropped: #4 history@acme-api-298:H3"

# order of the output lines: summary, missing/unknown/unsourced, then dropped, downgraded
run="$(newrun)"
grep -v 'skills@acme-api-298:S3' "$run/proposed-review.md" >"$run/p.tmp" && mv "$run/p.tmp" "$run/proposed-review.md"
del_loc "$run" '^- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line$'
t_run -- "$RA" check "$run"
order="$(printf '%s\n' "$T_OUT" | sed 's/:.*//; s/ .*//' | tr '\n' ' ')"
t_eq "T-ACC-19 line order: Accounting, missing, dropped" "Accounting missing dropped " "$order"

# skipped / failed reports contribute no places; a discarded finding's place is never checked
run="$(newrun)"
printf '# sdd review — set PROJ-142\n- Status: failed(timeout)\n## Findings\n### D1 · Minor · src/cart.ts:22\n- Location: acme-api-298 · src/cart.ts · RIGHT · 22 · line\n  - Quote: x\n' >"$run/reviewers/sdd.md"
mut "$run" 's|^- Sources: sdd:D1, history@acme-api-298:H3$|- Sources: history@acme-api-298:H3|'
t_run -- "$RA" check "$run"
t_rc "T-ACC-20 places of a failed report are ignored" 0

# ---- skipped / failed only, empty run ---------------------------------------------------------
run="$(t_tmp)"
mkdir -p "$run/reviewers"
printf '# history review — acme-api-298\n- Status: skipped(no memory)\n## Findings\n' >"$run/reviewers/history.md"
printf '# Proposed review — x\n## Discarded\n## Accounting\n' >"$run/proposed-review.md"
t_run -- "$RA" check "$run"
t_rc "T-ACC-9 no findings and no items → 0" 0
t_eq "T-ACC-9 Accounting 0/0" "Accounting: 0/0 findings cited or discarded · 0 unknown" "$T_OUT"

# ---- usage ------------------------------------------------------------------------------------
t_run -- "$RA" check "$(t_tmp)"
t_rc "T-ACC-10 check on a folder without reviewers/ → 2" 2
run="$(t_tmp)"; mkdir -p "$run/reviewers"
t_run -- "$RA" check "$run"
t_rc "T-ACC-10 check without proposed-review.md → 2" 2
t_run -- "$RA" bogus
t_rc "T-ACC-10 unknown subcommand → 2" 2
t_run -- "$RA"
t_rc "T-ACC-10 no subcommand → 2" 2
t_run -- "$RA" check
t_rc "T-ACC-10 check without a run → 2" 2
t_run -- "$RA" check "$run" extra
t_rc "T-ACC-10 check with two arguments → 2" 2
t_run -- "$RA" check "$(t_tmp)"
t_contains "T-ACC-10 check on a folder without reviewers/ names the problem" "$T_ERR" "no reviewers/ folder"
run="$(t_tmp)"; mkdir -p "$run/reviewers"
t_run -- "$RA" check "$run"
t_contains "T-ACC-10 check without proposed-review.md names the file" "$T_ERR" "proposed-review.md not found"

# ---- check leaves no temp dir and no file behind ----------------------------------------------
run="$(newrun)"
before="$(ls "$run" | LC_ALL=C sort | tr '\n' ' ')"
tmp_root="$(t_tmp)"
t_run -- env TMPDIR="$tmp_root" "$RA" check "$run"
t_rc "T-ACC-26 check with its own TMPDIR → 0" 0
t_eq "T-ACC-26 the temp dir is removed on exit" "" "$(ls -A "$tmp_root")"
t_eq "T-ACC-26 the run folder is not modified" "$before" "$(ls "$run" | LC_ALL=C sort | tr '\n' ' ')"

# a discarded finding listed under both Discarded and cited by an item is still one accounted finding
run="$(newrun)"
mut "$run" 's|^- Sources: skills@acme-web-87:S2$|- Sources: skills@acme-web-87:S2, skills@acme-api-298:S3|'
t_run -- "$RA" check "$run"
t_eq "T-ACC-27 cited and discarded at once counts once (12/12)" "Accounting: 12/12 findings cited or discarded · 0 unknown" "$T_OUT"

# several problem classes together: the order of the lines is fixed
run="$(newrun)"
mut "$run" 's|^- Sources: skills@acme-web-87:S2$|- Sources: skills@acme-web-87:S7|'
t_run -- "$RA" check "$run"
order="$(printf '%s\n' "$T_OUT" | sed 's/:.*//; s/ .*//' | tr '\n' ' ')"
t_eq "T-ACC-27 line order: Accounting, missing, unknown" "Accounting missing unknown " "$order"

t_done

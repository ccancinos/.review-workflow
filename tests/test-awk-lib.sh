#!/bin/bash
# tests/test-awk-lib.sh — bin/awk/lib-md.awk (every md_* parser on golden snippets copied from the
# existing fixtures) and bin/awk/frontmatter.awk. The parsers run under the system /usr/bin/awk.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-awk-lib

AWK="/usr/bin/awk"
LIB="$T_HARNESS/bin/awk/lib-md.awk"
FRONTMATTER="$T_HARNESS/bin/awk/frontmatter.awk"
RWC="$T_HARNESS/bin/lib/rw-common.sh"
FX="$T_TESTS/fixtures/awk-lib"

[ -f "$LIB" ] || { t_fail "T-AWKLIB-0 bin/awk/lib-md.awk exists"; t_done; }
[ -f "$FRONTMATTER" ] || { t_fail "T-AWKLIB-0 bin/awk/frontmatter.awk exists"; t_done; }

# parse PARSER KEYS FILE [LOCALE] → T_OUT of the dump driver
parse() {
  if [ -n "${4:-}" ]; then
    t_run -- env LC_ALL="$4" "$AWK" -f "$LIB" -f "$FX/dump.awk" -v parser="$1" -v keys="$2" "$3"
  else
    t_run -- "$AWK" -f "$LIB" -f "$FX/dump.awk" -v parser="$1" -v keys="$2" "$3"
  fi
}

# golden ID PARSER KEYS INPUT_FILE EXPECTED_FILE
golden() {
  parse "$2" "$3" "$FX/$4"
  t_rc "$1 $2: awk exits 0" 0
  t_eq "$1 $2 on $4 matches $5" "$(cat "$FX/$5")" "$T_OUT"
}

# ---- md_fence ----------------------------------------------------------------------------------
golden T-FENCE-1 fence "" fence.in fence.out
crlf="$(t_tmp)/crlf.in"
printf '```\r\nx\r\n```\r\ny\r\n' >"$crlf"
parse fence "" "$crlf"
t_eq "T-FENCE-2 CRLF fences open and close like LF fences" "1	1	1	indent=0 len=3
2	0	1
3	1	0
4	0	0" "$T_OUT"

# ---- one-line parsers --------------------------------------------------------------------------
golden T-SEC-1 section "" section.in section.out
golden T-STA-1 status "" status.in status.out
golden T-BOD-1 body_open "" body-open.in body-open.out
golden T-TSV-1 tsv "" tsv.in tsv.out

# ---- array parsers -----------------------------------------------------------------------------
golden T-FIND-1 report_finding "id severity where style" report-finding.in report-finding.out
golden T-LOC-1 location "kind slug path side lines start end level" location.in location.out
golden T-QUO-1 quote "text" quote.in quote.out
golden T-ANC-1 anchor "state values from to candidates lines note raw" anchor.in anchor.out
golden T-PRO-1 proposed_item "number kind severity rest" proposed-item.in proposed-item.out
golden T-FIN-1 final_item "number fp decision slug rest posting in_reply_to comment_id thread emoji" final-item.in final-item.out
golden T-PRD-1 pr_decision "slug decision rest" pr-decision.in pr-decision.out
golden T-TAR-1 target "slug type repo number head role own publish rest" target.in target.out
golden T-SRC-1 sources "count 1 2 3" sources.in sources.out
golden T-DIS-1 discarded "ref reason note" discarded.in discarded.out
golden T-TBL-1 table_row "count 1 2 3 4 9" table.in table.out

# ---- real documents, read the way the scripts read them (fences skipped) ------------------------
golden T-SCAN-1 scan "" scan-history.md scan-history.out
golden T-SCAN-2 scan "" scan-skills.md scan-skills.out
golden T-SCAN-3 scan "" scan-sdd.md scan-sdd.out
golden T-SCAN-4 proposed_item "number kind severity" proposed-review.md proposed-review.out
golden T-SCAN-5 final_scan "" final-review.md final-scan.out
parse scan "" "$FX/scan-history.md"
t_not_contains "T-SCAN-1 a finding header inside a code fence is not a finding" "$T_OUT" "H9"

# ---- arrays are cleared, CR is ignored ----------------------------------------------------------
t_run -- "$AWK" -f "$LIB" -f "$FX/clear-arrays.awk"
t_eq "T-CLR-1 every array parser returns 0 and leaves its array empty on a non-matching line" "$(cat "$FX/clear-arrays.out")" "$T_OUT"

cr="$(t_tmp)/cr.in"
printf '### D1 · Minor · src/a.ts:1\r\n- Location: s · p.ts · RIGHT · 1 · line\r\n  - Quote: x\r\n  - Anchor: valid\r\n- Status: completed\r\n' >"$cr"
parse report_finding "id where" "$cr"
t_eq "T-CR-1 report finding ignores a trailing CR" "1	id=D1	where=src/a.ts:1" "$T_OUT"
parse location "level" "$cr"
t_eq "T-CR-1 location ignores a trailing CR" "2	level=line" "$T_OUT"
parse quote "text" "$cr"
t_eq "T-CR-1 quote ignores a trailing CR" "3	text=x" "$T_OUT"
parse anchor "state" "$cr"
t_eq "T-CR-1 anchor ignores a trailing CR" "4	state=valid" "$T_OUT"
parse status "" "$cr"
t_eq "T-CR-1 status ignores a trailing CR" "5	completed" "$T_OUT"

# ---- byte and character locales give the same answers -------------------------------------------
utf8="$(locale -a 2>/dev/null | grep -i '^en_US\.UTF-8$' | head -1)"
if [ -n "$utf8" ]; then
  parse pr_decision "slug decision rest" "$FX/pr-decision.in" "$utf8"
  t_eq "T-LOCALE-1 pr_decision under $utf8" "$(cat "$FX/pr-decision.out")" "$T_OUT"
  parse final_item "number fp decision slug rest posting in_reply_to comment_id thread emoji" "$FX/final-item.in" "$utf8"
  t_eq "T-LOCALE-1 final_item under $utf8" "$(cat "$FX/final-item.out")" "$T_OUT"
  parse target "slug type repo number head role own publish rest" "$FX/target.in" "$utf8"
  t_eq "T-LOCALE-1 target under $utf8" "$(cat "$FX/target.out")" "$T_OUT"
  parse report_finding "id severity where style" "$FX/report-finding.in" "$utf8"
  t_eq "T-LOCALE-1 report_finding under $utf8" "$(cat "$FX/report-finding.out")" "$T_OUT"
  parse anchor "state values from to candidates lines note raw" "$FX/anchor.in" "$utf8"
  t_eq "T-LOCALE-1 anchor under $utf8" "$(cat "$FX/anchor.out")" "$T_OUT"
  parse final_scan "" "$FX/final-review.md" "$utf8"
  t_eq "T-LOCALE-1 final_scan under $utf8" "$(cat "$FX/final-scan.out")" "$T_OUT"
else
  t_pass "T-LOCALE-1 (no en_US.UTF-8 locale on this machine: byte locale only)"
fi

# ---- frontmatter.awk ---------------------------------------------------------------------------
rwfm() { t_run -- /bin/bash -c '. "$0" && rw_frontmatter "$1"' "$RWC" "$1"; }
for name in fm-quotes fm-crlf fm-pending-at-fence; do
  rwfm "$FX/$name.md"
  t_rc "T-FM-1 $name: exit 0" 0
  t_eq "T-FM-1 $name matches $name.tsv" "$(cat "$FX/$name.tsv")" "$T_OUT"
done
for name in fm-no-closing-fence fm-no-opening-fence fm-empty; do
  rwfm "$FX/$name.md"
  t_rc "T-FM-2 $name: exit 0" 0
  t_eq "T-FM-2 $name prints nothing" "" "$T_OUT"
done
rwfm "$FX/fm-quotes.md"
t_not_contains "T-FM-3 the first occurrence of a key wins" "$T_OUT" "second-name-ignored"
t_not_contains "T-FM-3 nothing after the closing fence is read" "$T_OUT" "not frontmatter"
t_not_contains "T-FM-3 comments and indented lines are not keys" "$T_OUT" "ignored"
t_run -- "$AWK" -f "$LIB" -f "$FRONTMATTER" "$FX/fm-quotes.md"
t_eq "T-FM-4 frontmatter.awk runs under /usr/bin/awk with lib-md.awk" "name	reviewer-demo" "$(printf '%s\n' "$T_OUT" | head -1)"

# ---- portability and shape of the library ------------------------------------------------------
gawkisms='gensub|asorti?\(|PROCINFO|IGNORECASE|strftime|systime|patsplit|FPAT|FIELDWIDTHS|BEGINFILE|ENDFILE|@include|nextfile|\{[0-9]+(,[0-9]*)?\}'
t_eq "T-PORT-1 lib-md.awk and frontmatter.awk use no gawk-only feature or regex interval" "0" \
  "$(grep -cE "$gawkisms" "$LIB" "$FRONTMATTER" | awk -F: '{ n += $2 } END { print n + 0 }')"
t_eq "T-PORT-2 lib-md.awk holds functions only (no BEGIN, END or pattern rule)" "0" \
  "$(grep -cE '^(BEGIN|END|[^#[:space:]}f])' "$LIB")"
t_eq "T-PORT-2 every function of lib-md.awk is named md_*" "0" \
  "$(grep -E '^function ' "$LIB" | grep -vc '^function md_')"
t_eq "T-PORT-3 the RC3 parsers all exist" "13" \
  "$(grep -cE '^function (md_fence|md_section|md_status|md_report_finding|md_location|md_quote|md_anchor|md_body_open|md_proposed_item|md_final_item|md_pr_decision|md_target|md_tsv)\(' "$LIB")"
t_eq "T-PORT-3 the additive helpers exist" "7" \
  "$(grep -cE '^function (md_trim|md_indent|md_segment_head|md_segment_tail|md_body_inline|md_sources|md_discarded)\(' "$LIB")"
t_eq "T-PORT-3 md_table_row exists" "1" "$(grep -cE '^function md_table_row\(' "$LIB")"
t_run -- /bin/bash -n "$RWC"
t_rc "T-PORT-4 rw-common.sh still parses" 0

t_done

#!/bin/bash
# review-accounting.sh — source accounting for the consolidator, and finding fingerprints.
#
#   review-accounting.sh inventory <run>   one `<unit>:<id>` per reviewer finding, in report order
#   review-accounting.sh check <run>       validate <run>/proposed-review.md against the inventory:
#                       Accounting: <cited+discarded>/<total> findings cited or discarded · <unknown> unknown
#                     then, when something is wrong, one line per problem class:
#                       missing: <unit>:<id>, …   findings neither cited by an item nor in Discarded/Hidden
#                       unknown: <ref>, …         cited refs that are not in the inventory
#                       unsourced: <n>, …         items (display numbers) with no `- Sources:` refs
#                       dropped: #<n> <ref> → <place>, …     a line-level place of a cited finding that the
#                                                            item no longer carries
#                       downgraded: #<n> <ref> → <place>, …  …that the item only keeps at file / PR level
#                     (<place> = `<slug> · <path> · <side> · <lines>`; printed after the lines above)
#   review-accounting.sh fp "<key>"        fingerprint of a finding key: `fp-` + 8 hex characters. The key is
#                     normalized first (lowercase, trimmed, whitespace runs collapsed to one space); several
#                     arguments are joined with a space. An empty key is a usage error.
#
# Units: reviewers/<reviewer>.md → <reviewer>; reviewers/<slug>/<reviewer>.md → <reviewer>@<slug>
# (also skill-<name>@<slug>). Findings: `### <X><n> · <Severity>` inside `## Findings`; history
# `#### [N] <Severity> · …` → H<N>. Reports whose `- Status:` is skipped(…) or failed(…) contribute no
# findings; a missing or malformed status counts as completed (findings are never silently dropped).
# Places: the line-level places of a finding are its `- Location:` / `- Also at:` lines (reports) or its
# `## Findings at a glance` row (history; side `—` matches any side). Each must still be a Location or
# Also at of every item citing the finding: same target, path and side, and the item range must cover the
# stated line(s). The same path or target at file level, or the target at PR level, is `downgraded`;
# anything else is `dropped`. File and PR level places of a report are intentional and never compared.
# Any drop or downgrade fails: a re-level the user makes at the gate happens in final-review.md, which
# this check does not read. Code fences are ignored everywhere.
# Grammar: _shared/templates/{reviewer-report,proposed-review}.md.
#
# Exit: 0 ok · 1 accounting problems · 2 usage or IO error.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$HERE/lib/rw-common.sh"
RW_PROG="review-accounting.sh"
REPORTS_FOLDER="reviewers"
PROPOSED_FILE="proposed-review.md"
TEMP_TEMPLATE="rw-acct.XXXXXX"
work_dir=""

report_files() { # report_files RUN: reviewers/*.md and reviewers/*/*.md, sorted
  local report
  for report in "$1/$REPORTS_FOLDER"/*.md "$1/$REPORTS_FOLDER"/*/*.md; do
    if [ -f "$report" ]; then printf '%s\n' "$report"; fi
  done | LC_ALL=C sort
}

unit_of() { # unit_of RUN FILE
  local relative="${2#"$1/$REPORTS_FOLDER"/}" name
  name="$(basename "$relative" .md)"
  case "$relative" in
    */*) printf '%s@%s\n' "$name" "${relative%%/*}" ;;
    *) printf '%s\n' "$name" ;;
  esac
}

build_inventory() { # build_inventory RUN: every finding of every report, deduplicated
  local report unit
  report_files "$1" | while IFS= read -r report; do
    unit="$(unit_of "$1" "$report")"
    rw_awk accounting-inventory.awk -v unit="$unit" "$report"
  done | awk '!seen[$0]++'
}

build_places() { # build_places RUN: R records of the line-level places of every report
  local report unit
  report_files "$1" | while IFS= read -r report; do
    unit="$(unit_of "$1" "$report")"
    rw_awk accounting-places.awk -v unit="$unit" "$report"
  done
}

need_run() { # need_run RUN
  [ -d "$1" ] || rw_die "run folder not found: $1"
  [ -d "$1/$REPORTS_FOLDER" ] || rw_die "no $REPORTS_FOLDER/ folder in $1"
}

join_csv() { # stdin lines → "a, b, c"
  awk 'BEGIN { separator = "" } { printf "%s%s", separator, $0; separator = ", " } END { print "" }'
}

count_lines() { # count_lines: number of lines on stdin
  wc -l | tr -d ' '
}

# Prints the summary and the missing / unknown / unsourced lines; returns 1 when any of them is not empty.
print_source_problems() { # print_source_problems (uses work_dir)
  local inventory="$work_dir/inventory" records="$work_dir/records" cited="$work_dir/cited"
  local missing unknown unsourced total covered unknown_count status=0
  awk -F'\t' '$1 == "S" { print $3 } $1 == "D" { print $2 }' "$records" | LC_ALL=C sort -u >"$cited"
  missing="$(LC_ALL=C comm -23 "$inventory" "$cited" | join_csv)"
  unknown="$(LC_ALL=C comm -13 "$inventory" "$cited" | join_csv)"
  unsourced="$(awk -F'\t' '$1 == "U" { print $2 }' "$records" | join_csv)"
  total="$(count_lines <"$inventory")"
  covered="$(LC_ALL=C comm -12 "$inventory" "$cited" | count_lines)"
  unknown_count="$(LC_ALL=C comm -13 "$inventory" "$cited" | count_lines)"
  printf 'Accounting: %s/%s findings cited or discarded · %s unknown\n' "$covered" "$total" "$unknown_count"
  [ -z "$missing" ] || { printf 'missing: %s\n' "$missing"; status=1; }
  [ -z "$unknown" ] || { printf 'unknown: %s\n' "$unknown"; status=1; }
  [ -z "$unsourced" ] || { printf 'unsourced: %s\n' "$unsourced"; status=1; }
  return "$status"
}

# Prints the dropped / downgraded lines; returns 1 when there are any.
print_place_problems() { # print_place_problems RUN (uses work_dir)
  local problems
  problems="$({ cat "$work_dir/records"; build_places "$1"; } | rw_awk accounting-compare.awk)"
  [ -n "$problems" ] || return 0
  printf '%s\n' "$problems"
  return 1
}

cmd_inventory() {
  [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
  need_run "$1"
  build_inventory "$1"
}

cmd_check() {
  [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
  local run="$1" status=0
  need_run "$run"
  [ -f "$run/$PROPOSED_FILE" ] || rw_die "$PROPOSED_FILE not found in $run"
  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/$TEMP_TEMPLATE")" || rw_die "cannot create a temp dir"
  trap 'rm -rf "$work_dir"' EXIT
  build_inventory "$run" | LC_ALL=C sort -u >"$work_dir/inventory"
  rw_awk accounting-proposed.awk "$run/$PROPOSED_FILE" >"$work_dir/records" || rw_die "cannot read $run/$PROPOSED_FILE"
  print_source_problems || status=1
  print_place_problems "$run" || status=1
  return "$status"
}

cmd_fp() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  rw_fp_hash "$@"
}

main() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  local subcommand="$1"
  shift
  case "$subcommand" in
    inventory) cmd_inventory "$@" ;;
    check) cmd_check "$@" ;;
    fp) cmd_fp "$@" ;;
    -h | --help) rw_usage 0 ;;
    *) rw_usage "$RW_EXIT_USAGE" ;;
  esac
}

main "$@"

#!/bin/bash
# review-anchor.sh — deterministic anchor resolution for finding locations (formats/location.md).
# Invoke as `.review-workflow/bin/review-anchor.sh <subcommand> …`.
#
#   resolve --patch <raw.patch> --path <file> --side RIGHT|LEFT --line <n>[-<m>] --quote-file <file>
#           [--repo <owner/repo>] [--sha <sha40>]
#       Prints ONE tab-separated line:  state  path  side  line  candidates  note   (empty → `-`).
#       States: valid · corrected · unresolved · outside-diff. (`chosen`/`n/a` are never produced here.)
#       Quote lines come from --quote-file (one quoted line per file line; whitespace is normalized on
#       both sides). An empty quote file is allowed (history locations whose stated line is not in the
#       diff): the result is then `unresolved` (line inside a hunk) or `outside-diff`.
#       --repo + --sha → GitHub permalink in the note of `outside-diff`; --sha alone → <path>@<sha7>:<a>-<b>.
#       Exit 0 whenever a state was produced · 2 usage/IO.
#   check <run> <proposed-review.md|final-review.md>
#       Re-resolves every line-level location of the file against its diff (Targets table of
#       <run>/context.md → `diff` column; a missing pr diff is re-fetched with review-diff.sh pr at the
#       recorded SHAs) and compares with the recorded `Anchor:`. For final-review.md only items with the
#       decision publish-new or question are checked. Prints `mismatch:` / `pending:` lines and a final
#       `Anchors: …` summary line.
#       Exit 0 consistent and nothing pending · 1 a recorded Anchor disagrees (wins over 3) · 2 usage/IO ·
#       3 an unresolved or undecided outside-diff location is pending.
#   -h, --help, help
#       print this text to stdout, exit 0.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$HERE/lib/rw-common.sh"
# shellcheck source=lib/rw-diff.sh
. "$HERE/lib/rw-diff.sh"
RW_PROG="review-anchor.sh"

TAB="$(printf '\t')"
EXIT_MISMATCH=1
EXIT_PENDING=3

WORK_DIR=""

cleanup() {
  [ -z "$WORK_DIR" ] || rm -rf "$WORK_DIR"
}

# ---- resolve --------------------------------------------------------------------------------------

cmd_resolve() {
  local patch_file="" path="" side="" lines="" quote_file="" repo="" sha=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --patch) rw_require_value "$1" "$#"; patch_file="$2"; shift 2 ;;
      --path) rw_require_value "$1" "$#"; path="$2"; shift 2 ;;
      --side) rw_require_value "$1" "$#"; side="$2"; shift 2 ;;
      --line) rw_require_value "$1" "$#"; lines="$2"; shift 2 ;;
      --quote-file) rw_require_value "$1" "$#"; quote_file="$2"; shift 2 ;;
      --repo) rw_require_value "$1" "$#"; repo="$2"; shift 2 ;;
      --sha) rw_require_value "$1" "$#"; sha="$2"; shift 2 ;;
      *) rw_usage "$RW_EXIT_USAGE" ;;
    esac
  done
  if [ -z "$patch_file" ] || [ -z "$path" ] || [ -z "$side" ] || [ -z "$lines" ] || [ -z "$quote_file" ]; then
    rw_usage "$RW_EXIT_USAGE"
  fi
  rw_diff_resolve "$patch_file" "$path" "$side" "$lines" "$quote_file" "$repo" "$sha" || exit "$RW_EXIT_USAGE"
}

# ---- check: results -------------------------------------------------------------------------------

# emit_result COUNTER MESSAGE: count the result (valid corrected unresolved outside-diff chosen n/a mismatch)
# and print the message when there is one
emit_result() {
  printf '%s\n' "$1" >>"$WORK_DIR/tally"
  [ -z "$2" ] || printf '%s\n' "$2"
}

tally_count() { # tally_count COUNTER
  grep -cFx -- "$1" "$WORK_DIR/tally" || true
}

# Print the summary line; status 1 on a mismatch (wins), 3 when something is pending, else 0.
report_summary() {
  local valid corrected unresolved outside chosen not_applicable mismatches summary
  valid="$(tally_count valid)"
  corrected="$(tally_count corrected)"
  unresolved="$(tally_count unresolved)"
  outside="$(tally_count outside-diff)"
  chosen="$(tally_count chosen)"
  not_applicable="$(tally_count n/a)"
  mismatches="$(tally_count mismatch)"
  summary="Anchors: $valid valid · $corrected corrected · $unresolved unresolved · $outside outside-diff"
  [ "$chosen" -gt 0 ] && summary="$summary · $chosen chosen"
  [ "$not_applicable" -gt 0 ] && summary="$summary · $not_applicable n/a"
  echo "$summary"
  if [ "$mismatches" -gt 0 ]; then return "$EXIT_MISMATCH"; fi
  if [ $((unresolved + outside)) -gt 0 ]; then return "$EXIT_PENDING"; fi
  return 0
}

# ---- check: one location --------------------------------------------------------------------------

# A file- or PR-level location carries no line anchor: the recorded Anchor must be absent or n/a.
check_unanchored() { # check_unanchored WHERE ANCHOR_STATE ANCHOR_RAW
  if [ "$2" = "-" ] || [ "$2" = "n/a" ]; then
    emit_result n/a ""
  else
    emit_result mismatch "mismatch: $1 — recorded 'Anchor: $3', expected 'n/a'"
  fi
}

# Make sure the diff of a target exists on disk; a missing pr diff is re-fetched at the recorded SHAs.
ensure_target_patch() { # ensure_target_patch PATCH SLUG TYPE REPO BASE HEAD
  local patch_file="$1" slug="$2" type="$3" repo="$4" base="$5" head="$6"
  [ ! -f "$patch_file" ] || return 0
  [ "$type" = "pr" ] || rw_die "diff of $slug is missing ($patch_file) and a $type target diff cannot be re-fetched"
  "$HERE/review-diff.sh" pr "$repo" "$base" "$head" "$patch_file" >/dev/null 2>"$WORK_DIR/fetch.err" \
    || rw_die "diff of $slug is missing ($patch_file) and re-fetching it failed: $(tr '\n' ' ' <"$WORK_DIR/fetch.err")"
}

# A user-chosen anchor: every listed line must be a line of the diff.
check_chosen() { # check_chosen WHERE ANCHOR_RAW LINES_LIST PATCH PATH SIDE
  local where="$1" raw="$2" chosen_lines="$3" patch_file="$4" path="$5" side="$6" number all_inside=1
  local -a numbers
  IFS=',' read -r -a numbers <<<"$chosen_lines"
  for number in ${numbers[@]+"${numbers[@]}"}; do
    case "$number" in
      "" | *[!0-9]*) all_inside=0 ;;
      *) rw_diff_has_line "$patch_file" "$path" "$side" "$number" || all_inside=0 ;;
    esac
  done
  if [ $all_inside = 1 ]; then
    emit_result chosen ""
  else
    emit_result mismatch "mismatch: $where — recorded '$raw' but a chosen line is not inside the diff"
  fi
}

# Compare the recorded Anchor of a line location with the resolver result.
compare_anchor() { # compare_anchor WHERE LINES STATE VALUES RAW RESOLVED RESOLVED_LINE CANDIDATES
  local where="$1" lines="$2" state="$3" values="$4" raw="$5" resolved="$6" resolved_line="$7" candidates="$8"
  local start="${lines%%-*}" resolved_start="${resolved_line%%-*}" hint=""
  [ "$candidates" = "-" ] || hint=" (candidates: $candidates)"
  case "$state" in
    -) emit_result mismatch "mismatch: $where — no Anchor recorded (resolver: $resolved)" ;;
    valid)
      if [ "$resolved" = "valid" ]; then emit_result valid ""; else
        emit_result mismatch "mismatch: $where — recorded 'valid', resolver: $resolved$hint"
      fi
      ;;
    corrected)
      if { [ "$resolved" = "corrected" ] && [ "${values%%,*}" = "$start" ] && [ "${values##*,}" = "$resolved_start" ]; } \
        || { [ "$resolved" = "valid" ] && [ "${values##*,}" = "$start" ]; }; then
        emit_result corrected ""
      else
        emit_result mismatch "mismatch: $where — recorded '$raw', resolver: $resolved $resolved_line"
      fi
      ;;
    unresolved)
      if [ "$resolved" = "unresolved" ] && [ "$values" = "$candidates" ]; then
        emit_result unresolved "pending: $where — anchor unresolved (candidates: $candidates)"
      else
        emit_result mismatch "mismatch: $where — recorded '$raw', resolver: $resolved$hint"
      fi
      ;;
    outside-diff)
      if [ "$resolved" = "outside-diff" ]; then
        emit_result outside-diff "pending: $where — outside the diff, attach it (suggested line / other line / PR-level / discard)"
      else
        emit_result mismatch "mismatch: $where — recorded 'outside-diff', resolver: $resolved$hint"
      fi
      ;;
    n/a) emit_result mismatch "mismatch: $where — a line-level location cannot be 'n/a' (resolver: $resolved)" ;;
    *) emit_result mismatch "mismatch: $where — unrecognized Anchor '$raw'" ;;
  esac
}

# Resolve a line-level location against the diff of its target and compare with the recorded Anchor.
check_line_location() { # check_line_location RUN WHERE INDEX SLUG PATH SIDE LINES ANCHOR_STATE ANCHOR_VALUES ANCHOR_RAW
  local run="$1" where="$2" index="$3" slug="$4" path="$5" side="$6" lines="$7"
  local anchor_state="$8" anchor_values="$9" anchor_raw="${10}"
  local row_slug type repo base head diff_path found=0 patch_file result
  local resolved resolved_path resolved_side resolved_line candidates note
  while IFS="$TAB" read -r row_slug type repo base head diff_path; do
    if [ "$row_slug" = "$slug" ]; then found=1; break; fi
  done <"$WORK_DIR/targets.tsv"
  if [ $found = 0 ]; then
    emit_result mismatch "mismatch: $where — target '$slug' is not in the Targets table of context.md"
    return 0
  fi
  case "$diff_path" in "" | "-") rw_die "target '$slug' has no diff path in the Targets table of $run/context.md" ;; esac
  patch_file="$run/$diff_path"
  ensure_target_patch "$patch_file" "$slug" "$type" "$repo" "$base" "$head"
  result="$(rw_diff_resolve "$patch_file" "$path" "$side" "$lines" "$WORK_DIR/q.$index" "" "")" || rw_die "resolve failed for $where"
  IFS="$TAB" read -r resolved resolved_path resolved_side resolved_line candidates note <<EOF
$result
EOF
  if [ "$anchor_state" = "chosen" ]; then
    check_chosen "$where" "$anchor_raw" "$anchor_values" "$patch_file" "$path" "$side"
  else
    compare_anchor "$where" "$lines" "$anchor_state" "$anchor_values" "$anchor_raw" "$resolved" "$resolved_line" "$candidates"
  fi
}

# ---- check: the run -------------------------------------------------------------------------------

check_locations() { # check_locations RUN
  local run="$1" index item slug path side lines level anchor_state anchor_values anchor_raw where
  while IFS="$TAB" read -r index item _ _ slug path side lines level anchor_state anchor_values anchor_raw; do
    [ -n "$index" ] || continue
    where="item $item · $slug · $path:$lines"
    case "$level" in
      invalid) emit_result mismatch "mismatch: $where — location line does not follow the grammar (formats/location.md)" ;;
      file | pr) check_unanchored "item $item · $slug · $level-level" "$anchor_state" "$anchor_raw" ;;
      line) check_line_location "$run" "$where" "$index" "$slug" "$path" "$side" "$lines" "$anchor_state" "$anchor_values" "$anchor_raw" ;;
      *) emit_result mismatch "mismatch: $where — unknown location level '$level'" ;;
    esac
  done <"$WORK_DIR/locations.tsv"
}

review_kind() { # review_kind FILE → final | proposed
  case "$(basename "$1")" in
    final-review*) echo final ;;
    proposed-review*) echo proposed ;;
    *) if grep -q '^## Decisions$' "$1"; then echo final; else echo proposed; fi ;;
  esac
}

cmd_check() {
  [ $# -eq 2 ] || rw_usage "$RW_EXIT_USAGE"
  local run="$1" review_file="$2" kind context_file
  [ -d "$run" ] || rw_die "run folder not found: $run"
  if [ ! -f "$review_file" ] && [ -f "$run/$review_file" ]; then review_file="$run/$review_file"; fi
  [ -f "$review_file" ] || rw_die "no such file: $review_file"
  context_file="$run/context.md"
  [ -f "$context_file" ] || rw_die "context.md not found in $run (the Targets table gives the diff paths)"
  kind="$(review_kind "$review_file")"
  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rw-anchor.XXXXXX")" || rw_die "cannot create a temp dir"
  : >"$WORK_DIR/tally"
  rw_awk anchor-locations.awk -v mode=targets "$context_file" >"$WORK_DIR/targets.tsv" || rw_die "cannot parse $context_file"
  rw_awk anchor-locations.awk -v mode=locations -v kind="$kind" -v quote_dir="$WORK_DIR" "$review_file" \
    >"$WORK_DIR/locations.tsv" || rw_die "cannot parse $review_file"
  check_locations "$run"
  report_summary
}

# ---- main -----------------------------------------------------------------------------------------

main() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  local subcommand="$1"
  shift
  trap cleanup EXIT
  case "$subcommand" in
    resolve) cmd_resolve "$@" ;;
    check) cmd_check "$@" ;;
    -h | --help | help) rw_usage 0 ;;
    *) rw_die "unknown subcommand '$subcommand' (resolve, check; see --help)" ;;
  esac
}

main "$@"

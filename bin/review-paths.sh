#!/bin/bash
# review-paths.sh — ROOT, data dir, run folders, slugs and previous runs.
#
#   review-paths.sh root                   ROOT (nearest ancestor holding .review-workflow/, else git toplevel, else pwd)
#   review-paths.sh data                   <ROOT>/.reviews
#   review-paths.sh init-run <set>         create <data>/reviews/<set>/<YYYY-MM-DDTHHMM>[-n]/reviewers/ and print
#                                          the run path. Same-minute collision → suffix -2, -3, … Unsafe
#                                          characters of <set> become `-`. When ROOT is a git toplevel,
#                                          `/.reviews/` (and `/.review-workflow/` when present) are appended once
#                                          to `git rev-parse --git-path info/exclude`; `.gitignore` is never touched.
#   review-paths.sh slug <owner/repo> pr <N> | branch <b> | wip <b>
#                                          acme-api-298 · acme-web-branch-feat-x · acme-web-wip-main
#   review-paths.sh finals <slug>          prior final-review.md paths whose `- target: <slug> · …` line matches,
#                                          newest run first (across all sets). Empty output when none.
#   review-paths.sh history-prev <slug> [--exclude <run-dir>]
#                                          newest prior reviewers/<slug>/history.md that is not a skipped/failed
#                                          stub (a missing `- Status:` line counts as completed). Empty when none.
#   review-paths.sh clean-scratch <run-dir>
#                                          delete the transient files under <run-dir>/.scratch (every file and
#                                          empty folder except gate.md). <run-dir> must be a run folder inside
#                                          the data dir (<data>/reviews/<set>/<run>). Nothing else is touched.
#                                          No .scratch → ok.
#
# Test-only: RW_NOW fixes the timestamp of the run id.
# Exit: 0 ok · 2 usage / validation / IO error.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$HERE/lib/rw-common.sh"
RW_PROG="review-paths.sh"
REPORTS_FOLDER="reviewers"
HISTORY_FILE="history.md"
FINAL_FILE="final-review.md"
SCRATCH_FOLDER=".scratch"
KEPT_SCRATCH_FILE="gate.md"
MAX_RUN_SUFFIX=999
EXCLUDE_DATA_ENTRY="/.reviews/"
EXCLUDE_HARNESS_ENTRY="/.review-workflow/"

# Add LINE to FILE when missing (exact whole-line match), keeping the file newline-terminated.
ensure_line() { # ensure_line FILE LINE
  local file="$1" line="$2"
  mkdir -p "$(dirname "$file")" || return 1
  if [ -f "$file" ] && grep -Fxq -- "$line" "$file"; then return 0; fi
  if [ -s "$file" ] && [ "$(tail -c 1 "$file" | wc -l | tr -d ' ')" = "0" ]; then printf '\n' >>"$file"; fi
  printf '%s\n' "$line" >>"$file"
}

# Ignore the data dir (and the nested harness repo) through .git/info/exclude when ROOT is a git
# toplevel. Umbrella roots (no git repo at ROOT) are skipped.
ensure_excludes() { # ensure_excludes ROOT
  local root="$1" toplevel exclude_file
  toplevel="$(cd "$root" && git rev-parse --show-toplevel 2>/dev/null)" || return 0
  [ -n "$toplevel" ] || return 0
  toplevel="$(cd "$toplevel" && pwd -P)"
  [ "$toplevel" = "$root" ] || return 0
  exclude_file="$(cd "$root" && git rev-parse --git-path info/exclude 2>/dev/null)" || return 0
  [ -n "$exclude_file" ] || return 0
  case "$exclude_file" in /*) ;; *) exclude_file="$root/$exclude_file" ;; esac
  ensure_line "$exclude_file" "$EXCLUDE_DATA_ENTRY" || return 1
  if [ -e "$root/.review-workflow" ]; then
    ensure_line "$exclude_file" "$EXCLUDE_HARNESS_ENTRY" || return 1
  fi
  return 0
}

sanitize_set_name() { # sanitize_set_name NAME: one path segment
  printf '%s\n' "$1" | LC_ALL=C sed -E 's/[^A-Za-z0-9._-]+/-/g; s/^[.-]+//; s/[.-]+$//'
}

# Sort key of a run id: YYYY-MM-DDTHHMM[-n] → YYYY-MM-DDTHHMM-NNNN (so -10 sorts after -2).
run_sort_key() { # run_sort_key RUN_ID
  local run_id="$1" base="$1" suffix=0
  case "$run_id" in
    ????-??-??T????) suffix=1 ;;
    ????-??-??T????-*)
      base="${run_id:0:15}"
      suffix="${run_id:16}"
      case "$suffix" in "" | *[!0-9]*) suffix=1 ;; esac
      ;;
  esac
  printf '%s-%04d\n' "$base" "$((10#$suffix))"
}

# Paths of every <data>/reviews/<set>/<run>/RELATIVE that exists, newest run first.
# RELATIVE holds no glob characters (a validated slug at most).
runs_with() { # runs_with DATA RELATIVE
  local data="$1" relative="$2" file run_dir
  [ -d "$data/reviews" ] || return 0
  for file in "$data"/reviews/*/*/$relative; do
    if [ -f "$file" ]; then
      run_dir="${file%/"$relative"}"
      printf '%s\t%s\t%s\n' "$(run_sort_key "$(basename "$run_dir")")" "$(basename "$(dirname "$run_dir")")" "$file"
    fi
  done | LC_ALL=C sort -r | cut -f3
}

# Creates the first free <BASE>[-n] folder with its reviewers/ folder; prints its path.
create_run_folder() { # create_run_folder SET_DIR BASE
  local set_dir="$1" base="$2" run attempt=1
  run="$set_dir/$base"
  # mkdir without -p is atomic: a concurrent run in the same minute takes the next suffix
  while ! mkdir "$run" 2>/dev/null; do
    [ -d "$run" ] || rw_die "cannot create $run"
    attempt=$((attempt + 1))
    [ "$attempt" -le "$MAX_RUN_SUFFIX" ] || rw_die "too many runs in the same minute"
    run="$set_dir/$base-$attempt"
  done
  mkdir -p "$run/$REPORTS_FOLDER" || rw_die "cannot create $run/$REPORTS_FOLDER"
  printf '%s\n' "$run"
}

# Physical path of ARG, which must be a run folder (<data>/reviews/<set>/<run>); dies otherwise.
resolve_run_folder() { # resolve_run_folder ARG
  local run data reviews
  [ -d "$1" ] || rw_die "run folder '$1' does not exist"
  run="$(cd "$1" && pwd -P)" || rw_die "cannot resolve '$1'"
  data="$(rw_data_dir)" || rw_die "cannot resolve the data dir"
  [ -d "$data/reviews" ] || rw_die "no run folders under $data"
  reviews="$(cd "$data/reviews" && pwd -P)"
  [ "$(dirname "$(dirname "$run")")" = "$reviews" ] || rw_die "'$1' is not a run folder inside $reviews"
  printf '%s\n' "$run"
}

cmd_root() {
  [ $# -eq 0 ] || rw_usage "$RW_EXIT_USAGE"
  rw_find_root .
}

cmd_data() {
  [ $# -eq 0 ] || rw_usage "$RW_EXIT_USAGE"
  rw_data_dir .
}

cmd_init_run() {
  [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
  local review_set root timestamp base set_dir run
  review_set="$(sanitize_set_name "$1")"
  [ -n "$review_set" ] || rw_die "invalid set name '$1'"
  root="$(rw_find_root .)" || rw_die "cannot resolve ROOT"
  timestamp="$(rw_now)"
  base="$(printf '%s' "$timestamp" | tr -d ':')"
  rw_valid_run_id "$base" || rw_die "unexpected timestamp '$timestamp'"
  set_dir="$root/.reviews/reviews/$review_set"
  mkdir -p "$set_dir" || rw_die "cannot create $set_dir"
  run="$(create_run_folder "$set_dir" "$base")" || return $?
  ensure_excludes "$root" || rw_warn "could not update the git exclude file"
  printf '%s\n' "$run"
}

cmd_slug() {
  [ $# -eq 3 ] || rw_usage "$RW_EXIT_USAGE"
  case "$2" in
    pr) rw_slug_pr "$1" "$3" ;;
    branch) rw_slug_branch "$1" "$3" ;;
    wip) rw_slug_wip "$1" "$3" ;;
    *) rw_usage "$RW_EXIT_USAGE" ;;
  esac
}

cmd_finals() {
  [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
  local slug="$1" data file
  rw_valid_slug "$slug" || rw_die "invalid slug '$slug'"
  data="$(rw_data_dir)" || rw_die "cannot resolve the data dir"
  runs_with "$data" "$FINAL_FILE" | while IFS= read -r file; do
    if rw_awk paths-target-match.awk -v slug="$slug" "$file"; then printf '%s\n' "$file"; fi
  done
}

cmd_history_prev() {
  local slug="" exclude="" data file status found=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --exclude)
        rw_require_value "$1" "$#"
        exclude="$2"
        shift 2
        ;;
      -*) rw_usage "$RW_EXIT_USAGE" ;;
      *)
        [ -z "$slug" ] || rw_usage "$RW_EXIT_USAGE"
        slug="$1"
        shift
        ;;
    esac
  done
  [ -n "$slug" ] || rw_usage "$RW_EXIT_USAGE"
  rw_valid_slug "$slug" || rw_die "invalid slug '$slug'"
  [ -z "$exclude" ] || exclude="$(cd "$exclude" 2>/dev/null && pwd -P)" || exclude=""
  data="$(rw_data_dir)" || rw_die "cannot resolve the data dir"
  runs_with "$data" "$REPORTS_FOLDER/$slug/$HISTORY_FILE" | while IFS= read -r file; do
    [ "$found" -eq 0 ] || continue
    if [ -n "$exclude" ] && [ "$(cd "$(dirname "$file")/../.." && pwd -P)" = "$exclude" ]; then continue; fi
    status="$(rw_awk paths-report-status.awk "$file")"
    case "$status" in
      "" | completed*)
        printf '%s\n' "$file"
        found=1
        ;;
    esac
  done
}

cmd_clean_scratch() {
  [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
  local run scratch
  run="$(resolve_run_folder "$1")" || return $?
  scratch="$run/$SCRATCH_FOLDER"
  if [ ! -d "$scratch" ] || [ -L "$scratch" ]; then return 0; fi
  find "$scratch" -mindepth 1 ! -type d ! -path "$scratch/$KEPT_SCRATCH_FILE" -delete || rw_die "cannot clean $scratch"
  find "$scratch" -mindepth 1 -depth -type d -empty -delete 2>/dev/null
  return 0
}

main() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  local subcommand="$1"
  shift
  case "$subcommand" in
    root) cmd_root "$@" ;;
    data) cmd_data "$@" ;;
    init-run) cmd_init_run "$@" ;;
    slug) cmd_slug "$@" ;;
    finals) cmd_finals "$@" ;;
    history-prev) cmd_history_prev "$@" ;;
    clean-scratch) cmd_clean_scratch "$@" ;;
    -h | --help) rw_usage 0 ;;
    *) rw_usage "$RW_EXIT_USAGE" ;;
  esac
}

main "$@"

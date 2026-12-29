#!/bin/bash
# run-all.sh — run the test files of the harness, each in a clean system-only environment.
#
#   /bin/bash tests/run-all.sh [-v] [TEST_FILE...]
#
# Without files: every tests/test-*.sh, then the pr-team-review check
# (common/skills/extensions/pr-team-review/tests/check.sh).
# With files: only those. A name is tried as given, then inside tests/ (so `test-diff.sh` works from any
# directory), then as tests/test-<name>.sh. The word `check` (or `check.sh`) selects the pr-team-review check.
#   -v          also print the output of passing files
#   -h, --help  print this text
#
# Every file runs from the harness dir as
#   env -i HOME=… TMPDIR=… PATH=tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin  /bin/bash FILE
# so it sees only the macOS tools and the stubs (gh, sleep); the real gh is never on its PATH, and no
# RW_* or FAKE_GH_* variable of the caller leaks in. The one exception is the pr-team-review check: it
# brings its own gh stand-in and needs the real sleep to separate timestamps, so it gets the system
# directories without tests/stubs. /usr/bin/jq must exist, otherwise the run stops at once.
# Output: one PASS/FAIL line per file, the output of failing files, and a final count line.
# Exit: 0 every file passed · 1 a file failed or no file ran · 2 usage error or /usr/bin/jq missing.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HARNESS="$(cd "$HERE/.." && pwd)"
# shellcheck source=../bin/lib/rw-common.sh
. "$HARNESS/bin/lib/rw-common.sh"
RW_PROG="run-all.sh"
EXTENSION_CHECK="$HARNESS/common/skills/extensions/pr-team-review/tests/check.sh"
SYSTEM_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
JQ_BINARY="/usr/bin/jq"
SUMMARY_PATTERN='^== .*: [0-9]+ passed, [0-9]+ failed'

verbose=0
requested_names=""
selected_files=""
work_dir=""
files_passed=0
files_failed=0
assertions_passed=0
assertions_failed=0
failed_labels=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) rw_usage 0 ;;
      -v) verbose=1 ;;
      -*) rw_die "unknown option: $1 (see --help)" ;;
      *) requested_names="$requested_names$1"$'\n' ;;
    esac
    shift
  done
}

check_platform() {
  [ -x "$JQ_BINARY" ] || rw_die "$JQ_BINARY is missing: the harness needs the jq that ships with macOS 15+ (older macOS: install jq)"
}

absolute_path() { # absolute_path FILE
  printf '%s/%s\n' "$(cd "$(dirname "$1")" && pwd)" "$(basename "$1")"
}

resolve_file() { # resolve_file NAME → absolute path of the test file, or return 1
  local name="$1" candidate
  case "$name" in
    check | check.sh)
      [ -f "$EXTENSION_CHECK" ] || return 1
      printf '%s\n' "$EXTENSION_CHECK"
      return 0
      ;;
  esac
  for candidate in "$name" "$HERE/$name" "$HERE/test-$name.sh"; do
    if [ -f "$candidate" ]; then
      absolute_path "$candidate"
      return 0
    fi
  done
  return 1
}

default_files() {
  local file
  for file in "$HERE"/test-*.sh; do
    [ -f "$file" ] && printf '%s\n' "$file"
  done
  [ -f "$EXTENSION_CHECK" ] && printf '%s\n' "$EXTENSION_CHECK"
  return 0
}

select_files() { # sets selected_files: one absolute path per line; dies on an unknown name
  local name resolved
  if [ -z "$requested_names" ]; then
    selected_files="$(default_files)"
    return 0
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    resolved="$(resolve_file "$name")" || rw_die "no such test file: $name"
    selected_files="$selected_files$resolved"$'\n'
  done <<EOF
$requested_names
EOF
}

count_assertions() { # count_assertions OUTPUT_FILE → "passed failed" or "" without a summary line
  local summary
  summary="$(grep -E "$SUMMARY_PATTERN" "$1" | tail -1)"
  [ -n "$summary" ] || return 1
  printf '%s\n' "$summary" | sed -E 's/.*: ([0-9]+) passed, ([0-9]+) failed.*/\1 \2/'
}

path_for() { # path_for FILE → the PATH the file runs with
  if [ "$1" = "$EXTENSION_CHECK" ]; then
    printf '%s\n' "$SYSTEM_PATH"
  else
    printf '%s\n' "$HERE/stubs:$SYSTEM_PATH"
  fi
}

run_one() { # run_one FILE
  local file="$1" label status=0 counts passed failed summary="(no summary line)"
  label="${file#"$HARNESS"/}"
  (cd "$HARNESS" && /usr/bin/env -i HOME="${HOME:-/}" TMPDIR="${TMPDIR:-/tmp}" PATH="$(path_for "$file")" \
    /bin/bash "$file") >"$work_dir/output" 2>&1 </dev/null || status=$?
  if counts="$(count_assertions "$work_dir/output")"; then
    read -r passed failed <<EOF
$counts
EOF
    assertions_passed=$((assertions_passed + passed))
    assertions_failed=$((assertions_failed + failed))
    summary="$passed passed, $failed failed"
  fi
  report_file "$label" "$status" "$summary"
}

report_file() { # report_file LABEL STATUS SUMMARY
  if [ "$2" -eq 0 ]; then
    files_passed=$((files_passed + 1))
    printf 'PASS  %-34s %s\n' "$1" "$3"
    if [ "$verbose" = 1 ]; then sed 's/^/        /' "$work_dir/output"; fi
  else
    files_failed=$((files_failed + 1))
    failed_labels="$failed_labels $1"
    printf 'FAIL  %-34s %s (exit %s)\n' "$1" "$3" "$2"
    sed 's/^/        /' "$work_dir/output"
  fi
}

main() {
  local file ran=0
  parse_args "$@"
  check_platform
  select_files
  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/rw-runall.XXXXXX")" || rw_die "cannot create a temp dir"
  trap 'rm -rf "$work_dir"' EXIT
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    ran=$((ran + 1))
    run_one "$file"
  done <<EOF
$selected_files
EOF
  printf '\n%d file(s) passed, %d failed · %d assertion(s) passed, %d failed\n' \
    "$files_passed" "$files_failed" "$assertions_passed" "$assertions_failed"
  if [ "$ran" -eq 0 ]; then
    rw_warn "no test files found"
    exit "$RW_EXIT_FAIL"
  fi
  if [ "$files_failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_labels" >&2
    exit "$RW_EXIT_FAIL"
  fi
  exit "$RW_EXIT_OK"
}

main "$@"

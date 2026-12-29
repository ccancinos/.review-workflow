#!/bin/bash
# review-error.sh — self-explaining error records and the fix list (CLI over lib/rw-error.sh).
# Invoke as `.review-workflow/bin/review-error.sh <subcommand> …` from ROOT.
#
# usage: review-error.sh append|open|resolve FILE …
#
#   review-error.sh append  FILE --kind K --scope S --what TEXT --why TEXT [--raw "<status> <message>"]
#                [--posted TEXT] [--fix "auto:TEXT"]… [--fix "you:TEXT"]… [--next TEXT]
#       Append an error record under `## Errors` of FILE (final-review.md for publish errors,
#       context.md for all others) and print it. Kinds: publish preflight access reviewer
#       template accounting anchor.
#   review-error.sh open    FILE                     list unresolved fixes: `<n> [auto|you] <text>`
#   review-error.sh resolve FILE N [--note TEXT]     mark fix N done
#
# Test-only: RW_NOW fixes the timestamp of a record.
# Exit: 0 ok · 2 usage / validation / IO error (an unknown or already resolved fix number is exit 2).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-error.sh
. "$HERE/lib/rw-error.sh"
RW_PROG="review-error.sh"

main() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  local subcommand="$1"
  shift
  case "$subcommand" in
    append)
      [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
      rw_error_append "$@"
      ;;
    open)
      [ $# -eq 1 ] || rw_usage "$RW_EXIT_USAGE"
      rw_error_open "$@"
      ;;
    resolve)
      [ $# -ge 2 ] || rw_usage "$RW_EXIT_USAGE"
      rw_error_resolve "$@"
      ;;
    -h | --help) rw_usage 0 ;;
    *)
      echo "$RW_PROG: unknown subcommand '$subcommand'" >&2
      rw_usage "$RW_EXIT_USAGE"
      ;;
  esac
}

main "$@"

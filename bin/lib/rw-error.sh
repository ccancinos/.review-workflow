# rw-error.sh — self-explaining error records and the numbered fix list.
# SOURCE this file (it sources rw-common.sh itself). It prints nothing on source and sets no shell option.
# Targets /bin/bash 3.2. Records are written ONLY through these functions or bin/review-error.sh.
#
#   rw_error_append FILE --kind K --scope S --what TEXT (--why TEXT | --raw "<status> <message>")
#                   [--why TEXT] [--raw TEXT] [--posted TEXT] [--fix "auto:TEXT"]… [--fix "you:TEXT"]…
#                   [--next TEXT]
#       Appends one record under `## Errors` (created when missing; an existing section is extended
#       at its end, before the next `## ` heading) and prints the record. Record format:
#           ### E<n> · <kind> · <scope> · <timestamp>
#           - What: …
#           - Why: …
#             - Raw: <status> <message>        (only with --raw; kept verbatim)
#           - Posted: …                        (default: n/a)
#           - Fix:                             (or "- Fix: none")
#             - [ ] <n> [auto] …
#             - [ ] <n> [you] …
#           - Next: …
#       E<n> and fix numbers are sequential per FILE and never reused (resolved fixes keep their
#       numbers). Newlines inside values are folded to a single space.
#       Kinds: publish preflight access reviewer template accounting anchor.
#   rw_error_open FILE              print every unresolved fix as `<n> [auto|you] <text>`
#   rw_error_resolve FILE N [--note TEXT]   mark fix N done: `[x]` + ` — resolved <timestamp>[: note]`
# Status: 0 ok · 2 usage, validation or IO error (nothing is written on 2) · 1 the file could not be written.

_RW_ERROR_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=rw-common.sh
. "$_RW_ERROR_DIR/rw-common.sh"

RW_ERROR_KINDS="publish preflight access reviewer template accounting anchor"
RW_ERROR_DEFAULT_POSTED="n/a"
RW_ERROR_NO_FIX_NEXT="none — no fix available"
RW_ERROR_TEMP_TEMPLATE="rw-error.XXXXXX"

_rw_error_kind_ok() { # _rw_error_kind_ok KIND
  local known
  for known in $RW_ERROR_KINDS; do
    [ "$known" = "$1" ] && return 0
  done
  return 1
}

# Join the lines of a value with single spaces (drops CR); other characters stay verbatim.
_rw_error_fold() { # _rw_error_fold TEXT
  printf '%s' "$1" | tr -d '\r' | awk 'NR > 1 { printf " " } { printf "%s", $0 }'
}

# Reads --kind … --next from the arguments into the locals of rw_error_append (bash scoping is dynamic).
_rw_error_parse_options() { # _rw_error_parse_options OPTION VALUE…
  local option value
  while [ $# -gt 0 ]; do
    option="$1"
    case "$option" in
      --kind | --scope | --what | --why | --raw | --posted | --next | --fix) ;;
      *)
        _rw_err "rw_error_append: unknown option '$option'"
        return "$RW_EXIT_USAGE"
        ;;
    esac
    [ $# -ge 2 ] || { _rw_err "rw_error_append: $option needs a value"; return "$RW_EXIT_USAGE"; }
    value="$(_rw_error_fold "$2")"
    case "$option" in
      --kind) kind="$value" ;;
      --scope) scope="$value" ;;
      --what) what="$value" ;;
      --why) why="$value" ;;
      --raw) raw="$value" ;;
      --posted) posted="$value" ;;
      --next)
        next="$value"
        have_next=1
        ;;
      --fix)
        case "$value" in
          auto:* | you:*) fixes="$fixes$value"$'\n' ;;
          *)
            _rw_err "rw_error_append: --fix must be 'auto:<text>' or 'you:<text>', got '$value'"
            return "$RW_EXIT_USAGE"
            ;;
        esac
        ;;
    esac
    shift 2
  done
}

# Validates the locals of rw_error_append and fills the defaults (Why from Raw, Posted).
_rw_error_check_fields() {
  _rw_error_kind_ok "$kind" || { _rw_err "rw_error_append: unknown kind '$kind' (one of: $RW_ERROR_KINDS)"; return "$RW_EXIT_USAGE"; }
  [ -n "$scope" ] || { _rw_err "rw_error_append: --scope is required"; return "$RW_EXIT_USAGE"; }
  [ -n "$what" ] || { _rw_err "rw_error_append: --what is required"; return "$RW_EXIT_USAGE"; }
  [ -n "$why" ] || why="$raw"
  [ -n "$why" ] || { _rw_err "rw_error_append: --why (or --raw) is required"; return "$RW_EXIT_USAGE"; }
  [ -n "$posted" ] || posted="$RW_ERROR_DEFAULT_POSTED"
  return 0
}

_rw_error_last_numbers() { # _rw_error_last_numbers FILE: "<last error number> <last fix number>"
  if [ -f "$1" ]; then
    rw_awk error-numbers.awk "$1"
  else
    printf '0 0\n'
  fi
}

_rw_error_default_next() { # _rw_error_default_next LAST_FIX_NUMBER FIX_COUNT
  local first=$(($1 + 1)) count="$2" numbers
  if [ "$count" -eq 0 ]; then
    printf '%s' "$RW_ERROR_NO_FIX_NEXT"
    return 0
  fi
  numbers="$first"
  [ "$count" -lt 2 ] || numbers="$first,$((first + 1))"
  printf 'reply "fix what you can", "fix %s", or answer the [you] items; I re-validate and show only the changes' "$numbers"
}

# `  - [ ] <n> [<tag>] <text>` per queued fix, numbered from FIRST_NUMBER.
_rw_error_fix_lines() { # _rw_error_fix_lines FIRST_NUMBER
  printf '%s' "$fixes" | awk -v first="$1" '
    $0 != "" {
      tag = $0; sub(/:.*/, "", tag)
      text = $0; sub(/^[^:]*:/, "", text)
      printf "  - [ ] %d [%s] %s\n", first++, tag, text
    }'
}

# The record on stdout. Reads the locals of rw_error_append; call it inside $(…) only.
_rw_error_render() { # _rw_error_render ERROR_NUMBER LAST_FIX_NUMBER
  local error_number="$1" last_fix_number="$2" fix_count next_step="$next"
  fix_count="$(printf '%s' "$fixes" | awk '$0 != "" { count++ } END { print count + 0 }')"
  printf '### E%s · %s · %s · %s\n' "$error_number" "$kind" "$scope" "$(rw_now)"
  printf -- '- What: %s\n- Why: %s\n' "$what" "$why"
  # --raw is shown on its own line unless it already IS the Why (no separate --why given).
  if [ -n "$raw" ] && [ "$raw" != "$why" ]; then printf -- '  - Raw: %s\n' "$raw"; fi
  printf -- '- Posted: %s\n' "$posted"
  if [ "$fix_count" -gt 0 ]; then
    printf -- '- Fix:\n'
    _rw_error_fix_lines $((last_fix_number + 1))
  else
    printf -- '- Fix: none\n'
  fi
  if [ "$have_next" -eq 0 ]; then next_step="$(_rw_error_default_next "$last_fix_number" "$fix_count")"; fi
  printf -- '- Next: %s\n' "$next_step"
}

# Writes the record into FILE: a new file gets the `## Errors` heading, an existing one is extended.
_rw_error_store() { # _rw_error_store FILE RECORD
  local file="$1" record="$2" output_file record_file=""
  output_file="$(mktemp "${TMPDIR:-/tmp}/$RW_ERROR_TEMP_TEMPLATE")" || return "$RW_EXIT_FAIL"
  if [ -f "$file" ]; then
    record_file="$(mktemp "${TMPDIR:-/tmp}/$RW_ERROR_TEMP_TEMPLATE")" || { rm -f "$output_file"; return "$RW_EXIT_FAIL"; }
    printf '%s\n' "$record" >"$record_file"
    rw_awk error-insert.awk -v record_file="$record_file" "$file" >"$output_file" || { rm -f "$output_file" "$record_file"; return "$RW_EXIT_FAIL"; }
  else
    printf '## Errors\n\n%s\n' "$record" >"$output_file"
  fi
  cat "$output_file" >"$file" || { rm -f "$output_file" "$record_file"; return "$RW_EXIT_FAIL"; }
  rm -f "$output_file" "$record_file"
  return 0
}

rw_error_append() { # rw_error_append FILE OPTION…
  local file="${1:-}" kind="" scope="" what="" why="" raw="" posted="" next="" fixes="" have_next=0
  local error_number fix_number record
  [ -n "$file" ] || { _rw_err "rw_error_append: missing FILE"; return "$RW_EXIT_USAGE"; }
  shift
  # The helpers read and set the locals declared above (bash scoping is dynamic).
  _rw_error_parse_options "$@" || return $?
  _rw_error_check_fields || return $?
  if [ -e "$file" ] && [ ! -f "$file" ]; then
    _rw_err "rw_error_append: not a regular file: $file"
    return "$RW_EXIT_USAGE"
  fi
  read -r error_number fix_number <<<"$(_rw_error_last_numbers "$file")"
  record="$(_rw_error_render $((error_number + 1)) "$fix_number")"
  _rw_error_store "$file" "$record" || return $?
  printf '%s\n' "$record"
}

rw_error_open() { # rw_error_open FILE
  local file="${1:-}"
  [ -f "$file" ] || { _rw_err "rw_error_open: no such file: $file"; return "$RW_EXIT_USAGE"; }
  rw_awk error-open.awk "$file"
}

rw_error_resolve() { # rw_error_resolve FILE N [--note TEXT]
  local file="${1:-}" fix_number="${2:-}" note="" output_file
  [ -f "$file" ] || { _rw_err "rw_error_resolve: no such file: $file"; return "$RW_EXIT_USAGE"; }
  case "$fix_number" in
    "" | *[!0-9]*) _rw_err "rw_error_resolve: fix number must be numeric, got '$fix_number'"; return "$RW_EXIT_USAGE" ;;
  esac
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --note)
        [ $# -ge 2 ] || { _rw_err "rw_error_resolve: --note needs a value"; return "$RW_EXIT_USAGE"; }
        note="$(_rw_error_fold "$2")"
        shift 2
        ;;
      *) _rw_err "rw_error_resolve: unknown option '$1'"; return "$RW_EXIT_USAGE" ;;
    esac
  done
  output_file="$(mktemp "${TMPDIR:-/tmp}/$RW_ERROR_TEMP_TEMPLATE")" || return "$RW_EXIT_FAIL"
  if ! RW_ERROR_FIX_NUMBER="$fix_number" RW_ERROR_FIX_NOTE="$note" RW_ERROR_FIX_STAMP="$(rw_now)" \
    rw_awk error-resolve.awk "$file" >"$output_file"; then
    rm -f "$output_file"
    _rw_err "rw_error_resolve: fix $fix_number is not open in $file"
    return "$RW_EXIT_USAGE"
  fi
  cat "$output_file" >"$file" || { rm -f "$output_file"; return "$RW_EXIT_FAIL"; }
  rm -f "$output_file"
  return 0
}

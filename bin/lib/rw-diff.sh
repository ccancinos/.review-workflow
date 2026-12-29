# rw-diff.sh — unified-diff helpers for review-diff.sh and review-anchor.sh.
# SOURCE it after rw-common.sh. It prints nothing on source and sets no shell option. Targets /bin/bash 3.2,
# the macOS awk and /usr/bin/jq. The awk and jq programs live in bin/awk and bin/jq.
#
# Functions (return 0 ok · 2 usage or IO error; each prints its own error on stderr):
#   rw_diff_number IN OUT [SLUG BASE HEAD [UNAVAILABLE_FILE]]
#       numbered diff (formats/numbered-diff.md). Missing header values become "-"; BASE and HEAD are cut
#       to 7 characters. UNAVAILABLE_FILE (default IN.unavailable when it exists) lists the paths whose
#       patch GitHub did not return.
#   rw_diff_compare_page PAGE.json OUT_APPEND UNAVAILABLE_APPEND
#       one page of the compare JSON (files[]) as unified-diff text appended to OUT_APPEND; files that have
#       changes but no patch are appended to UNAVAILABLE_APPEND.
#   rw_diff_resolve PATCH PATH SIDE LINES QUOTE_FILE [REPO [SHA]]
#       one TSV line: state<TAB>path<TAB>side<TAB>lines<TAB>candidates<TAB>note (formats/location.md).
#   rw_diff_has_line PATCH PATH SIDE NUMBER     status 0 when that side line of PATH is a line of the diff
#   rw_diff_awk PROGRAM [ARG...]                rw_awk with patch-parse.awk loaded (the patch programs)

RW_DIFF_SHA_DISPLAY_LENGTH=7

rw_diff_error() { # rw_diff_error MESSAGE
  printf '%s: error: %s\n' "${RW_PROG:-$(basename "$0")}" "$1" >&2
}

rw_diff_awk() { # rw_diff_awk PROGRAM [ARG...]
  local program="${1:-}"
  shift
  rw_awk "$program" -f "$(rw_harness_dir)/bin/awk/patch-parse.awk" "$@"
}

rw_diff_number() { # rw_diff_number IN OUT [SLUG BASE HEAD [UNAVAILABLE_FILE]]
  local input_file="${1:-}" output_file="${2:-}" slug="${3:--}" base="${4:--}" head="${5:--}" unavailable_file="${6:-}"
  local temp_file
  if [ -z "$input_file" ] || [ ! -f "$input_file" ]; then
    rw_diff_error "number: no such patch: $input_file"
    return "$RW_EXIT_USAGE"
  fi
  [ -n "$output_file" ] || { rw_diff_error "number: missing output path"; return "$RW_EXIT_USAGE"; }
  [ -n "$slug" ] || slug="-"
  [ -n "$base" ] || base="-"
  [ -n "$head" ] || head="-"
  if [ -z "$unavailable_file" ] && [ -f "$input_file.unavailable" ]; then unavailable_file="$input_file.unavailable"; fi
  if [ -n "$unavailable_file" ] && [ ! -f "$unavailable_file" ]; then
    rw_diff_error "number: no such unavailable list: $unavailable_file"
    return "$RW_EXIT_USAGE"
  fi
  mkdir -p "$(dirname "$output_file")" || return "$RW_EXIT_USAGE"
  temp_file="$(mktemp "$(dirname "$output_file")/.num.XXXXXX")" || return "$RW_EXIT_USAGE"
  RW_DIFF_HEADER="# numbered-diff v1 · $slug · base ${base:0:$RW_DIFF_SHA_DISPLAY_LENGTH} · head ${head:0:$RW_DIFF_SHA_DISPLAY_LENGTH}" \
    RW_DIFF_UNAVAILABLE="$unavailable_file" rw_diff_awk numbered-diff.awk "$input_file" >"$temp_file" || {
    rm -f "$temp_file"
    rw_diff_error "number: awk failed"
    return "$RW_EXIT_USAGE"
  }
  mv "$temp_file" "$output_file"
}

rw_diff_compare_page() { # rw_diff_compare_page PAGE.json OUT_APPEND UNAVAILABLE_APPEND
  local page_file="${1:-}" output_file="${2:-}" unavailable_file="${3:-}" jq_program
  jq_program="$(rw_harness_dir)/bin/jq/compare-page.jq"
  if [ ! -f "$page_file" ]; then
    rw_diff_error "compare: no such page file: $page_file"
    return "$RW_EXIT_USAGE"
  fi
  if ! jq -e 'type == "object" and ((.files // []) | type == "array")' "$page_file" >/dev/null 2>&1; then
    rw_diff_error "compare: response is not a compare object"
    return "$RW_EXIT_USAGE"
  fi
  jq -r --arg output patch -f "$jq_program" "$page_file" >>"$output_file" || return "$RW_EXIT_USAGE"
  jq -r --arg output unavailable -f "$jq_program" "$page_file" >>"$unavailable_file" || return "$RW_EXIT_USAGE"
  return 0
}

rw_diff_check_target() { # rw_diff_check_target FUNCTION PATCH PATH SIDE LINES: shared argument checks
  local caller="$1" patch_file="$2" path="$3" side="$4" lines="$5"
  if [ ! -f "$patch_file" ]; then
    rw_diff_error "$caller: no such patch: $patch_file"
    return "$RW_EXIT_USAGE"
  fi
  if [ -z "$path" ]; then
    rw_diff_error "$caller: missing --path"
    return "$RW_EXIT_USAGE"
  fi
  case "$side" in
    RIGHT | LEFT) ;;
    *) rw_diff_error "$caller: --side must be RIGHT or LEFT"; return "$RW_EXIT_USAGE" ;;
  esac
  case "$lines" in
    "" | *[!0-9-]* | -* | *- | *-*-*)
      rw_diff_error "$caller: --line must be <n> or <n>-<m>"
      return "$RW_EXIT_USAGE"
      ;;
  esac
  return 0
}

rw_diff_resolve() { # rw_diff_resolve PATCH PATH SIDE LINES QUOTE_FILE [REPO [SHA]]
  local patch_file="${1:-}" path="${2:-}" side="${3:-}" lines="${4:-}" quote_file="${5:-}" repo="${6:-}" sha="${7:-}"
  rw_diff_check_target resolve "$patch_file" "$path" "$side" "$lines" || return $?
  if [ ! -f "$quote_file" ]; then
    rw_diff_error "resolve: no such quote file: $quote_file"
    return "$RW_EXIT_USAGE"
  fi
  RW_DIFF_MODE=resolve RW_DIFF_PATH="$path" RW_DIFF_SIDE="$side" RW_DIFF_LINES="$lines" \
    RW_DIFF_QUOTE_FILE="$quote_file" RW_DIFF_REPO="$repo" RW_DIFF_SHA="$sha" \
    rw_diff_awk anchor-resolve.awk "$patch_file"
}

rw_diff_has_line() { # rw_diff_has_line PATCH PATH SIDE NUMBER
  local patch_file="${1:-}" path="${2:-}" side="${3:-}" number="${4:-}"
  [ -f "$patch_file" ] || return "$RW_EXIT_USAGE"
  RW_DIFF_MODE=has-line RW_DIFF_PATH="$path" RW_DIFF_SIDE="$side" RW_DIFF_LINES="$number" \
    rw_diff_awk anchor-resolve.awk "$patch_file"
}

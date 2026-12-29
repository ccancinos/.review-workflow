# rw-common.sh — shared helpers of the .review-workflow scripts.
# SOURCE this file. It prints nothing on source and sets no shell option. Targets /bin/bash 3.2 and the
# macOS userland (BSD awk and sed, /usr/bin/jq); no bash-4 features. The jq helpers need /usr/bin/jq.
#
# Functions return a status; only rw_die and rw_usage exit the process.
#   Paths and config
#     rw_find_root [START_DIR]      ROOT: nearest ancestor holding a .review-workflow/ dir, else the git
#                                   toplevel, else pwd; always a physical path
#     rw_harness_dir                the harness dir, derived from THIS file's own location
#     rw_data_dir                   <ROOT>/.reviews
#     rw_conf_get KEY [DEFAULT]     value of KEY in <harness>/defaults.conf (trailing "  # comment"
#                                   stripped); DEFAULT (or empty) when the key is absent
#     rw_config_account OWNER/REPO  account mapped in <data>/config.json (empty if none)
#     rw_config_set_account OWNER/REPO ACCOUNT   write the mapping (file keeps only version + repos)
#     rw_gh_token ACCOUNT           token on stdout (for $(…) only) via `gh auth token --user`
#   Names, hashes, markers
#     rw_slug_pr OWNER/REPO N       acme-api-298
#     rw_slug_branch OWNER/REPO BRANCH   acme-web-branch-feat-x
#     rw_slug_wip OWNER/REPO BRANCH      acme-web-wip-main
#     rw_sha256 [FILE|-]            hex sha256 of FILE or stdin
#     rw_fp_hash KEY...             fp-xxxxxxxx: normalize (lowercase, trim, collapse whitespace) + sha1
#     rw_lower STR...               lower-cased text
#     rw_now                        YYYY-MM-DDTHH:MM (honors RW_NOW, which exists for tests only)
#     rw_marker RUN WHAT            <!-- rw:RUN:WHAT -->
#   Validators (return 0 valid, 1 invalid; print nothing)
#     rw_valid_repo STR             owner/repo
#     rw_valid_sha STR              40 hex characters
#     rw_valid_sha256 STR           64 hex characters
#     rw_valid_slug STR             lowercase letters and digits joined by single dashes
#     rw_valid_run_id STR           YYYY-MM-DDTHHMM with an optional -n suffix
#   Scripts
#     rw_usage [EXIT]               print the contiguous # block after the shebang of $0 (leading "# "
#                                   removed): stdout when EXIT is 0, else stderr; then exit EXIT (default 2)
#     rw_require_value OPT COUNT    usage error (exit 2) unless COUNT, the remaining argument count, is >= 2
#     rw_die MSG [CODE=2]           message on stderr, exit CODE
#     rw_warn MSG                   message on stderr
#   Files and awk
#     rw_is_harness_link PATH       0 when PATH is a live symlink that resolves into this harness
#     rw_frontmatter FILE           TSV key<TAB>value of the flat frontmatter of FILE
#     rw_awk PROGRAM [ARG...]       awk -f bin/awk/lib-md.awk -f bin/awk/PROGRAM ARG...  (LC_ALL=C)
# Constants: RW_EXIT_OK=0 RW_EXIT_FAIL=1 RW_EXIT_USAGE=2.
# Status codes: 0 ok · 1 invalid (validators) · 2 usage or validation error · other = underlying tool failure.

# Directory of this file, kept as invoked (NOT symlink-resolved: the workspace usually reaches the
# harness through the symlinked path .review-workflow/…, and callers compare against that path).
_RW_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RW_EXIT_OK=0
RW_EXIT_FAIL=1
RW_EXIT_USAGE=2
RW_FP_HEX_LENGTH=8
_RW_PATTERN_REPO='^[A-Za-z0-9_.][A-Za-z0-9_.-]*/[A-Za-z0-9_.-]+$'
_RW_PATTERN_SHA1='^[0-9a-fA-F]{40}$'
_RW_PATTERN_SHA256='^[0-9a-fA-F]{64}$'
_RW_PATTERN_SLUG='^[a-z0-9]+(-[a-z0-9]+)*$'
_RW_PATTERN_RUN_ID='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{4}(-[0-9]+)?$'

rw_die() {
  printf '%s: error: %s\n' "${RW_PROG:-$(basename "$0")}" "${1:-failed}" >&2
  exit "${2:-$RW_EXIT_USAGE}"
}

rw_warn() {
  printf '%s: warning: %s\n' "${RW_PROG:-$(basename "$0")}" "${1:-}" >&2
  return 0
}

_rw_err() { # library-internal error: message on stderr, the caller returns the code
  printf '%s: error: %s\n' "${RW_PROG:-$(basename "$0")}" "$1" >&2
}

# ---- usage -------------------------------------------------------------------------------------

_rw_header_block() { # _rw_header_block FILE: the # block after the shebang, "# " removed
  awk 'NR == 1 && /^#!/ { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"
}

rw_usage() { # rw_usage [EXIT]
  local code="${1:-$RW_EXIT_USAGE}"
  case "$code" in "" | *[!0-9]*) code="$RW_EXIT_USAGE" ;; esac
  if [ "$code" -eq "$RW_EXIT_OK" ]; then
    _rw_header_block "$0"
  else
    _rw_header_block "$0" >&2
  fi
  exit "$code"
}

rw_require_value() { # rw_require_value OPT COUNT
  [ "${2:-0}" -ge 2 ] 2>/dev/null && return 0
  _rw_err "option ${1:-?} needs a value"
  rw_usage "$RW_EXIT_USAGE"
}

# ---- validators --------------------------------------------------------------------------------

rw_valid_repo() { [[ "${1:-}" =~ $_RW_PATTERN_REPO ]]; }
rw_valid_sha() { [[ "${1:-}" =~ $_RW_PATTERN_SHA1 ]]; }
rw_valid_sha256() { [[ "${1:-}" =~ $_RW_PATTERN_SHA256 ]]; }
rw_valid_slug() { [[ "${1:-}" =~ $_RW_PATTERN_SLUG ]]; }
rw_valid_run_id() { [[ "${1:-}" =~ $_RW_PATTERN_RUN_ID ]]; }

# ---- paths -------------------------------------------------------------------------------------

rw_harness_dir() {
  (cd "$_RW_COMMON_DIR/../.." && pwd)
}

rw_find_root() {
  local start_dir candidate
  start_dir="$(cd "${1:-.}" 2>/dev/null && pwd -P)" || return "$RW_EXIT_USAGE"
  candidate="$start_dir"
  while :; do
    if [ -d "$candidate/.review-workflow" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
    [ "$candidate" = "/" ] && break
    candidate="$(dirname "$candidate")"
  done
  if candidate="$(cd "$start_dir" && git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$candidate" ]; then
    (cd "$candidate" && pwd -P)
    return 0
  fi
  printf '%s\n' "$start_dir"
}

rw_data_dir() {
  local root
  root="$(rw_find_root "${1:-.}")" || return "$RW_EXIT_USAGE"
  printf '%s/.reviews\n' "$root"
}

rw_is_harness_link() { # rw_is_harness_link PATH
  local link="${1:-}" target target_dir resolved harness_physical
  [ -L "$link" ] && [ -e "$link" ] || return 1
  target="$(readlink "$link")" || return 1
  case "$target" in
    /*) ;;
    *) target="$(dirname "$link")/$target" ;;
  esac
  target_dir="$(cd "$(dirname "$target")" 2>/dev/null && pwd -P)" || return 1
  resolved="$target_dir/$(basename "$target")"
  harness_physical="$(cd "$(rw_harness_dir)" && pwd -P)"
  case "$resolved" in
    "$harness_physical" | "$harness_physical"/*) return 0 ;;
  esac
  return 1
}

# ---- config ------------------------------------------------------------------------------------

rw_conf_get() { # rw_conf_get KEY [DEFAULT]
  local key="${1:-}" default="${2:-}" file value found=0 line
  [ -n "$key" ] || { _rw_err "rw_conf_get: missing KEY"; return "$RW_EXIT_USAGE"; }
  file="$(rw_harness_dir)/defaults.conf"
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "$key="*)
          value="${line#"$key="}"
          # strip a trailing "  # comment" (whitespace then #), then surrounding whitespace
          value="$(printf '%s' "$value" | sed -E 's/[[:space:]]+#.*$//; s/^[[:space:]]+//; s/[[:space:]]+$//')"
          found=1
          break
          ;;
      esac
    done <"$file"
  fi
  if [ "$found" = 1 ]; then
    printf '%s\n' "$value"
  else
    printf '%s\n' "$default"
  fi
  return 0
}

_rw_config_file() {
  local data_dir
  data_dir="$(rw_data_dir)" || return "$RW_EXIT_USAGE"
  printf '%s/config.json\n' "$data_dir"
}

rw_config_account() { # rw_config_account OWNER/REPO
  local repo="${1:-}" file
  rw_valid_repo "$repo" || { _rw_err "rw_config_account: expected OWNER/REPO, got '$repo'"; return "$RW_EXIT_USAGE"; }
  file="$(_rw_config_file)" || return "$RW_EXIT_USAGE"
  [ -f "$file" ] || return 0
  jq -r --arg repo "$repo" '
    ((.repos // {}) | to_entries
      | map(select((.key | ascii_downcase) == ($repo | ascii_downcase)))
      | .[0].value.account // empty)' "$file" 2>/dev/null
  return 0
}

rw_config_set_account() { # rw_config_set_account OWNER/REPO ACCOUNT
  local repo="${1:-}" account="${2:-}" file dir tmp current
  rw_valid_repo "$repo" || { _rw_err "rw_config_set_account: expected OWNER/REPO, got '$repo'"; return "$RW_EXIT_USAGE"; }
  case "$account" in
    "" | -* | *[!A-Za-z0-9-]*) _rw_err "rw_config_set_account: invalid account '$account'"; return "$RW_EXIT_USAGE" ;;
  esac
  file="$(_rw_config_file)" || return "$RW_EXIT_USAGE"
  dir="$(dirname "$file")"
  mkdir -p "$dir" || return "$RW_EXIT_FAIL"
  current='{}'
  if [ -f "$file" ] && jq -e 'type == "object"' "$file" >/dev/null 2>&1; then current="$(cat "$file")"; fi
  tmp="$(mktemp "$dir/.config.XXXXXX")" || return "$RW_EXIT_FAIL"
  if printf '%s' "$current" | jq --arg repo "$repo" --arg account "$account" '
      {version: 1,
       repos: (((.repos // {}) | with_entries(select(.value | type == "object" and (.account | type == "string"))
                                              | .value = {account: .value.account}))
               + {($repo): {account: $account}})}' >"$tmp"; then
    mv "$tmp" "$file"
  else
    rm -f "$tmp"
    return "$RW_EXIT_FAIL"
  fi
}

rw_gh_token() { # rw_gh_token ACCOUNT — token on stdout only; never logged
  local account="${1:-}" token
  [ -n "$account" ] || { _rw_err "rw_gh_token: missing ACCOUNT"; return "$RW_EXIT_USAGE"; }
  token="$(gh auth token --user "$account" 2>/dev/null)" || return "$RW_EXIT_FAIL"
  [ -n "$token" ] || return "$RW_EXIT_FAIL"
  printf '%s\n' "$token"
}

# ---- names, hashes, markers --------------------------------------------------------------------

rw_lower() { # rw_lower STR...
  printf '%s\n' "$*" | LC_ALL=C tr '[:upper:]' '[:lower:]'
}

_rw_slugify() { # _rw_slugify TEXT
  rw_lower "$1" | LC_ALL=C sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

rw_slug_pr() { # rw_slug_pr OWNER/REPO N
  rw_valid_repo "${1:-}" || { _rw_err "rw_slug_pr: expected OWNER/REPO, got '${1:-}'"; return "$RW_EXIT_USAGE"; }
  case "${2:-}" in
    "" | *[!0-9]*) _rw_err "rw_slug_pr: PR number must be numeric, got '${2:-}'"; return "$RW_EXIT_USAGE" ;;
  esac
  _rw_slugify "$1-$2"
}

rw_slug_branch() { # rw_slug_branch OWNER/REPO BRANCH
  rw_valid_repo "${1:-}" || { _rw_err "rw_slug_branch: expected OWNER/REPO, got '${1:-}'"; return "$RW_EXIT_USAGE"; }
  [ -n "${2:-}" ] || { _rw_err "rw_slug_branch: missing BRANCH"; return "$RW_EXIT_USAGE"; }
  _rw_slugify "$1 branch $2"
}

rw_slug_wip() { # rw_slug_wip OWNER/REPO BRANCH
  rw_valid_repo "${1:-}" || { _rw_err "rw_slug_wip: expected OWNER/REPO, got '${1:-}'"; return "$RW_EXIT_USAGE"; }
  [ -n "${2:-}" ] || { _rw_err "rw_slug_wip: missing BRANCH"; return "$RW_EXIT_USAGE"; }
  _rw_slugify "$1 wip $2"
}

_rw_hash() { # _rw_hash ALGORITHM [FILE|-]: hex digest of FILE or stdin (ALGORITHM = 1 or 256)
  local algorithm="$1" source="${2:--}"
  if command -v shasum >/dev/null 2>&1; then
    if [ "$source" = "-" ]; then shasum -a "$algorithm" | awk '{print $1}'; else shasum -a "$algorithm" "$source" | awk '{print $1}'; fi
  elif command -v "sha${algorithm}sum" >/dev/null 2>&1; then
    if [ "$source" = "-" ]; then "sha${algorithm}sum" | awk '{print $1}'; else "sha${algorithm}sum" "$source" | awk '{print $1}'; fi
  else
    _rw_err "neither shasum nor sha${algorithm}sum found"
    return 127
  fi
}

rw_sha256() { # rw_sha256 [FILE|-]
  local source="${1:--}"
  if [ "$source" != "-" ] && [ ! -f "$source" ]; then
    _rw_err "rw_sha256: no such file: $source"
    return "$RW_EXIT_USAGE"
  fi
  _rw_hash 256 "$source"
}

rw_fp_hash() { # rw_fp_hash KEY...
  local normalized digest
  normalized="$(rw_lower "$*" | LC_ALL=C tr '[:space:]' ' ' | LC_ALL=C sed -E 's/ +/ /g; s/^ //; s/ $//')"
  [ -n "$normalized" ] || { _rw_err "rw_fp_hash: empty key"; return "$RW_EXIT_USAGE"; }
  digest="$(printf '%s' "$normalized" | _rw_hash 1)" || return $?
  printf 'fp-%s\n' "${digest:0:$RW_FP_HEX_LENGTH}"
}

rw_now() {
  if [ -n "${RW_NOW:-}" ]; then
    printf '%s\n' "$RW_NOW"
  else
    date '+%Y-%m-%dT%H:%M'
  fi
}

rw_marker() { # rw_marker RUN WHAT
  printf '<!-- rw:%s:%s -->\n' "${1:-}" "${2:-}"
}

# ---- awk programs ------------------------------------------------------------------------------

rw_awk() { # rw_awk PROGRAM [ARG...]
  local program="${1:-}" awk_dir
  awk_dir="$(rw_harness_dir)/bin/awk"
  [ -f "$awk_dir/$program" ] || { _rw_err "rw_awk: no such program: bin/awk/$program"; return "$RW_EXIT_USAGE"; }
  shift
  LC_ALL=C awk -f "$awk_dir/lib-md.awk" -f "$awk_dir/$program" "$@"
}

rw_frontmatter() { # rw_frontmatter FILE
  [ -f "${1:-}" ] || { _rw_err "rw_frontmatter: no such file: ${1:-}"; return "$RW_EXIT_USAGE"; }
  rw_awk frontmatter.awk "$1"
}

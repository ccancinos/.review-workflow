#!/bin/bash
# `pr-team-review ghread --repo <owner/name> -- <gh args>`: read-only gh passthrough that
# runs with the token of the account mapped to <owner/name> in config.json (via
# gh_auth). Sourced by bin/pr-team-review.
#
# The allowlist is the one of the harness read wrapper (gh-ro); tests/test-ro-allowlist-sync.sh
# runs one shared case table through both, so they cannot drift apart:
#   pr view|diff|list · issue view|list · search prs|issues|code · repo view
#       pr and issue are pinned to <owner/name> (-R <owner/name> is added when absent and
#       a different explicit repo is refused); repo view is pinned the same way.
#   api <path>  exactly one endpoint, only as GET: no method other than GET, no field flags,
#               no --input, no --hostname, no header naming X-HTTP-Method-Override (any case),
#               no unknown flag, no URL endpoint.
#   api graphql only with a query= pair (-f/-F; for -F an @file value is read and checked)
#               that has no mutation (any case); other pairs are variables.
# Result of the allowlist step: the array GHREAD_ARGS holds the final gh argument vector.
# Exit codes: 2 refused (or usage), 4 no account for the repo / auth failure,
# else gh's own exit code. The token is a per-command GH_TOKEN prefix: never
# exported, printed or logged.

GHREAD_ARGS=()
GHREAD_PR_SUBCOMMANDS="view diff list"
GHREAD_ISSUE_SUBCOMMANDS="view list"
GHREAD_SEARCH_SUBCOMMANDS="prs issues code"
GHREAD_REPO_SUBCOMMANDS="view"
GHREAD_ALLOWED_METHOD="GET"
GHREAD_GRAPHQL_ENDPOINT="graphql"
GHREAD_QUERY_KEY="query"
GHREAD_MUTATION_WORD="mutation"
GHREAD_METHOD_OVERRIDE_HEADER="x-http-method-override"
# Statuses of the per-argument classifier (2 is a refusal).
GHREAD_FIELD_VARIABLE=10
GHREAD_FIELD_QUERY=11
GHREAD_POSITIONAL=12

ghread_refuse() {
  printf 'ERROR: refused (not on the read-only allowlist): %s\n' "$*" >&2
  return "$PTR_EX_USAGE"
}

ghread_lower() { printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]'; }

# ghread_listed <word> <space separated list>
ghread_listed() {
  local word="$1" entry
  for entry in $2; do
    [ "$entry" = "$word" ] && return 0
  done
  return 1
}

# ghread_method_ok <value>: only GET (any case) is accepted.
ghread_method_ok() {
  [ "$(printf '%s' "$1" | LC_ALL=C tr '[:lower:]' '[:upper:]')" = "$GHREAD_ALLOWED_METHOD" ]
}

# ghread_header_ok <value>: a header may not name the method override.
ghread_header_ok() {
  case "$(ghread_lower "$1")" in
    *"$GHREAD_METHOD_OVERRIDE_HEADER"*) return 1 ;;
  esac
  return 0
}

# ghread_flag_takes_value <flag>: option flags of `gh api` followed by a value.
ghread_flag_takes_value() {
  case "$1" in
    -X|--method|-f|-F|--field|--raw-field|-H|--header|-q|--jq|-t|--template|--cache|-p|--preview) return 0 ;;
  esac
  return 1
}

# ghread_query_ok <kind: typed|raw> <query text or @file>: no mutation; for typed fields an
# @file is read, stdin refused.
ghread_query_ok() {
  local kind="$1" text="$2"
  if [ "$kind" = typed ]; then
    case "$text" in
      @-) ghread_refuse "api graphql query from stdin cannot be checked" || return ;;
      @*)
        [ -r "${text#@}" ] || ghread_refuse "api graphql query file '${text#@}' is not readable" || return
        text="$(cat "${text#@}")"
        ;;
    esac
  fi
  if grep -qiF "$GHREAD_MUTATION_WORD" <<<"$text"; then
    ghread_refuse "api graphql mutation" || return
  fi
  return "$GHREAD_FIELD_QUERY"
}

# ghread_api_field <kind: typed|raw> <key=value>: classify one field pair.
ghread_api_field() {
  local kind="$1" pair="$2"
  case "$pair" in
    *=*) ;;
    *) ghread_refuse "api field '$pair' is not key=value" || return ;;
  esac
  if [ "${pair%%=*}" = "$GHREAD_QUERY_KEY" ]; then
    ghread_query_ok "$kind" "${pair#*=}"
    return
  fi
  return "$GHREAD_FIELD_VARIABLE"
}

# ghread_api_flag <base> <value> <has_value>: classify one argument of `gh api`.
# 0 accepted, 2 refused, GHREAD_FIELD_* a field pair, GHREAD_POSITIONAL a non-flag word.
ghread_api_flag() {
  local base="$1" value="$2" has_value="$3"
  case "$base" in
    --input) ghread_refuse "api --input (request bodies are not allowed)" ;;
    --hostname) ghread_refuse "api --hostname" ;;
    -X|--method) ghread_method_ok "$value" || ghread_refuse "api method '$value' (only GET is allowed)" ;;
    -f|--raw-field) ghread_api_field raw "$value" ;;
    -F|--field) ghread_api_field typed "$value" ;;
    -H|--header) ghread_header_ok "$value" || ghread_refuse "api header '$value' can change the HTTP method" ;;
    -q|--jq|-t|--template|--cache|-p|--preview) return 0 ;;
    --paginate|--slurp|-i|--include|--silent|--verbose)
      [ "$has_value" = 0 ] || ghread_refuse "api flag '$base' takes no value"
      ;;
    --) ghread_refuse "api: '--' is not supported" ;;
    -*) ghread_refuse "api flag '$base' is not on the allowlist" ;;
    *) return "$GHREAD_POSITIONAL" ;;
  esac
}

# ghread_api_finish <endpoint> <field count> <query seen>: checks that need the whole command.
ghread_api_finish() {
  local endpoint="$1" field_count="$2" query_seen="$3"
  [ -n "$endpoint" ] || ghread_refuse "api needs an endpoint" || return
  case "$endpoint" in
    *://*) ghread_refuse "api endpoint must be a path, not a URL" || return ;;
  esac
  if [ "$endpoint" != "$GHREAD_GRAPHQL_ENDPOINT" ]; then
    [ "$field_count" -eq 0 ] || ghread_refuse "api field flags (only allowed for api graphql)" || return
    return 0
  fi
  [ "$query_seen" = 1 ] || ghread_refuse "api graphql needs a query= pair (-f/-F)" || return
  return 0
}

# ghread_check_api <args after "api">: 0 allowed, 2 refused (message on stderr).
ghread_check_api() {
  local flag base value has_value status endpoint="" field_count=0 query_seen=0
  while [ $# -gt 0 ]; do
    flag="$1"
    shift
    base="$flag"
    value=""
    has_value=0
    case "$flag" in
      --?*=*) base="${flag%%=*}"; value="${flag#*=}"; has_value=1 ;;
      -[XfFHqtp]?*) value="${flag#-?}"; base="${flag%"$value"}"; has_value=1 ;;
    esac
    if [ "$has_value" = 0 ] && ghread_flag_takes_value "$base"; then
      [ $# -gt 0 ] || ghread_refuse "api $base needs a value" || return
      value="$1"
      has_value=1
      shift
    fi
    status=0
    ghread_api_flag "$base" "$value" "$has_value" || status=$?
    case "$status" in
      0) ;;
      "$GHREAD_FIELD_VARIABLE") field_count=$((field_count + 1)) ;;
      "$GHREAD_FIELD_QUERY") field_count=$((field_count + 1)); query_seen=1 ;;
      "$GHREAD_POSITIONAL")
        [ -z "$endpoint" ] || ghread_refuse "api takes exactly one endpoint (got '$endpoint' and '$base')" || return
        endpoint="$base"
        ;;
      *) return "$status" ;;
    esac
  done
  ghread_api_finish "$endpoint" "$field_count" "$query_seen"
}

# ghread_pin_flag <owner/name> <gh args…>: sets GHREAD_ARGS; a -R/--repo flag must name the
# repo, and one is appended when absent.
ghread_pin_flag() {
  local repo="$1" want seen=0 flag value
  shift
  GHREAD_ARGS=("$@")
  want="$(ghread_lower "$repo")"
  while [ $# -gt 0 ]; do
    flag="$1"
    shift
    case "$flag" in
      -R|--repo)
        [ $# -gt 0 ] || ghread_refuse "$flag needs a value" || return
        value="$1"
        shift
        ;;
      --repo=*) value="${flag#--repo=}" ;;
      -R?*) value="${flag#-R}" ;;
      *) continue ;;
    esac
    seen=1
    [ "$(ghread_lower "$value")" = "$want" ] || ghread_refuse "explicit repo '$value' differs from $repo" || return
  done
  [ "$seen" = 1 ] || GHREAD_ARGS=("${GHREAD_ARGS[@]}" -R "$repo")
  return 0
}

# ghread_pin_repo_view <owner/name> <gh args…> (`repo view …`): the repo argument is added when
# absent and must be the repo when given.
ghread_pin_repo_view() {
  local repo="$1" third="${4:-}"
  shift
  case "$third" in
    ""|-*) GHREAD_ARGS=(repo view "$repo" "${@:3}") ;;
    *)
      [ "$(ghread_lower "$third")" = "$(ghread_lower "$repo")" ] || ghread_refuse "gh repo view '$third' differs from $repo" || return
      GHREAD_ARGS=("$@")
      ;;
  esac
  return 0
}

# ghread_prepare <owner/name> <gh args…>: the allowlist step. 0 allowed (GHREAD_ARGS set),
# 2 refused (message on stderr).
ghread_prepare() {
  local repo="$1" command="${2:-}" subcommand="${3:-}"
  GHREAD_ARGS=("${@:2}")
  case "$command" in
    pr)
      ghread_listed "$subcommand" "$GHREAD_PR_SUBCOMMANDS" || ghread_refuse "gh pr ${subcommand:-<none>}" || return
      ghread_pin_flag "$repo" "${@:2}"
      ;;
    issue)
      ghread_listed "$subcommand" "$GHREAD_ISSUE_SUBCOMMANDS" || ghread_refuse "gh issue ${subcommand:-<none>}" || return
      ghread_pin_flag "$repo" "${@:2}"
      ;;
    search)
      ghread_listed "$subcommand" "$GHREAD_SEARCH_SUBCOMMANDS" || ghread_refuse "gh search ${subcommand:-<none>}" || return
      ;;
    repo)
      ghread_listed "$subcommand" "$GHREAD_REPO_SUBCOMMANDS" || ghread_refuse "gh repo ${subcommand:-<none>}" || return
      ghread_pin_repo_view "$repo" "${@:2}"
      ;;
    api) ghread_check_api "${@:3}" ;;
    *) ghread_refuse "gh ${command:-<none>}" ;;
  esac
}

# Account mapped to <owner> <name> in config.json (empty when unmapped; case-insensitive).
ghread_account() {
  cfg_exists || return 0
  jq -r --arg o "$1" --arg n "$2" \
    '(.repos // [])[] | select(((.owner | ascii_downcase) == ($o | ascii_downcase)) and ((.name | ascii_downcase) == ($n | ascii_downcase))) | (.account // empty)' \
    "$PTR_CONFIG" 2>/dev/null | head -n 1
}

# ghread_valid_repo <owner/name>: exactly one slash, valid names, no leading dash.
ghread_valid_repo() {
  local owner name
  case "$1" in
    */*/*|/*|*/|*/-*|-*) return 1 ;;
    */*) ;;
    *) return 1 ;;
  esac
  owner="${1%%/*}"
  name="${1#*/}"
  ptr_valid_name "$owner" && ptr_valid_name "$name"
}

# ghread_run <owner/name> <gh args…>: allowlist, account, identity check, the call.
ghread_run() {
  local repo="$1" account rc=0
  ghread_prepare "$@" || return "$PTR_EX_USAGE"
  account="$(ghread_account "${repo%%/*}" "${repo#*/}")"
  if [ -z "$account" ]; then
    die "$PTR_EX_AUTH" "no gh account mapped for $repo in $PTR_CONFIG (run: $PTR_NAME init)"
  fi
  ptr_mk_tmp
  gh_auth "$repo" "$account" || return "$PTR_EX_AUTH"
  GH_TOKEN="$PTR_TOK" GH_PROMPT_DISABLED=1 gh "${GHREAD_ARGS[@]}" || rc=$?
  PTR_TOK=""
  return "$rc"
}

cmd_ghread() {
  local repo=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo)
        [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--repo needs owner/name"
        repo="$2"
        shift 2
        ;;
      --) shift; break ;;
      -h|--help)
        say "usage: $PTR_NAME ghread --repo <owner/name> -- <gh args>   (read-only; mapped account)"
        return 0
        ;;
      *) die "$PTR_EX_USAGE" "unknown gh option: $1 (usage: $PTR_NAME ghread --repo <owner/name> -- <gh args>)" ;;
    esac
  done
  [ -n "$repo" ] || die "$PTR_EX_USAGE" "gh needs --repo <owner/name>"
  ghread_valid_repo "$repo" || die "$PTR_EX_USAGE" "invalid --repo: $repo (expected owner/name)"
  [ $# -gt 0 ] || die "$PTR_EX_USAGE" "gh needs the gh arguments after --"
  ghread_run "$repo" "$@"
}

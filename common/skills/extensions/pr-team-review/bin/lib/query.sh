#!/bin/bash
# status and query: read-only, offline. Nothing here writes to the data dir.
# Sourced by bin/pr-team-review.

# --repo matching: "owner/name" is exact; a bare "name" matches the repo dir
# name under any owner. Usage: query_repo_match <want> <owner> <repo>
query_repo_match() {
  case "$1" in
    */*) [ "$1" = "$2/$3" ] ;;
    *) [ "$1" = "$3" ] ;;
  esac
}

# Index files to stream (<data_dir>/<owner>/<repo>/index.ndjson), optionally
# narrowed by --repo. Owners starting with "_" (_reviews, _fixtures) or "."
# and legacy "owner__repo" dirs are never repos.
query_index_files() {
  local want="$1" f rdir repo owner
  for f in "$PTR_DATA"/*/*/index.ndjson; do
    [ -f "$f" ] || continue
    rdir="${f%/index.ndjson}"
    repo="${rdir##*/}"
    owner="${rdir%/*}"
    owner="${owner##*/}"
    case "$owner" in _*|.*|*__*) continue ;; esac
    if [ -n "$want" ] && ! query_repo_match "$want" "$owner" "$repo"; then
      continue
    fi
    printf '%s\n' "$f"
  done
}

# Legacy flat dirs (<owner>__<repo>) left by older versions: JSON array of
# basenames. Reported by status; never read, written or deleted.
query_legacy_dirs() {
  local d out=""
  for d in "$PTR_DATA"/*__*/; do
    [ -d "$d" ] || continue
    d="${d%/}"
    out="$out$(basename "$d")
"
  done
  printf '%s' "$out" | jq -Rsc 'split("\n") | map(select(length > 0))'
}

cmd_status() {
  local json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -h|--help) say "usage: $PTR_NAME status [--json]"; return 0 ;;
      *) die "$PTR_EX_USAGE" "unknown status option: $1" ;;
    esac
    shift
  done
  cfg_require
  local owner name enabled account path rdir cursor partial f info="" statsf="" asof asrc
  while IFS="$(printf '\t')" read -r owner name enabled account path; do
    [ -n "$name" ] || continue
    rdir="$(ptr_repo_dir "$owner" "$name")"
    cursor="$(ptr_read_cursor "$rdir")"
    partial=""
    for f in "$rdir"/raw/*.partial.json; do
      [ -e "$f" ] || continue
      partial="$(basename "$f" .partial.json)"
    done
    asof="$(index_as_of "$rdir/raw" "$cursor")"
    asrc="$(printf '%s' "$asof" | cut -f2)"
    asof="$(printf '%s' "$asof" | cut -f1)"
    info="$info$(jq -nc --arg repo "$owner/$name" --argjson enabled "$enabled" --arg account "$account" \
      --arg cursor "$cursor" --arg partial "$partial" --arg as_of "$asof" --arg as_of_source "$asrc" \
      '{repo: $repo, enabled: $enabled, account: (if $account == "-" then null else $account end),
        cursor: (if $cursor == "" then null else $cursor end),
        newest_partial: (if $partial == "" then null else $partial end),
        as_of: (if $as_of == "" then null else $as_of end),
        as_of_source: (if $as_of_source == "" then null else $as_of_source end)}')
"
    if [ -f "$rdir/stats.json" ]; then
      statsf="$statsf$rdir/stats.json
"
    fi
  done <<EOF
$(cfg_repo_rows all)
EOF
  local stats="[]"
  if [ -n "$statsf" ]; then
    stats="$(printf '%s' "$statsf" | tr '\n' '\0' | xargs -0 jq -c '{repo, prs: .totals.prs, comments: .generated_from.comments}' | jq -sc '.')"
  fi
  printf "%s" "$info" | jq -n -r --slurpfile info /dev/stdin \
    --argjson stats "$stats" \
    --argjson staleness "$(cfg_get '.staleness_hours' "$PTR_DEFAULT_STALENESS_HOURS")" \
    --argjson gen "$(cfg_generated_patterns)" --argjson legacy "$(query_legacy_dirs)" \
    --argjson json "$json" --arg data "$PTR_DATA" \
    -f "$PTR_JQ_DIR/status.jq"
}

query_usage() {
  cat <<EOF
usage: $PTR_NAME query [filters] [--limit N] [--json]

Filters (combined with AND; bot comments excluded unless --bots):
  --repo <owner/name|name>  exact owner/name, or a bare name (any owner)
  --pr <n>             one PR
  --ticket <id>        PR title, branch or body contains id
  --touched <substr>   PR changed a file whose path contains substr (file or
                       directory prefix); repeat the flag to OR several, rows deduped
  --exclude-pr <n>     drop PR n from every mode: rows, --recurring counts, --coverage
  --coverage <file>... per file: comments on the file itself / on its directory
                       (other filters apply; --file/--text/--limit ignored); files
                       matching generated_patterns get status "generated" (not in k/m)
  --file <substr>      inline comment path contains substr
  --blocking           Conventional Comments (blocking) only
  --label <l>          issue|suggestion|nitpick|question|thought|praise|note|todo|chore|typo|polish
                       (also matches labels embedded in review summaries)
  --text <regex>       body matches regex (case-insensitive)
  --author <login>     comment author
  --since <date>       YYYY-MM-DD, ISO, or relative Nd|Nw|Nm|Ny
  --recurring <term>   count distinct PRs (and how many as blocking) whose human
                       comments match term (author replies excluded; blocking = the
                       label at the match); "likely team convention" at >= min_recurring
  --bots               include bot comments
  --limit <n>          max rows (default $PTR_DEFAULT_LIMIT); text output <= limit*3 lines
  --json               JSON rows instead of text: full body (never clipped) plus
                       id, comment_url, pr_url, pr_date, pr_state, label, match_label,
                       labels, blocking_source, path, line, author, author_kind,
                       pr_author, author_reply, resolved, thread_id, reply_to
                       (see references/schema.md)
EOF
}

cmd_query() {
  local repo="" pr="" ticket="" touched="" file="" blocking=false label="" text="" author=""
  local since="" recurring="" bots=false limit="$PTR_DEFAULT_LIMIT" json=0 exclude_pr="" coverage=""
  local nl
  nl="$(printf '\nx')"; nl="${nl%x}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --blocking) blocking=true ;;
      --bots) bots=true ;;
      --json) json=1 ;;
      -h|--help) query_usage; return 0 ;;
      --coverage)
        [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--coverage needs at least one file"
        shift
        while [ $# -gt 0 ]; do
          case "$1" in --*) break ;; esac
          coverage="${coverage:+$coverage$nl}$1"
          shift
        done
        [ -n "$coverage" ] || die "$PTR_EX_USAGE" "--coverage needs at least one file"
        continue ;;
      --repo|--pr|--exclude-pr|--ticket|--touched|--file|--label|--text|--author|--since|--recurring|--limit)
        [ $# -ge 2 ] || die "$PTR_EX_USAGE" "$1 needs a value"
        case "$1" in
          --repo) repo="$2" ;;
          --pr) pr="$2" ;;
          --exclude-pr) exclude_pr="$2" ;;
          --ticket) ticket="$2" ;;
          --touched) touched="${touched:+$touched$nl}$2" ;;
          --file) file="$2" ;;
          --label) label="$2" ;;
          --text) text="$2" ;;
          --author) author="$2" ;;
          --since) since="$2" ;;
          --recurring) recurring="$2" ;;
          --limit) limit="$2" ;;
        esac
        shift ;;
      *) die "$PTR_EX_USAGE" "unknown query option: $1 (see: $PTR_NAME query --help)" ;;
    esac
    shift
  done
  ptr_is_uint "$limit" && [ "$limit" -gt 0 ] || die "$PTR_EX_USAGE" "--limit must be a positive integer"
  if [ -n "$pr" ]; then ptr_is_uint "$pr" || die "$PTR_EX_USAGE" "--pr must be a number"; fi
  if [ -n "$exclude_pr" ]; then ptr_is_uint "$exclude_pr" || die "$PTR_EX_USAGE" "--exclude-pr must be a number"; fi
  if [ -n "$coverage" ] && [ -n "$recurring" ]; then die "$PTR_EX_USAGE" "--coverage and --recurring cannot be combined"; fi
  if [ -n "$text" ]; then
    jq -n --arg r "$text" '"" | test($r; "i")' >/dev/null 2>&1 || die "$PTR_EX_USAGE" "invalid --text regex: $text"
  fi
  if [ -n "$recurring" ]; then
    jq -n --arg r "$recurring" '"" | test($r; "i")' >/dev/null 2>&1 || die "$PTR_EX_USAGE" "invalid --recurring term: $recurring"
  fi
  if [ -n "$since" ]; then
    since="$(ptr_since_iso "$since")" || since=""
    [ -n "$since" ] || die "$PTR_EX_USAGE" "invalid --since value"
  fi
  cfg_require

  local f
  f="$(jq -nc --arg repo "$repo" --arg pr "$pr" --arg exclude_pr "$exclude_pr" --arg ticket "$ticket" --arg touched "$touched" \
    --arg file "$file" --argjson blocking "$blocking" --arg label "$label" --arg text "$text" \
    --arg author "$author" --arg since "$since" --argjson bots "$bots" '
    def n: if . == "" then null else . end;
    {repo: ($repo | n), pr: ($pr | n | if . == null then null else tonumber end),
     exclude_pr: ($exclude_pr | n | if . == null then null else tonumber end), ticket: ($ticket | n),
     touched: ($touched | n | if . == null then null else split("\n") end), file: ($file | n), blocking: $blocking, label: ($label | n),
     text: ($text | n), author: ($author | n), since: ($since | n), bots: $bots}')"

  local files
  files="$(query_index_files "$repo")"
  if [ -z "$files" ]; then
    if [ "$json" = 1 ]; then
      printf '[]\n'
    fi
    say "no results (no synced data${repo:+ for repo '$repo'}; run: $PTR_NAME sync)" >&2
    [ "$json" = 1 ] || say "no results"
    return 0
  fi
  if [ -n "$coverage" ]; then
    local cfiles
    cfiles="$(printf '%s' "$coverage" | jq -Rsc 'split("\n") | map(select(length > 0))')"
    printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 jq -n -r -L "$PTR_JQ_DIR" \
      --argjson f "$f" --argjson files "$cfiles" --argjson gen "$(cfg_generated_patterns)" --argjson json "$json" \
      -f "$PTR_JQ_DIR/coverage.jq"
    return 0
  fi
  if [ -n "$recurring" ]; then
    printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 jq -n -r -L "$PTR_JQ_DIR" \
      --arg term "$recurring" --argjson f "$f" --argjson limit "$limit" \
      --argjson min "$(cfg_get '.min_recurring' "$PTR_DEFAULT_MIN_RECURRING")" --argjson json "$json" \
      -f "$PTR_JQ_DIR/recurring.jq"
    return 0
  fi
  printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 jq -n -r -L "$PTR_JQ_DIR" \
    --argjson f "$f" --argjson limit "$limit" --argjson json "$json" \
    -f "$PTR_JQ_DIR/query.jq"
}

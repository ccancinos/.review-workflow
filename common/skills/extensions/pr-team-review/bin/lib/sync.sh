#!/bin/bash
# sync: per enabled repo
#   identity gate -> replay -> window -> chunks -> fetch -> follow-ups -> gate
#   -> raw (verbatim) -> merge -> derive -> cursor (atomic mv, LAST).
# Sourced by bin/pr-team-review.

# Cursor ISO ("2026-11-05T13:00:02Z") -> runId form ("2026-11-05T130002Z").
ptr_run_id() { printf '%s\n' "${1//:/}"; }

sync_write_cursor() {
  printf '%s\n' "$2" >"$1/cursor.tmp"
  mv -f "$1/cursor.tmp" "$1/cursor"
}

# Replay complete raw files newer than the cursor (crash recovery).
sync_replay() {
  local scope="$1" rdir="$2" cursor="$3" crun f base list="$PTR_TMP/replay.list" last
  crun="$(ptr_run_id "${cursor:-}")"
  : >"$list"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    base="$(basename "$f" .json)"
    if [ -z "$cursor" ] || [ "$base" \> "$crun" ]; then
      printf '%s\n' "$f" >>"$list"
    fi
  done <<EOF
$(index_complete_raw "$rdir/raw")
EOF
  [ -s "$list" ] || return 0
  last="$(tail -n 1 "$list")"
  local to
  to="$(jq -r '.window.to // empty' "$last")"
  [ -n "$to" ] || return 0
  # shellcheck disable=SC2046
  index_apply "$rdir" $(cat "$list") || return 1
  index_derive "$rdir" "$scope" "$to" || return 1
  sync_write_cursor "$rdir" "$to"
  log INFO "$scope" "replayed=$(grep -c . "$list") cursor=$to"
}

# sync_repo <owner> <name> <account> <since override> -> return code
sync_repo() {
  local owner="$1" name="$2" account="$3" since_opt="$4"
  local scope="$owner/$name" rdir cursor from to run_start run_id
  rdir="$(ptr_repo_dir "$owner" "$name")"
  mkdir -p "$rdir/raw" "$rdir/prs"

  gh_auth "$scope" "$account" || return $?

  cursor="$(ptr_read_cursor "$rdir")"
  sync_replay "$scope" "$rdir" "$cursor" || { log ERROR "$scope" "replay_failed"; PTR_TOK=""; return "$PTR_EX_UNEXPECTED"; }
  cursor="$(ptr_read_cursor "$rdir")"

  run_start="$(ptr_ts)"
  run_id="$(ptr_run_id "$run_start")"
  to="$run_start"
  if [ -n "$since_opt" ]; then
    from="$since_opt"
  elif [ -n "$cursor" ]; then
    from="$cursor"
  else
    local cfg_since months
    cfg_since="$(cfg_get '.since' '')"
    if [ -n "$cfg_since" ]; then
      from="$(ptr_since_iso "$cfg_since")" || from=""
      [ -n "$from" ] || { log ERROR "$scope" "invalid_config_since value=$cfg_since"; PTR_TOK=""; return "$PTR_EX_CONFIG"; }
    else
      months="$(cfg_get '.backfill_months' "$PTR_DEFAULT_BACKFILL_MONTHS")"
      from="$(ptr_since_iso "${months}m")"
    fi
  fi

  local plan="$PTR_TMP/plan.tsv" chunks="$PTR_TMP/chunks.ndjson" fus="$PTR_TMP/followups.ndjson"
  : >"$plan"; : >"$chunks"; : >"$fus"
  if ! gh_plan "$scope" "$owner" "$name" "$from" "$to" month "$plan"; then
    PTR_TOK=""
    return "$PTR_EX_UNEXPECTED"
  fi
  local a b n overflow
  while IFS="$(printf '\t')" read -r a b n overflow; do
    [ -n "$a" ] || continue
    if [ "$n" = 0 ]; then
      jq -nc --arg from "$a" --arg to "$b" \
        '{from: $from, to: $to, issueCount: 0, collected: 0, pages: 0, cost: 0, overflow: false, pages_data: []}' >>"$chunks"
      continue
    fi
    gh_fetch_chunk "$scope" "$owner" "$name" "$a" "$b" "$overflow" "$chunks" || { PTR_TOK=""; return "$PTR_EX_UNEXPECTED"; }
  done <"$plan"

  local num conn
  while IFS="$(printf '\t')" read -r num conn; do
    [ -n "$num" ] || continue
    gh_fetch_followup "$scope" "$owner" "$name" "$num" "$conn" "$fus" || { PTR_TOK=""; return "$PTR_EX_UNEXPECTED"; }
  done <<EOF
$(ptr_jq -s -r -f "$PTR_JQ_DIR/needs_more.jq" "$chunks")
EOF
  PTR_TOK=""

  # Raw envelope: GraphQL pages verbatim plus run metadata (no config copy).
  local env="$PTR_TMP/envelope.json" verdict
  jq -n -c --arg run "$run_id" --arg repo "$scope" --arg from "$from" --arg to "$to" \
    --slurpfile chunks "$chunks" --slurpfile fu "$fus" \
    '{schema: 1, run_id: $run, repo: $repo, window: {from: $from, to: $to},
      chunks: $chunks, followups: $fu, complete: false}' >"$env"
  verdict="$(ptr_jq -c -f "$PTR_JQ_DIR/gate.jq" "$env")"
  local stats
  stats="$(printf '%s' "$verdict" | jq -r '"chunks=\(.chunks) issueCount=\(.issueCount) collected=\(.collected) prs=\(.prs) pages=\(.pages) followups=\(.followups) cost=\(.cost)"')"

  if [ "$(printf '%s' "$verdict" | jq -r '.complete')" != "true" ]; then
    jq -c '.complete = false' "$env" >"$rdir/raw/$run_id.partial.json.tmp"
    mv -f "$rdir/raw/$run_id.partial.json.tmp" "$rdir/raw/$run_id.partial.json"
    log INCOMPLETE "$scope" "$stats from=$from to=$to bad_chunks=$(printf '%s' "$verdict" | jq -r '.bad_chunks | join(",") | if . == "" then "-" else . end') missing=$(printf '%s' "$verdict" | jq -r '.missing | .[0:20] | join(",") | if . == "" then "-" else . end') result=partial raw=raw/$run_id.partial.json cursor_unchanged=${cursor:-never}"
    return "$PTR_EX_INCOMPLETE"
  fi

  local prs_in
  prs_in="$(printf '%s' "$verdict" | jq -r '.prs')"
  if [ "$prs_in" -gt 0 ]; then
    jq -c '.complete = true' "$env" >"$rdir/raw/$run_id.json.tmp"
    mv -f "$rdir/raw/$run_id.json.tmp" "$rdir/raw/$run_id.json"
    index_apply "$rdir" "$rdir/raw/$run_id.json" || { log ERROR "$scope" "merge_failed raw=raw/$run_id.json"; return "$PTR_EX_UNEXPECTED"; }
    index_derive "$rdir" "$scope" "$to" || { log ERROR "$scope" "derive_failed"; return "$PTR_EX_UNEXPECTED"; }
  elif [ ! -f "$rdir/index.ndjson" ]; then
    index_derive "$rdir" "$scope" "$to"
  else
    index_summary "$rdir" "$scope" "$to" "$(cfg_get '.threshold' "$PTR_DEFAULT_THRESHOLD")"
  fi
  sync_write_cursor "$rdir" "$to"
  log INFO "$scope" "$stats from=$from to=$to result=complete cursor=$to"
  return 0
}

cmd_sync() {
  local only="" since_opt="" since_raw=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--repo needs a value"; only="$2"; shift ;;
      --since) [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--since needs a date"; since_raw="$2"; shift ;;
      -h|--help) say "usage: $PTR_NAME sync [--repo <name>] [--since <YYYY-MM-DD|Nd|Nw|Nm|Ny>]"; return 0 ;;
      *) die "$PTR_EX_USAGE" "unknown sync option: $1" ;;
    esac
    shift
  done
  cfg_require
  if [ -n "$since_raw" ]; then
    since_opt="$(ptr_since_iso "$since_raw")" || since_opt=""
    [ -n "$since_opt" ] || die "$PTR_EX_USAGE" "invalid --since: $since_raw"
  fi
  ptr_mk_tmp
  mkdir -p "$PTR_DATA"
  PTR_SYNC_LOG="$PTR_DATA/sync.log"

  # Validate every name before any network call.
  local owner name enabled account path matched=0
  while IFS="$(printf '\t')" read -r owner name enabled account path; do
    [ -n "$name" ] || continue
    if [ -n "$only" ] && [ "$only" != "$name" ] && [ "$only" != "$owner/$name" ]; then
      continue
    fi
    matched=1
    if [ "$enabled" = "true" ] && { ! ptr_valid_name "$owner" || ! ptr_valid_name "$name"; }; then
      die "$PTR_EX_USAGE" "invalid owner/repo in config: '$owner/$name' (allowed: A-Z a-z 0-9 _ . -)"
    fi
  done <<EOF
$(cfg_repo_rows all)
EOF
  if [ -n "$only" ] && [ "$matched" = 0 ]; then
    die "$PTR_EX_CONFIG" "unknown repo: $only"
  fi

  local rc=0 code ran=0
  while IFS="$(printf '\t')" read -r owner name enabled account path; do
    [ -n "$name" ] || continue
    if [ -n "$only" ] && [ "$only" != "$name" ] && [ "$only" != "$owner/$name" ]; then
      continue
    fi
    if [ "$enabled" != "true" ]; then
      log SKIP "$owner/$name" "reason=disabled"
      continue
    fi
    ran=$((ran + 1))
    code=0
    sync_repo "$owner" "$name" "$account" "$since_opt" || code=$?
    [ "$code" -gt "$rc" ] && rc="$code"
  done <<EOF
$(cfg_repo_rows all)
EOF
  if [ "$ran" = 0 ]; then
    log SKIP - "reason=no_enabled_repos hint=repos_enable"
  fi
  return "$rc"
}

#!/bin/bash
# GitHub access: per-account token, identity gate, GraphQL calls with retries
# and rate-limit waits, chunk planner. Sourced by bin/pr-team-review.
#
# The token lives only in PTR_TOK and is passed as a per-command GH_TOKEN
# prefix. It is never exported, echoed, logged, or written to disk, and the
# active gh account is never switched.

PTR_TOK=""

# gh_auth <scope> <account>: load the account token and verify identity.
# Returns 4 (and logs AUTH-FAIL) on any mismatch; nothing is fetched.
gh_auth() {
  local scope="$1" account="$2" login
  PTR_TOK=""
  if [ "$account" = "-" ] || [ -z "$account" ]; then
    log AUTH-FAIL "$scope" "reason=no_account hint=re-run_init_after_gh_auth_login"
    return "$PTR_EX_AUTH"
  fi
  PTR_TOK="$(gh auth token --user "$account" 2>/dev/null || true)"
  if [ -z "$PTR_TOK" ]; then
    log AUTH-FAIL "$scope" "reason=no_token account=$account hint=gh_auth_login"
    return "$PTR_EX_AUTH"
  fi
  if ! GH_TOKEN="$PTR_TOK" ptr_retry "$scope" "$PTR_TMP/user.out" "$PTR_TMP/user.err" gh api user --jq .login; then
    log AUTH-FAIL "$scope" "reason=identity_check_failed account=$account"
    PTR_TOK=""
    return "$PTR_EX_AUTH"
  fi
  login="$(head -n 1 "$PTR_TMP/user.out")"
  if [ "$login" != "$account" ]; then
    log AUTH-FAIL "$scope" "reason=login_mismatch expected=$account got=${login:-none}"
    PTR_TOK=""
    return "$PTR_EX_AUTH"
  fi
  return 0
}

# Sleep until resetAt when the remaining budget is low. Arg: response file
# (single response or slurped page array).
gh_rate_wait() {
  local scope="$1" file="$2" wait
  wait="$(jq -r --argjson reserve "$PTR_RATE_RESERVE" --argjson cap "$PTR_RATE_MAX_WAIT" '
    (if type == "array" then map(.data.rateLimit?) else [.data.rateLimit?] end)
    | map(select(. != null)) | last
    | if . == null or .remaining >= $reserve then 0
      else ((.resetAt | fromdate) - now + 5 | floor | if . < 0 then 0 elif . > $cap then $cap else . end) end
  ' "$file" 2>/dev/null || printf '0')"
  if [ "${wait:-0}" -gt 0 ]; then
    log WARN "$scope" "rate_limit_low wait=${wait}s"
    sleep "$wait"
  fi
}

# gh_graphql <scope> <out> [--paginate] <gh api graphql args...>
gh_graphql() {
  local scope="$1" out="$2"; shift 2
  local errf="$out.err"
  if ! GH_TOKEN="$PTR_TOK" ptr_retry "$scope" "$out" "$errf" gh api graphql "$@"; then
    log ERROR "$scope" "graphql_failed detail=\"$(head -c 300 "$errf" | tr '\n"' ' _')\""
    return 1
  fi
  gh_rate_wait "$scope" "$out"
}

# Result count for one window (cost 1).
gh_probe() {
  local scope="$1" q="$2" out="$PTR_TMP/probe.json"
  gh_graphql "$scope" "$out" -F "query=@$PTR_GQL_DIR/probe.graphql" -f "q=$q" || return 1
  jq -r '.data.search.issueCount // 0' "$out"
}

# Chunk planner: month -> week -> day until each window returns < 1,000.
# Appends "from\tto\tissueCount\toverflow" lines to <plan file>.
gh_plan() {
  local scope="$1" owner="$2" name="$3" from="$4" to="$5" unit="$6" plan="$7"
  local a b n sub
  while IFS="$(printf '\t')" read -r a b; do
    [ -n "$a" ] || continue
    n="$(gh_probe "$scope" "repo:$owner/$name is:pr updated:$a..$b")" || return 1
    if [ "$n" -lt "$PTR_SEARCH_CAP" ]; then
      printf '%s\t%s\t%s\tfalse\n' "$a" "$b" "$n" >>"$plan"
    else
      case "$unit" in
        month) sub=week ;;
        week) sub=day ;;
        *) sub="" ;;
      esac
      if [ -z "$sub" ]; then
        log WARN "$scope" "day_window_over_cap window=$a..$b issueCount=$n"
        printf '%s\t%s\t%s\ttrue\n' "$a" "$b" "$n" >>"$plan"
      else
        gh_plan "$scope" "$owner" "$name" "$a" "$b" "$sub" "$plan" || return 1
      fi
    fi
  done <<EOF
$(jq -nr --arg from "$from" --arg to "$to" --arg unit "$unit" -f "$PTR_JQ_DIR/chunks.jq")
EOF
}

# Fetch every page of one window -> one chunk object line appended to <chunks>.
gh_fetch_chunk() {
  local scope="$1" owner="$2" name="$3" from="$4" to="$5" overflow="$6" chunks="$7"
  local pages="$PTR_TMP/pages.json"
  gh_graphql "$scope" "$pages" --paginate --slurp -F "query=@$PTR_GQL_DIR/search.graphql" \
    -f "q=repo:$owner/$name is:pr updated:$from..$to" || return 1
  jq -c --arg from "$from" --arg to "$to" --argjson overflow "$overflow" '
    {from: $from, to: $to,
     issueCount: (.[0].data.search.issueCount // 0),
     collected: ([.[].data.search.nodes[]? | select(type == "object" and has("number")) | .number] | unique | length),
     pages: length,
     cost: ([.[].data.rateLimit.cost // 0] | add // 0),
     overflow: $overflow,
     pages_data: .}' "$pages" >>"$chunks"
}

# Follow-up pagination for one PR connection -> one line appended to <followups>.
gh_fetch_followup() {
  local scope="$1" owner="$2" name="$3" number="$4" conn="$5" followups="$6"
  local pages="$PTR_TMP/followup.json"
  gh_graphql "$scope" "$pages" --paginate --slurp -F "query=@$PTR_GQL_DIR/pr-$conn.graphql" \
    -f "owner=$owner" -f "name=$name" -F "number=$number" || return 1
  jq -c --argjson n "$number" --arg c "$conn" '{number: $n, connection: $c, pages: .}' "$pages" >>"$followups"
}

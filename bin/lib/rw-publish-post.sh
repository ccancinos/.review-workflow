# rw-publish-post.sh — `gh-publish post`: post the previewed payload to GitHub.
# SOURCE it after rw-common.sh and rw-publish-build.sh (and the guards, which collect the logins). Prints
# nothing on source and sets no shell option. Targets /bin/bash 3.2.
#
#   rw_publish_post     per PR, in order: ONE atomic review, each thread reply, each reaction. Prints one line
#                       per element on stdout (`posted|skipped|failed <review|reply|react> <slug> <url|E-id>`),
#                       appends `## Publish results` and `## Errors` to final-review.md. 0 all posted · 5 some
#                       element failed. Re-entry skips the elements already listed under `## Publish results`.
#   Retries: transient failures only (no HTTP status, 5xx, 429, 403 with rate-limit headers or message), at most
#   publish_max_attempts, waiting publish_backoff_seconds or the retry-after / reset time; a wait longer than
#   publish_max_wait_seconds stops the run with an [auto] fix. The marker of the element is looked up before
#   every retry (and after the last attempt): found → recorded, never posted twice.
#   Writes use `gh` from PATH with the mapped account's token as a per-command GH_TOKEN (never exported, printed
#   or written to run files); reads go through the sibling gh-ro.
# Globals read: rw_publish_run_dir rw_publish_run_id rw_publish_final rw_publish_payload rw_publish_tmp.

RW_PUBLISH_ANCHOR_CLI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/review-anchor.sh"
RW_PUBLISH_DEFAULT_MAX_ATTEMPTS=3
RW_PUBLISH_DEFAULT_MAX_WAIT=120
RW_PUBLISH_DEFAULT_BACKOFFS="2,8"
RW_PUBLISH_FALLBACK_WAIT=2
RW_PUBLISH_MESSAGE_EXCERPT=300
RW_PUBLISH_EXIT_PARTIAL=5

# ---- setup and small helpers -------------------------------------------------------------------------

_rw_publish_post_setup() {
  rw_publish_max_attempts="$(rw_conf_get publish_max_attempts "$RW_PUBLISH_DEFAULT_MAX_ATTEMPTS")"
  rw_publish_max_wait="$(rw_conf_get publish_max_wait_seconds "$RW_PUBLISH_DEFAULT_MAX_WAIT")"
  rw_publish_backoffs="$(rw_conf_get publish_backoff_seconds "$RW_PUBLISH_DEFAULT_BACKOFFS")"
  case "$rw_publish_max_attempts" in "" | *[!0-9]*) rw_publish_max_attempts="$RW_PUBLISH_DEFAULT_MAX_ATTEMPTS" ;; esac
  case "$rw_publish_max_wait" in "" | *[!0-9]*) rw_publish_max_wait="$RW_PUBLISH_DEFAULT_MAX_WAIT" ;; esac
  rw_publish_http_sequence=0
  rw_publish_stop_ref=""
  rw_publish_dup_kind="" rw_publish_dup_marker="" rw_publish_dup_comment_id="" rw_publish_dup_content=""
  : >"$rw_publish_tmp/failures.tsv"
  : >"$rw_publish_tmp/summary.tsv"
  : >"$rw_publish_tmp/error-ids.txt"
}

rw_publish_append_result() { # rw_publish_append_result LINE: add to `## Publish results`
  local candidate="$rw_publish_final.tmp.$$"
  RW_PUBLISH_RESULT_LINE="$1" rw_awk results-append.awk "$rw_publish_final" >"$candidate" && mv "$candidate" "$rw_publish_final"
}

_rw_publish_result_line() { # SLUG WHAT: the first result line of the element (FAILED lines never match)
  grep -F -- " · $1 · $2" "$rw_publish_final" 2>/dev/null | grep -E '^- [0-9T:-]+ · ' | sed -n '1p'
}

_rw_publish_review_url() { # RESULT_LINE → the url recorded after `review`
  printf '%s' "$1" | sed -n 's/^.* · review \([^ ]*\).*$/\1/p' | sed -n '1p'
}

# ---- HTTP --------------------------------------------------------------------------------------------

_rw_publish_http_post() { # PATH JSONFILE; uses rw_publish_token
  local output status_line
  rw_publish_http_sequence=$((rw_publish_http_sequence + 1))
  output="$rw_publish_tmp/out.$rw_publish_http_sequence"
  rw_publish_http_body="$rw_publish_tmp/body.$rw_publish_http_sequence"
  rw_publish_http_headers="$rw_publish_tmp/headers.$rw_publish_http_sequence"
  rw_publish_http_error="$rw_publish_tmp/error.$rw_publish_http_sequence"
  GH_TOKEN="$rw_publish_token" gh api -i -X POST "$1" --input "$2" >"$output" 2>"$rw_publish_http_error"
  rw_publish_http_rc=$?
  : >"$rw_publish_http_headers"
  : >"$rw_publish_http_body"
  rw_publish_http_status=""
  status_line="$(sed -n '1p' "$output" | tr -d '\r')"
  if [ "${status_line#HTTP/}" != "$status_line" ]; then
    rw_publish_http_status="$(printf '%s' "$status_line" | sed -n 's/^HTTP\/[0-9.]* \([0-9][0-9][0-9]\).*/\1/p')"
    awk -v headers="$rw_publish_http_headers" -v body="$rw_publish_http_body" 'BEGIN { in_headers = 1 }
      in_headers { sub(/\r$/, ""); if ($0 == "") { in_headers = 0; next } if (NR > 1) print > headers; next }
      { print > body }' "$output"
  else
    cat "$output" >"$rw_publish_http_body"
  fi
  if [ -z "$rw_publish_http_status" ] && [ "$rw_publish_http_rc" != 0 ]; then
    rw_publish_http_status="$(sed -n 's/.*(HTTP \([0-9][0-9][0-9]\)).*/\1/p' "$rw_publish_http_error" | sed -n '1p')"
  fi
  return 0
}

_rw_publish_http_header() { # NAME → value of the response header (lower-cased name, spaces removed)
  awk -F': *' -v name="$1" 'tolower($1) == name { print $2; exit }' "$rw_publish_http_headers" | tr -d ' \r'
}

_rw_publish_http_message() { # human message of the last failed call
  local message
  message="$(jq -r '(.message // "") + (if ((.errors // []) | length) > 0
    then ": " + ([.errors[] | if type == "string" then . else (.message // tojson) end] | join("; ")) else "" end)' "$rw_publish_http_body" 2>/dev/null)"
  [ -n "$message" ] || message="$(head -c "$RW_PUBLISH_MESSAGE_EXCERPT" "$rw_publish_http_body" | tr '\r\n' '  ' | sed 's/[[:space:]]*$//')"
  [ -n "$message" ] || message="$(sed 's/^gh: //' "$rw_publish_http_error" | sed -n '1p' | sed 's/[[:space:]]*$//')"
  printf '%s' "$message"
}

_rw_publish_is_transient() {
  case "$rw_publish_http_status" in
    "") return 0 ;;
    5?? | 429) return 0 ;;
    403)
      grep -qi '^retry-after:' "$rw_publish_http_headers" && return 0
      [ "$(_rw_publish_http_header x-ratelimit-remaining)" = "0" ] && return 0
      case "$(rw_lower "$(_rw_publish_http_message)")" in *"rate limit"*) return 0 ;; esac
      return 1
      ;;
  esac
  return 1
}

_rw_publish_backoff() { # ATTEMPT → configured wait before the next attempt
  local attempt="$1" position=1 wait="" last="" saved_ifs="$IFS"
  IFS=,
  for wait in $rw_publish_backoffs; do
    last="$wait"
    [ "$position" = "$attempt" ] && break
    position=$((position + 1))
  done
  IFS="$saved_ifs"
  case "$last" in "" | *[!0-9]*) last="$RW_PUBLISH_FALLBACK_WAIT" ;; esac
  printf '%s' "$last"
}

_rw_publish_wait_seconds() { # ATTEMPT → seconds to wait before the next attempt
  local retry_after reset remaining wait
  retry_after="$(_rw_publish_http_header retry-after)"
  case "$retry_after" in "" | *[!0-9]*) ;; *) printf '%s' "$retry_after"; return 0 ;; esac
  reset="$(_rw_publish_http_header x-ratelimit-reset)"
  remaining="$(_rw_publish_http_header x-ratelimit-remaining)"
  case "$reset" in
    "" | *[!0-9]*) ;;
    *)
      if [ "$remaining" = "0" ] || [ "$rw_publish_http_status" = "429" ] || [ "$rw_publish_http_status" = "403" ]; then
        wait=$((reset - $(date +%s)))
        [ "$wait" -lt 1 ] && wait=1
        printf '%s' "$wait"
        return 0
      fi
      ;;
  esac
  _rw_publish_backoff "$1"
}

_rw_publish_until() { # SECONDS → YYYY-MM-DDTHH:MM (empty when `date` cannot compute it)
  date -v+"$1"S '+%Y-%m-%dT%H:%M' 2>/dev/null || date -d "+$1 seconds" '+%Y-%m-%dT%H:%M' 2>/dev/null || true
}

# ---- duplicate check ---------------------------------------------------------------------------------
# Globals set before posting an element: rw_publish_dup_kind (review|reply|react), rw_publish_dup_marker,
# rw_publish_dup_comment_id and rw_publish_dup_content (reactions).

_rw_publish_dup_listing() { # the listing that would hold the element, or failure
  local repo="$rw_publish_pr_repo" number="$rw_publish_pr_number"
  case "$rw_publish_dup_kind" in
    review) "$RW_PUBLISH_READER" "$repo" api "repos/$repo/pulls/$number/reviews" --paginate 2>/dev/null ;;
    reply) "$RW_PUBLISH_READER" "$repo" api "repos/$repo/pulls/$number/comments" --paginate 2>/dev/null ;;
    react) "$RW_PUBLISH_READER" "$repo" api "repos/$repo/pulls/comments/$rw_publish_dup_comment_id/reactions" --paginate 2>/dev/null ;;
    *) return 1 ;;
  esac
}

_rw_publish_dup_check() { # prints the url of the already posted element and returns 0; 1 when not found
  local listing found login="$rw_publish_pr_login"
  listing="$(_rw_publish_dup_listing)" || return 1
  [ -n "$listing" ] || return 1
  if [ "$rw_publish_dup_kind" = react ]; then
    found="$(printf '%s' "$listing" | jq -r --arg content "$rw_publish_dup_content" --arg login "$login" \
      '.[]? | select(.content == $content) | select(((.user.login // "") | ascii_downcase) == ($login | ascii_downcase)) | "found"' 2>/dev/null | sed -n '1p')"
    [ -n "$found" ] || return 1
    printf '%s\n' "https://github.com/$rw_publish_pr_repo/pull/$rw_publish_pr_number#discussion_r$rw_publish_dup_comment_id"
    return 0
  fi
  found="$(printf '%s' "$listing" | jq -r --arg marker "$rw_publish_dup_marker" --arg login "$login" \
    '.[]? | select(((.user.login // "") | ascii_downcase) == ($login | ascii_downcase)) | select((.body // "") | contains($marker)) | (.html_url // "-")' 2>/dev/null | sed -n '1p')"
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# _rw_publish_post_element PATH JSONFILE → rw_publish_element_{ok,url,status,message,attempts,stop,wait}
_rw_publish_post_element() {
  local attempt=1 wait url
  rw_publish_element_ok=0 rw_publish_element_url="" rw_publish_element_status="" rw_publish_element_message=""
  rw_publish_element_stop=0 rw_publish_element_wait=0
  while :; do
    rw_publish_element_attempts="$attempt"
    _rw_publish_http_post "$1" "$2"
    if [ "$rw_publish_http_rc" = 0 ]; then
      rw_publish_element_ok=1
      rw_publish_element_url="$(jq -r '.html_url // empty' "$rw_publish_http_body" 2>/dev/null | sed -n '1p')"
      return 0
    fi
    rw_publish_element_status="$rw_publish_http_status"
    rw_publish_element_message="$(_rw_publish_http_message)"
    _rw_publish_is_transient || return 1
    if [ "$attempt" -ge "$rw_publish_max_attempts" ]; then
      url="$(_rw_publish_dup_check)" && { rw_publish_element_ok=1; rw_publish_element_url="$url"; return 0; }
      return 1
    fi
    wait="$(_rw_publish_wait_seconds "$attempt")"
    if [ "$wait" -gt "$rw_publish_max_wait" ]; then
      rw_publish_element_stop=1
      rw_publish_element_wait="$wait"
      return 1
    fi
    sleep "$wait"
    url="$(_rw_publish_dup_check)" && { rw_publish_element_ok=1; rw_publish_element_url="$url"; return 0; }
    attempt=$((attempt + 1))
  done
}

# ---- failures ----------------------------------------------------------------------------------------
# failures.tsv: slug kind element status message attempts stop wait ref account repo (`-` = empty), one line
# per failed element; the line number minus one is the failure index that `ref` points to.

_rw_publish_failure_count() {
  wc -l <"$rw_publish_tmp/failures.tsv" | tr -d ' '
}

_rw_publish_failure_add() { # SLUG KIND ELEMENT REF: record the failure of the last element (REF `-` = own cause)
  local status="${rw_publish_element_status:--}" message
  message="$(printf '%s' "${rw_publish_element_message:--}" | tr '\t\r\n' '   ')"
  [ -n "$message" ] || message="-"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$status" "$message" \
    "$rw_publish_element_attempts" "$rw_publish_element_stop" "$rw_publish_element_wait" "$4" \
    "$rw_publish_pr_account" "$rw_publish_pr_repo" >>"$rw_publish_tmp/failures.tsv"
}

_rw_publish_failure_skip() { # KIND ELEMENT REF: an element that was not attempted because of failure REF
  printf '%s\t%s\t%s\t-\t-\t0\t0\t0\t%s\t-\t-\n' "$rw_publish_pr_slug" "$1" "$2" "$3" >>"$rw_publish_tmp/failures.tsv"
}

# ---- elements of one PR ------------------------------------------------------------------------------

_rw_publish_post_review() {
  local existing review_file="$rw_publish_tmp/review.$rw_publish_pr_index.json" url comment_count failure_index
  existing="$(_rw_publish_result_line "$rw_publish_pr_slug" "review ")"
  if [ -n "$rw_publish_stop_ref" ]; then
    _rw_publish_failure_skip review review "$rw_publish_stop_ref"
    rw_publish_pr_failure_ref="$rw_publish_stop_ref"
  elif [ -n "$existing" ]; then
    rw_publish_pr_review_url="$(_rw_publish_review_url "$existing")"
    printf 'skipped review %s already-posted\n' "$rw_publish_pr_slug"
  else
    jq -c ".prs[$rw_publish_pr_index]
      | {commit_id: .commit_id, event: .decision, body: .body}
        + (if ((.comments // []) | length) > 0 then
            {comments: [.comments[] | {path: .path, body: .body, line: .line, side: .side}
                         + (if .start_line != null then {start_line: .start_line, start_side: (.start_side // .side)} else {} end)]}
           else {} end)" "$rw_publish_payload" >"$review_file"
    comment_count="$(jq ".prs[$rw_publish_pr_index].comments // [] | length" "$rw_publish_payload")"
    rw_publish_dup_kind=review
    rw_publish_dup_marker="$(rw_marker "$rw_publish_run_id" "$rw_publish_pr_slug:review")"
    if _rw_publish_post_element "repos/$rw_publish_pr_repo/pulls/$rw_publish_pr_number/reviews" "$review_file"; then
      url="${rw_publish_element_url:--}"
      rw_publish_pr_review_url="$url"
      rw_publish_append_result "- $(rw_now) · $rw_publish_pr_slug · review $url · $rw_publish_pr_decision · $comment_count comments · commit $(printf '%s' "$rw_publish_pr_commit" | cut -c1-7)"
      printf 'posted review %s %s\n' "$rw_publish_pr_slug" "$url"
    else
      failure_index="$(_rw_publish_failure_count)"
      _rw_publish_failure_add "$rw_publish_pr_slug" review review "-"
      [ "$rw_publish_element_stop" = 1 ] && rw_publish_stop_ref="$failure_index"
      rw_publish_pr_failure_ref="$failure_index"
    fi
  fi
  return 0
}

# KIND ELEMENT PATH JSONFILE FIXED_URL: a reply or a reaction, after the review
_rw_publish_post_follow_up() {
  local kind="$1" element="$2" path="$3" body_file="$4" fixed_url="$5" existing url failure_index
  if [ -n "$rw_publish_pr_failure_ref" ]; then _rw_publish_failure_skip "$kind" "$element" "$rw_publish_pr_failure_ref"; return 0; fi
  if [ -n "$rw_publish_stop_ref" ]; then _rw_publish_failure_skip "$kind" "$element" "$rw_publish_stop_ref"; return 0; fi
  existing="$(_rw_publish_result_line "$rw_publish_pr_slug" "$element ")"
  if [ -n "$existing" ]; then
    _rw_publish_count_follow_up "$kind"
    printf 'skipped %s %s already-posted\n' "$kind" "$rw_publish_pr_slug"
    return 0
  fi
  if _rw_publish_post_element "$path" "$body_file"; then
    url="${fixed_url:-${rw_publish_element_url:--}}"
    _rw_publish_count_follow_up "$kind"
    rw_publish_append_result "- $(rw_now) · $rw_publish_pr_slug · $element $url"
    printf 'posted %s %s %s\n' "$kind" "$rw_publish_pr_slug" "$url"
  else
    failure_index="$(_rw_publish_failure_count)"
    _rw_publish_failure_add "$rw_publish_pr_slug" "$kind" "$element" "-"
    [ "$rw_publish_element_stop" = 1 ] && rw_publish_stop_ref="$failure_index"
  fi
  return 0
}

_rw_publish_count_follow_up() { # KIND
  case "$1" in
    reply) rw_publish_pr_replies=$((rw_publish_pr_replies + 1)) ;;
    *) rw_publish_pr_reactions=$((rw_publish_pr_reactions + 1)) ;;
  esac
}

_rw_publish_post_replies() {
  local rows position=0 item comment_id body_file
  rows="$(jq -r ".prs[$rw_publish_pr_index].replies // [] | .[] | [.item, .in_reply_to] | @tsv" "$rw_publish_payload")"
  [ -n "$rows" ] || return 0
  while IFS=$'\t' read -r item comment_id; do
    position=$((position + 1))
    body_file="$rw_publish_tmp/reply.$rw_publish_pr_index.$position.json"
    jq -c ".prs[$rw_publish_pr_index].replies[$((position - 1))] | {body: .body}" "$rw_publish_payload" >"$body_file"
    rw_publish_dup_kind=reply
    rw_publish_dup_marker="$(rw_marker "$rw_publish_run_id" "item-$item")"
    _rw_publish_post_follow_up reply "reply item $item" \
      "repos/$rw_publish_pr_repo/pulls/$rw_publish_pr_number/comments/$comment_id/replies" "$body_file" ""
  done <<EOF
$rows
EOF
}

_rw_publish_post_reactions() {
  local rows position=0 item comment_id content body_file
  rows="$(jq -r ".prs[$rw_publish_pr_index].reactions // [] | .[] | [(.item // 0), .comment_id, .content] | @tsv" "$rw_publish_payload")"
  [ -n "$rows" ] || return 0
  while IFS=$'\t' read -r item comment_id content; do
    position=$((position + 1))
    body_file="$rw_publish_tmp/react.$rw_publish_pr_index.$position.json"
    jq -c ".prs[$rw_publish_pr_index].reactions[$((position - 1))] | {content: .content}" "$rw_publish_payload" >"$body_file"
    rw_publish_dup_kind=react
    rw_publish_dup_comment_id="$comment_id"
    rw_publish_dup_content="$content"
    _rw_publish_post_follow_up react "react item $item" \
      "repos/$rw_publish_pr_repo/pulls/comments/$comment_id/reactions" "$body_file" \
      "https://github.com/$rw_publish_pr_repo/pull/$rw_publish_pr_number#discussion_r$comment_id"
  done <<EOF
$rows
EOF
}

_rw_publish_post_pr() { # INDEX
  local fields
  rw_publish_pr_index="$1"
  fields="$(jq -r ".prs[$1] | [.slug, .decision, (.repo // \"-\"), ((.number // 0) | tostring), (.commit_id // \"-\"), (.account // \"-\")] | @tsv" "$rw_publish_payload")"
  IFS=$'\t' read -r rw_publish_pr_slug rw_publish_pr_decision rw_publish_pr_repo rw_publish_pr_number rw_publish_pr_commit rw_publish_pr_account <<<"$fields"
  rw_publish_pr_review_url="" rw_publish_pr_failure_ref="" rw_publish_pr_replies=0 rw_publish_pr_reactions=0
  if [ "$rw_publish_pr_decision" = SKIP ]; then
    grep -Fq " · $rw_publish_pr_slug · skipped (decision SKIP)" "$rw_publish_final" \
      || rw_publish_append_result "- $(rw_now) · $rw_publish_pr_slug · skipped (decision SKIP)"
    printf 'skipped review %s SKIP\n' "$rw_publish_pr_slug"
    printf '%s\tskip\t-\t0\t0\n' "$rw_publish_pr_slug" >>"$rw_publish_tmp/summary.tsv"
    return 0
  fi
  rw_publish_token="$(rw_gh_token "$rw_publish_pr_account")"
  rw_publish_pr_login="$(rw_publish_login_of "$rw_publish_pr_slug")"
  _rw_publish_post_review
  _rw_publish_post_replies
  _rw_publish_post_reactions
  printf '%s\t%s\t%s\t%s\t%s\n' "$rw_publish_pr_slug" "$([ -n "$rw_publish_pr_failure_ref" ] && echo none || echo posted)" \
    "${rw_publish_pr_review_url:--}" "$rw_publish_pr_replies" "$rw_publish_pr_reactions" >>"$rw_publish_tmp/summary.tsv"
}

# ---- report ------------------------------------------------------------------------------------------

_rw_publish_posted_summary() { # what was posted per PR, one line
  local slug state url replies reactions out="" part
  while IFS=$'\t' read -r slug state url replies reactions; do
    if [ "$state" = skip ]; then part="$slug skipped (SKIP)"
    elif [ "$state" = none ]; then part="$slug nothing"
    else
      part="$slug review $url"
      [ "$replies" -gt 0 ] && part="$part + $replies $([ "$replies" = 1 ] && echo reply || echo replies)"
      [ "$reactions" -gt 0 ] && part="$part + $reactions $([ "$reactions" = 1 ] && echo reaction || echo reactions)"
    fi
    out="${out:+$out · }$part"
  done <"$rw_publish_tmp/summary.tsv"
  printf '%s' "$out"
}

_rw_publish_not_posted_list() {
  awk -F'\t' '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $3 }' "$rw_publish_tmp/failures.tsv"
}

# Sets rw_publish_text_what / _why / _fix_first / _enrich (1 = add the fixes of the anchor check) for one failure.
_rw_publish_failure_text() { # SLUG KIND ELEMENT STATUS MESSAGE ATTEMPTS STOP WAIT ACCOUNT REPO
  local slug="$1" kind="$2" element="$3" status="$4" message="$5" attempts="$6" stop="$7" wait="$8" account="$9" repo="${10}" until_ts
  rw_publish_text_enrich=0
  if [ "$stop" = 1 ]; then
    until_ts="$(_rw_publish_until "$wait")"
    rw_publish_text_what="GitHub rate limit: the wait ($wait s) is longer than the allowed $rw_publish_max_wait s — stopped; $element for $slug was not posted and the rest of the run was not attempted"
    rw_publish_text_why="HTTP $status — rate limited, retry in about $wait s${until_ts:+ (until $until_ts)}"
    rw_publish_text_fix_first="auto:AF-2: wait $wait s${until_ts:+ (until $until_ts)}, then run post again for $element on $slug (posted elements are skipped; the duplicate check runs before any retry)"
  elif [ -z "$status" ]; then
    rw_publish_text_what="No answer from GitHub for the $element on $slug after $attempts attempt(s); the duplicate check found nothing posted"
    rw_publish_text_why="network error or timeout (no HTTP status)"
    rw_publish_text_fix_first="you:Check the network / VPN and gh login, then run post again (posted elements are skipped; nothing is duplicated)"
  else
    _rw_publish_failure_text_status "$slug" "$kind" "$element" "$status" "$message" "$attempts" "$account" "$repo"
  fi
}

_rw_publish_failure_text_status() { # SLUG KIND ELEMENT STATUS MESSAGE ATTEMPTS ACCOUNT REPO
  local slug="$1" kind="$2" element="$3" status="$4" message="$5" attempts="$6" account="$7" repo="$8"
  if [ "$kind" = review ]; then
    rw_publish_text_what="GitHub rejected the review — nothing was posted for $slug"
  else
    rw_publish_text_what="GitHub rejected the $element on $slug — the review itself is not rolled back"
  fi
  case "$status" in
    5??) rw_publish_text_what="GitHub kept failing for the $element on $slug after $attempts attempts; the duplicate check found nothing posted" ;;
  esac
  rw_publish_text_why="HTTP $status${message:+ \"$message\"}"
  case "$status" in
    422)
      case "$message" in
        *line* | *diff* | *path* | *position* | *commit* | *thread*)
          rw_publish_text_fix_first="you:Re-anchor or edit the comment GitHub could not place (the line/path must be part of the diff at the reviewed commit): fix it at the gate, run review-anchor.sh check, then confirm again"
          rw_publish_text_enrich=1
          ;;
        *) rw_publish_text_fix_first="you:Read the GitHub message above, fix the offending item at the gate (or don't post this PR), then confirm again" ;;
      esac
      ;;
    401 | 403) rw_publish_text_fix_first="you:Check the permissions of gh account $account on $repo (gh auth status / gh auth refresh), then run post again" ;;
    404) rw_publish_text_fix_first="you:GitHub did not find the PR or the comment id — check the target (the PR may have been moved or the thread deleted), re-run preflight if needed" ;;
    5??) rw_publish_text_fix_first="you:Run post again later (posted elements are skipped; nothing is duplicated)" ;;
    *) rw_publish_text_fix_first="you:Read the GitHub message above and decide: edit the item at the gate or don't post it" ;;
  esac
}

# After a 422 about an anchor: run the anchor check and print one fix per location it can name.
_rw_publish_enrich_422() {
  local output status line item where location from corrected text
  output="$("$RW_PUBLISH_ANCHOR_CLI" check "$rw_publish_run_dir" "$rw_publish_final" 2>/dev/null)"
  status=$?
  [ "$status" = 1 ] || [ "$status" = 3 ] || return 0
  while IFS= read -r line; do
    case "$line" in "mismatch: item "* | "pending: item "*) ;; *) continue ;; esac
    text="${line#*: item }"
    item="${text%% *}"
    where="${text%% — *}"
    location="${where##* · }"
    from="${location##*:}"
    case "$text" in
      *"resolver: corrected "[0-9]*)
        corrected="${text##*resolver: corrected }"
        printf 'auto:AF-1: item %s: line %s → %s (unique quote match)\n' "$item" "$from" "${corrected%% *}"
        ;;
      *) printf 'you:item %s: %s\n' "$item" "${text#* — }" ;;
    esac
  done <<EOF
$output
EOF
}

_rw_publish_failure_record() { # INDEX posted-summary: write the error record and the FAILED result line
  local index="$1" posted="$2" slug kind element status message attempts stop wait reference account repo line record error_id
  IFS=$'\t' read -r slug kind element status message attempts stop wait reference account repo <<<"$(sed -n "$((index + 1))p" "$rw_publish_tmp/failures.tsv")"
  [ "$status" = "-" ] && status=""
  [ "$message" = "-" ] && message=""
  _rw_publish_failure_text "$slug" "$kind" "$element" "$status" "$message" "$attempts" "$stop" "$wait" "$account" "$repo"
  set -- append "$rw_publish_final" --kind publish --scope "$slug" --what "$rw_publish_text_what" \
    --why "$rw_publish_text_why" --posted "$posted" --fix "$rw_publish_text_fix_first"
  if [ -n "$status" ]; then set -- "$@" --raw "$status${message:+ $message}"; fi
  if [ "$rw_publish_text_enrich" = 1 ]; then
    while IFS= read -r line; do
      [ -n "$line" ] && set -- "$@" --fix "$line"
    done <<EOF
$(_rw_publish_enrich_422)
EOF
  fi
  record="$(/bin/bash "$RW_PUBLISH_ERROR_CLI" "$@" 2>"$rw_publish_tmp/error-cli.err")"
  if [ -z "$record" ]; then
    rw_warn "could not write the error record: $(cat "$rw_publish_tmp/error-cli.err")"
  else
    printf '%s\n' "$record" >&2
  fi
  error_id="$(printf '%s\n' "$record" | sed -n 's/^### E\([0-9][0-9]*\) · .*/\1/p' | sed -n '1p')"
  printf '%s\n' "$error_id" >>"$rw_publish_tmp/error-ids.txt"
  rw_publish_append_result "- $(rw_now) · $slug · FAILED $element · see E${error_id:-?}"
  printf 'failed %s %s E%s\n' "$kind" "$slug" "${error_id:-?}"
}

_rw_publish_failure_not_attempted() { # INDEX: a failure that points at the failure that stopped it
  local slug kind element reference error_id
  IFS=$'\t' read -r slug kind element _ _ _ _ _ reference _ _ <<<"$(sed -n "$(($1 + 1))p" "$rw_publish_tmp/failures.tsv")"
  error_id="$(sed -n "$((reference + 1))p" "$rw_publish_tmp/error-ids.txt")"
  error_id="${error_id:-?}"
  rw_publish_append_result "- $(rw_now) · $slug · FAILED $element · not attempted · see E$error_id"
  printf 'failed %s %s E%s\n' "$kind" "$slug" "$error_id"
}

_rw_publish_report_failures() {
  local count index posted reference
  count="$(_rw_publish_failure_count)"
  posted="$(_rw_publish_posted_summary) — NOT posted: $(_rw_publish_not_posted_list)"
  index=0
  while [ "$index" -lt "$count" ]; do
    reference="$(sed -n "$((index + 1))p" "$rw_publish_tmp/failures.tsv" | cut -f9)"
    if [ "$reference" = "-" ]; then
      _rw_publish_failure_record "$index" "$posted"
    else
      printf '\n' >>"$rw_publish_tmp/error-ids.txt"
    fi
    index=$((index + 1))
  done
  index=0
  while [ "$index" -lt "$count" ]; do
    reference="$(sed -n "$((index + 1))p" "$rw_publish_tmp/failures.tsv" | cut -f9)"
    [ "$reference" = "-" ] || _rw_publish_failure_not_attempted "$index"
    index=$((index + 1))
  done
}

rw_publish_post() {
  local count index=0
  _rw_publish_post_setup
  count="$(jq '.prs | length' "$rw_publish_payload")"
  while [ "$index" -lt "$count" ]; do
    _rw_publish_post_pr "$index"
    index=$((index + 1))
  done
  [ "$(_rw_publish_failure_count)" -eq 0 ] && return 0
  _rw_publish_report_failures
  return "$RW_PUBLISH_EXIT_PARTIAL"
}

# rw-publish-guards.sh — the guards of `gh-publish preview` and `gh-publish post`.
# SOURCE it after rw-common.sh and rw-publish-build.sh. Prints nothing on source and sets no shell option.
# Targets /bin/bash 3.2.
#
#   Static (preview and post; no network)
#     1  final-review.md is confirmed            4  no unresolved / outside-diff anchor
#     6  REQUEST_CHANGES has a visible body      8  well-formed payload, targets, mapped account
#     9  no internal references in visible text
#   Live (post only)
#     2  --sha equals the previewed payload      3  PR open (draft / closed flags), role review
#     5  own-PR rule                             7  head unmoved (--allow-moved)
#   rw_publish_static_guards            collect the static violations
#   rw_publish_guard_sha WANT_SHA       guard 2
#   rw_publish_live_guards              collect the live violations (reads through gh-ro)
#   rw_publish_refuse                   0 without violations; else list them on stderr, return 2
# Globals read: rw_publish_run_dir rw_publish_final rw_publish_payload rw_publish_tmp (see rw-publish-build.sh)
# and rw_publish_allow_draft rw_publish_allow_closed rw_publish_allow_moved (0|1, set by gh-publish).
# Violations are collected in $rw_publish_tmp/violations.txt, one per line.

RW_PUBLISH_READER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/gh-ro"

rw_publish_violation() { # rw_publish_violation TEXT
  printf '%s\n' "$1" >>"$rw_publish_tmp/violations.txt"
}

_rw_publish_malformed() { # 0 when a payload shape violation was already collected
  grep -Fq 'malformed payload' "$rw_publish_tmp/violations.txt" 2>/dev/null
}

# ---- static ------------------------------------------------------------------------------------------

_rw_publish_guard_shape() {
  local output line
  output="$(jq -r --arg run "$rw_publish_run_id" -f "$RW_PUBLISH_JQ_DIR/payload-validate.jq" "$rw_publish_payload" 2>&1)" \
    || { rw_publish_violation "malformed payload: $output"; return 0; }
  while IFS= read -r line; do
    [ -n "$line" ] && rw_publish_violation "$line"
  done <<EOF
$output
EOF
  return 0
}

_rw_publish_guard_target() { # SLUG TYPE ROLE PUBLISH: the target line of a PR that is going to be posted
  local slug="$1" type="$2" role="$3" publish="$4" disabled=""
  case "$type" in
    pr) ;;
    *) rw_publish_violation "$slug: local target (branch/wip) — local targets are never published"; return 0 ;;
  esac
  case "$publish" in
    never) rw_publish_violation "$slug: publish is 'never' for this target (local)"; return 0 ;;
    "disabled("*")") disabled="${publish#disabled(}"; disabled="${disabled%)}" ;;
  esac
  if [ "$role" = context ] || [ -n "$disabled" ]; then
    case "$disabled" in
      closed* | merged*)
        [ "$rw_publish_allow_closed" = 1 ] || rw_publish_violation "$slug: target is closed/merged (publish disabled) — needs --allow-closed"
        ;;
      *) rw_publish_violation "$slug: target is context only or publish is disabled ($disabled) — only role review targets are published" ;;
    esac
  elif [ "$role" != review ]; then
    rw_publish_violation "$slug: target line has no 'role review'"
  fi
}

_rw_publish_guard_final() {
  local records="$rw_publish_tmp/guard.records" slug fields type role publish
  if [ ! -f "$rw_publish_final" ]; then
    rw_publish_violation "final-review.md not found in the run folder ($rw_publish_final)"
    return 0
  fi
  rw_publish_confirmed || rw_publish_violation "final-review.md is not confirmed (no '- status: confirmed <timestamp>' line)"
  _rw_publish_malformed && return 0
  rw_awk final-items.awk "$rw_publish_final" >"$records"
  jq -r '.prs[] | select(.decision != "SKIP") | .slug' "$rw_publish_payload" | while IFS= read -r slug; do
    fields="$(awk -F'\t' -v slug="$slug" '$1 == "T" && $2 == slug {
      print ($3 == "" ? "-" : $3) "\t" ($7 == "" ? "-" : $7) "\t" ($9 == "" ? "-" : $9); exit }' "$records")"
    if [ -z "$fields" ]; then
      rw_publish_violation "$slug: no '- target: $slug · …' line in final-review.md"
      continue
    fi
    IFS=$'\t' read -r type role publish <<<"$fields"
    _rw_publish_guard_target "$slug" "$type" "$role" "$publish"
  done
  return 0
}

_rw_publish_guard_accounts() { # the payload account is the one mapped to the repo
  local slug repo account mapped
  jq -r '.prs[] | select(.decision != "SKIP") | [.slug, .repo, .account] | @tsv' "$rw_publish_payload" | while IFS=$'\t' read -r slug repo account; do
    mapped="$(rw_config_account "$repo")"
    if [ -z "$mapped" ]; then
      rw_publish_violation "$slug: no gh account is mapped to $repo (<data>/config.json)"
    elif [ "$(rw_lower "$mapped")" != "$(rw_lower "$account")" ]; then
      rw_publish_violation "$slug: payload account '$account' is not the account mapped to $repo ('$mapped')"
    fi
  done
  return 0
}

_rw_publish_guard_lint() {
  local scope class token
  rw_publish_build_lint "$rw_publish_payload" | while IFS=$'\t' read -r scope class token; do
    rw_publish_violation "$scope: internal reference \`$token\` ($class) in the published text — reword it at the gate"
  done
  return 0
}

rw_publish_static_guards() {
  _rw_publish_guard_shape
  _rw_publish_guard_final
  _rw_publish_malformed && return 0
  _rw_publish_guard_accounts
  _rw_publish_guard_lint
  return 0
}

rw_publish_guard_sha() { # rw_publish_guard_sha WANT_SHA
  local want="$(rw_lower "${1:-}")" actual
  actual="$(rw_sha256 "$rw_publish_payload")" || return 0
  if [ "$want" != "$actual" ]; then
    rw_publish_violation "--sha does not match the payload sha256 (payload changed since the confirmed preview) — preview again and confirm"
  fi
  return 0
}

# ---- live --------------------------------------------------------------------------------------------

_rw_publish_live_state() { # SLUG REPO NUMBER COMMIT STATE MERGED DRAFT HEAD
  local slug="$1" repo="$2" number="$3" commit="$4" state="$5" merged="$6" draft="$7" head="$8" what
  if [ "$state" != "open" ] || [ "$merged" = "true" ]; then
    what="$state"
    [ "$merged" = "true" ] && what="merged"
    [ "$rw_publish_allow_closed" = 1 ] || rw_publish_violation "$slug: $repo#$number is $what — needs --allow-closed"
  fi
  if [ "$draft" = "true" ] && [ "$rw_publish_allow_draft" != 1 ]; then
    rw_publish_violation "$slug: $repo#$number is a draft — needs --allow-draft"
  fi
  if [ "$head" != "$commit" ] && [ "$rw_publish_allow_moved" != 1 ]; then
    rw_publish_violation "$slug: head moved since the review ($(printf '%s' "$commit" | cut -c1-7) → $(printf '%s' "$head" | cut -c1-7)) — needs --allow-moved (posts against the reviewed commit) or a re-run"
    printf '%s\t%s\t%s\n' "$slug" "$commit" "$head" >>"$rw_publish_tmp/moved.tsv"
  fi
  return 0
}

_rw_publish_live_own() { # SLUG REPO NUMBER DECISION ACCOUNT AUTHOR
  local slug="$1" repo="$2" number="$3" decision="$4" account="$5" author="$6" login status
  login="$("$RW_PUBLISH_READER" --login "$repo" 2>"$rw_publish_tmp/live.err")"
  status=$?
  if [ "$status" != 0 ] || [ -z "$login" ]; then
    rw_publish_violation "$slug: cannot verify the login of account '$account' (gh-ro --login exit $status)"
    return 0
  fi
  printf '%s\t%s\n' "$slug" "$login" >>"$rw_publish_tmp/logins.tsv"
  if [ "$(rw_lower "$author")" = "$(rw_lower "$login")" ]; then
    case "$decision" in
      APPROVE | REQUEST_CHANGES) rw_publish_violation "$slug: own PR ($repo#$number is authored by $login) — $decision is not allowed, use COMMENT or SKIP" ;;
    esac
  fi
  rw_gh_token "$account" >/dev/null 2>&1 || rw_publish_violation "$slug: no gh token for account '$account'"
  return 0
}

_rw_publish_live_pr() { # SLUG DECISION REPO NUMBER COMMIT ACCOUNT
  local slug="$1" decision="$2" repo="$3" number="$4" commit="$5" account="$6" live fields status
  local state merged draft head author
  live="$("$RW_PUBLISH_READER" "$repo" api "repos/$repo/pulls/$number" 2>"$rw_publish_tmp/live.err")"
  status=$?
  if [ "$status" != 0 ]; then
    rw_publish_violation "$slug: cannot read $repo#$number through the mapped account (gh-ro exit $status: $(head -c 200 "$rw_publish_tmp/live.err" | tr '\n' ' '))"
    return 0
  fi
  fields="$(printf '%s' "$live" | jq -r '[(.state // "-"), ((.merged // false) | tostring), ((.draft // false) | tostring),
    (.head.sha // "-"), (.user.login // "-")] | @tsv' 2>/dev/null)"
  IFS=$'\t' read -r state merged draft head author <<<"$fields"
  if [ -z "$state" ] || [ "$state" = "-" ] || [ -z "$head" ] || [ "$head" = "-" ]; then
    rw_publish_violation "$slug: unexpected answer reading $repo#$number (no state/head)"
    return 0
  fi
  _rw_publish_live_state "$slug" "$repo" "$number" "$commit" "$state" "$merged" "$draft" "$head"
  _rw_publish_live_own "$slug" "$repo" "$number" "$decision" "$account" "$author"
}

rw_publish_live_guards() {
  local slug decision repo number commit account
  jq -r '.prs[] | select(.decision != "SKIP")
    | [.slug, .decision, .repo, (.number | tostring), .commit_id, .account] | @tsv' "$rw_publish_payload" \
    | while IFS=$'\t' read -r slug decision repo number commit account; do
      _rw_publish_live_pr "$slug" "$decision" "$repo" "$number" "$commit" "$account"
    done
  return 0
}

rw_publish_login_of() { # rw_publish_login_of SLUG → login of the mapped account (empty when unknown)
  awk -F'\t' -v slug="$1" '$1 == slug { print $2; exit }' "$rw_publish_tmp/logins.tsv" 2>/dev/null
}

# ---- refusal -----------------------------------------------------------------------------------------

_rw_publish_moved_record() { # ONE error record naming the explicit choice, unless it is already open
  local moved="$rw_publish_tmp/moved.tsv" hash open_fixes why="" slug commit head
  [ -s "$moved" ] && [ -f "$rw_publish_final" ] || return 0
  hash="$(rw_sha256 "$moved" | cut -c1-"$RW_PUBLISH_HASH_LENGTH")"
  open_fixes="$(/bin/bash "$RW_PUBLISH_ERROR_CLI" open "$rw_publish_final" 2>/dev/null)"
  case "$open_fixes" in *"(head moved $hash)"*) return 0 ;; esac
  while IFS=$'\t' read -r slug commit head; do
    why="${why:+$why; }$slug: reviewed $(printf '%s' "$commit" | cut -c1-7), now $(printf '%s' "$head" | cut -c1-7)"
  done <"$moved"
  /bin/bash "$RW_PUBLISH_ERROR_CLI" append "$rw_publish_final" --kind publish --scope guards \
    --what "The PR head moved since the review — nothing was posted" --why "$why" --posted "nothing was posted" \
    --fix "you:Post against the reviewed commit (comments stay pinned to it): answer yes to \"post against the reviewed SHA\" so that post runs with --allow-moved (head moved $hash)" \
    --fix "you:Or re-run the review on the new head" \
    --next 'confirm "post against the reviewed SHA", or re-run the review' >"$rw_publish_tmp/record.txt" 2>"$rw_publish_tmp/record.err" \
    && cat "$rw_publish_tmp/record.txt" >&2 \
    || rw_warn "could not write the error record: $(cat "$rw_publish_tmp/record.err")"
  return 0
}

rw_publish_refuse() {
  local violations="$rw_publish_tmp/violations.txt" line
  [ -s "$violations" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] && printf 'gh-publish: refused: %s\n' "$line" >&2
  done <"$violations"
  printf 'gh-publish: nothing was posted.\n' >&2
  _rw_publish_moved_record
  return "$RW_EXIT_USAGE"
}

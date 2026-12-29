# rw-publish-build.sh — `gh-publish build`: the publish payload from the confirmed final-review.md, the
# internal-reference lint and the refusal record.
# SOURCE it after rw-common.sh (and before the other rw-publish-*.sh files, which use its run globals).
# Prints nothing on source and sets no shell option. Targets /bin/bash 3.2.
#
#   rw_publish_init RUN_DIR           check the run folder; set the run globals and the private temp dir
#   rw_publish_confirmed              0 when final-review.md carries `- status: confirmed <timestamp>`
#   rw_publish_build                  write <run>/.scratch/payload.json; print `payload: <path>` and
#                                     `payload-sha256: <hex>`; 0 built · 2 refused (problems on stderr, one
#                                     `publish` error record in final-review.md)
#   rw_publish_build_lint PAYLOAD     print `scope<TAB>class<TAB>token` for every internal reference in the
#                                     visible text of PAYLOAD (also used by guard 9)
# Globals set by rw_publish_init: rw_publish_run_dir rw_publish_run_id rw_publish_final rw_publish_payload
# rw_publish_scratch rw_publish_tmp. Problems of a build are collected in $rw_publish_tmp/problems.tsv as
# `lint<TAB>scope<TAB>token<TAB>class` or `other<TAB>text`.

_RW_PUBLISH_BIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RW_PUBLISH_ERROR_CLI="$_RW_PUBLISH_BIN_DIR/review-error.sh"
RW_PUBLISH_JQ_DIR="$_RW_PUBLISH_BIN_DIR/jq"
RW_PUBLISH_HASH_LENGTH=8
RW_PUBLISH_PAYLOAD_FILE="payload.json"
# Visible texts of a payload as `scope<TAB>escaped text` lines (hidden markers removed).
RW_PUBLISH_TEXTS_PROGRAM='.prs[] | . as $pr
  | ["the review summary of \($pr.slug)", ($pr.body // "")],
    (($pr.comments // [])[] | ["item \(.item)", (.body // "")]),
    (($pr.replies // [])[] | ["item \(.item)", (.body // "")])
  | .[1] |= gsub("<!-- rw:[^>]*-->"; "")
  | @tsv'

rw_publish_init() { # rw_publish_init RUN_DIR
  [ -d "${1:-}" ] || rw_die "run folder not found: ${1:-}" "$RW_EXIT_USAGE"
  rw_publish_run_dir="$(cd "$1" && pwd -P)"
  rw_publish_run_id="$(basename "$rw_publish_run_dir")"
  rw_valid_run_id "$rw_publish_run_id" || rw_die "the run folder name is not a run id: $rw_publish_run_id" "$RW_EXIT_USAGE"
  rw_publish_final="$rw_publish_run_dir/final-review.md"
  rw_publish_scratch="$rw_publish_run_dir/.scratch"
  rw_publish_payload="$rw_publish_scratch/$RW_PUBLISH_PAYLOAD_FILE"
  rw_publish_tmp="$(mktemp -d "${TMPDIR:-/tmp}/rw-publish.XXXXXX")" || rw_die "mktemp failed" "$RW_EXIT_USAGE"
  : >"$rw_publish_tmp/problems.tsv"
}

rw_publish_confirmed() {
  grep -Eq '^- status: confirmed [0-9T:-]+$' "$rw_publish_final" 2>/dev/null
}

# ---- problems ----------------------------------------------------------------------------------------

_rw_publish_build_problem() { # _rw_publish_build_problem TEXT
  printf 'other\t%s\n' "$(printf '%s' "$1" | tr '\t\n' '  ')" >>"$rw_publish_tmp/problems.tsv"
}

_rw_publish_build_problem_lines() { # one problem per stdin line
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && _rw_publish_build_problem "$line"
  done
  return 0
}

_rw_publish_problem_text() { # TSV problem record → one readable line
  local kind="$1" first="$2" second="${3:-}" third="${4:-}"
  if [ "$kind" = lint ]; then
    printf '%s: internal reference `%s` (%s) in the published text' "$first" "$second" "$third"
  else
    printf '%s' "$first"
  fi
}

_rw_publish_problem_fix() { # TSV problem record → the [you] fix text
  local kind="$1" first="$2" second="${3:-}"
  if [ "$kind" = lint ]; then
    printf 'you:reword %s at the gate: remove `%s`' "$first" "$second"
  else
    printf 'you:fix at the gate: %s' "$first"
  fi
}

# ---- refusal -----------------------------------------------------------------------------------------

_rw_publish_build_record() { # append ONE error record for the problem set unless it is already open
  local problems="$rw_publish_tmp/problems.tsv" count hash open_fixes why="" kind first second third
  [ -f "$rw_publish_final" ] || return 0
  count="$(wc -l <"$problems" | tr -d ' ')"
  hash="$(sort "$problems" | rw_sha256 - | cut -c1-"$RW_PUBLISH_HASH_LENGTH")"
  open_fixes="$(/bin/bash "$RW_PUBLISH_ERROR_CLI" open "$rw_publish_final" 2>/dev/null)"
  case "$open_fixes" in *"(problem set $hash)"*) return 0 ;; esac
  set -- append "$rw_publish_final" --kind publish --scope payload \
    --what "payload not built — $count problem(s)" --posted "nothing" \
    --next "fix at the gate, then preview again"
  while IFS=$'\t' read -r kind first second third; do
    why="${why:+$why | }$(_rw_publish_problem_text "$kind" "$first" "$second" "$third")"
    set -- "$@" --fix "$(_rw_publish_problem_fix "$kind" "$first" "$second") (problem set $hash)"
  done <"$problems"
  set -- "$@" --why "$why"
  /bin/bash "$RW_PUBLISH_ERROR_CLI" "$@" >"$rw_publish_tmp/record.txt" 2>"$rw_publish_tmp/record.err" \
    && cat "$rw_publish_tmp/record.txt" >&2 \
    || rw_warn "could not write the error record: $(cat "$rw_publish_tmp/record.err")"
  return 0
}

_rw_publish_build_refuse() { # list the problems, record them, return 2
  local problems="$rw_publish_tmp/problems.tsv" kind first second third
  awk '!seen[$0]++' "$problems" >"$problems.unique" && mv "$problems.unique" "$problems"
  while IFS=$'\t' read -r kind first second third; do
    printf 'gh-publish: refused: %s\n' "$(_rw_publish_problem_text "$kind" "$first" "$second" "$third")" >&2
  done <"$problems"
  printf 'gh-publish: the payload was not built; nothing was posted.\n' >&2
  _rw_publish_build_record
  return "$RW_EXIT_USAGE"
}

# ---- lint --------------------------------------------------------------------------------------------

_rw_publish_item_numbers() { # display numbers of the items of final-review.md, space separated
  rw_awk final-items.awk "$rw_publish_final" | awk -F'\t' '$1 == "I" { print $2 }' | tr '\n' ' '
}

_rw_publish_finding_ids() { # finding ids of the reviewer reports of the run, space separated
  local report
  [ -d "$rw_publish_run_dir/reviewers" ] || return 0
  find "$rw_publish_run_dir/reviewers" -type f -name '*.md' | sort | while IFS= read -r report; do
    rw_awk final-items.awk -v document=report "$report" | awk -F'\t' '$1 == "F" { print $2 }'
  done | tr '\n' ' '
}

rw_publish_build_lint() { # rw_publish_build_lint PAYLOAD
  local payload_file="$1" item_numbers finding_ids scope text class token
  item_numbers="$(_rw_publish_item_numbers)"
  finding_ids="$(_rw_publish_finding_ids)"
  jq -r "$RW_PUBLISH_TEXTS_PROGRAM" "$payload_file" | while IFS=$'\t' read -r scope text; do
    printf '%b\n' "$text" \
      | rw_awk lint-internal-ids.awk -v item_numbers="$item_numbers" -v finding_ids="$finding_ids" \
      | while IFS=$'\t' read -r class token; do
        printf '%s\t%s\t%s\n' "$scope" "$class" "$token"
      done
  done | awk '!seen[$0]++'
}

_rw_publish_build_lint_problems() { # PAYLOAD: add one problem per internal reference
  local scope class token
  rw_publish_build_lint "$1" | while IFS=$'\t' read -r scope class token; do
    printf 'lint\t%s\t%s\t%s\n' "$scope" "$token" "$class" >>"$rw_publish_tmp/problems.tsv"
  done
}

# ---- build -------------------------------------------------------------------------------------------

_rw_publish_build_compose() { # CANDIDATE: records → candidate payload file; problems of the final review
  local final_records="$rw_publish_tmp/final.records" context_records="$rw_publish_tmp/context.records"
  rw_awk final-items.awk "$rw_publish_final" >"$final_records" \
    || { _rw_publish_build_problem "cannot read final-review.md"; return "$RW_EXIT_USAGE"; }
  if [ -f "$rw_publish_run_dir/context.md" ]; then
    rw_awk final-items.awk -v document=context "$rw_publish_run_dir/context.md" >"$context_records"
  else
    : >"$context_records"
    _rw_publish_build_problem "context.md not found in the run folder (it holds the account and author of each target)"
  fi
  jq -R -s --arg run "$rw_publish_run_id" --rawfile context_records "$context_records" \
    -f "$RW_PUBLISH_JQ_DIR/payload-build.jq" "$final_records" >"$rw_publish_tmp/built.json" \
    || { _rw_publish_build_problem "cannot read final-review.md (internal error building the payload)"; return "$RW_EXIT_USAGE"; }
  jq -r '.problems[]' "$rw_publish_tmp/built.json" | _rw_publish_build_problem_lines
  jq -c '.payload' "$rw_publish_tmp/built.json" >"$1"
}

_rw_publish_build_check() { # CANDIDATE: shape problems and internal references of a built payload
  jq -r --arg run "$rw_publish_run_id" -f "$RW_PUBLISH_JQ_DIR/payload-validate.jq" "$1" | _rw_publish_build_problem_lines
  _rw_publish_build_lint_problems "$1"
}

rw_publish_build() {
  local candidate problems="$rw_publish_tmp/problems.tsv" hash
  [ -f "$rw_publish_final" ] || { _rw_publish_build_problem "final-review.md not found in the run folder ($rw_publish_final)"; _rw_publish_build_refuse; return $?; }
  rw_publish_confirmed || _rw_publish_build_problem "final-review.md is not confirmed (no '- status: confirmed <timestamp>' line)"
  [ -s "$problems" ] && { _rw_publish_build_refuse; return $?; }
  mkdir -p "$rw_publish_scratch" || rw_die "cannot create $rw_publish_scratch" "$RW_EXIT_USAGE"
  candidate="$rw_publish_payload.tmp.$$"
  _rw_publish_build_compose "$candidate" || { rm -f "$candidate"; _rw_publish_build_refuse; return $?; }
  [ -s "$problems" ] || _rw_publish_build_check "$candidate"
  if [ -s "$problems" ]; then
    rm -f "$candidate"
    _rw_publish_build_refuse
    return $?
  fi
  mv "$candidate" "$rw_publish_payload" || rw_die "cannot write $rw_publish_payload" "$RW_EXIT_USAGE"
  hash="$(rw_sha256 "$rw_publish_payload")" || return "$RW_EXIT_USAGE"
  printf 'payload: %s\npayload-sha256: %s\n' "$rw_publish_payload" "$hash"
}

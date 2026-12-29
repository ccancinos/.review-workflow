#!/bin/bash
# tests/test-ro-allowlist-sync.sh — the read allowlists of gh-ro and `pr-team-review ghread` stay in sync.
# T-RA1: every case of fixtures/ro-allowlist/cases.tsv goes through `gh-ro acme/api <args>` and through
# `pr-team-review ghread --repo acme/api -- <args>`, both against the stub gh; each must end with the
# expected exit code, and a refused call must not reach gh at all. A change that makes one allowlist
# accept what the other refuses fails here.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-ro-allowlist-sync

TABLE_DIR="$HERE/fixtures/ro-allowlist"
CASE_TABLE="$TABLE_DIR/cases.tsv"
GH_RO=".review-workflow/bin/gh-ro"
PTR_CLI=".review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review"
REPO="acme/api"
ACCOUNT="acct-work"
EXIT_ALLOWED=0
EXIT_REFUSED=2

case_expected=""
case_args=()

setup_workspace() { # creates both configs and the stub gh; leaves the shell inside the workspace
  local workspace replay
  workspace="$(t_workspace)"
  cd "$workspace" || exit 2
  mkdir -p .reviews/knowledge/history
  printf '{"version":1,"repos":{"%s":{"account":"%s"}}}\n' "$REPO" "$ACCOUNT" >.reviews/config.json
  printf '{"repos":[{"name":"api","owner":"acme","path":".","account":"%s","enabled":true}]}\n' "$ACCOUNT" \
    >.reviews/knowledge/history/config.json
  replay="$(t_tmp)/replay.txt"
  printf 'body: {"ok":true}\n' >"$replay"
  t_fake_gh_init --accounts "$ACCOUNT,acct-other" --script "$replay"
}

parse_case() { # parse_case LINE → case_expected, case_args
  local fields index=1 field
  IFS=$'\t' read -r -a fields <<<"$1"
  case_expected="${fields[0]}"
  case_args=()
  while [ "$index" -lt "${#fields[@]}" ]; do
    field="${fields[$index]//\{FIX\}/$TABLE_DIR}"
    case_args[${#case_args[@]}]="$field"
    index=$((index + 1))
  done
}

outcome() { # outcome → "exit=<rc> sent=<yes|no>" of the last run (sent = gh saw any call)
  local sent=no
  [ -n "$(t_gh_calls)" ] && sent=yes
  printf 'exit=%s sent=%s' "$T_RC" "$sent"
}

expected_outcome() { # expected_outcome EXIT
  if [ "$1" = "$EXIT_ALLOWED" ]; then
    printf 'exit=%s sent=yes' "$1"
  else
    printf 'exit=%s sent=no' "$1"
  fi
}

check_case() { # check_case NUMBER LINE
  local label
  parse_case "$2"
  label="case $1: ${case_args[*]:-<no gh arguments>}"
  t_fake_gh_reset
  t_run -- "$GH_RO" "$REPO" "${case_args[@]}"
  t_eq "T-RA1 gh-ro $label" "$(expected_outcome "$case_expected")" "$(outcome)"
  t_fake_gh_reset
  t_run -- "$PTR_CLI" ghread --repo "$REPO" -- "${case_args[@]}"
  t_eq "T-RA1 ghread $label" "$(expected_outcome "$case_expected")" "$(outcome)"
}

run_table() { # every case of the table; sets table_allowed and table_refused
  local line number=0
  table_allowed=0
  table_refused=0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "" | "#"*) continue ;; esac
    number=$((number + 1))
    check_case "$number" "$line"
    case "${line%%$'\t'*}" in
      "$EXIT_ALLOWED") table_allowed=$((table_allowed + 1)) ;;
      "$EXIT_REFUSED") table_refused=$((table_refused + 1)) ;;
    esac
  done <"$CASE_TABLE"
}

check_pinning() { # both tools add the repo flag to pr/issue/repo reads and use the mapped account's token
  local tool
  for tool in gh-ro ghread; do
    t_fake_gh_reset
    if [ "$tool" = gh-ro ]; then
      t_run -- "$GH_RO" "$REPO" pr view 1
    else
      t_run -- "$PTR_CLI" ghread --repo "$REPO" -- pr view 1
    fi
    t_contains "T-RA1 $tool pins pr view to the repo" "$(t_gh_calls)" "pr view 1 -R $REPO"
    t_contains "T-RA1 $tool uses the mapped account's token" "$(t_gh_calls)" "tok=tok-$ACCOUNT"
    t_fake_gh_reset
    if [ "$tool" = gh-ro ]; then
      t_run -- "$GH_RO" "$REPO" repo view --json name
    else
      t_run -- "$PTR_CLI" ghread --repo "$REPO" -- repo view --json name
    fi
    t_contains "T-RA1 $tool pins repo view to the repo" "$(t_gh_calls)" "repo view $REPO --json name"
  done
}

main() {
  [ -f "$CASE_TABLE" ] || { t_fail "T-RA1 the case table exists"; t_done; }
  setup_workspace
  run_table
  t_ok "T-RA1 the table has allowed and refused cases" test "$table_allowed" -gt 10 -a "$table_refused" -gt 40
  check_pinning
  t_done
}

main "$@"

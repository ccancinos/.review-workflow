# workspace.sh — helpers for the review-diff and review-anchor tests. SOURCE it after tests/lib.sh.
#
#   diff_workspace         print a ROOT that holds a full copy of the harness and a config.json mapping
#                          acme/api and acme/web to the account acct-work (the real gh-ro and git-ro run in it)
#   diff_gh_init [SCRIPT]  fresh stub gh that knows the account acct-work, answering SCRIPT (a replay script)
#   diff_api_calls         the logged `gh api` calls (one per line, token lookups left out)

DIFF_ACCOUNT="acct-work"

diff_workspace() {
  local root
  root="$(t_workspace --copy)" || return 1
  mkdir -p "$root/.reviews" || return 1
  printf '{"version":1,"repos":{"acme/api":{"account":"%s"},"acme/web":{"account":"%s"}}}\n' \
    "$DIFF_ACCOUNT" "$DIFF_ACCOUNT" >"$root/.reviews/config.json"
  printf '%s\n' "$root"
}

diff_gh_init() { # diff_gh_init [SCRIPT]
  if [ -n "${1:-}" ]; then
    t_fake_gh_init --accounts "$DIFF_ACCOUNT" --script "$1"
  else
    t_fake_gh_init --accounts "$DIFF_ACCOUNT"
  fi
}

diff_api_calls() {
  t_gh_calls | grep -F '|api ' || true
}

#!/bin/bash
# tests/test-common.sh — rw-common.sh (ROOT, slugs, config, marker, sha256, conf, now, die/warn, usage,
# validators, hashes, link detection, frontmatter, awk runner), plus the self-tests of the shared test kit:
# lib.sh, the stubs (gh, sleep), the system-only PATH and run-all.sh. Every other package builds on them.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-common

RWC="$T_HARNESS/bin/lib/rw-common.sh"

# rwf FN ARGS… : source rw-common.sh in a fresh bash and call FN. Uses the current directory.
rwf() { t_run -- /bin/bash -c '. "$0" && "$@"' "$RWC" "$@"; }
# rwf_at LIB FN ARGS… : same with an explicit copy of the library (for harness-dir tests).
rwf_at() {
  local lib="$1"
  shift
  t_run -- /bin/bash -c '. "$0" && "$@"' "$lib" "$@"
}

[ -f "$RWC" ] || { t_fail "T-COM-0 bin/lib/rw-common.sh exists"; t_done; }

# ---- sourcing is silent -----------------------------------------------------------------------
cd "$(t_tmp)"
t_run -- /bin/bash -c '. "$0"' "$RWC"
t_eq "T-COM-1 sourcing prints nothing on stdout" "" "$T_OUT"
t_eq "T-COM-1 sourcing prints nothing on stderr" "" "$T_ERR"

# ---- rw_find_root -----------------------------------------------------------------------------
ws="$(t_workspace)"
mkdir -p "$ws/acme/api/src/deep" "$ws/acme/web"
git -C "$ws/acme/api" init -q
cd "$ws/acme/api/src/deep"
rwf rw_find_root
t_eq "T-COM-2 ROOT = ancestor holding .review-workflow/ (even inside a nested git repo)" "$ws" "$T_OUT"

rwf rw_find_root "$ws/acme/web"
t_eq "T-COM-2 rw_find_root accepts a start dir" "$ws" "$T_OUT"

g="$(t_tmp)"
git -C "$g" init -q
mkdir -p "$g/sub/dir"
cd "$g/sub/dir"
rwf rw_find_root
t_eq "T-COM-3 no marker: ROOT = git toplevel" "$g" "$T_OUT"

p="$(t_tmp)"
mkdir -p "$p/x"
cd "$p/x"
rwf rw_find_root
t_eq "T-COM-4 no marker, no git: ROOT = pwd (physical)" "$p/x" "$T_OUT"

cd "$ws"
rwf rw_data_dir
t_eq "T-COM-5 data dir = <ROOT>/.reviews" "$ws/.reviews" "$T_OUT"

# ---- rw_harness_dir ---------------------------------------------------------------------------
cd "$(t_tmp)"
rwf rw_harness_dir
t_eq "T-COM-6 harness dir comes from rw-common.sh's own location, not from cwd" "$T_HARNESS" "$T_OUT"
rwf_at "$ws/.review-workflow/bin/lib/rw-common.sh" rw_harness_dir
t_eq "T-COM-6 harness dir keeps the invoked (symlinked) path" "$ws/.review-workflow" "$T_OUT"

# ---- slugs ------------------------------------------------------------------------------------
cd "$ws"
rwf rw_slug_pr acme/api 298
t_eq "T-COM-7 pr slug" "acme-api-298" "$T_OUT"
rwf rw_slug_pr Acme/My.Repo_x 12
t_eq "T-COM-7 pr slug lowercases and maps every non [a-z0-9] to -" "acme-my-repo-x-12" "$T_OUT"
rwf rw_slug_branch acme/web feat/x
t_eq "T-COM-7 branch slug" "acme-web-branch-feat-x" "$T_OUT"
rwf rw_slug_branch acme/web 'Feat/X_Y  Z'
t_eq "T-COM-7 branch slug collapses runs" "acme-web-branch-feat-x-y-z" "$T_OUT"
rwf rw_slug_branch acme/web '-/x/-'
t_eq "T-COM-7 branch slug trims dashes" "acme-web-branch-x" "$T_OUT"
rwf rw_slug_wip acme/web main
t_eq "T-COM-7 wip slug" "acme-web-wip-main" "$T_OUT"
rwf rw_slug_pr acme/api abc
t_rc "T-COM-7 pr slug rejects a non-numeric PR number" 2
rwf rw_slug_pr acme 5
t_rc "T-COM-7 pr slug rejects a repo without owner" 2
rwf rw_slug_wip acme/web ''
t_rc "T-COM-7 wip slug rejects an empty branch" 2

# ---- config get/set ---------------------------------------------------------------------------
cw="$(t_workspace)"
cd "$cw"
rwf rw_config_account acme/api
t_eq "T-COM-8 no config file → empty account" "" "$T_OUT"
t_rc "T-COM-8 no config file → exit 0" 0

rwf rw_config_set_account acme/api acct-work
t_rc "T-COM-9 set account ok" 0
t_eq "T-COM-9 config.json holds only version + repo→account" \
  '{"version":1,"repos":{"acme/api":{"account":"acct-work"}}}' "$(jq -c . "$cw/.reviews/config.json")"
rwf rw_config_set_account acme/web acct-personal
rwf rw_config_set_account acme/api acct-personal
t_eq "T-COM-9 set adds and updates" \
  '{"version":1,"repos":{"acme/api":{"account":"acct-personal"},"acme/web":{"account":"acct-personal"}}}' \
  "$(jq -c . "$cw/.reviews/config.json")"
rwf rw_config_account acme/web
t_eq "T-COM-9 get returns the mapped account" "acct-personal" "$T_OUT"
rwf rw_config_account ACME/Web
t_eq "T-COM-9 get matches the repo case-insensitively" "acct-personal" "$T_OUT"
rwf rw_config_account acme/other
t_eq "T-COM-9 get for an unmapped repo is empty" "" "$T_OUT"

printf '%s' '{"version":1,"note":"x","repos":{"acme/api":{"account":"a1","extra":1}},"other":true}' >"$cw/.reviews/config.json"
rwf rw_config_set_account acme/web acct-work
t_eq "T-COM-10 set drops everything except version and repo→account" \
  '{"version":1,"repos":{"acme/api":{"account":"a1"},"acme/web":{"account":"acct-work"}}}' \
  "$(jq -c . "$cw/.reviews/config.json")"

before="$(cat "$cw/.reviews/config.json")"
rwf rw_config_set_account acme/api 'bad acct'
t_rc "T-COM-10 invalid account rejected" 2
rwf rw_config_set_account notarepo acct-work
t_rc "T-COM-10 invalid repo rejected" 2
t_eq "T-COM-10 rejected writes leave the file untouched" "$before" "$(cat "$cw/.reviews/config.json")"
t_eq "T-COM-10 no temp files left in .reviews" "config.json" "$(ls "$cw/.reviews")"

# ---- rw_gh_token ------------------------------------------------------------------------------
t_fake_gh_init --accounts acct-work,acct-personal
cd "$cw"
rwf rw_gh_token acct-work
t_eq "T-COM-11 rw_gh_token prints the account token" "tok-acct-work" "$T_OUT"
t_not_contains "T-COM-11 rw_gh_token never writes the token to stderr" "$T_ERR" "tok-"
rwf rw_gh_token nobody
t_eq "T-COM-11 unknown account → empty stdout" "" "$T_OUT"
t_ok "T-COM-11 unknown account → non-zero" test "$T_RC" -ne 0
rwf rw_gh_token ''
t_ok "T-COM-11 empty account → non-zero" test "$T_RC" -ne 0

# ---- marker / sha256 / now --------------------------------------------------------------------
rwf rw_marker 2026-12-08T1030 acme-web-87:review
t_eq "T-COM-12 marker" '<!-- rw:2026-12-08T1030:acme-web-87:review -->' "$T_OUT"

abc="ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
t_run -- /bin/bash -c 'printf abc | { . "$0"; rw_sha256; }' "$RWC"
t_eq "T-COM-13 sha256 of stdin (no arg)" "$abc" "$T_OUT"
t_run -- /bin/bash -c 'printf abc | { . "$0"; rw_sha256 -; }' "$RWC"
t_eq "T-COM-13 sha256 of stdin ('-')" "$abc" "$T_OUT"
printf abc >"$cw/abc.txt"
rwf rw_sha256 "$cw/abc.txt"
t_eq "T-COM-13 sha256 of a file" "$abc" "$T_OUT"
rwf rw_sha256 "$cw/missing.txt"
t_ok "T-COM-13 sha256 of a missing file fails" test "$T_RC" -ne 0

t_run -- env RW_NOW=2026-12-08T10:30 /bin/bash -c '. "$0" && rw_now' "$RWC"
t_eq "T-COM-14 rw_now honors RW_NOW" "2026-12-08T10:30" "$T_OUT"
rwf rw_now
case "$T_OUT" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]) t_pass "T-COM-14 rw_now format YYYY-MM-DDTHH:MM" ;;
  *) t_fail "T-COM-14 rw_now format YYYY-MM-DDTHH:MM" "got '$T_OUT'" ;;
esac

# ---- rw_conf_get (defaults.conf) --------------------------------------------------------------
cd "$cw"
rwf rw_conf_get concurrency_cap
t_eq "T-COM-15 conf value" "4" "$T_OUT"
rwf rw_conf_get history_stale_days
t_eq "T-COM-15 trailing comment stripped" "7" "$T_OUT"
rwf rw_conf_get publish_backoff_seconds
t_eq "T-COM-15 comma list kept" "2,8" "$T_OUT"
rwf rw_conf_get skills_exclude
t_contains "T-COM-15 skills_exclude has docx" "$T_OUT" "docx,pdf"
rwf rw_conf_get no_such_key 9
t_eq "T-COM-15 missing key → default" "9" "$T_OUT"
rwf rw_conf_get no_such_key
t_eq "T-COM-15 missing key, no default → empty" "" "$T_OUT"
rwf rw_conf_get publish_event
t_eq "T-COM-15 publish_event is not defined (AD-16)" "" "$T_OUT"

cc="$(t_workspace --copy)"
sed 's/^concurrency_cap=4/concurrency_cap=6/; s/^history_stale_days=7/history_stale_days=/' \
  "$cc/.review-workflow/defaults.conf" >"$cc/d.tmp" && mv "$cc/d.tmp" "$cc/.review-workflow/defaults.conf"
cd "$cc"
t_run -- /bin/bash -c '. "$0" && rw_conf_get concurrency_cap 1' "$cc/.review-workflow/bin/lib/rw-common.sh"
t_eq "T-COM-16 conf is read from the library's own harness (copy)" "6" "$T_OUT"
t_run -- /bin/bash -c '. "$0" && rw_conf_get history_stale_days 5' "$cc/.review-workflow/bin/lib/rw-common.sh"
t_eq "T-COM-16 present-but-empty value wins over the default" "" "$T_OUT"

# ---- rw_die / rw_warn -------------------------------------------------------------------------
cd "$cw"
rwf rw_die "boom"
t_rc "T-COM-17 rw_die default exit code 2" 2
t_contains "T-COM-17 rw_die message on stderr" "$T_ERR" "boom"
t_eq "T-COM-17 rw_die prints nothing on stdout" "" "$T_OUT"
rwf rw_die "boom" 7
t_rc "T-COM-17 rw_die custom exit code" 7
rwf rw_warn "careful"
t_rc "T-COM-17 rw_warn returns 0" 0
t_contains "T-COM-17 rw_warn message on stderr" "$T_ERR" "careful"
t_eq "T-COM-17 rw_warn prints nothing on stdout" "" "$T_OUT"

# ---- bash 3.2 lint ----------------------------------------------------------------------------
hits="$(grep -nE 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\[\[ -v ' "$RWC" | wc -l | tr -d ' ')"
t_eq "T-COM-18 rw-common.sh has no bash>3.2 constructs" "0" "$hits"
t_run -- /bin/bash -n "$RWC"
t_rc "T-COM-18 rw-common.sh parses under /bin/bash" 0

# ================================================================================================
# Test kit self-tests (lib.sh)
# ================================================================================================
a="$(t_tmp)"
b="$(t_tmp)"
[ "$a" != "$b" ] && [ -d "$a" ] && [ -d "$b" ] && t_pass "T-KIT-1 t_tmp gives distinct existing dirs" || t_fail "T-KIT-1 t_tmp gives distinct existing dirs"
t_eq "T-KIT-1 t_tmp returns a physical path" "$(cd "$a" && pwd -P)" "$a"

t_run -- /bin/bash -c 'echo out; echo err >&2; exit 3'
t_eq "T-KIT-2 t_run captures stdout" "out" "$T_OUT"
t_eq "T-KIT-2 t_run captures stderr" "err" "$T_ERR"
t_rc "T-KIT-2 t_run captures the exit code" 3

kw="$(t_workspace)"
[ -L "$kw/.review-workflow" ] && t_pass "T-KIT-3 t_workspace links the real harness" || t_fail "T-KIT-3 t_workspace links the real harness"
t_ok "T-KIT-3 linked harness is readable" test -f "$kw/.review-workflow/defaults.conf"
kc="$(t_workspace --copy)"
[ -d "$kc/.review-workflow" ] && [ ! -L "$kc/.review-workflow" ] && t_pass "T-KIT-3 --copy makes a real directory" || t_fail "T-KIT-3 --copy makes a real directory"
t_ok "T-KIT-3 --copy has no .git" test ! -e "$kc/.review-workflow/.git"
t_ok "T-KIT-3 --copy includes the libraries" test -f "$kc/.review-workflow/tests/lib.sh"
t_ok "T-KIT-3 --copy keeps the gh stub executable" test -x "$kc/.review-workflow/tests/stubs/gh"
kg="$(t_workspace --git)"
t_ok "T-KIT-3 --git initializes a repo in ROOT" test -d "$kg/.git"

# ================================================================================================
# gh stub self-tests (tests/stubs/gh)
# ================================================================================================
cd "$(t_tmp)"
t_fake_gh_init --accounts acct-work,acct-personal
t_run -- gh auth status --json hosts
t_eq "T-FGH-1 auth status lists accounts, first active" \
  '{"hosts":{"github.com":[{"login":"acct-work","state":"success","active":true,"host":"github.com"},{"login":"acct-personal","state":"success","active":false,"host":"github.com"}]}}' \
  "$(printf '%s' "$T_OUT" | jq -c .)"
t_run -- gh auth token --user acct-personal
t_eq "T-FGH-2 auth token --user X → tok-X" "tok-acct-personal" "$T_OUT"
t_run -- gh auth token --user ghost
t_rc "T-FGH-2 auth token for an unknown account fails" 1
t_run -- env GH_TOKEN=tok-acct-work gh api user --jq .login
t_eq "T-FGH-3 api user with a per-user token → that login" "acct-work" "$T_OUT"
t_run -- env GH_TOKEN=wrong gh api user --jq .login
t_rc "T-FGH-3 api user with a bad token fails" 1

t_fake_gh_reset
t_run -- env GH_TOKEN=tok-x gh auth status
t_run -- gh --version
calls="$(t_gh_calls)"
t_eq "T-FGH-4 log format: n|args|tok|input" "1|auth status|tok=tok-x|input=-
2|--version|tok=-|input=-" "$calls"

# scripted replay
d="$(t_tmp)"
printf '{"id": 900, "html_url": "https://github.com/acme/web/pull/87#r900"}\n' >"$d/review.json"
cat >"$d/script.txt" <<'EOF'
# 5xx twice, then success
match: api repos/acme/web/pulls/87/reviews
status: 503
times: 2

match: api repos/acme/web/pulls/87/reviews
status: 200
body: @review.json

match: pulls/9/reviews
status: 429
headers: retry-after: 3; x-ratelimit-remaining: 0
body: {"message": "API rate limit exceeded"}

match: pulls/10/reviews
status: 422
body: {"message": "Validation Failed"}
EOF
t_fake_gh_init --accounts acct-work --script "$d/script.txt"
t_run -- gh api repos/acme/web/pulls/87/reviews
t_rc "T-FGH-5 first scripted call → 503 (exit 1)" 1
t_contains "T-FGH-5 error on stderr" "$T_ERR" "(HTTP 503)"
t_run -- gh api repos/acme/web/pulls/87/reviews
t_rc "T-FGH-5 second call still 503 (times: 2)" 1
t_run -- gh api repos/acme/web/pulls/87/reviews
t_rc "T-FGH-5 third call falls through to the 200 block" 0
t_eq "T-FGH-5 body from @file (relative to the script)" "900" "$(printf '%s' "$T_OUT" | jq -r .id)"

t_run -- gh api -i repos/acme/web/pulls/9/reviews
t_rc "T-FGH-6 429 → exit 1" 1
t_contains "T-FGH-6 --include shows the status line" "$T_OUT" "HTTP/2.0 429"
t_contains "T-FGH-6 --include shows scripted headers" "$T_OUT" "retry-after: 3"
t_contains "T-FGH-6 body on stdout" "$T_OUT" "API rate limit exceeded"
t_contains "T-FGH-6 message and status on stderr" "$T_ERR" "API rate limit exceeded (HTTP 429)"
t_run -- gh api repos/acme/web/pulls/9/reviews
t_not_contains "T-FGH-6 headers hidden without --include" "$T_OUT" "retry-after"

t_run -- gh api repos/acme/web/pulls/10/reviews
t_contains "T-FGH-7 422 message" "$T_ERR" "Validation Failed (HTTP 422)"

t_run -- gh pr merge 1
t_rc "T-FGH-8 unscripted call → exit 1" 1
t_contains "T-FGH-8 unscripted message" "$T_ERR" "fake-gh: unscripted call"

# --input bodies, post-then-timeout, @created
cat >"$d/pt.txt" <<'EOF'
match: api repos/acme/web/pulls/87/reviews --method POST
mode: post-then-timeout
times: 1

match: api repos/acme/web/pulls/87/reviews --method POST
status: 200
body: {"id": 901}

match: api repos/acme/web/pulls/87/reviews$
status: 200
body: @created
EOF
t_fake_gh_init --accounts acct-work --script "$d/pt.txt"
printf '%s' '{"event":"COMMENT","body":"hello <!-- rw:R:acme-web-87:review -->","commit_id":"abc"}' >"$d/in.json"
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/87/reviews --method POST --input "$d/in.json"
t_rc "T-FGH-9 post-then-timeout exits 124" 124
t_eq "T-FGH-9 post-then-timeout prints nothing" "" "$T_OUT"
t_contains "T-FGH-9 log records the input file" "$(t_gh_calls)" "|input=$d/in.json"
t_eq "T-FGH-9 --input body copied to <log>.bodies/<n>" "$(cat "$d/in.json")" "$(cat "$FAKE_GH_LOG.bodies/1")"
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/87/reviews
t_rc "T-FGH-10 listing after the timeout succeeds" 0
t_eq "T-FGH-10 @created lists the post, authored by the token's account" \
  "acct-work|hello <!-- rw:R:acme-web-87:review -->|abc" \
  "$(printf '%s' "$T_OUT" | jq -r '.[0] | "\(.user.login)|\(.body)|\(.commit_id)"')"
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/87/reviews --method POST --input "$d/in.json"
t_eq "T-FGH-10 the second POST (times exhausted) answers normally" "901" "$(printf '%s' "$T_OUT" | jq -r .id)"

printf '%s' '{"content":"+1"}' >"$d/stdin.json"
T_IN="$d/stdin.json"
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/comments/5/reactions --method POST --input -
T_IN=""
t_contains "T-FGH-11 stdin input is logged as input=stdin" "$(t_gh_calls)" "|input=stdin"

# -f / -F fields become the recorded body for post-then-timeout
cat >"$d/fx.txt" <<'EOF'
match: pulls/comments/5/reactions --method POST
mode: post-then-timeout

match: pulls/comments/5/reactions$
body: @created
EOF
t_fake_gh_init --accounts acct-work --script "$d/fx.txt"
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/comments/5/reactions --method POST -f content=+1
t_rc "T-FGH-12 field post times out" 124
t_run -- env GH_TOKEN=tok-acct-work gh api repos/acme/web/pulls/comments/5/reactions
t_eq "T-FGH-12 -f fields are recorded as the created body" "+1|acct-work" \
  "$(printf '%s' "$T_OUT" | jq -r '.[0] | "\(.content)|\(.user.login)"')"

hits="$(grep -nE 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\[\[ -v ' "$T_TESTS/stubs/gh" "$T_TESTS/stubs/sleep" "$T_TESTS/lib.sh" "$T_TESTS/run-all.sh" | wc -l | tr -d ' ')"
t_eq "T-KIT-4 lib.sh, run-all.sh and the stubs have no bash>3.2 constructs" "0" "$hits"

# ================================================================================================
# rw_usage, rw_require_value
# ================================================================================================
nl=$'\n'
sd="$(t_tmp)"
cat >"$sd/demo.sh" <<'EOF'
#!/bin/bash
# demo.sh — prints things.
#
#   demo.sh [--help]
#   demo.sh --value X
# Exit: 0 ok · 2 usage.
. "@RWC@"
case "${1:-}" in
  -h | --help) rw_usage 0 ;;
  --bad) rw_usage ;;
  --one) rw_usage 1 ;;
  --value) rw_require_value --value "$#"; echo "value=$2" ;;
esac
# this comment is not part of the header block
echo body
EOF
sed "s#@RWC@#$RWC#" "$sd/demo.sh" >"$sd/demo.tmp" && mv "$sd/demo.tmp" "$sd/demo.sh" && chmod +x "$sd/demo.sh"
usage_block='demo.sh — prints things.

  demo.sh [--help]
  demo.sh --value X
Exit: 0 ok · 2 usage.'

t_run -- /bin/bash "$sd/demo.sh" --help
t_rc "T-USE-1 rw_usage 0 exits 0" 0
t_eq "T-USE-1 rw_usage 0 prints the header block on stdout (shebang and '# ' removed)" "$usage_block" "$T_OUT"
t_eq "T-USE-1 rw_usage 0 prints nothing on stderr" "" "$T_ERR"
t_not_contains "T-USE-2 block extraction stops at the first non-# line" "$T_OUT" "not part of the header"
t_run -- /bin/bash "$sd/demo.sh" --bad
t_rc "T-USE-3 rw_usage without an argument exits 2" 2
t_eq "T-USE-3 rw_usage default prints the block on stderr" "$usage_block" "$T_ERR"
t_eq "T-USE-3 rw_usage default prints nothing on stdout" "" "$T_OUT"
t_run -- /bin/bash "$sd/demo.sh" --one
t_rc "T-USE-4 rw_usage 1 exits 1" 1
t_eq "T-USE-4 rw_usage 1 prints on stderr" "$usage_block" "$T_ERR"
t_run -- /bin/bash "$sd/demo.sh"
t_eq "T-USE-5 a script that does not ask for usage prints no header" "body" "$T_OUT"

t_run -- /bin/bash "$sd/demo.sh" --value
t_rc "T-USE-6 rw_require_value: missing value → exit 2" 2
t_contains "T-USE-6 rw_require_value names the option" "$T_ERR" "option --value needs a value"
t_contains "T-USE-6 rw_require_value prints the usage block" "$T_ERR" "demo.sh --value X"
t_run -- /bin/bash "$sd/demo.sh" --value abc
t_rc "T-USE-7 rw_require_value: value present → continues" 0
t_eq "T-USE-7 the value is readable" "value=abc${nl}body" "$T_OUT"
rwf rw_require_value --x 2
t_rc "T-USE-8 rw_require_value accepts COUNT 2" 0
rwf rw_require_value --x 1
t_rc "T-USE-8 rw_require_value refuses COUNT 1" 2
rwf rw_require_value --x ''
t_rc "T-USE-8 rw_require_value refuses an empty COUNT" 2
rwf rw_require_value --x many
t_rc "T-USE-8 rw_require_value refuses a non-numeric COUNT" 2

# ================================================================================================
# validators
# ================================================================================================
vcheck() { # vcheck ID FUNCTION EXPECTED_RC VALUE
  rwf "$2" "$4"
  t_eq "$1 $2 '$4' → $3" "$3" "$T_RC"
}
for v in acme/api Acme/My.Repo_x a/b acme/web.js owner/-x; do vcheck T-VAL-1 rw_valid_repo 0 "$v"; done
for v in "" acme /api acme/ a/b/c -x/y "acme/ap i" "acme/api${nl}x" 'acme/a;b' 'acme/$(x)'; do vcheck T-VAL-1 rw_valid_repo 1 "$v"; done
sha_ok="0123456789abcdef0123456789abcdef01234567"
for v in "$sha_ok" "0123456789ABCDEF0123456789ABCDEF01234567"; do vcheck T-VAL-2 rw_valid_sha 0 "$v"; done
for v in "" "${sha_ok%?}" "${sha_ok}0" "0123456789abcdef0123456789abcdef0123456g" "abc1234" "${sha_ok}${nl}"; do vcheck T-VAL-2 rw_valid_sha 1 "$v"; done
sha256_ok="${sha_ok}0123456789abcdef01234567"
vcheck T-VAL-3 rw_valid_sha256 0 "$sha256_ok"
for v in "" "$sha_ok" "${sha256_ok}0" "${sha256_ok%?}z"; do vcheck T-VAL-3 rw_valid_sha256 1 "$v"; done
for v in acme-api-298 a 0 acme-web-wip-main x9-y8; do vcheck T-VAL-4 rw_valid_slug 0 "$v"; done
for v in "" -a a- a--b A "a b" ../x a/b acme_api "a${nl}b"; do vcheck T-VAL-4 rw_valid_slug 1 "$v"; done
for v in 2026-12-08T1030 2026-12-08T1030-2 2026-12-08T1030-10; do vcheck T-VAL-5 rw_valid_run_id 0 "$v"; done
for v in "" 2026-12-08 2026-12-08T10:30 2026-12-08T103 2026-12-08T1030- 2026-12-08T1030-x ../2026-12-08T1030 "2026-12-08T1030${nl}x"; do vcheck T-VAL-5 rw_valid_run_id 1 "$v"; done
rwf rw_valid_repo
t_rc "T-VAL-6 a validator called without an argument says invalid (no crash)" 1
t_eq "T-VAL-6 validators print nothing" "" "$T_OUT$T_ERR"

# ================================================================================================
# rw_lower, rw_fp_hash
# ================================================================================================
rwf rw_lower "AbC  dEf/XY"
t_eq "T-LOW-1 rw_lower lower-cases and keeps the spacing" "abc  def/xy" "$T_OUT"
rwf rw_lower Ab Cd
t_eq "T-LOW-1 rw_lower joins several arguments with a space" "ab cd" "$T_OUT"

rwf rw_fp_hash "acme/api:src/orders.ts:createOrder:skill:x/rule"
t_eq "T-HASH-1 fingerprint vector 1" "fp-6ce174f3" "$T_OUT"
rwf rw_fp_hash "systemic:PROJ-142:missing-input-validation"
t_eq "T-HASH-1 fingerprint vector 2" "fp-36977d7f" "$T_OUT"
rwf rw_fp_hash "judgment   no  tests"
t_eq "T-HASH-1 fingerprint vector 3 (whitespace runs collapse)" "fp-8b07f13b" "$T_OUT"
rwf rw_fp_hash "  ACME/API:SRC/ORDERS.TS:CREATEORDER:SKILL:X/RULE  "
t_eq "T-HASH-2 case and outer whitespace do not matter" "fp-6ce174f3" "$T_OUT"
rwf rw_fp_hash judgment no tests
t_eq "T-HASH-2 several arguments join with a space" "fp-8b07f13b" "$T_OUT"
rwf rw_fp_hash "$(printf 'judgment\tno\n tests')"
t_eq "T-HASH-2 tabs and newlines count as whitespace" "fp-8b07f13b" "$T_OUT"
rwf rw_fp_hash ""
t_rc "T-HASH-3 an empty key → exit 2" 2
t_eq "T-HASH-3 an empty key prints nothing on stdout" "" "$T_OUT"
rwf rw_fp_hash "   "
t_rc "T-HASH-3 a whitespace-only key → exit 2" 2
rwf rw_fp_hash
t_rc "T-HASH-3 no key → exit 2" 2

# ================================================================================================
# rw_is_harness_link
# ================================================================================================
ld="$(t_tmp)"
lw="$(t_workspace --copy)"
LIB_COPY="$lw/.review-workflow/bin/lib/rw-common.sh"
ln -s "$lw/.review-workflow/defaults.conf" "$ld/live-abs"
ln -s ".review-workflow/defaults.conf" "$lw/live-rel"
ln -s "$lw/.review-workflow/bin" "$ld/live-dir"
foreign="$(t_tmp)"
printf 'x\n' >"$foreign/file"
ln -s "$foreign/file" "$ld/foreign"
ln -s "$lw/.review-workflow/no-such-file" "$ld/dangling"
ln -s "$foreign/no-such-file" "$ld/dangling-foreign"
link_ws="$(t_workspace)"
ln -s "$link_ws/.review-workflow/defaults.conf" "$ld/via-symlinked-harness"
for l in "$ld/live-abs" "$lw/live-rel" "$ld/live-dir"; do
  rwf_at "$LIB_COPY" rw_is_harness_link "$l"
  t_rc "T-LNK-1 live link into the harness → 0 ($(basename "$l"))" 0
done
rwf rw_is_harness_link "$ld/via-symlinked-harness"
t_rc "T-LNK-2 a link reaching the harness through a symlinked path → 0" 0
rwf_at "$LIB_COPY" rw_is_harness_link "$ld/foreign"
t_rc "T-LNK-3 live link to a foreign file → 1" 1
for l in "$ld/dangling" "$ld/dangling-foreign"; do
  rwf_at "$LIB_COPY" rw_is_harness_link "$l"
  t_rc "T-LNK-4 dangling link → 1 ($(basename "$l"))" 1
done
rwf_at "$LIB_COPY" rw_is_harness_link "$lw/.review-workflow/defaults.conf"
t_rc "T-LNK-5 a regular file inside the harness → 1" 1
rwf_at "$LIB_COPY" rw_is_harness_link "$ld/nothing-here"
t_rc "T-LNK-5 a missing path → 1" 1
rwf_at "$LIB_COPY" rw_is_harness_link ""
t_rc "T-LNK-5 an empty path → 1" 1
t_eq "T-LNK-5 no output" "" "$T_OUT$T_ERR"

# ================================================================================================
# rw_frontmatter, rw_awk
# ================================================================================================
fd="$(t_tmp)"
cat >"$fd/manifest.md" <<'EOF'
---
name: reviewer-demo
description: "Quoted: a demo"
id: demo
uses-skills:
agent:
evidence: producer/consumer code at pinned SHAs
---
# body
name: not-frontmatter
EOF
rwf rw_frontmatter "$fd/manifest.md"
t_rc "T-FM-1 rw_frontmatter exit 0" 0
t_eq "T-FM-1 rw_frontmatter prints key<TAB>value, quotes removed, nothing after the closing fence" \
  "name	reviewer-demo
description	Quoted: a demo
id	demo
uses-skills	
agent	
evidence	producer/consumer code at pinned SHAs" "$T_OUT"
printf '# no frontmatter\n' >"$fd/plain.md"
rwf rw_frontmatter "$fd/plain.md"
t_rc "T-FM-2 a file without frontmatter → exit 0" 0
t_eq "T-FM-2 …and no output" "" "$T_OUT"
rwf rw_frontmatter "$fd/missing.md"
t_rc "T-FM-3 a missing file → exit 2" 2
rwf rw_awk frontmatter.awk "$fd/manifest.md"
t_eq "T-AWK-1 rw_awk runs the program with lib-md.awk loaded (md_trim used by frontmatter.awk)" "reviewer-demo" \
  "$(printf '%s\n' "$T_OUT" | awk -F'\t' '$1 == "name" { print $2 }')"
rwf rw_awk no-such-program.awk "$fd/manifest.md"
t_rc "T-AWK-2 an unknown program → exit 2" 2
printf 'one\ntwo\n' >"$fd/lines.txt"
rwf rw_awk frontmatter.awk -v unused=1 "$fd/lines.txt"
t_rc "T-AWK-3 rw_awk passes -v options and files through" 0

# ================================================================================================
# the library keeps shell options and constants
# ================================================================================================
t_run -- /bin/bash -c 'before="$(set +o)"; . "$0"; after="$(set +o)"; [ "$before" = "$after" ] && echo same' "$RWC"
t_eq "T-COM-19 sourcing changes no shell option" "same" "$T_OUT"
rwf bash -c 'echo ok'
t_run -- /bin/bash -c '. "$0"; echo "$RW_EXIT_OK $RW_EXIT_FAIL $RW_EXIT_USAGE"' "$RWC"
t_eq "T-COM-20 exit constants" "0 1 2" "$T_OUT"

# ================================================================================================
# test kit: system-only PATH, stubs, no hooks, runner
# ================================================================================================
t_eq "T-KIT-5 PATH is the stubs plus the system directories, nothing else" \
  "$T_TESTS/stubs:/usr/bin:/bin:/usr/sbin:/sbin" "$PATH"
t_eq "T-KIT-5 gh resolves to the stub" "$T_TESTS/stubs/gh" "$(command -v gh)"
t_eq "T-KIT-5 sleep resolves to the stub" "$T_TESTS/stubs/sleep" "$(command -v sleep)"
t_eq "T-KIT-5 jq resolves to the system jq" "/usr/bin/jq" "$(command -v jq)"
t_eq "T-KIT-5 awk resolves to the system awk" "/usr/bin/awk" "$(command -v awk)"
t_run -- gh --version
t_eq "T-KIT-5 a bare gh call hits the stub, never a real gh" "gh version 0.0.0 (fake)" "$T_OUT"

sl="$(t_tmp)/sleep.log"
t0="$(date +%s)"
t_run -- env STUB_SLEEP_LOG="$sl" sleep 30
t_rc "T-STB-1 sleep stub exits 0" 0
t_ok "T-STB-1 sleep stub returns at once" test $(($(date +%s) - t0)) -lt 5
t_run -- env STUB_SLEEP_LOG="$sl" sleep 2
t_run -- env STUB_SLEEP_LOG="$sl" sleep 0.5
t_eq "T-STB-1 sleep stub appends the requested seconds, one line per call" "30
2
0.5" "$(cat "$sl")"
nolog="$(t_tmp)"
t_run -- env TMPDIR="$nolog" sleep 3
t_rc "T-STB-2 sleep stub without STUB_SLEEP_LOG exits 0" 0
t_eq "T-STB-2 …and writes nothing" "" "$(ls -A "$nolog")"

t_run -- env RW_NOW=2026-01-01T00:00 STUB_SLEEP_LOG=/nonexistent/x FAKE_GH_LOG=/nonexistent/y GH_TOKEN=tok \
  /bin/bash -c '. "$0"; t_init probe >/dev/null; echo "[${RW_NOW:-}][${STUB_SLEEP_LOG:-}][${FAKE_GH_LOG:-}][${GH_TOKEN:-}]"' "$T_TESTS/lib.sh"
t_eq "T-KIT-6 t_init clears RW_NOW, the stub variables and GH_TOKEN" "[][][][]" "$(printf '%s\n' "$T_OUT" | tail -1)"

hook_hits=""
for hook in RW_GH_RO RW_GIT_RO RW_SLEEP; do
  found="$(grep -rlF "$hook" "$T_TESTS/lib.sh" "$T_TESTS/run-all.sh" "$T_TESTS/stubs" "$RWC" \
    "$T_HARNESS/bin/awk/lib-md.awk" "$T_HARNESS/bin/awk/frontmatter.awk" 2>/dev/null)"
  [ -z "$found" ] || hook_hits="$hook_hits $hook:$found"
done
t_eq "T-KIT-7 no test hook variable exists in the foundation files" "" "$hook_hits"
t_eq "T-KIT-7 run-all.sh has no hard-coded usage line range" "0" "$(grep -c "sed -n '[0-9]" "$T_TESTS/run-all.sh")"
t_eq "T-KIT-7 run-all.sh starts with #!/bin/bash" "#!/bin/bash" "$(head -1 "$T_TESTS/run-all.sh")"
t_eq "T-KIT-7 stubs start with #!/bin/bash" "#!/bin/bash#!/bin/bash" "$(head -1 "$T_TESTS/stubs/gh")$(head -1 "$T_TESTS/stubs/sleep")"

# ---- run-all.sh --------------------------------------------------------------------------------
rw_copy="$(t_workspace --copy)"
rw_tests="$rw_copy/.review-workflow/tests"
cat >"$rw_tests/test-zz-pass.sh" <<'EOF'
#!/bin/bash
echo "PATH=$PATH"
echo "RW_NOW=[${RW_NOW:-}]"
echo "FAKE_GH_LOG=[${FAKE_GH_LOG:-}]"
echo "HOME_SET=[${HOME:+yes}]"
echo "PWD=$(pwd)"
echo "GH=$(command -v gh)"
echo "== zz-pass: 3 passed, 0 failed"
EOF
cat >"$rw_tests/test-zz-fail.sh" <<'EOF'
#!/bin/bash
echo "something broke"
echo "== zz-fail: 1 passed, 2 failed"
exit 1
EOF
cat >"$rw_tests/test-zz-quiet.sh" <<'EOF'
#!/bin/bash
exit 0
EOF
runner="$rw_tests/run-all.sh"
t_run -- env RW_NOW=2026-01-01T00:00 FAKE_GH_LOG=/tmp/leak /bin/bash "$runner" -v test-zz-pass.sh
t_rc "T-RUN-1 a passing file → exit 0" 0
t_contains "T-RUN-1 PASS line with the label and counts" "$T_OUT" "PASS  tests/test-zz-pass.sh"
t_contains "T-RUN-1 per-file assertion counts" "$T_OUT" "3 passed, 0 failed"
t_contains "T-RUN-1 final count line" "$T_OUT" "1 file(s) passed, 0 failed · 3 assertion(s) passed, 0 failed"
t_contains "T-RUN-2 the file runs with stubs + system PATH only" "$T_OUT" "PATH=$rw_tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin"
t_contains "T-RUN-2 RW_NOW of the caller does not leak (env -i)" "$T_OUT" "RW_NOW=[]"
t_contains "T-RUN-2 FAKE_GH_* of the caller does not leak" "$T_OUT" "FAKE_GH_LOG=[]"
t_contains "T-RUN-2 HOME is kept" "$T_OUT" "HOME_SET=[yes]"
t_contains "T-RUN-2 the file runs from the harness dir" "$T_OUT" "PWD=$rw_copy/.review-workflow"
t_contains "T-RUN-2 gh is the stub" "$T_OUT" "GH=$rw_tests/stubs/gh"
t_run -- /bin/bash "$runner" test-zz-pass.sh
t_not_contains "T-RUN-3 without -v the output of a passing file is hidden" "$T_OUT" "HOME_SET"
t_run -- /bin/bash "$runner" zz-pass "$rw_tests/test-zz-quiet.sh"
t_rc "T-RUN-3 names resolve as test-<name>.sh and as paths" 0
t_contains "T-RUN-3 a file without a summary line still passes" "$T_OUT" "(no summary line)"

t_run -- /bin/bash "$runner" test-zz-pass.sh test-zz-fail.sh
t_rc "T-RUN-4 a failing file → exit 1" 1
t_contains "T-RUN-4 FAIL line with the exit code" "$T_OUT" "FAIL  tests/test-zz-fail.sh"
t_contains "T-RUN-4 FAIL line shows the counts" "$T_OUT" "1 passed, 2 failed (exit 1)"
t_contains "T-RUN-4 the output of a failing file is printed" "$T_OUT" "something broke"
t_contains "T-RUN-4 totals add up" "$T_OUT" "1 file(s) passed, 1 failed · 4 assertion(s) passed, 2 failed"
t_contains "T-RUN-4 stderr names the failed files" "$T_ERR" "failed: tests/test-zz-fail.sh"

t_run -- /bin/bash "$runner" --help
t_rc "T-RUN-5 --help → exit 0" 0
t_contains "T-RUN-5 --help prints the header block" "$T_OUT" "run-all.sh — run the test files of the harness"
t_contains "T-RUN-5 --help documents the usage line" "$T_OUT" "/bin/bash tests/run-all.sh [-v] [TEST_FILE...]"
t_not_contains "T-RUN-5 --help does not run anything" "$T_OUT" "PASS  tests/"
t_run -- /bin/bash "$runner" no-such-file
t_rc "T-RUN-6 an unknown test file → exit 2" 2
t_contains "T-RUN-6 …with a message" "$T_ERR" "no such test file: no-such-file"
t_run -- /bin/bash "$runner" --bogus
t_rc "T-RUN-6 an unknown option → exit 2" 2
t_contains "T-RUN-6 …names the option" "$T_ERR" "unknown option: --bogus"

# default selection, ordering, the extension check and its PATH, on a minimal tree
mini="$(t_tmp)/h"
mkdir -p "$mini/tests" "$mini/bin/lib" "$mini/common/skills/extensions/pr-team-review/tests"
cp "$runner" "$mini/tests/run-all.sh"
cp "$RWC" "$mini/bin/lib/rw-common.sh"
printf '#!/bin/bash\necho "== a: 1 passed, 0 failed"\n' >"$mini/tests/test-a.sh"
printf '#!/bin/bash\necho "== b: 2 passed, 0 failed"\n' >"$mini/tests/test-b.sh"
cat >"$mini/common/skills/extensions/pr-team-review/tests/check.sh" <<'EOF'
#!/bin/bash
echo "CHECK_PATH=$PATH"
echo "== ptr: 4 passed, 0 failed"
EOF
t_run -- /bin/bash "$mini/tests/run-all.sh" -v
t_rc "T-RUN-7 default run → exit 0" 0
t_contains "T-RUN-7 default run covers test-*.sh and the extension check, in that order" \
  "$(printf '%s\n' "$T_OUT" | grep '^PASS' | tr '\n' '|' | sed 's/  */ /g')" \
  "PASS tests/test-a.sh 1 passed, 0 failed|PASS tests/test-b.sh 2 passed, 0 failed|PASS common/skills/extensions/pr-team-review/tests/check.sh 4 passed, 0 failed|"
t_contains "T-RUN-7 the extension check runs without tests/stubs (it needs the real sleep)" "$T_OUT" "CHECK_PATH=/usr/bin:/bin:/usr/sbin:/sbin"
t_run -- /bin/bash "$mini/tests/run-all.sh" test-a.sh
t_not_contains "T-RUN-8 explicit files skip the extension check" "$T_OUT" "check.sh"
t_run -- /bin/bash "$mini/tests/run-all.sh" check
t_contains "T-RUN-8 the word check selects the extension check" "$T_OUT" "pr-team-review/tests/check.sh"
t_not_contains "T-RUN-8 …and only it" "$T_OUT" "test-a.sh"
rm -f "$mini/tests/test-a.sh" "$mini/tests/test-b.sh" "$mini/common/skills/extensions/pr-team-review/tests/check.sh"
t_run -- /bin/bash "$mini/tests/run-all.sh"
t_rc "T-RUN-9 no test file at all → exit 1" 1
t_contains "T-RUN-9 …with a warning" "$T_ERR" "no test files found"

t_done

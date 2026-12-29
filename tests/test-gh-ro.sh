#!/bin/bash
# tests/test-gh-ro.sh — bin/gh-ro, the read-only GitHub wrapper.
# Covers the T-R1 (api -X POST), T-R2 (api -f/-F/--input), T-R3 (graphql mutation) refusals, the
# allowlist, --accounts / --probe / --login, --help, exit 4 and the per-command token.
# Runs the real gh-ro inside a copied harness with the stub gh first on a system-only PATH.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-gh-ro

FIX="$HERE/fixtures/gh-ro"
GHRO=".review-workflow/bin/gh-ro"
[ -f "$T_HARNESS/bin/gh-ro" ] || { t_fail "T-GRO-0 bin/gh-ro exists"; t_done; }

ws="$(t_workspace --copy)"
cd "$ws" || exit 2
mkdir -p .reviews
printf '{"version":1,"repos":{"acme/api":{"account":"acct-work"},"acme/gone":{"account":"acct-gone"}}}\n' >.reviews/config.json

SCRIPT="$(t_tmp)/replay.txt"
cat >"$SCRIPT" <<'EOF'
match: ^(pr|issue|search|repo) 
body: {"ok":true}

match: ^api graphql
body: {"data":{"viewer":{"login":"acct-work"}}}

match: ^api .*repos/acme/api/pulls/1
body: {"number":1}

match: ^api repos/acme/missing
status: 404
body: {"message":"Not Found"}
EOF

t_fake_gh_init --accounts acct-work,acct-personal --script "$SCRIPT"

# gh_calls_count: number of fake gh calls so far
calls() { t_gh_calls | grep -c . ; }

# ---- --help (shared usage helper: the leading comment block) --------------------------------------
t_run -- "$GHRO" --help
t_rc "T-GRO-H1 --help exits 0" 0
t_contains "T-GRO-H1 --help prints the header block" "$T_OUT" "Allowlist"
t_contains "T-GRO-H1 --help names the modes" "$T_OUT" "--probe"
t_not_contains "T-GRO-H1 --help is not the shebang line" "$T_OUT" "#!/bin/bash"
t_eq "T-GRO-H1 --help writes nothing to stderr" "" "$T_ERR"
t_run -- "$GHRO" -h
t_rc "T-GRO-H2 -h exits 0" 0
t_contains "T-GRO-H2 -h prints the header block" "$T_OUT" "Allowlist"
t_run -- "$GHRO"
t_rc "T-GRO-H3 no arguments → usage error (2)" 2
t_contains "T-GRO-H3 usage goes to stderr" "$T_ERR" "Allowlist"
t_eq "T-GRO-H3 usage keeps stdout empty" "" "$T_OUT"
t_eq "T-GRO-H4 --help and usage never reach gh" "0" "$(calls)"

# ---- allowed reads ----------------------------------------------------------------------------
t_run -- "$GHRO" acme/api pr view 1 --json title
t_rc "T-GRO-1 pr view is allowed" 0
t_contains "T-GRO-1 pr view runs gh pinned to the repo" "$(t_gh_calls)" "pr view 1 --json title -R acme/api"
t_contains "T-GRO-1 token is the mapped account's, per command" "$(t_gh_calls)" "tok=tok-acct-work"
t_eq "T-GRO-1 gh output passes through" '{"ok":true}' "$T_OUT"

t_fake_gh_reset
t_run -- env GH_TOKEN=evil "$GHRO" acme/api pr diff 1
t_rc "T-GRO-2 pr diff allowed" 0
t_contains "T-GRO-2 a caller GH_TOKEN never reaches gh" "$(t_gh_calls)" "tok=tok-acct-work"
t_not_contains "T-GRO-2 no leaked caller token on the gh call" "$(t_gh_calls | grep 'pr diff')" "evil"

for c in "pr list" "issue view 5" "issue list" "search prs fix --repo acme/api" "search issues x" "search code y" "repo view"; do
  # shellcheck disable=SC2086
  t_run -- "$GHRO" acme/api $c
  t_rc "T-GRO-3 allowed: $c" 0
done
t_fake_gh_reset
t_run -- "$GHRO" acme/api repo view --json name
t_contains "T-GRO-3 repo view is pinned to the repo" "$(t_gh_calls)" "repo view acme/api --json name"
t_run -- "$GHRO" acme/api pr view 1 -R acme/api
t_rc "T-GRO-3 explicit matching -R accepted" 0
t_run -- "$GHRO" acme/api pr view 1 --repo=ACME/API
t_rc "T-GRO-3 explicit matching --repo (case-insensitive) accepted" 0
t_run -- "$GHRO" acme/api pr view 1 -R other/repo
t_rc "T-GRO-3 explicit different repo refused" 2
t_run -- "$GHRO" acme/api repo view other/repo
t_rc "T-GRO-3 repo view of another repo refused" 2

for c in "api repos/acme/api/pulls/1" "api -X GET repos/acme/api/pulls/1" "api --method get repos/acme/api/pulls/1" \
  "api -XGET repos/acme/api/pulls/1" "api --paginate repos/acme/api/pulls/1" "api -i repos/acme/api/pulls/1" \
  "api repos/acme/api/pulls/1 --jq .number" "api -q .number repos/acme/api/pulls/1"; do
  # shellcheck disable=SC2086
  t_run -- "$GHRO" acme/api $c
  t_rc "T-GRO-4 allowed GET: $c" 0
done
t_run -- "$GHRO" acme/api api -H "Accept: application/vnd.github.diff" repos/acme/api/pulls/1
t_rc "T-GRO-4 api -H is fine" 0

t_run -- "$GHRO" acme/api api graphql -f 'query=query { viewer { login } }'
t_rc "T-GRO-5 graphql query via -f allowed" 0
t_run -- "$GHRO" acme/api api graphql -F "query=@$FIX/query-ok.graphql" -F owner=acme -f name=api
t_rc "T-GRO-5 graphql query @file + variables allowed" 0

# ---- refusals leave gh untouched ----------------------------------------------------------------
t_fake_gh_reset
refused() { # refused ID ARGS… : exit 2, message on stderr, gh never called
  local id="$1"
  shift
  t_run -- "$GHRO" acme/api "$@"
  if [ "$T_RC" = 2 ]; then t_pass "$id refused (exit 2): $*"; else t_fail "$id refused (exit 2): $*" "exit $T_RC; out: $T_OUT"; fi
}
refused T-R1 api -X POST repos/acme/api/issues/1/comments
refused T-R1 api --method POST repos/acme/api/issues/1/comments
refused T-R1 api --method=PATCH repos/acme/api/pulls/1
refused T-R1 api -XDELETE repos/acme/api/issues/1
refused T-R1 api repos/acme/api/pulls/1 -X PUT
refused T-R1 api -H "X-HTTP-Method-Override: POST" repos/acme/api/issues
refused T-R2 api repos/acme/api/issues -f title=x
refused T-R2 api repos/acme/api/issues -F title=x
refused T-R2 api repos/acme/api/issues --field title=x
refused T-R2 api repos/acme/api/issues --raw-field title=x
refused T-R2 api repos/acme/api/issues --field=title=x
refused T-R2 api repos/acme/api/issues -ftitle=x
refused T-R2 api repos/acme/api/issues --input body.json
refused T-R2 api repos/acme/api/issues --input -
refused T-R2 api graphql --input body.json
refused T-R2 api --hostname evil.example repos/acme/api
refused T-R2 api https://evil.example/x
refused T-R2 api --unknown-flag repos/acme/api
refused T-R3 api graphql -f 'query=mutation { addStar(input:{starrableId:"x"}) { clientMutationId } }'
refused T-R3 api graphql -f 'query=MUTATION { x }'
refused T-R3 api graphql -F "query=@$FIX/query-mutation.graphql"
refused T-R3 api graphql -F 'query=@-'
refused T-R3 api graphql -F "query=@$FIX/does-not-exist.graphql"
refused T-R3 api graphql -f owner=acme
refused T-R3 api graphql -f 'query=query { a }' -f 'query=mutation { b }'
refused T-R1 api -H "x-http-method-override: delete" repos/acme/api/issues
refused T-R1 api -H "X-Http-Method-Override:PUT" repos/acme/api/issues
refused T-R1 api -HX-HTTP-METHOD-OVERRIDE:POST repos/acme/api/issues
refused T-R1 api --header "X-HTTP-Method-Override: POST" repos/acme/api/issues
refused T-R1 api --header=x-http-method-override:POST repos/acme/api/issues
refused T-R1 api -X
refused T-R1 api --method
refused T-R2 api --input=body.json repos/acme/api/issues
refused T-R2 api repos/acme/api/issues --input=body.json
refused T-R2 api repos/acme/api/issues -F title=@body.txt
refused T-R2 api repos/acme/api/issues --raw-field=title=x
refused T-R2 api repos/acme/api/issues -Ftitle=x
refused T-R2 api repos/acme/api/issues -f
refused T-R2 api --hostname=evil.example repos/acme/api
refused T-R2 api -H
refused T-R2 api repos/acme/api -z
refused T-R2 api repos/acme/api --paginate=yes
refused T-R2 api repos/acme/api -iX
refused T-R2 api --cache
refused T-R2 api -- repos/acme/api
refused T-R2 api
refused T-R2 api repos/acme/api repos/acme/web
refused T-R3 api graphql -f 'query=query { a }' -F 'query=@-'
refused T-GRO-6 pr view 1 -R
refused T-GRO-6 pr view 1 --repo
refused T-GRO-6 pr comment 1 --body hi
refused T-GRO-6 pr merge 1
refused T-GRO-6 pr review 1 --approve
refused T-GRO-6 pr
refused T-GRO-6 issue comment 1 --body x
refused T-GRO-6 issue create --title x
refused T-GRO-6 auth token
refused T-GRO-6 auth status
refused T-GRO-6 repo delete acme/api
refused T-GRO-6 repo view-x
refused T-GRO-6 release create v1
refused T-GRO-6 workflow run x
refused T-GRO-6 search repos x
refused T-GRO-6 alias set x y
refused T-GRO-6 --version
t_run -- "$GHRO" not-a-repo pr view 1
t_rc "T-GRO-6 malformed repo refused" 2
t_run -- "$GHRO" acme/api
t_rc "T-GRO-6 no gh command → usage (2)" 2
for bad_repo in acme/api/extra acme/ /api "ac me/api" 'acme/ap$i' -x/api; do
  t_run -- "$GHRO" "$bad_repo" pr view 1
  t_rc "T-GRO-6 malformed repo '$bad_repo' refused" 2
done
t_run -- "$GHRO" --nope
t_rc "T-GRO-6 unknown mode option refused" 2
t_run -- "$GHRO" --accounts extra
t_rc "T-GRO-6 --accounts takes no argument" 2
t_run -- "$GHRO" --probe
t_rc "T-GRO-6 --probe needs a repo" 2
t_run -- "$GHRO" --probe acme/api --bogus
t_rc "T-GRO-6 --probe accepts only --all after the repo" 2
t_run -- "$GHRO" --probe acme/api --all extra
t_rc "T-GRO-6 --probe with too many arguments" 2
t_run -- "$GHRO" --probe not-a-repo
t_rc "T-GRO-6 --probe malformed repo refused" 2
t_run -- "$GHRO" --login
t_rc "T-GRO-6 --login needs a repo" 2
t_run -- "$GHRO" --login acme/api extra
t_rc "T-GRO-6 --login with too many arguments" 2
t_run -- "$GHRO" --login not-a-repo
t_rc "T-GRO-6 --login malformed repo refused" 2
# a mutation that comes first in a very large query is still found (no early-exit pipe false negative)
big_text="$(head -c 100000 /dev/zero | tr '\0' a)"
t_run -- "$GHRO" acme/api api graphql -f "query=mutation { x } $big_text"
t_rc "T-R3 large graphql query with a mutation is refused" 2
t_eq "T-GRO-6 refusals never reach gh" "0" "$(calls)"

# ---- exit codes ---------------------------------------------------------------------------------
t_run -- "$GHRO" acme/unmapped pr view 1
t_rc "T-GRO-7 unmapped repo → 4" 4
t_contains "T-GRO-7 message explains how to map" "$T_ERR" "gh-ro --probe acme/unmapped"
t_run -- "$GHRO" acme/gone pr view 1
t_rc "T-GRO-7 mapped account without a token → 4" 4
t_run -- "$GHRO" acme/api api repos/acme/missing
t_rc "T-GRO-7 gh's own exit code is passed through" 1

# ---- accounts / probe / login ---------------------------------------------------------------------
t_run -- "$GHRO" --accounts
t_rc "T-GRO-8 --accounts" 0
t_eq "T-GRO-8 lists the logins" "acct-work
acct-personal" "$T_OUT"

PSCRIPT="$(t_tmp)/probe.txt"
cat >"$PSCRIPT" <<'EOF'
match: ^api repos/acme/api --jq
status: 404
body: {"message":"Not Found"}
times: 1

match: ^api repos/acme/api --jq
body: acme/api
EOF
t_fake_gh_init --accounts acct-work,acct-personal --script "$PSCRIPT"
t_run -- "$GHRO" --probe acme/api
t_rc "T-GRO-9 --probe" 0
t_eq "T-GRO-9 first account with access" "acct-personal" "$T_OUT"
t_fake_gh_init --accounts acct-work,acct-personal --script "$PSCRIPT"
t_run -- "$GHRO" --probe acme/api --all
t_eq "T-GRO-9 --probe --all lists every account with access" "acct-personal" "$T_OUT"
NSCRIPT="$(t_tmp)/none.txt"
printf 'match: ^api repos/\nstatus: 404\nbody: {"message":"Not Found"}\n' >"$NSCRIPT"
t_fake_gh_init --accounts acct-work --script "$NSCRIPT"
t_run -- "$GHRO" --probe acme/api
t_rc "T-GRO-9 --probe without access → 4" 4

t_fake_gh_init --accounts acct-work,acct-personal --script "$SCRIPT"
t_run -- "$GHRO" --login acme/api
t_rc "T-GRO-10 --login" 0
t_eq "T-GRO-10 login of the MAPPED account only (D-FU-18)" "acct-work" "$T_OUT"
t_run -- "$GHRO" --login acme/unmapped
t_rc "T-GRO-10 --login unmapped → 4" 4
t_run -- "$GHRO" --login acme/gone
t_rc "T-GRO-10 --login without a token → 4" 4

# ---- the token never shows up in any output ---------------------------------------------------------
t_fake_gh_init --accounts acct-work,acct-personal --script "$SCRIPT"
all=""
for c in "pr view 1" "api repos/acme/api/pulls/1" "api repos/acme/missing" "pr merge 1" "api --input x repos/acme/api" "bogus"; do
  # shellcheck disable=SC2086
  t_run -- "$GHRO" acme/api $c
  all="$all$T_OUT$T_ERR"
done
t_run -- "$GHRO" --login acme/api
all="$all$T_OUT$T_ERR"
t_run -- "$GHRO" --accounts
all="$all$T_OUT$T_ERR"
t_run -- "$GHRO" --help
all="$all$T_OUT$T_ERR"
t_run -- "$GHRO" acme/unmapped pr view 1
all="$all$T_OUT$T_ERR"
t_not_contains "T-GRO-11 no token in any stdout/stderr" "$all" "tok-"

t_done

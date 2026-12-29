#!/bin/bash
# tests/test-diff.sh — review-diff.sh: number, wip, branch, pr and the large-diff fallback ladder.
# Groups: numbering T-N*, commit state T-C*, push state T-P1, compare T-PR*, fallback T-F*, help T-H*, hooks T-X*.
# The real gh-ro and git-ro run inside a copy of the harness (a temp ROOT with config.json and temp git
# repos); gh is the stub of tests/stubs.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
# shellcheck source=fixtures/diff/workspace.sh
. "$HERE/fixtures/diff/workspace.sh"
t_init test-diff

FX="$HERE/fixtures/diff"
WS="$(diff_workspace)"
RD="$WS/.review-workflow/bin/review-diff.sh"
[ -x "$RD" ] || { t_fail "T-D0 bin/review-diff.sh exists and is executable"; t_done; }

cd "$WS" || exit 1
W="$WS/work"
R="$WS/repos"
mkdir -p "$W" "$R"
diff_gh_init

# ---------------------------------------------------------------------------------------------
# T-H: help
t_run -- "$RD" --help
t_rc "T-H1 --help exits 0" 0
t_contains "T-H1 --help prints the header block on stdout" "$T_OUT" "review-diff.sh"
t_contains "T-H1 the header lists the exit codes" "$T_OUT" "Exit: 0 ok"
t_eq "T-H1 --help writes nothing on stderr" "" "$T_ERR"
t_run -- "$RD" -h
t_rc "T-H2 -h exits 0" 0
t_run -- "$RD" help
t_rc "T-H2 help exits 0" 0
t_eq "T-H3 --help has no side effects (no gh call, no file)" "0 0" "$(t_gh_calls | wc -l | tr -d ' ') $(find "$W" -type f | wc -l | tr -d ' ')"
t_run -- "$RD" --help
help_text="$T_OUT"
ids="$(printf '%s\n' "$help_text" | grep -nE '(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+|WP[0-9]+|T-[A-Z]+-?[0-9]+)([^A-Za-z0-9_]|$)|design(\.md)? §|contract C[0-9]+|decisions\.md|tasks\.md')"
t_eq "T-H4 the help text has no traceability ids" "" "$ids"
t_run -- "$RD"
t_rc "T-H5 no subcommand → exit 2" 2

# ---------------------------------------------------------------------------------------------
# T-N: numbered diff
t_run -- "$RD" number "$FX/golden.patch" "$W/g.num" --slug acme-api-298 --base 1a2b3c4 --head 5d6e7f8 --unavailable "$FX/golden.unavailable"
t_rc "T-N1 number exits 0" 0
t_eq "T-N1 numbered output equals the golden sample" "$(cat "$FX/golden.num.patch")" "$(cat "$W/g.num" 2>/dev/null)"

t_run -- "$RD" number "$FX/golden.patch" "$W/g2.num"
t_eq "T-N2 header flags omitted → '-'" "# numbered-diff v1 · - · base - · head -" "$(head -1 "$W/g2.num")"
t_not_contains "T-N2 no sidecar next to the input → no unavailable marker" "$(cat "$W/g2.num")" "patch unavailable"

t_run -- "$RD" number "$FX/golden.patch" "$W/g3.num" --slug s --base 1a2b3c4d5e6f --head 5d6e7f80000
t_eq "T-N2 base/head are cut to 7 chars" "# numbered-diff v1 · s · base 1a2b3c4 · head 5d6e7f8" "$(head -1 "$W/g3.num")"

num="$(cat "$W/g.num")"
t_contains "T-N3 deleted line carries only LEFT" "$num" "    41        |- const b = 2;"
t_contains "T-N3 added line carries only RIGHT" "$num" "           41 |+ const b = 3;"
t_contains "T-N3 context line carries both" "$num" "    42     44 |  const e = 6;"
t_contains "T-N4 renamed marker" "$num" "=== src/a.ts → src/b.ts  (renamed)"
t_contains "T-N4 binary marker" "$num" "=== assets/logo.png  (binary — no lines)"
t_contains "T-N4 no-newline marker keeps empty columns" "$num" "              |\\ No newline at end of file"
t_contains "T-N4 patch-unavailable marker for a file missing from the raw patch" "$num" "=== src/big.ts  (modified, patch unavailable)"

# sidecar picked up automatically, and a header-only block in the raw patch keeps its kind
cp "$FX/golden.patch" "$W/side.patch"
printf 'diff --git a/src/huge.ts b/src/huge.ts\nnew file mode 100644\n' >>"$W/side.patch"
printf 'src/huge.ts\n' >"$W/side.patch.unavailable"
t_run -- "$RD" number "$W/side.patch" "$W/side.num"
t_contains "T-N5 <in>.unavailable is read by default; kind comes from the raw header" "$(cat "$W/side.num")" "=== src/huge.ts  (added, patch unavailable)"

# tabs, CR and trailing spaces stay verbatim
printf 'diff --git a/t.txt b/t.txt\n--- a/t.txt\n+++ b/t.txt\n@@ -1,2 +1,2 @@\n \ttab\r\n-gone  \n+kept\t\n' >"$W/ws.patch"
t_run -- "$RD" number "$W/ws.patch" "$W/ws.num"
t_eq "T-N6 tabs, CR and trailing spaces untouched" "$(printf '     1      1 |  \ttab\r')" "$(sed -n 4p "$W/ws.num")"
t_eq "T-N6 trailing spaces untouched" "$(printf '     2        |- gone  ')" "$(sed -n 5p "$W/ws.num")"

t_run -- "$RD" number "$W/does-not-exist.patch" "$W/x.num"
t_rc "T-N7 missing input → exit 2" 2
t_run -- "$RD" number
t_rc "T-N7 usage error → exit 2" 2
t_run -- "$RD" number "$FX/golden.patch" "$W/x.num" --slug
t_rc "T-N7 an option without a value → exit 2" 2
t_run -- "$RD" bogus
t_rc "T-N7 unknown subcommand → exit 2" 2

# ---------------------------------------------------------------------------------------------
# T-C / T-P: wip and branch (temp repos under the ROOT, read through the real git-ro)
"$FX/build-repo.sh" staged-only "$R/staged"
t_run -- "$RD" wip "$R/staged" "$W/staged.patch"
t_rc "T-C1 staged-only change is included (exit 0)" 0
t_contains "T-C1 staged diff text present" "$(cat "$W/staged.patch" 2>/dev/null)" "+TWO"
t_contains "T-C1 headers use a/ b/" "$(cat "$W/staged.patch" 2>/dev/null)" "diff --git a/a.txt b/a.txt"

"$FX/build-repo.sh" unstaged "$R/unstaged"
t_run -- "$RD" wip "$R/unstaged" "$W/unstaged.patch"
t_rc "T-C1b unstaged change is included" 0
t_contains "T-C1b unstaged diff text present" "$(cat "$W/unstaged.patch" 2>/dev/null)" "+four"

"$FX/build-repo.sh" untracked "$R/untracked"
t_run -- "$RD" wip "$R/untracked" "$W/untracked.patch"
t_rc "T-C2 untracked files are included (exit 0)" 0
p="$(cat "$W/untracked.patch" 2>/dev/null)"
t_contains "T-C2 untracked file diff, header normalized to a/ b/" "$p" "diff --git a/src/new.ts b/src/new.ts"
t_contains "T-C2 untracked file body" "$p" "+export const y = 2;"
t_contains "T-C2 +++ header normalized" "$p" "+++ b/src/new.ts"
t_contains "T-C2 empty untracked file is listed" "$p" "diff --git a/empty.txt b/empty.txt"
t_contains "T-C2 binary untracked file" "$p" "Binary files /dev/null and b/blob.bin differ"
t_not_contains "T-C2 ignored files are not included" "$p" "debug.log"
t_not_contains "T-C2 no absolute path leaks into headers" "$p" "$R"
t_run -- "$RD" number "$W/untracked.patch" "$W/untracked.num"
t_contains "T-C2 the wip patch numbers cleanly (added file)" "$(cat "$W/untracked.num")" "=== src/new.ts  (added)"
t_contains "T-C2 binary untracked file numbers as binary" "$(cat "$W/untracked.num")" "=== blob.bin  (binary — no lines)"

"$FX/build-repo.sh" empty "$R/empty"
t_run -- "$RD" wip "$R/empty" "$W/empty.patch"
t_rc "T-C3 nothing to review → exit 3" 3
t_ok "T-C3 no output file is written" test ! -e "$W/empty.patch"

# T-C4: the index and the status are untouched
"$FX/build-repo.sh" untracked "$R/c4"
git -C "$R/c4" add src/x.ts 2>/dev/null
before_status="$(git -C "$R/c4" status --porcelain)"
before_index="$(cksum <"$R/c4/.git/index")"
t_run -- "$RD" wip "$R/c4" "$W/c4.patch"
t_rc "T-C4 wip on a dirty repo" 0
t_eq "T-C4 git status --porcelain unchanged" "$before_status" "$(git -C "$R/c4" status --porcelain)"
t_eq "T-C4 the index file is byte-identical" "$before_index" "$(cksum <"$R/c4/.git/index")"
t_eq "T-C4 wip prints base/head of HEAD" "base=$(git -C "$R/c4" rev-parse HEAD) head=$(git -C "$R/c4" rev-parse HEAD)" "$T_OUT"

# T-C5: every git call goes through git-ro with a read-only subcommand (a logging git first on PATH)
SHIM="$WS/shim"
mkdir -p "$SHIM"
cat >"$SHIM/git" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$GIT_CALL_LOG"
exec /usr/bin/git "$@"
EOF
chmod +x "$SHIM/git"
t_run -- env PATH="$SHIM:$PATH" GIT_CALL_LOG="$W/git.log" "$RD" wip "$R/untracked" "$W/log.patch"
t_rc "T-C5 wip with the logging git" 0
subcommands="$(awk '{ for (position = 1; position <= NF; position++) if ($position == "--no-optional-locks") { print $(position + 1); next } }' "$W/git.log" | sort -u | tr '\n' ' ')"
t_eq "T-C5 wip only uses read-only git subcommands, all through git-ro" "diff ls-files rev-parse " "$subcommands"
t_eq "T-C5 every logged call carries git-ro's hardening" "0" "$(grep -vc -- '-c core.pager=cat --no-pager --no-optional-locks' "$W/git.log")"

# T-P1: unpushed branch, no upstream, no remote
"$FX/build-repo.sh" no-upstream "$R/np"
t_run -- "$RD" branch "$R/np" feat/x auto "$W/np.patch"
t_rc "T-P1 no upstream: base-ref auto resolves (main)" 0
merge_base="$(git -C "$R/np" rev-parse main)"
branch_head="$(git -C "$R/np" rev-parse feat/x)"
t_eq "T-P1 prints base (merge-base) and head" "base=$merge_base head=$branch_head" "$T_OUT"
t_contains "T-P1 branch diff holds the unpushed commit" "$(cat "$W/np.patch" 2>/dev/null)" "+export const z = 3;"
t_not_contains "T-P1 branch diff holds only the branch changes" "$(cat "$W/np.patch" 2>/dev/null)" "a.txt"

t_run -- "$RD" branch "$R/np" feat/x main "$W/np2.patch"
t_eq "T-P1 explicit base-ref gives the same diff" "$(cat "$W/np.patch")" "$(cat "$W/np2.patch" 2>/dev/null)"

"$FX/build-repo.sh" remote-head "$R/rh"
t_run -- "$RD" branch "$R/rh" feat/x auto "$W/rh.patch"
t_rc "T-P1 auto prefers origin/HEAD when a remote exists" 0
t_contains "T-P1 remote-head diff" "$(cat "$W/rh.patch" 2>/dev/null)" "+export const z = 3;"

t_run -- "$RD" branch "$R/np" nope auto "$W/nope.patch"
t_rc "T-P1 unknown branch → exit 4" 4
t_contains "T-P1 cause names the branch" "$T_ERR" "nope"
t_run -- "$RD" branch "$R/np" feat/x no-such-base "$W/nope.patch"
t_rc "T-P1 unknown base-ref → exit 4" 4
t_run -- "$RD" branch "$WS/not-a-dir" feat/x auto "$W/nope.patch"
t_rc "T-P1 repo dir that does not exist → exit 2" 2

t_run -- "$RD" number "$W/np.patch" "$W/np.num" --slug acme-web-branch-feat-x --base "$merge_base" --head "$branch_head"
t_contains "T-P1 branch patch numbers with the SHAs in the header" "$(head -1 "$W/np.num")" "base ${merge_base:0:7} · head ${branch_head:0:7}"

# ---------------------------------------------------------------------------------------------
# pr: compare at the SHAs; large-diff fallback ladder
GHS="$W/ghscripts"
mkdir -p "$GHS"
BASE="$merge_base"
HEAD="$branch_head"
BIG='{"message":"Sorry, the diff exceeded the maximum number of lines (20000)","errors":[{"resource":"Commit","field":"diff","code":"too_large"}]}'

# direct success: the diff media type is requested at the SHAs
cat >"$GHS/ok.script" <<EOF
match: api repos/acme/api/compare/$BASE\.\.\.$HEAD -H Accept: application/vnd.github.diff
status: 200
body: @$FX/golden.patch
EOF
diff_gh_init "$GHS/ok.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/pr-ok.patch"
t_rc "T-PR1 compare diff at the SHAs → exit 0" 0
t_eq "T-PR1 patch is the compare body" "$(cat "$FX/golden.patch")" "$(cat "$W/pr-ok.patch" 2>/dev/null)"
t_contains "T-PR1 one call, diff media type, base...head" "$(t_gh_calls)" "api repos/acme/api/compare/$BASE...$HEAD -H Accept: application/vnd.github.diff"
t_contains "T-PR1 gh-ro ran gh with the token of the mapped account" "$(t_gh_calls)" "tok=tok-$DIFF_ACCOUNT"
t_ok "T-PR1 no unavailable sidecar" test ! -e "$W/pr-ok.patch.unavailable"

# a stale sidecar from an earlier run is removed on success
printf 'stale\n' >"$W/pr-ok.patch.unavailable"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/pr-ok.patch"
t_ok "T-PR1 stale .unavailable removed" test ! -e "$W/pr-ok.patch.unavailable"

t_run -- "$RD" pr acme/api "zzz" "$HEAD" "$W/x.patch"
t_rc "T-PR2 bad SHA → exit 2" 2
t_run -- "$RD" pr acme/api "${BASE:0:7}" "$HEAD" "$W/x.patch"
t_rc "T-PR2 abbreviated SHA → exit 2" 2
t_run -- "$RD" pr acme "$BASE" "$HEAD" "$W/x.patch"
t_rc "T-PR2 bad repo → exit 2" 2
t_run -- "$RD" pr -acme/api "$BASE" "$HEAD" "$W/x.patch"
t_rc "T-PR2 repo with a leading dash → exit 2" 2
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/x.patch" --bogus
t_rc "T-PR2 unknown option → exit 2" 2
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/x.patch" --repo-dir
t_rc "T-PR2 --repo-dir without a value → exit 2" 2

# other gh failure → exit 4 with cause (no ladder)
cat >"$GHS/404.script" <<'EOF'
match: compare/
status: 404
body: {"message":"Not Found"}
EOF
diff_gh_init "$GHS/404.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/x.patch"
t_rc "T-PR3 404 → exit 4" 4
t_contains "T-PR3 cause keeps the gh message" "$T_ERR" "Not Found"
t_eq "T-PR3 no fallback attempted (one api call)" "1" "$(diff_api_calls | wc -l | tr -d ' ')"

# a repo with no mapped account → gh-ro exit 4 → diff unavailable
t_run -- "$RD" pr acme/unmapped "$BASE" "$HEAD" "$W/x.patch"
t_rc "T-PR4 repo without a mapped account → exit 4" 4

# T-F1: 406 too large + SHAs present locally → local clone diff
cat >"$GHS/f1.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: $BIG
EOF
diff_gh_init "$GHS/f1.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f1.patch" --repo-dir "$R/np"
t_rc "T-F1 406 + local clone with both SHAs → exit 0" 0
t_eq "T-F1 patch equals git diff base...head of the clone" "$(git -C "$R/np" diff "$BASE...$HEAD")" "$(cat "$W/f1.patch" 2>/dev/null)"
t_not_contains "T-F1 no paged compare call was needed" "$(t_gh_calls)" "per_page"
t_ok "T-F1 no unavailable sidecar" test ! -e "$W/f1.patch.unavailable"

# T-F2: no local clone → paged compare JSON; files without a patch → .unavailable
cat >"$GHS/f2.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: $BIG

match: per_page=100&page=1
status: 200
body: @$FX/compare-small.json
EOF
diff_gh_init "$GHS/f2.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f2.patch"
t_rc "T-F2 no clone → paged reassembly, exit 0" 0
p="$(cat "$W/f2.patch" 2>/dev/null)"
t_contains "T-F2 modified file patch reassembled" "$p" "--- a/src/orders.ts"
t_contains "T-F2 hunk kept verbatim" "$p" "@@ -40,5 +40,7 @@ createOrder"
t_contains "T-F2 added file uses /dev/null" "$p" "--- /dev/null"
t_contains "T-F2 renamed file header" "$p" "rename from src/a.ts"
t_contains "T-F2 binary file marker" "$p" "Binary files a/assets/logo.png and b/assets/logo.png differ"
t_eq "T-F2 files without a patch are listed one per line in <out>.unavailable" "src/big.ts" "$(cat "$W/f2.patch.unavailable" 2>/dev/null)"
t_contains "T-F2 paged call uses per_page=100" "$(t_gh_calls)" "per_page=100&page=1"
t_run -- "$RD" number "$W/f2.patch" "$W/f2.num" --slug acme-api-298
n="$(cat "$W/f2.num" 2>/dev/null)"
t_contains "T-F2 numbered diff marks the unavailable file" "$n" "=== src/big.ts  (modified, patch unavailable)"
t_contains "T-F2 numbered diff of reassembled hunks" "$n" "    41        |- const b = 2;"
t_contains "T-F2 numbered diff renamed" "$n" "=== src/a.ts → src/b.ts  (renamed)"
t_contains "T-F2 numbered diff added" "$n" "=== src/new.ts  (added)"
t_contains "T-F2 numbered diff binary" "$n" "=== assets/logo.png  (binary — no lines)"

# same, with --repo-dir whose clone lacks the SHAs → still paged
"$FX/build-repo.sh" base "$R/other"
diff_gh_init "$GHS/f2.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f2b.patch" --repo-dir "$R/other"
t_rc "T-F2 clone without the SHAs → paged fallback" 0
t_eq "T-F2 same reassembled patch" "$p" "$(cat "$W/f2b.patch" 2>/dev/null)"

# paging: page 1 full (100 files) → page 2 requested
jq -n '{files: [range(0;100) | {filename: ("f\(.).ts"), status: "added", additions: 1, deletions: 0, changes: 1, patch: "@@ -0,0 +1 @@\n+x"}]}' >"$W/page1.json"
jq -n '{files: [{filename: "last.ts", status: "added", additions: 1, deletions: 0, changes: 1, patch: "@@ -0,0 +1 @@\n+y"}]}' >"$W/page2.json"
cat >"$GHS/f2p.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: $BIG

match: per_page=100&page=1
status: 200
body: @$W/page1.json

match: per_page=100&page=2
status: 200
body: @$W/page2.json
EOF
diff_gh_init "$GHS/f2p.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f2p.patch"
t_rc "T-F2 paging: 101 files across two pages → exit 0" 0
t_eq "T-F2 paging: every file present" "101" "$(grep -c '^diff --git ' "$W/f2p.patch")"
t_contains "T-F2 paging: page 2 fetched" "$(t_gh_calls)" "page=2"
t_not_contains "T-F2 paging: no page 3" "$(t_gh_calls)" "page=3"

# T-F3: both fail → exit 4 with the cause
cat >"$GHS/f3.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: $BIG

match: per_page=100
status: 502
body: {"message":"Server Error"}
EOF
diff_gh_init "$GHS/f3.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f3.patch"
t_rc "T-F3 ladder exhausted → exit 4" 4
t_contains "T-F3 cause: compare diff too large" "$T_ERR" "too large"
t_contains "T-F3 cause: no local clone" "$T_ERR" "no local clone"
t_contains "T-F3 cause: paged compare failure" "$T_ERR" "paged compare: page 1 failed"
t_ok "T-F3 no patch written" test ! -e "$W/f3.patch"

diff_gh_init "$GHS/f3.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f3.patch" --repo-dir "$R/other"
t_rc "T-F3 clone lacking the SHAs + paged failure → exit 4" 4
t_contains "T-F3 cause: clone lacks the SHAs" "$T_ERR" "does not have both SHAs"

# 422 "too large" counts as a size rejection too
cat >"$GHS/f422.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 422
body: {"message":"Diff is too large"}
EOF
diff_gh_init "$GHS/f422.script"
t_run -- "$RD" pr acme/api "$BASE" "$HEAD" "$W/f422.patch" --repo-dir "$R/np"
t_rc "T-F1 422 'too large' also falls back to the clone" 0

# ---------------------------------------------------------------------------------------------
# T-X: no test hooks in production code
hooks="$(grep -lE 'RW_GH_RO|RW_GIT_RO|RW_SLEEP' "$T_HARNESS/bin/review-diff.sh" "$T_HARNESS/bin/review-anchor.sh" "$T_HARNESS/bin/lib/rw-diff.sh")"
t_eq "T-X1 no RW_GH_RO / RW_GIT_RO / RW_SLEEP in the diff and anchor code" "" "$hooks"
diff_gh_init "$GHS/ok.script"
t_run -- env RW_GH_RO=/nonexistent/gh-ro RW_GIT_RO=/nonexistent/git-ro "$RD" pr acme/api "$BASE" "$HEAD" "$W/x1.patch"
t_rc "T-X2 the old reader overrides are ignored (the sibling gh-ro runs)" 0
t_contains "T-X2 the stub gh saw the call through gh-ro" "$(t_gh_calls)" "api repos/acme/api/compare/$BASE...$HEAD"

t_done

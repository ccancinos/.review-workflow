#!/bin/bash
# tests/test-git-ro.sh — bin/git-ro, the read-only git wrapper.
# Covers T-G1b, T-G2, T-G3b, T-G4, T-G5, T-P2, the refused options, --no-index rules and --help.
# Runs the real git-ro inside a copied harness on a system-only PATH (/usr/bin/git).
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-git-ro

GITRO=".review-workflow/bin/git-ro"
[ -f "$T_HARNESS/bin/git-ro" ] || { t_fail "T-GIT-0 bin/git-ro exists"; t_done; }

ws="$(t_workspace --copy)"
cd "$ws" || exit 2
G="git -c user.email=t@example.test -c user.name=Tester"

mkdir repo other
git -C repo init -q
printf 'one\n' >repo/a.txt
printf 'bin\n' >repo/x.bin
git -C repo add a.txt x.bin
$G -C repo commit -q -m "first"
git -C repo remote add origin https://github.com/acme/api.git
git -C repo branch -M main
printf 'two\n' >>repo/a.txt
git -C repo add a.txt
$G -C repo commit -q -m "second"
printf 'untracked\n' >repo/new.txt
printf 'outside\n' >other/secret.txt

# hostile repo config: an external diff and a textconv driver that would drop marker files
MARK="$(t_tmp)"
git -C repo config diff.external "touch $MARK/external; true"
printf '*.bin diff=evil\n' >repo/.gitattributes
git -C repo config diff.evil.textconv "touch $MARK/textconv; cat"
printf 'binchanged\n' >repo/x.bin

# ---- --help (shared usage helper: the leading comment block) ----------------------------------------
t_run -- "$GITRO" --help
t_rc "T-GIT-H1 --help exits 0" 0
t_contains "T-GIT-H1 --help prints the header block" "$T_OUT" "subcommands"
t_not_contains "T-GIT-H1 --help is not the shebang line" "$T_OUT" "#!/bin/bash"
t_eq "T-GIT-H1 --help writes nothing to stderr" "" "$T_ERR"
t_run -- "$GITRO" -h
t_rc "T-GIT-H2 -h exits 0" 0
t_contains "T-GIT-H2 -h prints the header block" "$T_OUT" "subcommands"
t_run -- "$GITRO"
t_contains "T-GIT-H3 no arguments prints the usage on stderr" "$T_ERR" "subcommands"
t_eq "T-GIT-H3 usage keeps stdout empty" "" "$T_OUT"

# ---- allowed subcommands run ------------------------------------------------------------------
t_run -- "$GITRO" repo status --porcelain
t_rc "T-GIT-1 status runs" 0
t_contains "T-GIT-1 status output" "$T_OUT" "?? new.txt"
t_run -- "$GITRO" repo log --oneline
t_rc "T-GIT-1 log runs" 0
t_contains "T-GIT-1 log output" "$T_OUT" "second"
t_run -- "$GITRO" repo show HEAD --stat
t_rc "T-GIT-1 show runs" 0
t_run -- "$GITRO" repo rev-parse --abbrev-ref HEAD
t_eq "T-GIT-1 rev-parse" "main" "$T_OUT"
t_run -- "$GITRO" repo merge-base HEAD HEAD~1
t_rc "T-GIT-1 merge-base runs" 0
t_run -- "$GITRO" repo for-each-ref --format=%\(refname\)
t_contains "T-GIT-1 for-each-ref" "$T_OUT" "refs/heads/main"
t_run -- "$GITRO" repo ls-files
t_contains "T-GIT-1 ls-files" "$T_OUT" "a.txt"
t_run -- "$GITRO" repo cat-file -p HEAD:a.txt
t_eq "T-GIT-1 cat-file" "one
two" "$T_OUT"
t_run -- "$GITRO" repo remote get-url origin
t_eq "T-GIT-1 remote get-url" "https://github.com/acme/api.git" "$T_OUT"

# ---- T-G4: diff never runs external drivers -------------------------------------------------------
t_run -- "$GITRO" repo diff
t_rc "T-G4 diff runs" 0
t_contains "T-G4 diff output has the change" "$T_OUT" "+binchanged"
t_run -- "$GITRO" repo diff HEAD~1 HEAD
t_contains "T-G4 diff of two commits" "$T_OUT" "+two"
t_run -- "$GITRO" repo log -p -1
t_run -- "$GITRO" repo show HEAD
t_ok "T-G4 external diff driver was never started" test ! -e "$MARK/external"
t_ok "T-G4 textconv driver was never started" test ! -e "$MARK/textconv"
t_run -- "$GITRO" repo diff --output=/tmp/rw-git-ro-x
t_rc "T-G4 diff --output=… refused" 2
t_ok "T-G4 …and no file written" test ! -e /tmp/rw-git-ro-x
t_run -- "$GITRO" repo diff --output /tmp/rw-git-ro-x
t_rc "T-G4 diff --output <file> refused" 2
t_run -- "$GITRO" repo diff --out=/tmp/rw-git-ro-y
t_rc "T-G4 abbreviated --out= refused" 2
t_ok "T-G4 …and no file written (abbrev)" test ! -e /tmp/rw-git-ro-y

# ---- refused options ----------------------------------------------------------------------------
for o in "--ext-diff" "--textconv" "--exec-path=/x" "--exec=x" "--upload-pack=x" "-O/tmp/o" "-O" \
  "--open-files-in-pager" "--config-env=core.pager=X" "--ext" "--textc" "-c" "--config-env" "--receive-pack=x" \
  "--upload-pack" "--output-indicator-new=x" "--open-files" "--exec-path"; do
  t_run -- "$GITRO" repo diff "$o"
  t_rc "T-GIT-2 refused option: $o" 2
done
t_run -- "$GITRO" repo cat-file --textconv HEAD:a.txt
t_rc "T-GIT-2 cat-file --textconv refused" 2
t_run -- "$GITRO" repo cat-file --filters HEAD:a.txt
t_rc "T-GIT-2 cat-file --filters refused" 2
t_run -- "$GITRO" repo diff --no-ext-diff --no-textconv --text
t_rc "T-GIT-2 harmless --no-ext-diff/--no-textconv/--text accepted" 0
t_run -- "$GITRO" repo cat-file -p HEAD:a.txt --filters
t_rc "T-GIT-2 cat-file --filters refused after other arguments" 2
t_run -- "$GITRO" repo log --oneline -- --output=/tmp/rw-git-ro-z
t_rc "T-GIT-2 after -- a path that looks like an option is only a path" 0
t_ok "T-GIT-2 …and no file written" test ! -e /tmp/rw-git-ro-z

# ---- T-G3b / T-P2 / T-G1b: subcommands -------------------------------------------------------------
t_run -- "$GITRO" repo -c "core.pager=sh -c 'touch $MARK/pager'" log
t_rc "T-G3b -c core.pager=… before the subcommand → 2" 2
t_ok "T-G3b …nothing ran" test ! -e "$MARK/pager"
t_run -- "$GITRO" repo -C /tmp log
t_rc "T-G3b -C before the subcommand → 2" 2
t_run -- "$GITRO" repo --git-dir=/x log
t_rc "T-G3b --git-dir before the subcommand → 2" 2
t_run -- "$GITRO" repo push
t_rc "T-P2 push → 2" 2
t_run -- "$GITRO" ../x push
t_rc "T-G1b git-ro ../x push → 2" 2
for s in "push origin main" "fetch" "pull" "checkout main" "commit -m x" "add ." "reset --hard" "branch -D main" "config user.name x" \
  "remote add x y" "remote -v" "remote" "remote remove origin" "clean -fdx" "stash" "tag x" "rebase main" "merge x" "gc" "apply x" "am x" "grep x" "archive HEAD" "worktree list"; do
  # shellcheck disable=SC2086
  t_run -- "$GITRO" repo $s
  t_rc "T-GIT-3 not on the allowlist: $s" 2
done
t_run -- "$GITRO" repo
t_rc "T-GIT-3 missing subcommand → usage (2)" 2
t_run -- "$GITRO"
t_rc "T-GIT-3 no args → usage (2)" 2
t_ok "T-GIT-3 nothing was modified" test "$(git -C repo log --oneline | wc -l | tr -d ' ')" = 2

# ---- T-G2: relative vs absolute --------------------------------------------------------------------
t_run -- "$GITRO" repo rev-parse --show-toplevel
rel_out="$T_OUT"
t_run -- "$GITRO" "$ws/repo" rev-parse --show-toplevel
t_eq "T-G2 absolute and relative repo dir give identical results" "$rel_out" "$T_OUT"
t_run -- "$GITRO" ./repo log --oneline
rel_log="$T_OUT"
t_run -- "$GITRO" "$ws/repo/." log --oneline
t_eq "T-G2 log identical through ./ and absolute+dot" "$rel_log" "$T_OUT"
t_run -- /bin/bash -c 'cd repo && ../.review-workflow/bin/git-ro . rev-parse --show-toplevel'
t_eq "T-G2 works from inside the repo (ROOT found by walking up)" "$rel_out" "$T_OUT"
t_run -- "$GITRO" . status --porcelain
t_rc "T-G2 ROOT itself is allowed (git's own code 128: ROOT here is not a repo)" 128

# ---- T-G5: outside ROOT ---------------------------------------------------------------------------
t_run -- "$GITRO" /outside/root log
t_rc "T-G5 /outside/root → 2" 2
t_run -- "$GITRO" "$(dirname "$ws")" log
t_rc "T-G5 existing dir outside ROOT → 2" 2
t_run -- "$GITRO" .. log
t_rc "T-G5 parent of ROOT → 2" 2
t_run -- "$GITRO" repo/../.. log
t_rc "T-G5 .. escape → 2" 2
t_run -- "$GITRO" /tmp status
t_rc "T-G5 /tmp → 2" 2
ln -s "$(dirname "$ws")" repo/escape
t_run -- "$GITRO" repo/escape status
t_rc "T-G5 symlink pointing outside ROOT → 2" 2

# ---- diff --no-index ----------------------------------------------------------------------------------
t_run -- "$GITRO" repo diff --no-index /dev/null new.txt
t_contains "T-GIT-4 --no-index /dev/null <file in repo> works" "$T_OUT" "+untracked"
t_run -- "$GITRO" repo diff --no-index -- /dev/null new.txt
t_contains "T-GIT-4 --no-index with -- works" "$T_OUT" "+untracked"
t_run -- "$GITRO" repo diff --no-index /dev/null "$ws/repo/new.txt"
t_contains "T-GIT-4 --no-index absolute path inside the repo works" "$T_OUT" "+untracked"
t_run -- "$GITRO" repo diff --no-index /dev/null /etc/hosts
t_rc "T-GIT-4 --no-index /dev/null + path outside the repo → 2" 2
t_run -- "$GITRO" repo diff --no-index /dev/null ../other/secret.txt
t_rc "T-GIT-4 --no-index with .. → 2" 2
t_run -- "$GITRO" repo diff --no-index a.txt new.txt
t_rc "T-GIT-4 --no-index without /dev/null → 2" 2
t_run -- "$GITRO" repo diff --no-index /dev/null
t_rc "T-GIT-4 --no-index with one path → 2" 2
ln -s ../other repo/esc2
t_run -- "$GITRO" repo diff --no-index /dev/null esc2/secret.txt
t_rc "T-GIT-4 --no-index through a symlink leaving the repo → 2" 2
t_run -- "$GITRO" repo log --no-index
t_rc "T-GIT-4 --no-index outside diff → 2" 2
t_run -- "$GITRO" repo diff --no-ind /dev/null /etc/hosts
t_rc "T-GIT-4 abbreviated --no-ind outside the repo → 2" 2
t_run -- "$GITRO" repo diff --no-i a.txt new.txt
t_rc "T-GIT-4 abbreviated --no-i without /dev/null → 2" 2
t_run -- "$GITRO" repo diff --no-index new.txt /dev/null
t_contains "T-GIT-4 --no-index with /dev/null second works" "$T_OUT" "-untracked"
t_run -- "$GITRO" repo diff --no-index /dev/null new.txt a.txt
t_rc "T-GIT-4 --no-index with three paths → 2" 2

t_done

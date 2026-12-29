#!/bin/bash
# build-repo.sh KIND DIR — create a temp git repo for the review-diff tests (placeholders only).
#   base         one commit on main: a.txt, src/x.ts, .gitignore (ignores *.log)
#   staged-only  base + a staged change to a.txt (nothing unstaged, nothing untracked)
#   unstaged     base + an unstaged change to a.txt
#   untracked    base + untracked src/new.ts, empty empty.txt, binary blob.bin, ignored debug.log
#   empty        base, clean (nothing to review)
#   no-upstream  base + branch feat/x with one commit; no remote, no upstream
#   remote-head  like no-upstream but with origin/HEAD → origin/main (a bare clone as origin)
# Prints nothing. Deterministic author/dates are not needed (SHAs are read back by the tests).
set -e
kind="${1:?kind}"
dir="${2:?dir}"
G() { git -C "$dir" -c user.email=laura@example.invalid -c user.name=laura -c commit.gpgsign=false "$@"; }
mkdir -p "$dir"
git -C "$dir" init -q -b main
printf 'one\ntwo\nthree\n' >"$dir/a.txt"
mkdir -p "$dir/src"
printf 'export const x = 1;\n' >"$dir/src/x.ts"
printf '*.log\n' >"$dir/.gitignore"
G add -A
G commit -q -m "base"
case "$kind" in
  base | empty) ;;
  staged-only)
    printf 'one\nTWO\nthree\n' >"$dir/a.txt"
    G add a.txt
    ;;
  unstaged)
    printf 'one\ntwo\nthree\nfour\n' >"$dir/a.txt"
    ;;
  untracked)
    printf 'export const y = 2;\n' >"$dir/src/new.ts"
    : >"$dir/empty.txt"
    printf '\000\001\002binary' >"$dir/blob.bin"
    printf 'noise\n' >"$dir/debug.log"
    ;;
  no-upstream)
    G checkout -q -b feat/x
    printf 'export const z = 3;\n' >"$dir/src/z.ts"
    G add -A
    G commit -q -m "feat: z"
    ;;
  remote-head)
    origin="$dir.origin.git"
    git clone -q --bare "$dir" "$origin"
    G remote add origin "$origin"
    G fetch -q origin
    G remote set-head origin main
    G checkout -q -b feat/x
    printf 'export const z = 3;\n' >"$dir/src/z.ts"
    G add -A
    G commit -q -m "feat: z"
    ;;
  *) echo "build-repo.sh: unknown kind $kind" >&2; exit 2 ;;
esac

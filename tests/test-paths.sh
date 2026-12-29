#!/bin/bash
# tests/test-paths.sh — bin/review-paths.sh (root, data, init-run, slug, finals, history-prev, clean-scratch).
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-paths

RP=".review-workflow/bin/review-paths.sh"
[ -f "$T_HARNESS/bin/review-paths.sh" ] || { t_fail "T-PTH-0 bin/review-paths.sh exists"; t_done; }

# ---- root / data ------------------------------------------------------------------------------
ws="$(t_workspace)"
mkdir -p "$ws/acme/api/src"
cd "$ws/acme/api/src" || exit 1
t_run -- "$ws/$RP" root
t_eq "T-PTH-1 root finds the ancestor holding .review-workflow/" "$ws" "$T_OUT"
t_run -- "$ws/$RP" data
t_eq "T-PTH-1 data = <ROOT>/.reviews" "$ws/.reviews" "$T_OUT"
t_run -- "$ws/$RP" bogus
t_rc "T-PTH-1 unknown subcommand → 2" 2
t_run -- "$ws/$RP"
t_rc "T-PTH-1 no subcommand → 2" 2

# ---- init-run (non-git umbrella root) ---------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
export RW_NOW="2026-12-08T10:30"
t_run -- $RP init-run PROJ-142
t_rc "T-PTH-2 init-run exits 0" 0
t_eq "T-PTH-2 init-run prints the run path" "$ws/.reviews/reviews/PROJ-142/2026-12-08T1030" "$T_OUT"
t_ok "T-PTH-2 reviewers/ created" test -d "$ws/.reviews/reviews/PROJ-142/2026-12-08T1030/reviewers"
t_run -- $RP init-run PROJ-142
t_eq "T-PTH-3 same-minute collision gets suffix -2" "$ws/.reviews/reviews/PROJ-142/2026-12-08T1030-2" "$T_OUT"
t_run -- $RP init-run PROJ-142
t_eq "T-PTH-3 third run gets suffix -3" "$ws/.reviews/reviews/PROJ-142/2026-12-08T1030-3" "$T_OUT"
t_ok "T-PTH-3 the first run is untouched" test -d "$ws/.reviews/reviews/PROJ-142/2026-12-08T1030/reviewers"
RW_NOW="2026-12-08T10:31" t_run -- $RP init-run PROJ-142
t_eq "T-PTH-3 next minute → plain id" "$ws/.reviews/reviews/PROJ-142/2026-12-08T1031" "$T_OUT"
t_run -- $RP init-run "acme/api #298"
t_eq "T-PTH-2 unsafe set name is made one path segment" "$ws/.reviews/reviews/acme-api-298/2026-12-08T1030" "$T_OUT"
t_run -- $RP init-run ""
t_rc "T-PTH-2 empty set → 2" 2
t_run -- $RP init-run
t_rc "T-PTH-2 missing set → 2" 2
t_ok "T-PTH-4 non-git umbrella root: no .git created" test ! -e "$ws/.git"
t_ok "T-PTH-4 non-git umbrella root: .gitignore not created" test ! -e "$ws/.gitignore"

# ---- init-run (git toplevel ROOT) -------------------------------------------------------------
ws="$(t_workspace --git)"
cd "$ws" || exit 1
printf 'node_modules/\n' >"$ws/.gitignore"
sum_before="$(shasum "$ws/.gitignore" | awk '{print $1}')"
t_run -- $RP init-run PROJ-142
t_rc "T-PTH-5 init-run in a git ROOT exits 0" 0
excl="$ws/.git/info/exclude"
t_ok "T-PTH-5 exclude file exists" test -f "$excl"
t_eq "T-PTH-5 /.reviews/ listed once" "1" "$(grep -Fxc '/.reviews/' "$excl")"
t_eq "T-PTH-5 /.review-workflow/ listed once (nested harness)" "1" "$(grep -Fxc '/.review-workflow/' "$excl")"
t_run -- $RP init-run PROJ-142
t_eq "T-PTH-5 second init-run does not duplicate exclude lines" "1" "$(grep -Fxc '/.reviews/' "$excl")"
t_eq "T-PTH-5 .gitignore untouched" "$sum_before" "$(shasum "$ws/.gitignore" | awk '{print $1}')"
t_eq "T-PTH-5 .gitignore content untouched" "node_modules/" "$(cat "$ws/.gitignore")"
st="$(git -C "$ws" status --porcelain --untracked-files=all 2>/dev/null | grep -F '.reviews' || true)"
t_eq "T-PTH-5 git status does not list .reviews" "" "$st"

# exclude file without a trailing newline is repaired, not glued
ws="$(t_workspace --git)"
cd "$ws" || exit 1
mkdir -p "$ws/.git/info"
printf 'foo' >"$ws/.git/info/exclude"
t_run -- $RP init-run s1
t_eq "T-PTH-5 exclude without trailing newline keeps its entry" "1" "$(grep -Fxc 'foo' "$ws/.git/info/exclude")"
t_eq "T-PTH-5 …and gets /.reviews/ on its own line" "1" "$(grep -Fxc '/.reviews/' "$ws/.git/info/exclude")"

# ROOT is not the git toplevel (workspace inside a bigger repo): nothing is written there
outer="$(t_tmp)"
git -C "$outer" init -q
mkdir -p "$outer/inner"
mkdir -p "$outer/inner/.review-workflow"
ln -s "$T_HARNESS/bin" "$outer/inner/.review-workflow/bin"
cd "$outer/inner" || exit 1
t_run -- "$outer/inner/.review-workflow/bin/review-paths.sh" init-run s2
t_rc "T-PTH-6 nested ROOT still creates the run" 0
t_eq "T-PTH-6 exclude of the outer repo untouched (ROOT is not its toplevel)" "0" "$(grep -Fc '/.reviews/' "$outer/.git/info/exclude" 2>/dev/null || true)"

# ---- slug -------------------------------------------------------------------------------------
cd "$ws" || exit 1
t_run -- $RP slug acme/api pr 298
t_eq "T-PTH-7 slug pr" "acme-api-298" "$T_OUT"
t_run -- $RP slug acme/web branch feat/x
t_eq "T-PTH-7 slug branch" "acme-web-branch-feat-x" "$T_OUT"
t_run -- $RP slug acme/web wip main
t_eq "T-PTH-7 slug wip" "acme-web-wip-main" "$T_OUT"
t_run -- $RP slug acme/api pr abc
t_rc "T-PTH-7 non-numeric PR → 2" 2
t_run -- $RP slug acme/api tag v1
t_rc "T-PTH-7 unknown kind → 2" 2
t_run -- $RP slug acme/api pr
t_rc "T-PTH-7 missing value → 2" 2

# ---- finals / history-prev --------------------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
R="$ws/.reviews/reviews"
mkfinal() { # mkfinal SET RUN TARGETS…  (each target = a slug)
  local set="$1" run="$2" slug
  shift 2
  mkdir -p "$R/$set/$run"
  {
    printf '# Final review — %s · run %s\n- status: confirmed 2026-12-08T11:02\n' "$set" "$run"
    for slug in "$@"; do printf -- '- target: %s · pr acme/api#1 · head abc · role review · own no · publish enabled\n' "$slug"; done
    printf '## PR decisions\n'
  } >"$R/$set/$run/final-review.md"
}
mkfinal PROJ-142 2026-12-01T0900 acme-api-298
mkfinal PROJ-142 2026-12-08T1030 acme-api-298 acme-web-87
mkfinal PROJ-142 2026-12-08T1030-2 acme-web-87
mkfinal PROJ-142 2026-12-08T1030-10 acme-web-87
mkfinal acme-api-298 2026-12-05T1500 acme-api-298
mkfinal OTHER 2026-12-07T0800 acme-api-2981
mkdir -p "$R/PROJ-142/2026-12-09T0900"   # run without final-review.md

t_run -- $RP finals acme-api-298
exp="$R/PROJ-142/2026-12-08T1030/final-review.md
$R/acme-api-298/2026-12-05T1500/final-review.md
$R/PROJ-142/2026-12-01T0900/final-review.md"
t_eq "T-PTH-8 finals: newest first across different sets, exact slug only" "$exp" "$T_OUT"
t_run -- $RP finals acme-web-87
exp="$R/PROJ-142/2026-12-08T1030-10/final-review.md
$R/PROJ-142/2026-12-08T1030-2/final-review.md
$R/PROJ-142/2026-12-08T1030/final-review.md"
t_eq "T-PTH-8 finals: suffixed runs order numerically (-10 after -2)" "$exp" "$T_OUT"
t_run -- $RP finals acme-api-777
t_rc "T-PTH-8 finals: no match → exit 0" 0
t_eq "T-PTH-8 finals: no match → empty output" "" "$T_OUT"
t_run -- $RP finals
t_rc "T-PTH-8 finals without slug → 2" 2
t_run -- $RP finals "../etc"
t_rc "T-PTH-8 finals rejects a non-slug → 2" 2

mkhist() { # mkhist SET RUN SLUG STATUSLINE
  mkdir -p "$R/$1/$2/reviewers/$3"
  {
    printf '# Review — acme/api#298\n\n'
    [ -z "$4" ] || printf -- '- Status: %s\n\n' "$4"
    printf '**Verdict: Approve**\n'
  } >"$R/$1/$2/reviewers/$3/history.md"
}
mkhist PROJ-142 2026-12-01T0900 acme-api-298 completed
mkhist PROJ-142 2026-12-05T0900 acme-api-298 ""
mkhist PROJ-142 2026-12-08T0900 acme-api-298 "skipped(no memory for acme/api)"
mkhist PROJ-142 2026-12-08T0901 acme-api-298 "failed(timeout)"
mkhist OTHER 2026-12-03T0900 acme-web-87 completed
t_run -- $RP history-prev acme-api-298
t_eq "T-PTH-9 history-prev: newest completed (skipped/failed stubs ignored; missing status = completed)" \
  "$R/PROJ-142/2026-12-05T0900/reviewers/acme-api-298/history.md" "$T_OUT"
t_run -- $RP history-prev acme-api-298 --exclude "$R/PROJ-142/2026-12-05T0900"
t_eq "T-PTH-9 history-prev --exclude skips the given run" \
  "$R/PROJ-142/2026-12-01T0900/reviewers/acme-api-298/history.md" "$T_OUT"
t_run -- $RP history-prev acme-web-87
t_eq "T-PTH-9 history-prev finds it in another set" "$R/OTHER/2026-12-03T0900/reviewers/acme-web-87/history.md" "$T_OUT"
t_run -- $RP history-prev acme-api-999
t_rc "T-PTH-9 history-prev: none → exit 0" 0
t_eq "T-PTH-9 history-prev: none → empty" "" "$T_OUT"
t_run -- $RP history-prev
t_rc "T-PTH-9 history-prev without slug → 2" 2

# ---- clean-scratch (D3) -----------------------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
export RW_NOW="2026-12-08T10:30"
run="$($RP init-run PROJ-142)"
mkdir -p "$run/.scratch/sub"
printf 'x\n' >"$run/.scratch/acme-api-298.patch"
printf 'x\n' >"$run/.scratch/acme-api-298.num.patch"
printf 'x\n' >"$run/.scratch/payload.json"
printf 'x\n' >"$run/.scratch/sub/a.txt"
printf 'phase: closed\n' >"$run/.scratch/gate.md"
printf 'keep\n' >"$run/final-review.md"
printf 'keep\n' >"$run/diff-acme-web-wip-main.patch"
t_run -- $RP clean-scratch "$run"
t_rc "T-PTH-11 clean-scratch exits 0" 0
t_ok "T-PTH-11 gate.md kept" test -f "$run/.scratch/gate.md"
t_ok "T-PTH-11 patches deleted" test ! -e "$run/.scratch/acme-api-298.patch" -a ! -e "$run/.scratch/acme-api-298.num.patch"
t_ok "T-PTH-11 payload and nested files deleted" test ! -e "$run/.scratch/payload.json" -a ! -e "$run/.scratch/sub"
t_ok "T-PTH-11 final-review.md and persisted wip diff untouched" test -f "$run/final-review.md" -a -f "$run/diff-acme-web-wip-main.patch"
t_run -- $RP clean-scratch "$run"
t_rc "T-PTH-11 clean-scratch is idempotent" 0
rm -rf "$run/.scratch"
t_run -- $RP clean-scratch "$run"
t_rc "T-PTH-11 no .scratch → exit 0" 0
t_run -- $RP clean-scratch "$ws"
t_rc "T-PTH-11 a folder that is not a run → exit 2" 2
t_run -- $RP clean-scratch "$ws/.reviews/reviews/PROJ-142"
t_rc "T-PTH-11 a set folder is not a run → exit 2" 2
t_run -- $RP clean-scratch "$ws/does-not-exist"
t_rc "T-PTH-11 missing folder → exit 2" 2
t_run -- $RP clean-scratch
t_rc "T-PTH-11 missing argument → 2" 2

# no data dir at all
ws="$(t_workspace)"
cd "$ws" || exit 1
t_run -- $RP finals acme-api-298
t_rc "T-PTH-10 finals with no .reviews → exit 0" 0
t_eq "T-PTH-10 finals with no .reviews → empty" "" "$T_OUT"

# ---- help and usage errors --------------------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
t_run -- $RP --help
t_rc "T-PTH-12 --help exits 0" 0
t_contains "T-PTH-12 --help prints the header on stdout" "$T_OUT" "review-paths.sh history-prev <slug>"
t_contains "T-PTH-12 --help lists clean-scratch" "$T_OUT" "review-paths.sh clean-scratch <run-dir>"
t_not_contains "T-PTH-12 --help does not print the shebang" "$T_OUT" "#!/bin/bash"
t_eq "T-PTH-12 --help prints nothing on stderr" "" "$T_ERR"
t_run -- $RP -h
t_rc "T-PTH-12 -h exits 0" 0
t_run -- $RP bogus
t_rc "T-PTH-12 an unknown subcommand → 2" 2
t_contains "T-PTH-12 a usage error prints the header on stderr" "$T_ERR" "review-paths.sh init-run <set>"
t_eq "T-PTH-12 a usage error prints nothing on stdout" "" "$T_OUT"
t_run -- $RP root extra
t_rc "T-PTH-12 root with an argument → 2" 2
t_run -- $RP data extra
t_rc "T-PTH-12 data with an argument → 2" 2

# ---- root / data without a harness ancestor ---------------------------------------------------
plain="$(t_tmp)"
cd "$plain" || exit 1
t_run -- "$T_HARNESS/bin/review-paths.sh" root
t_eq "T-PTH-13 root without .review-workflow or git → the current directory" "$plain" "$T_OUT"
t_run -- "$T_HARNESS/bin/review-paths.sh" data
t_eq "T-PTH-13 data without .review-workflow or git → <cwd>/.reviews" "$plain/.reviews" "$T_OUT"
git -C "$plain" init -q
mkdir -p "$plain/deep/er"
cd "$plain/deep/er" || exit 1
t_run -- "$T_HARNESS/bin/review-paths.sh" root
t_eq "T-PTH-13 root without .review-workflow inside a git repo → the git toplevel" "$plain" "$T_OUT"

# ---- init-run errors --------------------------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
t_run -- $RP init-run PROJ-142 extra
t_rc "T-PTH-14 init-run with two arguments → 2" 2
t_run -- $RP init-run "///"
t_rc "T-PTH-14 a set name made only of unsafe characters → 2" 2
t_contains "T-PTH-14 …and the error names it" "$T_ERR" "invalid set name"
t_run -- env RW_NOW="not-a-time" $RP init-run PROJ-142
t_rc "T-PTH-14 an unreadable clock value → 2" 2
t_contains "T-PTH-14 …and the error names the timestamp" "$T_ERR" "unexpected timestamp"
t_ok "T-PTH-14 nothing is created for a refused timestamp" test ! -d "$ws/.reviews/reviews/PROJ-142/not-a-time"
t_run -- env RW_NOW="2026-12-08T10:30" $RP init-run ".hidden/set.."
t_eq "T-PTH-14 leading and trailing dots and dashes are trimmed from the set name" "$ws/.reviews/reviews/hidden-set/2026-12-08T1030" "$T_OUT"

# ---- slug errors ------------------------------------------------------------------------------
t_run -- $RP slug acme/api pr 298 extra
t_rc "T-PTH-15 slug with a fifth argument → 2" 2
t_run -- $RP slug
t_rc "T-PTH-15 slug without arguments → 2" 2
t_run -- $RP slug acme pr 298
t_rc "T-PTH-15 a repo without an owner → 2" 2
t_run -- $RP slug "acme/api/extra" pr 298
t_rc "T-PTH-15 a repo with three segments → 2" 2
t_run -- $RP slug Acme/API pr 298
t_eq "T-PTH-15 slug lower-cases the repo" "acme-api-298" "$T_OUT"
t_run -- $RP slug acme/web branch "Feature/X_Y z"
t_eq "T-PTH-15 branch characters other than letters and digits become single dashes" "acme-web-branch-feature-x-y-z" "$T_OUT"
t_run -- $RP slug acme/web branch ""
t_rc "T-PTH-15 an empty branch → 2" 2

# ---- finals: more edges -----------------------------------------------------------------------
ws="$(t_workspace)"
cd "$ws" || exit 1
R="$ws/.reviews/reviews"
mkdir -p "$R/PROJ-142/2026-12-01T0900" "$R/PROJ-142/2026-12-02T0900" "$R/PROJ-142/2026-12-03T0900"
printf '# Final review\n- target: acme-api-298\n' >"$R/PROJ-142/2026-12-01T0900/final-review.md"
printf '# Final review\n```\n- target: acme-api-298 · pr acme/api#1\n```\n' >"$R/PROJ-142/2026-12-02T0900/final-review.md"
printf '# Final review\r\n- target: acme-api-298 · pr acme/api#1 · head abc\r\n' >"$R/PROJ-142/2026-12-03T0900/final-review.md"
t_run -- $RP finals acme-api-298
t_eq "T-PTH-16 finals: a bare target line and a CRLF target line match; a fenced one does not" "$R/PROJ-142/2026-12-03T0900/final-review.md
$R/PROJ-142/2026-12-01T0900/final-review.md" "$T_OUT"
t_run -- $RP finals acme-api-298 extra
t_rc "T-PTH-16 finals with two arguments → 2" 2
t_run -- $RP finals Acme-Api
t_rc "T-PTH-16 finals rejects an upper-case slug → 2" 2
t_run -- $RP finals "a--b"
t_rc "T-PTH-16 finals rejects a doubled dash → 2" 2

# ---- history-prev: more edges -----------------------------------------------------------------
mkdir -p "$R/PROJ-142/2026-12-01T0900/reviewers/acme-api-298" "$R/PROJ-142/2026-12-02T0900/reviewers/acme-api-298"
printf '# Review\n\n```\n- Status: failed(timeout)\n```\n\n- Status: completed\n' >"$R/PROJ-142/2026-12-01T0900/reviewers/acme-api-298/history.md"
printf '# Review\n\n- Status: failed(timeout)\n' >"$R/PROJ-142/2026-12-02T0900/reviewers/acme-api-298/history.md"
t_run -- $RP history-prev acme-api-298
t_eq "T-PTH-17 history-prev: a failed newest stub is skipped, the fenced Status line is ignored" "$R/PROJ-142/2026-12-01T0900/reviewers/acme-api-298/history.md" "$T_OUT"
t_run -- $RP history-prev acme-api-298 --exclude "$R/PROJ-142/2026-12-01T0900"
t_eq "T-PTH-17 history-prev: excluding the only completed run → empty" "" "$T_OUT"
t_rc "T-PTH-17 …exit 0" 0
t_run -- $RP history-prev acme-api-298 --exclude "$ws/no-such-dir"
t_eq "T-PTH-17 history-prev: an --exclude folder that does not exist excludes nothing" "$R/PROJ-142/2026-12-01T0900/reviewers/acme-api-298/history.md" "$T_OUT"
t_run -- $RP history-prev --exclude "$R/PROJ-142/2026-12-01T0900" acme-api-298
t_rc "T-PTH-17 history-prev: the option may come first → 0" 0
t_run -- $RP history-prev acme-api-298 --exclude
t_rc "T-PTH-17 history-prev: --exclude without a value → 2" 2
t_run -- $RP history-prev acme-api-298 --bogus
t_rc "T-PTH-17 history-prev: an unknown option → 2" 2
t_run -- $RP history-prev acme-api-298 other-slug
t_rc "T-PTH-17 history-prev: two slugs → 2" 2
t_run -- $RP history-prev "Acme_API"
t_rc "T-PTH-17 history-prev: an invalid slug → 2" 2
t_contains "T-PTH-17 …and the error names it" "$T_ERR" "invalid slug"

# ---- clean-scratch: more edges ----------------------------------------------------------------
export RW_NOW="2026-12-08T10:30"
run="$($RP init-run PROJ-142)"
t_run -- $RP clean-scratch "$run" extra
t_rc "T-PTH-18 clean-scratch with two arguments → 2" 2
other="$(t_tmp)"
mkdir -p "$other/.scratch"
printf 'x\n' >"$other/.scratch/keep.txt"
t_run -- $RP clean-scratch "$other"
t_rc "T-PTH-18 a folder outside the data dir → 2" 2
t_ok "T-PTH-18 …and its files are untouched" test -f "$other/.scratch/keep.txt"
mkdir -p "$other/real-scratch"
printf 'x\n' >"$other/real-scratch/keep.txt"
ln -s "$other/real-scratch" "$run/.scratch"
t_run -- $RP clean-scratch "$run"
t_rc "T-PTH-18 a symlinked .scratch → exit 0" 0
t_ok "T-PTH-18 …and the link target is left alone" test -f "$other/real-scratch/keep.txt"
rm -f "$run/.scratch"
mkdir -p "$run/.scratch/empty-a/empty-b"
t_run -- $RP clean-scratch "$run"
t_ok "T-PTH-18 empty folders are removed too" test ! -e "$run/.scratch/empty-a"
t_ok "T-PTH-18 the .scratch folder itself stays" test -d "$run/.scratch"
t_run -- $RP clean-scratch "$run/reviewers"
t_rc "T-PTH-18 a folder inside a run is not a run → 2" 2
t_contains "T-PTH-18 …and the error says so" "$T_ERR" "is not a run folder"
unset RW_NOW

t_done

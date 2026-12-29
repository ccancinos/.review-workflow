# tests/lib.sh — shared test kit for .review-workflow (sourced by tests/test-*.sh).
# Targets /bin/bash 3.2: no bash-4 features (associative arrays, array-reading builtins,
# case-folding expansions, variable-set tests).
# Does NOT enable `set -e`/`set -u`: assertions must be able to fail without aborting.
# Sourcing it replaces PATH with  tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin  and nothing else, so a test
# sees only the macOS tools plus the stubs (gh, sleep) whether it runs under tests/run-all.sh or by hand.
#
# Typical test file:
#   #!/bin/bash
#   HERE="$(cd "$(dirname "$0")" && pwd)"
#   . "$HERE/lib.sh"
#   t_init test-thing
#   ws="$(t_workspace)"
#   cd "$ws"                       # scripts locate ROOT from the cwd (walk up to .review-workflow/)
#   t_run -- .review-workflow/bin/review-paths.sh root
#   t_eq "T-X1 prints root" "$ws" "$T_OUT"
#   t_done
#
# API
#   t_init NAME                 start a test file; creates the per-file temp root
#   t_tmp                       print a fresh temp dir (physical path, auto-cleaned at exit)
#   t_workspace [--copy] [--git] print a temp ROOT whose .review-workflow is a symlink to the real
#                               harness (default) or a full copy without .git (--copy, includes
#                               tests/stubs); --git also runs `git init` in the ROOT
#   t_run -- CMD [ARGS…]        run CMD in a subshell; sets T_OUT (stdout), T_ERR (stderr), T_RC.
#                               stdin is /dev/null unless $T_IN names a file (additive)
#   t_eq DESC EXPECTED ACTUAL   string equality
#   t_rc DESC EXPECTED          compare T_RC with EXPECTED
#   t_contains DESC HAYSTACK NEEDLE      fixed-string containment
#   t_not_contains DESC HAYSTACK NEEDLE
#   t_done                      print summary, exit 1 if any failure (or no assertion ran)
#   t_pass DESC · t_fail DESC [DETAIL] · t_ok DESC CMD… (passes when CMD succeeds)
#   t_fake_gh_init [--accounts a,b] [--script FILE]   fresh stub gh: FAKE_GH_LOG, … exported
#   t_fake_gh_reset             clear the stub gh call log and state
#   t_gh_calls                  print the stub gh call log (empty if none)
#
# Stubs (tests/stubs, first on PATH): gh (grammar in its header) and sleep (appends the requested
# seconds to $STUB_SLEEP_LOG and returns at once).
# Test descriptions SHOULD start with their test id (e.g. "T-R1 …").
# Results: one `  ok    DESC` / `  FAIL  DESC (…)` line per assertion and a final
#   `== NAME: P passed, F failed`   (tests/run-all.sh parses that line)

# Harness root (this file lives in <harness>/tests/).
T_HARNESS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T_TESTS="$T_HARNESS/tests"
PATH="$T_TESTS/stubs:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH
T_PASS=0
T_FAIL=0
T_NAME="test"
T_TMPROOT=""
T_OUT=""
T_ERR=""
T_RC=0

t_init() {
  T_NAME="${1:-test}"
  T_PASS=0
  T_FAIL=0
  # One private temp root per test file; every t_tmp lives below it so that dirs created inside
  # $(t_tmp) subshells are still cleaned by the parent's EXIT trap.
  T_TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/rw-test.XXXXXX")" || { echo "t_init: mktemp failed" >&2; exit 2; }
  T_TMPROOT="$(cd "$T_TMPROOT" && pwd -P)"
  trap '_t_cleanup' EXIT
  # Deterministic environment for every test.
  unset RW_NOW FAKE_GH_LOG FAKE_GH_STATE FAKE_GH_ACCOUNTS FAKE_GH_SCRIPT STUB_SLEEP_LOG GH_TOKEN
  printf '\n# %s\n' "$T_NAME"
}

_t_cleanup() {
  [ -n "$T_TMPROOT" ] && [ -d "$T_TMPROOT" ] && rm -rf "$T_TMPROOT"
}

t_tmp() {
  local d
  d="$(mktemp -d "$T_TMPROOT/d.XXXXXX")" || return 1
  (cd "$d" && pwd -P)
}

t_pass() {
  T_PASS=$((T_PASS + 1))
  printf '  ok    %s\n' "$1"
}

t_fail() {
  T_FAIL=$((T_FAIL + 1))
  if [ $# -ge 2 ] && [ -n "$2" ]; then
    printf '  FAIL  %s (%s)\n' "$1" "$2"
  else
    printf '  FAIL  %s\n' "$1"
  fi
}

t_ok() { # t_ok DESC CMD…
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then t_pass "$desc"; else t_fail "$desc" "command failed: $*"; fi
}

t_eq() { # t_eq DESC EXPECTED ACTUAL
  if [ "$2" = "$3" ]; then
    t_pass "$1"
  else
    t_fail "$1" "expected '$2', got '$3'"
  fi
}

t_rc() { # t_rc DESC EXPECTED
  if [ "$2" = "$T_RC" ]; then
    t_pass "$1"
  else
    t_fail "$1" "expected exit $2, got $T_RC; stderr: $T_ERR"
  fi
}

t_contains() { # t_contains DESC HAYSTACK NEEDLE
  case "$2" in
    *"$3"*) t_pass "$1" ;;
    *) t_fail "$1" "missing '$3' in: $2" ;;
  esac
}

t_not_contains() { # t_not_contains DESC HAYSTACK NEEDLE
  case "$2" in
    *"$3"*) t_fail "$1" "unexpected '$3' in: $2" ;;
    *) t_pass "$1" ;;
  esac
}

t_run() { # t_run -- CMD [ARGS…]  → T_OUT T_ERR T_RC
  [ "${1:-}" = "--" ] && shift
  local o e in
  o="$(mktemp "$T_TMPROOT/out.XXXXXX")"
  e="$(mktemp "$T_TMPROOT/err.XXXXXX")"
  in="${T_IN:-/dev/null}"
  T_RC=0
  ( "$@" ) >"$o" 2>"$e" <"$in" || T_RC=$?
  T_OUT="$(cat "$o")"
  T_ERR="$(cat "$e")"
  rm -f "$o" "$e"
  return 0
}

t_workspace() { # t_workspace [--copy] [--git]
  local copy=0 git=0 a ws
  for a in "$@"; do
    case "$a" in
      --copy) copy=1 ;;
      --git) git=1 ;;
      *) echo "t_workspace: unknown option $a" >&2; return 2 ;;
    esac
  done
  ws="$(t_tmp)" || return 1
  if [ "$copy" = 1 ]; then
    mkdir -p "$ws/.review-workflow"
    # Full copy without the repo's own .git (tar keeps modes and symlinks); tests/stubs comes along.
    (cd "$T_HARNESS" && tar -cf - --exclude=./.git .) | (cd "$ws/.review-workflow" && tar -xf -)
  else
    ln -s "$T_HARNESS" "$ws/.review-workflow"
  fi
  if [ "$git" = 1 ]; then
    git -C "$ws" init -q
  fi
  printf '%s\n' "$ws"
}

# ---- stub gh helpers -------------------------------------------------------------------------

t_fake_gh_init() { # t_fake_gh_init [--accounts a,b] [--script FILE]
  local accounts="" script="" d
  while [ $# -gt 0 ]; do
    case "$1" in
      --accounts) accounts="${2:-}"; shift 2 ;;
      --script) script="${2:-}"; shift 2 ;;
      *) echo "t_fake_gh_init: unknown option $1" >&2; return 2 ;;
    esac
  done
  d="$(t_tmp)" || return 1
  FAKE_GH_LOG="$d/gh.log"
  FAKE_GH_STATE="$d/gh.state"
  : >"$FAKE_GH_LOG"
  FAKE_GH_ACCOUNTS="$accounts"
  FAKE_GH_SCRIPT="$script"
  export FAKE_GH_LOG FAKE_GH_STATE FAKE_GH_ACCOUNTS FAKE_GH_SCRIPT
}

t_fake_gh_reset() {
  [ -n "${FAKE_GH_LOG:-}" ] || return 0
  : >"$FAKE_GH_LOG"
  rm -rf "${FAKE_GH_STATE:-$FAKE_GH_LOG.state}" "$FAKE_GH_LOG.bodies"
}

t_gh_calls() {
  [ -n "${FAKE_GH_LOG:-}" ] && [ -f "$FAKE_GH_LOG" ] && cat "$FAKE_GH_LOG"
  return 0
}

t_done() {
  printf '== %s: %d passed, %d failed\n' "$T_NAME" "$T_PASS" "$T_FAIL"
  if [ $((T_PASS + T_FAIL)) -eq 0 ]; then
    printf 'ERROR %s: no assertion ran\n' "$T_NAME" >&2
    exit 1
  fi
  [ "$T_FAIL" -eq 0 ]
  exit $?
}

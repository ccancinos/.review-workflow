#!/bin/bash
# review-diff.sh — reproducible diffs at the reviewed SHAs and their numbered view.
# Invoke as `.review-workflow/bin/review-diff.sh <subcommand> …`. GitHub reads go through the sibling
# gh-ro, local git reads through the sibling git-ro.
#
#   pr <owner/repo> <base-sha> <head-sha> <out.patch> [--repo-dir <dir>]
#       compare diff at the SHAs (40 hex each) via `gh-ro <repo> api repos/<repo>/compare/<base>...<head>`
#       (media type application/vnd.github.diff). Works without a clone. On a size rejection (HTTP 406, or
#       422/413 "too large/exceeded") the fallback ladder runs:
#         1. local clone (--repo-dir): `git-ro <dir> cat-file -e` both SHAs, then `git-ro <dir> diff base...head`;
#         2. paged compare JSON (per_page=100) reassembled into a unified diff; files GitHub returns
#            without a patch are listed, one path per line, in <out.patch>.unavailable;
#         3. both fail → exit 4 with the cause on stderr.
#       Any other gh failure (404, 5xx, no account) → exit 4 with the cause.
#   branch <repo-dir> <branch> <base-ref|auto> <out.patch>
#       merge-base(base, branch)..branch. `auto` = the remote default branch (origin/HEAD, origin/main,
#       origin/master, main, master — first that exists), so unpushed branches work. Prints one line
#       `base=<sha40> head=<sha40>` (base = the merge-base) on stdout.
#   wip <repo-dir> <out.patch>
#       staged + unstaged (git diff HEAD) + untracked files (`diff --no-index /dev/null <file>`, headers
#       normalized to a/ b/). Never modifies the index. Nothing to review → exit 3, no file written.
#       Prints `base=<HEAD sha> head=<HEAD sha>` on stdout (`-` when the repo has no commit).
#   number <in.patch> <out.num.patch> [--slug S --base SHA --head SHA] [--unavailable FILE]
#       numbered view (formats/numbered-diff.md). Omitted flags → `-`. `--unavailable` defaults to
#       <in.patch>.unavailable when that file exists.
#   -h, --help, help
#       print this text to stdout, exit 0.
#
# Exit: 0 ok · 2 usage or IO · 3 empty wip · 4 diff unavailable after all fallbacks.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$HERE/lib/rw-common.sh"
# shellcheck source=lib/rw-diff.sh
. "$HERE/lib/rw-diff.sh"
RW_PROG="review-diff.sh"

GH_RO="$HERE/gh-ro"
GIT_RO="$HERE/git-ro"
EMPTY_TREE="4b825dc642cb6eb9a060e54bf8d69288fbee4904"
EXIT_EMPTY=3
EXIT_UNAVAILABLE=4
PAGE_SIZE=100
MAX_PAGES=40
CAUSE_MAX_BYTES=2000
CAUSE_MAX_CHARS=300
SIZE_STATUS_PATTERN='HTTP 422|HTTP 413'
SIZE_TEXT_PATTERN='too.large|exceeded|too many'
SIZE_CODE_PATTERN='too_large|diff exceeded|diff is too large'
DEFAULT_BASE_REFS=(origin/HEAD origin/main origin/master main master)

WORK_DIR=""

cleanup() {
  [ -z "$WORK_DIR" ] || rm -rf "$WORK_DIR"
}

make_work_dir() {
  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rw-diff.XXXXXX")" || rw_die "cannot create a temp dir"
}

need_dir() { # need_dir DIR
  [ -d "$1" ] || rw_die "not a directory: $1"
}

# finish_output OUT SOURCE [UNAVAILABLE_SOURCE]: move the result into place and manage the sidecar
finish_output() {
  local output_file="$1" source_file="$2" unavailable_source="${3:-}"
  mkdir -p "$(dirname "$output_file")" || rw_die "cannot create the directory of $output_file"
  mv "$source_file" "$output_file" || rw_die "cannot write $output_file"
  rm -f "$output_file.unavailable"
  if [ -n "$unavailable_source" ] && [ -s "$unavailable_source" ]; then
    mv "$unavailable_source" "$output_file.unavailable" || rw_die "cannot write $output_file.unavailable"
  fi
}

one_line() { # stdin → one trimmed line of at most CAUSE_MAX_CHARS characters
  tr '\n\r' '  ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c"1-$CAUSE_MAX_CHARS"
}

failure_text() { # failure_text FILE… : the beginning of the files as one line
  cat "$@" 2>/dev/null | head -c "$CAUSE_MAX_BYTES" | one_line
}

# ---- number ---------------------------------------------------------------------------------------

cmd_number() {
  [ $# -ge 2 ] || rw_usage "$RW_EXIT_USAGE"
  local input_file="$1" output_file="$2" slug="-" base="-" head="-" unavailable_file=""
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --slug) rw_require_value "$1" "$#"; slug="$2"; shift 2 ;;
      --base) rw_require_value "$1" "$#"; base="$2"; shift 2 ;;
      --head) rw_require_value "$1" "$#"; head="$2"; shift 2 ;;
      --unavailable) rw_require_value "$1" "$#"; unavailable_file="$2"; shift 2 ;;
      *) rw_usage "$RW_EXIT_USAGE" ;;
    esac
  done
  rw_diff_number "$input_file" "$output_file" "$slug" "$base" "$head" "$unavailable_file" || exit "$RW_EXIT_USAGE"
}

# ---- pr -------------------------------------------------------------------------------------------

# 0 when gh-ro's failure (stderr file, stdout file) is a size rejection of the compare diff
pr_is_size_rejection() { # pr_is_size_rejection ERR_FILE BODY_FILE
  local error_file="$1" body_file="$2"
  grep -qF '(HTTP 406)' "$error_file" 2>/dev/null && return 0
  if grep -qiE "$SIZE_STATUS_PATTERN" "$error_file" 2>/dev/null \
    && grep -qiE "$SIZE_TEXT_PATTERN" "$error_file" "$body_file" 2>/dev/null; then
    return 0
  fi
  grep -qiE "$SIZE_CODE_PATTERN" "$error_file" "$body_file" 2>/dev/null
}

# Step 0: the whole compare diff in one call. 0 done · 1 size rejection (cause in cause.full) · exit 4 otherwise
pr_fetch_full() { # pr_fetch_full REPO BASE HEAD OUT
  local repo="$1" base="$2" head="$3" output_file="$4" status
  "$GH_RO" "$repo" api "repos/$repo/compare/$base...$head" -H "Accept: application/vnd.github.diff" \
    >"$WORK_DIR/full.patch" 2>"$WORK_DIR/full.err"
  status=$?
  if [ $status -eq 0 ]; then
    finish_output "$output_file" "$WORK_DIR/full.patch"
    return 0
  fi
  failure_text "$WORK_DIR/full.err" "$WORK_DIR/full.patch" >"$WORK_DIR/cause.full"
  if ! pr_is_size_rejection "$WORK_DIR/full.err" "$WORK_DIR/full.patch"; then
    rw_die "diff unavailable for $repo ${base:0:7}...${head:0:7}: gh-ro failed (exit $status): $(cat "$WORK_DIR/cause.full")" "$EXIT_UNAVAILABLE"
  fi
  return 1
}

# Step 1: the diff from a local clone. 0 done · 1 not possible (cause in cause.local)
pr_from_clone() { # pr_from_clone CLONE_DIR BASE HEAD OUT
  local clone_dir="$1" base="$2" head="$3" output_file="$4"
  if [ -z "$clone_dir" ]; then
    echo "no local clone given (--repo-dir)" >"$WORK_DIR/cause.local"
  elif [ ! -d "$clone_dir" ]; then
    echo "local clone '$clone_dir' is not a directory" >"$WORK_DIR/cause.local"
  elif ! "$GIT_RO" "$clone_dir" cat-file -e "$base" >/dev/null 2>&1 || ! "$GIT_RO" "$clone_dir" cat-file -e "$head" >/dev/null 2>&1; then
    echo "local clone '$clone_dir' does not have both SHAs" >"$WORK_DIR/cause.local"
  elif "$GIT_RO" "$clone_dir" diff "$base...$head" >"$WORK_DIR/local.patch" 2>"$WORK_DIR/local.err"; then
    finish_output "$output_file" "$WORK_DIR/local.patch"
    return 0
  else
    echo "local diff failed: $(one_line <"$WORK_DIR/local.err")" >"$WORK_DIR/cause.local"
  fi
  return 1
}

# Step 2: the paged compare JSON reassembled. 0 done · 1 failed (cause in cause.paged)
pr_from_pages() { # pr_from_pages REPO BASE HEAD OUT
  local repo="$1" base="$2" head="$3" output_file="$4" page=1 status file_count
  : >"$WORK_DIR/paged.patch"
  : >"$WORK_DIR/paged.unavailable"
  while :; do
    "$GH_RO" "$repo" api "repos/$repo/compare/$base...$head?per_page=$PAGE_SIZE&page=$page" \
      >"$WORK_DIR/page.json" 2>"$WORK_DIR/page.err"
    status=$?
    if [ $status -ne 0 ]; then
      echo "page $page failed (exit $status): $(failure_text "$WORK_DIR/page.err" "$WORK_DIR/page.json")" >"$WORK_DIR/cause.paged"
      return 1
    fi
    if ! rw_diff_compare_page "$WORK_DIR/page.json" "$WORK_DIR/paged.patch" "$WORK_DIR/paged.unavailable" 2>"$WORK_DIR/page.err"; then
      echo "page $page: $(one_line <"$WORK_DIR/page.err")" >"$WORK_DIR/cause.paged"
      return 1
    fi
    file_count="$(jq -r '(.files // []) | length' "$WORK_DIR/page.json" 2>/dev/null)"
    [ "${file_count:-0}" -ge "$PAGE_SIZE" ] || break
    page=$((page + 1))
    if [ $page -gt "$MAX_PAGES" ]; then
      echo "more than $MAX_PAGES pages of changed files" >"$WORK_DIR/cause.paged"
      return 1
    fi
  done
  finish_output "$output_file" "$WORK_DIR/paged.patch" "$WORK_DIR/paged.unavailable"
}

cmd_pr() {
  [ $# -ge 4 ] || rw_usage "$RW_EXIT_USAGE"
  local repo="$1" base="$2" head="$3" output_file="$4" clone_dir=""
  shift 4
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo-dir) rw_require_value "$1" "$#"; clone_dir="$2"; shift 2 ;;
      *) rw_usage "$RW_EXIT_USAGE" ;;
    esac
  done
  rw_valid_repo "$repo" || rw_die "expected <owner/repo>, got '$repo'"
  rw_valid_sha "$base" || rw_die "base must be a 40-hex commit SHA, got '$base'"
  rw_valid_sha "$head" || rw_die "head must be a 40-hex commit SHA, got '$head'"
  make_work_dir
  pr_fetch_full "$repo" "$base" "$head" "$output_file" && return 0
  pr_from_clone "$clone_dir" "$base" "$head" "$output_file" && return 0
  pr_from_pages "$repo" "$base" "$head" "$output_file" && return 0
  rw_die "diff unavailable for $repo ${base:0:7}...${head:0:7}: compare diff too large ($(cat "$WORK_DIR/cause.full")); local clone: $(cat "$WORK_DIR/cause.local"); paged compare: $(cat "$WORK_DIR/cause.paged")" "$EXIT_UNAVAILABLE"
}

# ---- branch ---------------------------------------------------------------------------------------

resolve_commit() { # resolve_commit DIR REF… → the first ref that names a commit (sha on stdout)
  local dir="$1" ref sha
  shift
  for ref in "$@"; do
    sha="$("$GIT_RO" "$dir" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null)" || continue
    [ -n "$sha" ] || continue
    printf '%s\n' "$sha"
    return 0
  done
  return 1
}

cmd_branch() {
  [ $# -eq 4 ] || rw_usage "$RW_EXIT_USAGE"
  local dir="$1" branch="$2" base_ref="$3" output_file="$4" head base merge_base
  need_dir "$dir"
  make_work_dir
  head="$(resolve_commit "$dir" "refs/heads/$branch" "refs/remotes/origin/$branch" "$branch")" \
    || rw_die "diff unavailable: branch '$branch' not found in $dir" "$EXIT_UNAVAILABLE"
  if [ "$base_ref" = "auto" ]; then
    base="$(resolve_commit "$dir" "${DEFAULT_BASE_REFS[@]}")" \
      || rw_die "diff unavailable: cannot resolve the default branch in $dir (tried ${DEFAULT_BASE_REFS[*]})" "$EXIT_UNAVAILABLE"
  else
    base="$(resolve_commit "$dir" "$base_ref" "refs/heads/$base_ref" "origin/$base_ref")" \
      || rw_die "diff unavailable: base ref '$base_ref' not found in $dir" "$EXIT_UNAVAILABLE"
  fi
  merge_base="$("$GIT_RO" "$dir" merge-base "$base" "$head" 2>/dev/null)" || merge_base=""
  [ -n "$merge_base" ] || rw_die "diff unavailable: no merge-base between '$base_ref' and '$branch' in $dir" "$EXIT_UNAVAILABLE"
  "$GIT_RO" "$dir" diff "$merge_base" "$head" >"$WORK_DIR/branch.patch" 2>"$WORK_DIR/branch.err" \
    || rw_die "diff unavailable: git diff failed: $(one_line <"$WORK_DIR/branch.err")" "$EXIT_UNAVAILABLE"
  [ -s "$WORK_DIR/branch.patch" ] || rw_warn "empty diff: '$branch' has no changes against ${merge_base:0:7}"
  finish_output "$output_file" "$WORK_DIR/branch.patch"
  printf 'base=%s head=%s\n' "$merge_base" "$head"
}

# ---- wip ------------------------------------------------------------------------------------------

# `diff --no-index /dev/null /abs/dir/x` prints a/abs/dir/x: make it a/x. stdin → stdout.
# Environment for the awk program: RW_DIFF_PREFIX = the directory without its leading slash, plus a slash.
normalize_no_index() { # normalize_no_index ABSOLUTE_DIR
  RW_DIFF_PREFIX="${1#/}/" LC_ALL=C awk '
    BEGIN { prefix = ENVIRON["RW_DIFF_PREFIX"]; prefix_length = length(prefix) }
    function strip(text, tag,   position) {
      while ((position = index(text, tag prefix)) > 0) text = substr(text, 1, position + 1) substr(text, position + 2 + prefix_length)
      return text
    }
    /^(diff --git |\+\+\+ |--- |Binary files )/ { $0 = strip($0, "a/"); $0 = strip($0, "b/") }
    { print }'
}

# Append the diff of every untracked, non-ignored file of DIR to OUT.
wip_untracked() { # wip_untracked DIR ABSOLUTE_DIR OUT
  local dir="$1" absolute_dir="$2" output_file="$3" relative_path status
  "$GIT_RO" "$dir" ls-files --others --exclude-standard -z >"$WORK_DIR/untracked.list" 2>"$WORK_DIR/ls.err" \
    || rw_die "git ls-files failed in $dir: $(one_line <"$WORK_DIR/ls.err")"
  while IFS= read -r -d '' relative_path; do
    [ -n "$relative_path" ] || continue
    [ -e "$absolute_dir/$relative_path" ] || [ -L "$absolute_dir/$relative_path" ] || continue
    if [ -d "$absolute_dir/$relative_path" ] && [ ! -L "$absolute_dir/$relative_path" ]; then continue; fi
    "$GIT_RO" "$dir" diff --no-index /dev/null "$absolute_dir/$relative_path" >"$WORK_DIR/one.patch" 2>"$WORK_DIR/one.err"
    status=$?
    if [ $status -ne 0 ] && [ $status -ne 1 ]; then
      rw_die "git diff --no-index failed for $relative_path (exit $status): $(one_line <"$WORK_DIR/one.err")"
    fi
    normalize_no_index "$absolute_dir" <"$WORK_DIR/one.patch" >>"$output_file"
  done <"$WORK_DIR/untracked.list"
}

cmd_wip() {
  [ $# -eq 2 ] || rw_usage "$RW_EXIT_USAGE"
  local dir="$1" output_file="$2" absolute_dir head baseline
  need_dir "$dir"
  absolute_dir="$(cd "$dir" && pwd -P)" || rw_die "cannot enter $dir"
  make_work_dir
  head="$("$GIT_RO" "$dir" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)" || head=""
  if [ -n "$head" ]; then baseline="HEAD"; else baseline="$EMPTY_TREE"; fi
  "$GIT_RO" "$dir" diff "$baseline" >"$WORK_DIR/tracked.patch" 2>"$WORK_DIR/tracked.err" \
    || rw_die "git diff failed in $dir: $(one_line <"$WORK_DIR/tracked.err")"
  : >"$WORK_DIR/untracked.patch"
  wip_untracked "$dir" "$absolute_dir" "$WORK_DIR/untracked.patch"
  cat "$WORK_DIR/tracked.patch" "$WORK_DIR/untracked.patch" >"$WORK_DIR/wip.patch"
  if [ ! -s "$WORK_DIR/wip.patch" ]; then
    echo "$RW_PROG: nothing to review in $dir (no staged, unstaged or untracked changes)" >&2
    return "$EXIT_EMPTY"
  fi
  finish_output "$output_file" "$WORK_DIR/wip.patch"
  printf 'base=%s head=%s\n' "${head:--}" "${head:--}"
}

# ---- main -----------------------------------------------------------------------------------------

main() {
  [ $# -ge 1 ] || rw_usage "$RW_EXIT_USAGE"
  local subcommand="$1"
  shift
  trap cleanup EXIT
  case "$subcommand" in
    number) cmd_number "$@" ;;
    pr) cmd_pr "$@" ;;
    branch) cmd_branch "$@" ;;
    wip) cmd_wip "$@" ;;
    -h | --help | help) rw_usage 0 ;;
    *) rw_die "unknown subcommand '$subcommand' (number, pr, branch, wip; see --help)" ;;
  esac
}

main "$@"

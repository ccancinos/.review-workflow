#!/bin/bash
#
# unlink.sh — detach the .review-workflow harness from this workspace.
#
# Removes exactly what link.sh created, as recorded in .review-workflow/.link-manifest:
#   - every symlink it made under .opencode/ and .claude/ (agents, commands, skills)
#   - the managed persona block in AGENTS.md / CLAUDE.md (if --persona was used)
# Then prunes now-empty directories.
#
# Safety rules (never destroy your data):
#   - Only recorded symlinks that still point into .review-workflow/ (or that dangle) are removed.
#     Slots link.sh skipped (owned by something else) are not in the manifest and are never touched.
#   - AGENTS.md / CLAUDE.md are deleted ONLY if they are completely empty AFTER the persona block
#     is removed. Any content you added keeps the file.
#   - Directories are removed with rmdir, which only succeeds when they are empty.
#
# Usage: .review-workflow/bin/unlink.sh [-h|--help]
#
# Exit codes: 0 done (also when there is no manifest) · 1 unknown argument.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$SCRIPT_DIR/lib/rw-common.sh"

PERSONA_BEGIN="<!-- review-workflow:persona -->"
PERSONA_END="<!-- /review-workflow:persona -->"

# Set by main. WORK_DIR holds the list of directories to prune and is removed on exit.
HARNESS_DIR=""
ROOT=""
MANIFEST=""
WORK_DIR=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) rw_usage 0 ;;
      *) rw_die "unknown argument: $1" "$RW_EXIT_FAIL" ;;
    esac
    shift
  done
}

remove_persona_block() { # remove_persona_block FILE
  local file="$1" stripped
  [ -f "$file" ] || return 0
  stripped="$WORK_DIR/persona.stripped"
  rw_awk remove-persona-block.awk -v begin_marker="$PERSONA_BEGIN" -v end_marker="$PERSONA_END" "$file" >"$stripped" \
    || rw_die "cannot rewrite $file" "$RW_EXIT_FAIL"
  cat "$stripped" >"$file" # keeps the file's mode and ownership
  echo "  removed persona block from $file"
}

unlink_persona_entry() { # unlink_persona_entry ENTRY: ENTRY = persona:<created|existed>:<file>
  local rest="${1#persona:}" persona_file
  persona_file="${rest#*:}" # the created/existed field is ignored on purpose
  remove_persona_block "$persona_file"
  if [ -f "$persona_file" ] && [ -z "$(tr -d '[:space:]' <"$persona_file")" ]; then
    rm -f "$persona_file"
    echo "  removed now-empty $persona_file"
  elif [ -f "$persona_file" ]; then
    echo "  kept $persona_file (still has content)"
  fi
}

unlink_symlink_entry() { # unlink_symlink_entry LINK
  local link_path="$1"
  if [ -L "$link_path" ]; then
    if rw_is_harness_link "$link_path" || [ ! -e "$link_path" ]; then
      rm -f "$link_path"
      echo "  removed $link_path"
      dirname "$link_path" >>"$WORK_DIR/prune.txt"
    else
      echo "  skip (no longer points into .review-workflow, left untouched): $link_path"
    fi
  elif [ -e "$link_path" ]; then
    echo "  skip (not a symlink, left untouched): $link_path"
  fi
}

prune_empty_dirs() {
  local sorted="$WORK_DIR/prune.sorted" dir
  {
    cat "$WORK_DIR/prune.txt"
    printf '%s\n' "$ROOT/.opencode" "$ROOT/.claude"
  } | LC_ALL=C sort -u >"$sorted"
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    while [[ "$dir" == "$ROOT"/* && -d "$dir" ]]; do
      rmdir "$dir" 2>/dev/null || break
      echo "  pruned empty dir $dir"
      dir="$(dirname "$dir")"
    done
  done <"$sorted"
}

process_manifest() {
  local entry
  while IFS= read -r entry || [ -n "$entry" ]; do
    [ -n "$entry" ] || continue
    case "$entry" in
      persona:*) unlink_persona_entry "$entry" ;;
      *) unlink_symlink_entry "$entry" ;;
    esac
  done <"$MANIFEST"
}

main() {
  parse_args "$@"
  HARNESS_DIR="$(rw_harness_dir)"
  ROOT="$(cd "$HARNESS_DIR/.." && pwd)"
  MANIFEST="$HARNESS_DIR/.link-manifest"
  if [ ! -f "$MANIFEST" ]; then
    echo "No manifest found ($MANIFEST). Nothing to unlink."
    exit "$RW_EXIT_OK"
  fi
  WORK_DIR="$(mktemp -d)" || rw_die "cannot create a temp dir" "$RW_EXIT_FAIL"
  trap 'rm -rf "$WORK_DIR"' EXIT
  : >"$WORK_DIR/prune.txt"
  echo "Detaching $(basename "$HARNESS_DIR") from root: $ROOT"
  process_manifest
  prune_empty_dirs
  : >"$MANIFEST"
  echo ""
  echo "Done. Harness detached. You may now delete $HARNESS_DIR to remove all trace."
}

main "$@"

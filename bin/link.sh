#!/bin/bash
#
# link.sh — attach the .review-workflow harness to OpenCode and/or Claude Code in this workspace.
#
# Creates symlinks from the agents' config directories into .review-workflow/. It is idempotent:
# re-run it any time after adding or removing artifacts to reconcile the links. It records every path
# it creates in .review-workflow/.link-manifest so unlink.sh can cleanly remove them.
#
# Slot ownership:
#   - an existing link that points into .review-workflow/ is ours: it is re-created silently;
#   - a DANGLING link (its target no longer exists) is replaced with ours and the replacement is
#     reported as `replaced dangling link: <slot> -> <old target>`;
#   - any other existing destination (live link owned by something else, file, directory) is NEVER
#     touched: a warning names the slot and the slot is skipped; linking continues.
#   There is no --force.
#
# Usage:
#   .review-workflow/bin/link.sh [--opencode] [--claude] [--persona]
#
#   --opencode   Wire OpenCode    (.opencode/agents, .opencode/commands, .opencode/skills)
#   --claude     Wire Claude Code (.claude/agents, .claude/commands, .claude/skills)
#   --persona    Also reference .review-workflow/common/persona/persona.md from AGENTS.md / CLAUDE.md
#   -h, --help   Print this help
#
# If neither --opencode nor --claude is given, both are wired.
#
# Source layout inside .review-workflow/:
#   claude/agents/                  Claude-specific agent files
#   opencode/agents/                OpenCode-specific agent files
#   common/commands/                slash commands (identical for both tools)
#   common/skills/extensions/       standalone skills linked into the tool skill folders
#   common/skills/{workflow,reviewers,trackers,_shared}/   internal; never linked
#   common/persona/                 persona file (referenced from AGENTS.md / CLAUDE.md)
#
# Exit codes: 0 done (skipped slots are warnings) · 1 error (unknown option, wrong harness folder
# name, a path that cannot be written).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$SCRIPT_DIR/lib/rw-common.sh"

HARNESS_NAME=".review-workflow"
PERSONA_REF="@$HARNESS_NAME/common/persona/persona.md"
PERSONA_BEGIN="<!-- review-workflow:persona -->"
PERSONA_END="<!-- /review-workflow:persona -->"
OTHER_HARNESS_SLOT="pr-team-review"

# Set by resolve_paths and parse_args; SKIPPED is counted by warn_skip.
HARNESS_DIR=""
ROOT=""
MANIFEST=""
WANT_OPENCODE=0
WANT_CLAUDE=0
WANT_PERSONA=0
SKIPPED=0

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --opencode) WANT_OPENCODE=1 ;;
      --claude) WANT_CLAUDE=1 ;;
      --persona) WANT_PERSONA=1 ;;
      -h | --help) rw_usage 0 ;;
      *) rw_die "unknown flag: $1" "$RW_EXIT_FAIL" ;;
    esac
    shift
  done
  if [ "$WANT_OPENCODE" -eq 0 ] && [ "$WANT_CLAUDE" -eq 0 ]; then
    WANT_OPENCODE=1
    WANT_CLAUDE=1
  fi
}

resolve_paths() {
  HARNESS_DIR="$(rw_harness_dir)"
  ROOT="$(cd "$HARNESS_DIR/.." && pwd)"
  MANIFEST="$HARNESS_DIR/.link-manifest"
  if [ "$(basename "$HARNESS_DIR")" != "$HARNESS_NAME" ]; then
    rw_die "expected harness dir to be named $HARNESS_NAME, got $(basename "$HARNESS_DIR")" "$RW_EXIT_FAIL"
  fi
}

record() { # record ENTRY: one manifest line
  printf '%s\n' "$1" >>"$MANIFEST"
}

warn_skip() { # warn_skip LINK REASON
  local link_path="$1" reason="$2" relative
  relative="${link_path#"$ROOT"/}"
  SKIPPED=$((SKIPPED + 1))
  rw_warn "skipped $relative: $reason; left untouched (not owned by $HARNESS_NAME)"
  if [ "$(basename "$link_path")" = "$OTHER_HARNESS_SLOT" ]; then
    rw_warn "  to free the pr-team-review slot: remove the skill from .sdd-workflow/common/skills/extensions/pr-team-review/, then re-run .review-workflow/bin/link.sh (and .sdd-workflow/bin/link.sh so its manifest drops the entry)"
  fi
}

# Whether LINK may be (re)created: 0 yes, 1 no (a warning was printed).
claim_slot() { # claim_slot LINK
  local link_path="$1" target
  if [ -L "$link_path" ]; then
    target="$(readlink "$link_path")"
    if rw_is_harness_link "$link_path"; then
      rm -f "$link_path" # ours: reconcile silently
    elif [ ! -e "$link_path" ]; then
      rm -f "$link_path"
      echo "  replaced dangling link: ${link_path#"$ROOT"/} -> $target"
    else
      warn_skip "$link_path" "live link to $target"
      return 1
    fi
  elif [ -e "$link_path" ]; then
    warn_skip "$link_path" "a file or directory already exists"
    return 1
  fi
  return 0
}

make_link() { # make_link SOURCE LINK
  local source_path="$1" link_path="$2"
  mkdir -p "$(dirname "$link_path")" || rw_die "cannot create $(dirname "$link_path")" "$RW_EXIT_FAIL"
  claim_slot "$link_path" || return 0
  ln -s "$source_path" "$link_path" || rw_die "cannot link $link_path" "$RW_EXIT_FAIL"
  record "$link_path"
  echo "  linked $link_path -> $source_path"
}

link_dir_entries() { # link_dir_entries SOURCE_DIR DEST_DIR: one link per entry of SOURCE_DIR
  local source_dir="$1" dest_dir="$2" entry
  [ -d "$source_dir" ] || return 0
  for entry in "$source_dir"/*; do
    [ -e "$entry" ] || continue
    make_link "$entry" "$dest_dir/$(basename "$entry")"
  done
}

add_persona_ref() { # add_persona_ref FILE
  local file="$1" origin="created"
  [ -f "$file" ] && origin="existed" # unlink only deletes a file it created
  if [ -f "$file" ] && grep -qF "$PERSONA_BEGIN" "$file"; then
    echo "  persona ref already present in $file"
    record "persona:$origin:$file"
    return 0
  fi
  {
    [ -f "$file" ] && echo ""
    echo "$PERSONA_BEGIN"
    echo "$PERSONA_REF"
    echo "$PERSONA_END"
  } >>"$file" || rw_die "cannot write $file" "$RW_EXIT_FAIL"
  record "persona:$origin:$file"
  echo "  added persona ref to $file"
}

link_tool() { # link_tool TOOL_DIR_NAME SOURCE_AGENTS_DIR
  local tool_dir="$1" agents_dir="$2"
  link_dir_entries "$agents_dir" "$ROOT/$tool_dir/agents"
  link_dir_entries "$HARNESS_DIR/common/commands" "$ROOT/$tool_dir/commands"
  link_dir_entries "$HARNESS_DIR/common/skills/extensions" "$ROOT/$tool_dir/skills"
}

main() {
  parse_args "$@"
  resolve_paths
  : >"$MANIFEST" || rw_die "cannot write $MANIFEST" "$RW_EXIT_FAIL"
  echo "Attaching $HARNESS_NAME at root: $ROOT"
  if [ "$WANT_OPENCODE" -eq 1 ]; then
    echo "OpenCode agents/commands/skills ->"
    link_tool ".opencode" "$HARNESS_DIR/opencode/agents"
  fi
  if [ "$WANT_CLAUDE" -eq 1 ]; then
    echo "Claude Code agents/commands/skills ->"
    link_tool ".claude" "$HARNESS_DIR/claude/agents"
  fi
  if [ "$WANT_PERSONA" -eq 1 ]; then
    echo "Persona reference ->"
    if [ "$WANT_OPENCODE" -eq 1 ]; then add_persona_ref "$ROOT/AGENTS.md"; fi
    if [ "$WANT_CLAUDE" -eq 1 ]; then add_persona_ref "$ROOT/CLAUDE.md"; fi
  fi
  echo ""
  echo "Done. Manifest: $MANIFEST"
  if [ "$SKIPPED" -gt 0 ]; then
    echo "Skipped $SKIPPED slot(s) owned by something else (see warnings above)."
  fi
  echo "Tip: run .review-workflow/bin/reviewer-registry.sh and .review-workflow/bin/skill-registry.sh to (re)build the registries."
}

main "$@"

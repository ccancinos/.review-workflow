#!/bin/bash
#
# reviewer-registry.sh — validate reviewer manifests and tracker adapters, write the registry.
#
# Scans  common/skills/reviewers/*/SKILL.md  (reviewer manifests = flat frontmatter) and
#        common/skills/trackers/*/SKILL.md   (tracker adapters)
# and writes <harness>/.reviewer-registry.md (generated, git-ignored) with the tables
# `## Reviewers`, `## Trackers` and `## Invalid` (formats/manifest.md). Each reviewer row carries the
# manifest's `evidence` text, which preflight copies into the Plan table of context.md.
#
# Adding a reviewer = adding one folder; nothing else is edited by hand.
#
# Validation (an invalid manifest is excluded from the tables, listed under `## Invalid`, printed to
# stderr — never silently ignored):
#   required keys: name description id prefix scope default needs-access requires evidence
#   optional keys: uses-skills agent
#   id ^[a-z][a-z0-9-]*$ and equal to the folder name; name == reviewer-<folder>; prefix ^[A-Z]$;
#   scope target|set; default on|off; description, name and evidence not empty; agent empty or
#   ^review-[a-z][a-z0-9-]*$ with the file present in BOTH opencode/agents/ and claude/agents/;
#   id and prefix unique (first folder in sort order wins).
#   Folders workflow, _shared, trackers and extensions under reviewers/ are never reviewers.
#
# Usage: .review-workflow/bin/reviewer-registry.sh [-h|--help]
#
# Exit codes: 0 all valid · 1 at least one invalid manifest · 2 usage error.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/rw-common.sh
. "$SCRIPT_DIR/lib/rw-common.sh"

HARNESS_DIR="$(rw_harness_dir)"
REGISTRY_FILE="$HARNESS_DIR/.reviewer-registry.md"
REVIEWERS_DIR="$HARNESS_DIR/common/skills/reviewers"
TRACKERS_DIR="$HARNESS_DIR/common/skills/trackers"
INTERNAL_FOLDERS=" workflow _shared trackers extensions "
REVIEWER_REQUIRED_KEYS="name description id prefix scope default needs-access requires evidence"
TRACKER_REQUIRED_KEYS="name description id id-pattern needs-access"
REVIEWER_COLUMNS="id prefix scope default agent needs-access uses-skills requires evidence"
REVIEWER_NAME_PREFIX="reviewer-"
PATTERN_ID='^[a-z][a-z0-9-]*$'
PATTERN_PREFIX='^[A-Z]$'
PATTERN_AGENT='^review-[a-z][a-z0-9-]*$'
EMPTY_CELL="-"

# Created by main: per-run record files (reviewers.tsv, trackers.tsv, seen.tsv, invalid.txt, manifest.tsv).
WORK_DIR=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) rw_usage 0 ;;
      *) rw_die "unknown argument: $1" ;;
    esac
    shift
  done
}

# ---- small helpers -----------------------------------------------------------------------------

manifest_get() { # manifest_get TSV KEY: prints the value; returns 1 when the key is absent
  local key value
  while IFS=$'\t' read -r key value; do
    if [ "$key" = "$2" ]; then
      printf '%s\n' "$value"
      return 0
    fi
  done <"$1"
  return 1
}

cell() { # table cell: pipes escaped, empty becomes the empty-cell mark
  if [ -z "$1" ]; then printf '%s' "$EMPTY_CELL"; else printf '%s' "${1//|/\\|}"; fi
}

display_path() { # workspace-relative path of a harness file
  printf '.review-workflow/%s' "${1#"$HARNESS_DIR"/}"
}

join_errors() { # joins the error lines of stdin with "; "
  awk 'NR > 1 { printf "; " } { printf "%s", $0 } END { printf "\n" }'
}

count_lines() { # count_lines FILE
  wc -l <"$1" | tr -d ' '
}

add_invalid() { # add_invalid PATH ERROR
  printf -- '- %s: %s\n' "$1" "$2" >>"$WORK_DIR/invalid.txt"
  printf 'reviewer-registry.sh: invalid: %s: %s\n' "$1" "$2" >&2
}

# ---- reviewers ---------------------------------------------------------------------------------

reviewer_key_errors() { # reviewer_key_errors TSV: missing or empty keys, one error per line
  local key value
  for key in $REVIEWER_REQUIRED_KEYS; do
    manifest_get "$1" "$key" >/dev/null || printf "missing required key '%s'\n" "$key"
  done
  for key in name description evidence; do
    if value="$(manifest_get "$1" "$key")" && [ -z "$value" ]; then
      printf "key '%s' is empty\n" "$key"
    fi
  done
}

reviewer_identity_errors() { # reviewer_identity_errors TSV FOLDER: id, name and prefix rules
  local value
  if value="$(manifest_get "$1" id)"; then
    if [[ ! "$value" =~ $PATTERN_ID ]]; then
      printf "id '%s' must match %s\n" "$value" "$PATTERN_ID"
    elif [ "$value" != "$2" ]; then
      printf "id '%s' must equal the folder name '%s'\n" "$value" "$2"
    fi
  fi
  if value="$(manifest_get "$1" name)" && [ -n "$value" ] && [ "$value" != "$REVIEWER_NAME_PREFIX$2" ]; then
    printf "name '%s' must be '%s%s'\n" "$value" "$REVIEWER_NAME_PREFIX" "$2"
  fi
  if value="$(manifest_get "$1" prefix)" && [[ ! "$value" =~ $PATTERN_PREFIX ]]; then
    printf "prefix '%s' must be one capital letter [A-Z]\n" "$value"
  fi
}

reviewer_choice_errors() { # reviewer_choice_errors TSV: scope and default values
  local value
  if value="$(manifest_get "$1" scope)"; then
    case "$value" in target | set) ;; *) printf "scope '%s' must be target or set\n" "$value" ;; esac
  fi
  if value="$(manifest_get "$1" default)"; then
    case "$value" in on | off) ;; *) printf "default '%s' must be on or off\n" "$value" ;; esac
  fi
}

reviewer_agent_errors() { # reviewer_agent_errors TSV: the dedicated agent, when declared
  local agent tool
  agent="$(manifest_get "$1" agent)" || return 0
  [ -n "$agent" ] || return 0
  if [[ ! "$agent" =~ $PATTERN_AGENT ]]; then
    printf "agent '%s' must match %s\n" "$agent" "$PATTERN_AGENT"
    return 0
  fi
  for tool in opencode claude; do
    [ -f "$HARNESS_DIR/$tool/agents/$agent.md" ] || printf 'agent file missing: %s/agents/%s.md\n' "$tool" "$agent"
  done
}

reviewer_duplicate_errors() { # reviewer_duplicate_errors TSV: id and prefix already taken by a valid reviewer
  local id prefix owner
  id="$(manifest_get "$1" id)"
  prefix="$(manifest_get "$1" prefix)"
  if awk -F'\t' -v id="$id" '$1 == id { found = 1 } END { exit found ? 0 : 1 }' "$WORK_DIR/seen.tsv"; then
    printf "duplicate id '%s'\n" "$id"
  fi
  owner="$(awk -F'\t' -v prefix="$prefix" '$2 == prefix { print $1; exit }' "$WORK_DIR/seen.tsv")"
  if [ -n "$owner" ]; then
    printf "duplicate prefix '%s' (already used by reviewer '%s')\n" "$prefix" "$owner"
  fi
}

record_reviewer() { # record_reviewer TSV PATH: one table row, sorted later by id
  local manifest="$1" path="$2" id prefix row="|" column
  id="$(manifest_get "$manifest" id)"
  prefix="$(manifest_get "$manifest" prefix)"
  for column in $REVIEWER_COLUMNS; do
    row="$row $(cell "$(manifest_get "$manifest" "$column")") |"
  done
  printf '%s\t%s `%s` |\n' "$id" "$row" "$path" >>"$WORK_DIR/reviewers.tsv"
  printf '%s\t%s\n' "$id" "$prefix" >>"$WORK_DIR/seen.tsv"
}

validate_reviewer() { # validate_reviewer DIR
  local dir="$1" folder manifest="$WORK_DIR/manifest.tsv" path errors
  folder="$(basename "$dir")"
  path="$(display_path "$dir/SKILL.md")"
  [ -f "$dir/SKILL.md" ] || { add_invalid "$path" "SKILL.md is missing"; return 0; }
  rw_frontmatter "$dir/SKILL.md" >"$manifest"
  [ -s "$manifest" ] || { add_invalid "$path" "no frontmatter (manifest) found"; return 0; }
  errors="$(
    reviewer_key_errors "$manifest"
    reviewer_identity_errors "$manifest" "$folder"
    reviewer_choice_errors "$manifest"
    reviewer_agent_errors "$manifest"
  )"
  [ -n "$errors" ] || errors="$(reviewer_duplicate_errors "$manifest")"
  if [ -n "$errors" ]; then
    add_invalid "$path" "$(printf '%s\n' "$errors" | join_errors)"
    return 0
  fi
  record_reviewer "$manifest" "$path"
}

# ---- trackers ----------------------------------------------------------------------------------

tracker_errors() { # tracker_errors TSV FOLDER
  local key value
  for key in $TRACKER_REQUIRED_KEYS; do
    manifest_get "$1" "$key" >/dev/null || printf "missing required key '%s'\n" "$key"
  done
  if value="$(manifest_get "$1" id)"; then
    if [[ ! "$value" =~ $PATTERN_ID ]]; then
      printf "id '%s' must match %s\n" "$value" "$PATTERN_ID"
    elif [ "$value" != "$2" ]; then
      printf "id '%s' must equal the folder name '%s'\n" "$value" "$2"
    fi
  fi
  if value="$(manifest_get "$1" id-pattern)" && [ -z "$value" ]; then
    printf "key 'id-pattern' is empty\n"
  fi
}

validate_tracker() { # validate_tracker DIR
  local dir="$1" manifest="$WORK_DIR/manifest.tsv" path errors id pattern
  path="$(display_path "$dir/SKILL.md")"
  [ -f "$dir/SKILL.md" ] || { add_invalid "$path" "SKILL.md is missing"; return 0; }
  rw_frontmatter "$dir/SKILL.md" >"$manifest"
  [ -s "$manifest" ] || { add_invalid "$path" "no frontmatter (tracker contract) found"; return 0; }
  errors="$(tracker_errors "$manifest" "$(basename "$dir")")"
  if [ -n "$errors" ]; then
    add_invalid "$path" "$(printf '%s\n' "$errors" | join_errors)"
    return 0
  fi
  id="$(manifest_get "$manifest" id)"
  pattern="$(manifest_get "$manifest" id-pattern)"
  printf '%s\t| %s | `%s` | %s | `%s` |\n' "$id" "$(cell "$id")" "${pattern//|/\\|}" \
    "$(cell "$(manifest_get "$manifest" needs-access)")" "$path" >>"$WORK_DIR/trackers.tsv"
}

# ---- scan and write ----------------------------------------------------------------------------

scan_reviewers() {
  local dir
  [ -d "$REVIEWERS_DIR" ] || return 0
  for dir in "$REVIEWERS_DIR"/*/; do
    [ -d "$dir" ] || continue
    dir="${dir%/}"
    case "$INTERNAL_FOLDERS" in *" $(basename "$dir") "*) continue ;; esac
    validate_reviewer "$dir"
  done
}

scan_trackers() {
  local dir
  [ -d "$TRACKERS_DIR" ] || return 0
  for dir in "$TRACKERS_DIR"/*/; do
    [ -d "$dir" ] || continue
    validate_tracker "${dir%/}"
  done
}

write_table_rows() { # write_table_rows RECORD_FILE: rows sorted by id, id column removed
  LC_ALL=C sort "$1" | cut -f2-
}

write_registry() {
  {
    printf '# Reviewer Registry\n\n'
    printf '_Generated by `.review-workflow/bin/reviewer-registry.sh`. Do not edit by hand._\n\n'
    printf '## Reviewers\n\n'
    printf '| id | prefix | scope | default | agent | needs-access | uses-skills | requires | evidence | path |\n'
    printf '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
    write_table_rows "$WORK_DIR/reviewers.tsv"
    printf '\n## Trackers\n\n'
    printf '| id | id-pattern | needs-access | path |\n'
    printf '| --- | --- | --- | --- |\n'
    write_table_rows "$WORK_DIR/trackers.tsv"
    printf '\n## Invalid\n\n'
    if [ -s "$WORK_DIR/invalid.txt" ]; then cat "$WORK_DIR/invalid.txt"; else echo "none"; fi
  } >"$REGISTRY_FILE" || rw_die "cannot write $REGISTRY_FILE" "$RW_EXIT_FAIL"
}

main() {
  local invalid_count
  parse_args "$@"
  WORK_DIR="$(mktemp -d)" || rw_die "cannot create a temp dir" "$RW_EXIT_FAIL"
  trap 'rm -rf "$WORK_DIR"' EXIT
  : >"$WORK_DIR/reviewers.tsv"
  : >"$WORK_DIR/trackers.tsv"
  : >"$WORK_DIR/seen.tsv"
  : >"$WORK_DIR/invalid.txt"
  scan_reviewers
  scan_trackers
  write_registry
  invalid_count="$(count_lines "$WORK_DIR/invalid.txt")"
  echo "Wrote $REGISTRY_FILE ($(count_lines "$WORK_DIR/reviewers.tsv") reviewers, $(count_lines "$WORK_DIR/trackers.tsv") trackers, $invalid_count invalid)."
  [ "$invalid_count" -eq 0 ] || exit "$RW_EXIT_FAIL"
}

main "$@"

#!/bin/bash
# tests/test-hygiene.sh — mechanical hygiene of the harness (nothing here runs a review).
#   H-1  no traceability id in runtime text: agents, commands, persona, skills (incl. the history extension) and
#        the `--help` block of every bin/ executable (read through rw_usage, i.e. the real output)
#   H-2  every executable of bin/, every tests/*.sh and every stub starts with `#!/bin/bash`; no other shebang
#   H-3  `main "$@"` is the last line of every bin/ executable
#   H-4  every function defined under bin/ is referenced at least twice (definition + a use)
#   H-5  no test hook (RW_GH_RO, RW_GIT_RO, RW_SLEEP) and no hard-coded `sed -n 'a,bp'` line range in bin/ or
#        tests/run-all.sh; the hook names also appear nowhere in agents, skills or docs
#   H-6  no awk/jq program kept in a `read -r -d '' AWK_…/JQ_…` heredoc under bin/
#   H-7  the old shared/ folder and conventions.md are gone and referenced nowhere
#   H-8  every bin/ executable answers `--help` with exit 0 and prints exactly its own header block
# Retired names are assembled at run time so this file does not contain them.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-hygiene

H="$T_HARNESS"
# The sdd reviewer must name the artifact files of the change it reviews (`tasks.md`); only that file is
# scanned without the two file-name alternatives.
ID_LEAK_REGEX='(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+|WP[0-9]+|T-[A-Z]+-?[0-9]+)([^A-Za-z0-9_]|$)|design(\.md)? §|contract C[0-9]+|decisions\.md|tasks\.md'
ID_LEAK_REGEX_SDD_REVIEWER="${ID_LEAK_REGEX%|decisions\\.md|tasks\\.md}"
HOOK_REGEX="RW_GH""_RO|RW_GIT""_RO|RW_SL""EEP"
SED_RANGE_REGEX="sed -n ['\"][0-9]+,([0-9]+|\\\$)p['\"]"
HEREDOC_PROGRAM_REGEX="read -r -d '' (AWK|JQ)_"
OLD_SHARED_REGEX="common/skills/sha""red|(^|[^_A-Za-z])sha""red/(formats|templates)"
OLD_CONVENTIONS_REGEX="conventi""ons\\.md"
MIN_FUNCTION_REFERENCES=2

TMPH=""

# ---- file sets ----------------------------------------------------------------------------------------------
runtime_markdown() {
  ls "$H"/opencode/agents/*.md "$H"/claude/agents/*.md "$H"/common/commands/*.md "$H"/common/persona/*.md 2>/dev/null
  find "$H/common/skills" -name '*.md'
}

bin_executables() { # the top-level commands of bin/
  local file
  for file in "$H"/bin/*; do [ -f "$file" ] && echo "$file"; done
}

bin_shell_files() { # commands and shell libraries
  bin_executables
  ls "$H"/bin/lib/*.sh 2>/dev/null
}

# ---- H-1 ----------------------------------------------------------------------------------------------------
file_id_leaks() { # file_id_leaks FILE → `path:line:text` of every id leak
  local file="$1" regex="$ID_LEAK_REGEX"
  case "$file" in
    */reviewers/sdd/SKILL.md) regex="$ID_LEAK_REGEX_SDD_REVIEWER" ;;
  esac
  grep -nE -- "$regex" "$file" 2>/dev/null | sed "s|^|${file#"$H"/}:|"
}

check_id_leaks() {
  local leaks help_leaks="" file
  leaks="$(runtime_markdown | while IFS= read -r file; do file_id_leaks "$file"; done)"
  t_eq "H-1 no traceability id in agents, commands, persona and skills" "" "$leaks"
  for file in $(bin_executables); do
    if "$file" --help 2>&1 | grep -qE -- "$ID_LEAK_REGEX"; then help_leaks="$help_leaks $(basename "$file")"; fi
  done
  t_eq "H-1 no traceability id in the --help block of any bin/ executable" "" "$help_leaks"
  t_ok "H-1 the scan covers the runtime prompts ($(runtime_markdown | wc -l | tr -d ' ') files)" test "$(runtime_markdown | wc -l | tr -d ' ')" -gt 25
}

# ---- H-2 ----------------------------------------------------------------------------------------------------
check_shebangs() {
  local file wrong="" first
  for file in $(bin_executables) "$H"/tests/test-*.sh "$H"/tests/run-all.sh "$H"/tests/check-wiring.sh "$H"/tests/stubs/*; do
    [ -f "$file" ] || continue
    [ "$(head -1 "$file")" = "#!/bin/bash" ] || wrong="$wrong ${file#"$H"/}"
  done
  t_eq "H-2 every bin/ executable, test entry and stub starts with #!/bin/bash" "" "$wrong"
  wrong=""
  for file in $(find "$H/bin" "$H/tests" -type f ! -path '*/fixtures/*' ! -name '*.awk' ! -name '*.jq'); do
    first="$(head -1 "$file")"
    case "$first" in "#!"*) [ "$first" = "#!/bin/bash" ] || wrong="$wrong ${file#"$H"/}" ;; esac
  done
  t_eq "H-2 no other shebang (env bash, sh, zsh) under bin/ or tests/" "" "$wrong"
  wrong=""
  for file in "$H"/bin/lib/*.sh "$H"/tests/lib.sh; do
    case "$(head -1 "$file")" in "#!"*) wrong="$wrong ${file#"$H"/}" ;; esac
  done
  t_eq "H-2 sourced libraries carry no shebang" "" "$wrong"
}

# ---- H-3 ----------------------------------------------------------------------------------------------------
check_main_last() {
  local file wrong="" last
  for file in $(bin_executables); do
    last="$(awk 'NF { line = $0 } END { print line }' "$file")"
    [ "$last" = 'main "$@"' ] || wrong="$wrong ${file#"$H"/}"
  done
  t_eq 'H-3 main "$@" is the last line of every bin/ executable' "" "$wrong"
  wrong=""
  for file in $(bin_executables); do
    grep -qE '^set -uo pipefail|^set -euo pipefail' "$file" || wrong="$wrong ${file#"$H"/}"
  done
  t_eq "H-3 every bin/ executable sets strict mode" "" "$wrong"
}

# ---- H-4 ----------------------------------------------------------------------------------------------------
check_function_references() {
  local file name count unused="" total=0
  for file in $(bin_shell_files); do
    grep -oE '^[A-Za-z_][A-Za-z0-9_]*\(\)' "$file" | sed 's/()$//' | sed "s|^|$file |"
  done >"$TMPH/functions.list"
  : >"$TMPH/bin-text"
  find "$H/bin" -type f -exec cat {} + >>"$TMPH/bin-text"
  while read -r file name; do
    total=$((total + 1))
    count="$(grep -ow -- "$name" "$TMPH/bin-text" | wc -l | tr -d ' ')"
    [ "$count" -ge "$MIN_FUNCTION_REFERENCES" ] || unused="$unused ${file#"$H"/}:$name"
  done <"$TMPH/functions.list"
  t_eq "H-4 every function defined under bin/ is referenced at least twice ($total functions)" "" "$unused"
}

# ---- H-5 ----------------------------------------------------------------------------------------------------
check_no_hooks_or_line_ranges() {
  local hits scope
  hits="$(grep -rnE -- "$HOOK_REGEX" "$H/bin" 2>/dev/null)"
  t_eq "H-5 no RW_GH_RO / RW_GIT_RO / RW_SLEEP under bin/" "" "$hits"
  hits="$(grep -rnE -- "$HOOK_REGEX" "$H/opencode" "$H/claude" "$H/common" "$H/docs" "$H/README.md" 2>/dev/null | grep -v '/extensions/pr-team-review/tests/')"
  t_eq "H-5 the hook names appear in no agent, skill or doc" "" "$hits"
  scope="$(find "$H/bin" -type f) $H/tests/run-all.sh"
  # shellcheck disable=SC2086
  hits="$(grep -nE -- "$SED_RANGE_REGEX" $scope 2>/dev/null)"
  t_eq "H-5 no hard-coded sed -n 'a,bp' line range under bin/ or in run-all.sh" "" "$hits"
}

# ---- H-6 ----------------------------------------------------------------------------------------------------
check_no_heredoc_programs() {
  t_eq "H-6 no awk/jq program in a read -r -d '' heredoc under bin/" "" "$(grep -rnE -- "$HEREDOC_PROGRAM_REGEX" "$H/bin" 2>/dev/null)"
  t_ok "H-6 the awk/jq program files exist (bin/awk, bin/jq)" test -n "$(ls "$H"/bin/awk/*.awk "$H"/bin/jq/*.jq 2>/dev/null)"
  t_eq "H-6 every awk and jq program file starts with a header comment" "" "$(
    for file in "$H"/bin/awk/*.awk "$H"/bin/jq/*.jq; do
      head -1 "$file" | grep -q '^#' || printf ' %s' "${file#"$H"/}"
    done
  )"
}

# ---- H-7 ----------------------------------------------------------------------------------------------------
check_retired_shared() {
  local hits
  t_ok "H-7 common/skills/shared/ is gone" test ! -e "$H/common/skills/sha""red"
  t_ok "H-7 no conventions.md anywhere in the harness" test -z "$(find "$H" -name "conventi""ons.md" ! -path '*/.git/*')"
  hits="$(find "$H" -type f ! -path '*/.git/*' ! -name test-hygiene.sh ! -name check-wiring.sh -exec grep -lE -- "$OLD_SHARED_REGEX|$OLD_CONVENTIONS_REGEX" {} + 2>/dev/null)"
  t_eq "H-7 nothing references the old shared/ folder or conventions.md" "" "$hits"
  t_eq "H-7 no leftover work-package fixture folder or old fake-gh folder under tests/" "" "$(ls -d "$H"/tests/fixtures/wp* "$H"/tests/fake-gh 2>/dev/null)"
}

# ---- H-8 ----------------------------------------------------------------------------------------------------
header_block() { # header_block FILE → the contiguous # block after the shebang, `# ` stripped
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"
}

check_help_for_every_executable() {
  local file name expected
  for file in $(bin_executables); do
    name="$(basename "$file")"
    t_run -- "$file" --help
    t_rc "H-8 $name --help exits 0" 0
    expected="$(header_block "$file")"
    t_eq "H-8 $name --help prints exactly its header block" "$expected" "$T_OUT"
    t_eq "H-8 $name --help is free of side effects (no stderr)" "" "$T_ERR"
    t_run -- "$file" -h
    t_rc "H-8 $name -h exits 0" 0
  done
}

main() {
  TMPH="$(t_tmp)"
  check_id_leaks
  check_shebangs
  check_main_last
  check_function_references
  check_no_hooks_or_line_ranges
  check_no_heredoc_programs
  check_retired_shared
  check_help_for_every_executable
  t_done
}

main "$@"

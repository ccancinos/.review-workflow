# perm-lib.sh — OpenCode permission matcher used by tests/test-permissions.sh and tests/check-wiring.sh.
# Sourced; defines rules_of, wild_match, decide (needs RULES_DIR holding "<agent>.rules" files).
#
# Mirrors opencode's `util/wildcard.ts` + `permission/index.ts` for ONE command node:
#   * `*` matches any text (spaces included); the whole command must match;
#   * a trailing ` *` also matches the bare command (`ls *` matches `ls`);
#   * the LAST matching rule wins; no match → `ask`.
# Bash 3.2 compatible.

PERM_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# rules_of FILE → "<pattern>\t<action>" per line, in file order (the `permission.bash` map only)
rules_of() {
  awk -f "$PERM_LIB_DIR/rules.awk" "$1"
}

# wild_match PATTERN COMMAND → 0 when matched (bash `case` glob == opencode wildcard for our patterns)
wild_match() {
  local pattern="$1" command_text="$2" bare_command
  # shellcheck disable=SC2254
  case "$command_text" in $pattern) return 0 ;; esac
  case "$pattern" in
    *" *")
      bare_command="${pattern% \*}"
      [ "$command_text" = "$bare_command" ] && return 0
      ;;
  esac
  return 1
}

# decide AGENT COMMAND → allow|deny|ask (last matching rule wins)
decide() {
  local agent="$1" command_text="$2" pattern action result="ask"
  while IFS="$(printf '\t')" read -r pattern action; do
    [ -n "$pattern" ] || continue
    if wild_match "$pattern" "$command_text"; then result="$action"; fi
  done <"$RULES_DIR/$agent.rules"
  printf '%s' "$result"
}

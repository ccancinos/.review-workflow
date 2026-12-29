# permissions/rules.awk — input: an OpenCode agent file (frontmatter with a `permission.bash` map).
# Output: one `<pattern><TAB><action>` line per rule of the bash map, in file order.
/^---[ \t]*$/ { frontmatter_fences++; next }
frontmatter_fences == 1 && /^  bash:[ \t]*$/ { in_bash = 1; next }
frontmatter_fences == 1 && in_bash && /^    "/ {
  rule_line = $0
  sub(/^    "/, "", rule_line)
  rule_action = rule_line
  sub(/^.*": */, "", rule_action)
  rule_pattern = rule_line
  sub(/": *[a-z]+[ \t]*$/, "", rule_pattern)
  printf "%s\t%s\n", rule_pattern, rule_action
  next
}
frontmatter_fences == 1 && in_bash && !/^    / { in_bash = 0 }

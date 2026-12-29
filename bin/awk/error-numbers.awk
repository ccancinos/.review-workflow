# error-numbers.awk — the highest error number and fix number already used in a file.
# Run: rw_awk error-numbers.awk <context.md|final-review.md>
# Input : a document that holds error records; code fences are skipped.
# Output: one line `<error number> <fix number>` (0 when none): the highest `### E<n> · …` header and the
#         highest `  - [ ] <n> [auto|you] …` / `  - [x] <n> [auto|you] …` fix line (resolved fixes count).

BEGIN {
  last_error_number = 0
  last_fix_number = 0
}

{
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  if ($0 ~ /^### E[0-9]+ ·/) {
    number = substr($2, 2) + 0
    if (number > last_error_number) last_error_number = number
  } else if ($0 ~ /^  - \[[ x]\] [0-9]+ \[(auto|you)\]/) {
    text = $0
    sub(/^  - \[[ x]\] /, "", text)
    number = text + 0
    if (number > last_fix_number) last_fix_number = number
  }
}

END {
  print last_error_number, last_fix_number
}

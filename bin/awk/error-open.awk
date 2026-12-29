# error-open.awk — the unresolved fixes of a document.
# Run: rw_awk error-open.awk <context.md|final-review.md>
# Input : a document that holds error records; code fences are skipped.
# Output: one line `<n> [auto|you] <text>` per `  - [ ] <n> [auto|you] <text>` fix line, in file order.

{
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  if ($0 ~ /^  - \[ \] [0-9]+ \[(auto|you)\] /) {
    text = $0
    sub(/^  - \[ \] /, "", text)
    print text
  }
}

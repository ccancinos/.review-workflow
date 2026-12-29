# paths-target-match.awk — does a final-review.md name a target slug.
# Run: rw_awk paths-target-match.awk -v slug=<slug> <final-review.md>
# Input : a final-review.md; code fences are skipped.
# Output: nothing. Exit status 0 when a `- target: <slug> · …` line (or the bare `- target: <slug>`) names
#         the slug exactly, 1 when none does.

BEGIN {
  found = 0
}

{
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  if (md_target($0, target) && target["slug"] == slug) {
    found = 1
    exit
  }
}

END {
  exit (found ? 0 : 1)
}

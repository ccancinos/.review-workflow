# error-resolve.awk — mark one open fix of a document as done.
# Run: RW_ERROR_FIX_NUMBER=<n> RW_ERROR_FIX_STAMP=<timestamp> [RW_ERROR_FIX_NOTE=<text>] \
#        rw_awk error-resolve.awk <context.md|final-review.md>
# Input : a document that holds error records; code fences are skipped. The values travel in the
#         environment because `-v` would process backslash escapes of the note.
# Output: the whole document on stdout; the first open fix `  - [ ] <n> [auto|you] <text>` becomes
#         `  - [x] <n> [auto|you] <text> — resolved <timestamp>[: <note>]`.
# Exit  : 0 when a fix was marked, 1 when fix <n> is not open.

BEGIN {
  fix_number = ENVIRON["RW_ERROR_FIX_NUMBER"]
  fix_note = ENVIRON["RW_ERROR_FIX_NOTE"]
  fix_stamp = ENVIRON["RW_ERROR_FIX_STAMP"]
  open_fix_pattern = "^  - \\[ \\] " fix_number " \\[(auto|you)\\] "
  resolved = 0
}

{
  if (md_fence($0)) {
    print
    next
  }
  if (!MD_IN_FENCE && !resolved && $0 ~ open_fix_pattern) {
    sub(/^  - \[ \]/, "  - [x]")
    $0 = $0 " — resolved " fix_stamp (fix_note != "" ? ": " fix_note : "")
    resolved = 1
  }
  print
}

END {
  exit (resolved ? 0 : 1)
}

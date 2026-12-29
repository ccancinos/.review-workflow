# error-insert.awk — add an error record at the end of the `## Errors` section of a document.
# Run: rw_awk error-insert.awk -v record_file=<file holding the record> <context.md|final-review.md>
# Input : an existing document; the `## Errors` heading is found outside code fences.
# Output: the whole document on stdout with the record added after the last non-blank line of the section
#         (before the next `## ` heading), separated from the text above by one blank line. A document
#         without an `## Errors` section gets one appended at its end.

# Last non-blank line of the Errors section (its heading line when the section is empty).
function section_last_line(   position, last) {
  last = errors_line
  for (position = errors_line + 1; position <= NR && !is_heading[position]; position++) {
    if (lines[position] ~ /[^[:space:]]/) last = position
  }
  return last
}

BEGIN {
  errors_line = 0
}

{
  lines[NR] = $0
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  section = md_section($0)
  if (section != "") {
    is_heading[NR] = 1
    if (errors_line == 0 && section == "Errors") errors_line = NR
  }
}

END {
  last = (errors_line > 0) ? section_last_line() : NR
  for (position = 1; position <= last; position++) print lines[position]
  print ""
  if (errors_line == 0) {
    print "## Errors"
    print ""
  }
  while ((getline record_line < record_file) > 0) print record_line
  close(record_file)
  for (position = last + 1; position <= NR; position++) print lines[position]
}

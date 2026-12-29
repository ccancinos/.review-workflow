# results-append.awk — adds one line to the `## Publish results` section of final-review.md.
# Input : final-review.md
# Env   : RW_PUBLISH_RESULT_LINE="- 2026-12-08T11:05 · acme-web-87 · review <url> · …" (read verbatim, no escape processing)
# Output: the whole document with the line appended after the last non-blank line of `## Publish results`.
#         A missing section is created before `## Errors`, or at the end of the document without one.
# Exit: 0.

BEGIN { result_line = ENVIRON["RW_PUBLISH_RESULT_LINE"] }

{ document[NR] = $0 }

END {
  for (number = 1; number <= NR; number++) {
    if (document[number] == "## Publish results" && !results_heading) results_heading = number
    if (document[number] == "## Errors" && !errors_heading) errors_heading = number
  }
  if (results_heading) append_to_section()
  else if (errors_heading) create_before_errors()
  else create_at_end()
}

function print_range(first, last,   number) {
  for (number = first; number <= last; number++) print document[number]
}

function has_text(text) {
  return text ~ /[^[:space:]]/
}

function append_to_section(   section_end, last_text, number) {
  section_end = NR
  for (number = results_heading + 1; number <= NR; number++) {
    if (document[number] ~ /^## /) { section_end = number - 1; break }
  }
  last_text = results_heading
  for (number = results_heading + 1; number <= section_end; number++) {
    if (has_text(document[number])) last_text = number
  }
  print_range(1, last_text)
  print result_line
  print_range(last_text + 1, NR)
}

function create_before_errors() {
  print_range(1, errors_heading - 1)
  if (errors_heading > 1 && has_text(document[errors_heading - 1])) print ""
  print "## Publish results"
  print result_line
  print ""
  print_range(errors_heading, NR)
}

function create_at_end() {
  print_range(1, NR)
  if (NR > 0 && has_text(document[NR])) print ""
  print "## Publish results"
  print result_line
}

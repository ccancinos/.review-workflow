# accounting-places.awk — the line-level places of the findings of ONE reviewer report.
# Run: rw_awk accounting-places.awk -v unit=<unit> <report.md>
# Input : a reviewer report; code fences are skipped.
# Output: one TSV record per place on stdout:
#           R <TAB> <unit>:<id> <TAB> <slug> <TAB> <path> <TAB> <side> <TAB> <lines>
#         Harness reports: the `- Location:` / `- Also at:` lines of each `### <id> · <severity>` finding
#         under `## Findings` whose level is `line`. History (v8) reports: the rows of the
#         `## Findings at a glance` table become H<N>; the slug comes from the unit (`history@<slug>`),
#         a side that is neither RIGHT nor LEFT becomes `*` (matches any side). File and PR level places
#         are never printed. Nothing for a report whose status is skipped(...) or failed(...).

function is_number(text) {
  return text ~ /^[0-9]+$/
}

function add_place(id, slug, path, side, lines) {
  place_count++
  places[place_count] = unit ":" id "\t" slug "\t" path "\t" side "\t" lines
}

# Table columns: # | Priority | Kind | File | start_line | line | side | ...
function add_glance_row(cells,   path, first_line, last_line, side, lines) {
  if (cells["count"] < 7 || !is_number(cells[1])) return
  path = cells[4]
  first_line = cells[5]
  last_line = cells[6]
  side = cells[7]
  if (path == "" || path == "—" || path == "-") return
  if (!is_number(first_line) && !is_number(last_line)) return
  if (is_number(first_line) && is_number(last_line) && first_line + 0 != last_line + 0) {
    lines = first_line "-" last_line
  } else {
    lines = is_number(last_line) ? last_line : first_line
  }
  if (side != "RIGHT" && side != "LEFT") side = "*"
  add_place("H" cells[1], glance_slug, path, side, lines)
}

BEGIN {
  status = ""
  in_findings = 0
  in_glance = 0
  current_id = ""
  place_count = 0
  glance_slug = "*"
  if (index(unit, "@") > 0) glance_slug = substr(unit, index(unit, "@") + 1)
}

{
  line = $0
  if (md_fence(line)) next
  if (MD_IN_FENCE) next
  token = md_status(line)
  if (status == "" && token != "") {
    status = token
    next
  }
  section = md_section(line)
  if (section != "") {
    in_findings = (section == "Findings")
    in_glance = (section == "Findings at a glance")
    current_id = ""
    next
  }
  if (in_glance && md_table_row(line, cells)) {
    add_glance_row(cells)
    next
  }
  if (line ~ /^### /) {
    current_id = ""
    if (in_findings && md_report_finding(line, finding) && finding["style"] == "harness") current_id = finding["id"]
    next
  }
  if (current_id == "" || !md_location(line, location)) next
  if (location["level"] == "line") {
    add_place(current_id, location["slug"], location["path"], location["side"], location["lines"])
  }
}

END {
  if (status ~ /^(skipped|failed)\(/) exit 0
  for (position = 1; position <= place_count; position++) print "R\t" places[position]
}

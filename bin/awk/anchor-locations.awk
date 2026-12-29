# anchor-locations.awk — the structure review-anchor.sh check needs from a run, through lib-md.awk.
# Input : mode locations — proposed-review.md or final-review.md
#         mode targets   — context.md (the `## Targets` table)
# Output: mode locations — one TSV line per `Location:` / `Also at:` line that is in scope, empty values `-`:
#             index  item  decision  kind  slug  path  side  lines  level  anchor_state  anchor_values  anchor_raw
#           item = item number; decision = `item` (proposed) or the decision of the final item; kind = Location |
#           Also-at; level = line | file | pr | invalid; anchor_state = valid | corrected | unresolved |
#           outside-diff | chosen | n/a | unknown | `-` (no Anchor line); anchor_values = from,to (corrected) ·
#           candidates (unresolved) · lines (chosen). The `Quote:` lines of location <index> are written to
#           <quote_dir>/q.<index> (the file exists even without a quote).
#           In a final-review.md only items decided publish-new or question are in scope.
#         mode targets — one TSV line per target: slug  type  repo  base_sha  head_sha  diff
# Variables (-v): mode (locations | targets) · kind (proposed | final, locations) · quote_dir (locations)

BEGIN {
  if (mode == "") mode = "locations"
  location_count = 0
  location_open = 0
  item_number = ""
  item_decision = ""
  in_scope = 1
  in_targets = 0
}

function dash(text) {
  return (text == "") ? "-" : md_tsv(text)
}

function flush_location() {
  if (!location_open) return
  close(quote_path)
  printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", location_count, dash(item_number), dash(item_decision), \
    location["kind"], dash(location["slug"]), dash(location["path"]), dash(location["side"]), dash(location["lines"]), \
    location["level"], dash(anchor_state), dash(anchor_values), dash(anchor_raw)
  location_open = 0
}

# Start the location described by the parsed fields (the previous one is written first).
function open_location(parsed,   field) {
  flush_location()
  if (!in_scope) return
  for (field in parsed) location[field] = parsed[field]
  location_count++
  location_open = 1
  anchor_state = ""
  anchor_values = ""
  anchor_raw = ""
  quote_path = quote_dir "/q." location_count
  printf "" > quote_path
}

function start_item(number, decision, scope) {
  flush_location()
  item_number = number
  item_decision = decision
  in_scope = scope
}

# A review item header changes the current item: returns 1 when the line was a header.
function item_header(line) {
  if (md_section(line) != "") {
    start_item("", "", 1)
    return 1
  }
  if (kind == "proposed" && md_proposed_item(line, header)) {
    start_item(header["number"], "item", 1)
    return 1
  }
  if (kind == "final" && substr(line, 1, 4) == "### ") {
    if (md_final_item(line, header)) {
      start_item(header["number"], header["decision"], (header["decision"] == "publish-new" || header["decision"] == "question"))
    } else {
      start_item("", "", 0)
    }
    return 1
  }
  return 0
}

function locations_line(line) {
  if (item_header(line)) return
  if (md_location(line, parsed_location)) {
    open_location(parsed_location)
    return
  }
  if (!location_open) return
  if (md_quote(line, quote)) {
    print quote["text"] > quote_path
    return
  }
  if (md_anchor(line, anchor)) {
    anchor_state = anchor["state"]
    anchor_values = anchor["values"]
    anchor_raw = anchor["raw"]
    return
  }
  if (substr(line, 1, 2) != "  " && line != "") flush_location()
}

function targets_line(line,   section) {
  section = md_section(line)
  if (section != "") {
    in_targets = (section == "Targets")
    return
  }
  if (in_targets && md_table_row(line, cells)) {
    if (cells[1] == "slug" || cells[1] == "") return
    printf "%s\t%s\t%s\t%s\t%s\t%s\n", dash(cells[1]), dash(cells[2]), dash(cells[3]), dash(cells[5]), dash(cells[6]), dash(cells[14])
  }
}

{
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  if (mode == "targets") targets_line($0)
  else locations_line($0)
}

END {
  flush_location()
}

# final-items.awk — records of the run documents that `gh-publish` reads. Run it with
#   rw_awk final-items.awk [-v document=final|context|report] FILE
# Input : document=final (default) <run>/final-review.md · document=context <run>/context.md ·
#         document=report one reviewer report of <run>/reviewers/
# Output: one tab-separated record per line; every free text is escaped with md_tsv (backslash, tab and
#         newline as \\ \t \n), so a record is always one line.
#   final   ST status-text                                   first `- status:` line (e.g. confirmed 2026-12-08T11:02)
#           T  slug type repo number head role own publish   one per `- target:` line (type: pr|branch|wip)
#           P  slug decision                                 one per entry of `## PR decisions`
#           PB slug text-line                                one per line of the entry's `- Body:`
#           I  number fp decision slug posting in_reply_to comment_id emoji     one per item of `## Decisions`
#           L  number index kind slug path side lines level state values        locations of the item (index 1..n)
#           B  number index text-line                        body of a location; index 0 = body under the item
#           X  line-number message                           a `###` header of those two sections that no grammar accepts
#   context A  slug account author                           one per row of the `## Targets` table
#   report  F  finding-id                                    one per finding header (`S1`, `H3`, …)
# Every item (I, its L and B records) is printed once the item ends, so the records of one item are
# contiguous and in file order.
# Exit: 0 (the program never fails on malformed input; it reports it with X records).

BEGIN {
  OFS = "\t"
  if (document == "") document = "final"
  section = ""
  block = ""
  collecting = 0
  body_wanted = 0
  status_seen = 0
  item_open = 0
  location_count = 0
}

{
  line = $0
  sub(/\r$/, "", line)
  if (document == "context") context_line(line)
  else if (document == "report") report_line(line)
  else final_line(line)
}

END {
  if (document == "final") {
    if (collecting) finish_body()
    end_block()
  }
}

# Prints the first WIDTH fields (the record type counts as one) joined by tabs.
function emit(width, record_type, first, second, third, fourth, fifth, sixth, seventh, eighth, ninth, tenth,   fields, index_field, record) {
  fields[1] = record_type; fields[2] = first; fields[3] = second; fields[4] = third; fields[5] = fourth
  fields[6] = fifth; fields[7] = sixth; fields[8] = seventh; fields[9] = eighth; fields[10] = ninth; fields[11] = tenth
  record = fields[1]
  for (index_field = 2; index_field <= width; index_field++) record = record OFS fields[index_field]
  print record
}

function strip_indent(text, width,   leading) {
  leading = md_indent(text)
  if (leading > width) leading = width
  return substr(text, leading + 1)
}

# ---- context.md --------------------------------------------------------------------------------------
function context_line(text,   cells, column, name) {
  if (md_fence(text) || MD_IN_FENCE) return
  name = md_section(text)
  if (name != "") {
    in_targets = (name == "Targets")
    header_seen = 0
    return
  }
  if (!in_targets || !md_table_row(text, cells)) return
  if (!header_seen) {
    for (column = 1; column <= cells["count"]; column++) {
      if (cells[column] == "slug") slug_column = column
      if (cells[column] == "account") account_column = column
      if (cells[column] == "author") author_column = column
    }
    header_seen = 1
    return
  }
  if (slug_column > 0) emit(4, "A", md_tsv(cells[slug_column]), md_tsv(cells[account_column]), md_tsv(cells[author_column]))
}

# ---- reviewer report ---------------------------------------------------------------------------------
function report_line(text,   finding) {
  if (md_fence(text) || MD_IN_FENCE) return
  if (md_report_finding(text, finding)) emit(2, "F", finding["id"])
}

# ---- final-review.md ---------------------------------------------------------------------------------
function final_line(text,   name) {
  if (collecting) { body_content(text); return }
  if (body_wanted && body_start(text)) return
  if (md_fence(text) || MD_IN_FENCE) return
  name = md_section(text)
  if (name != "") {
    end_block()
    section = name
    return
  }
  if (!status_seen && md_status(text) != "") {
    status_seen = 1
    emit(2, "ST", md_tsv(md_status(text)))
    return
  }
  if (target_line(text)) return
  if (section == "PR decisions") pr_decision_line(text)
  else if (section == "Decisions") item_line(text)
}

function target_line(text,   target) {
  if (!md_target(text, target)) return 0
  emit(9, "T", target["slug"], target["type"], target["repo"], target["number"], target["head"], target["role"], target["own"], target["publish"])
  return 1
}

function malformed_header(text) {
  emit(3, "X", NR, md_tsv("not a valid decision header: " text))
}

function pr_decision_line(text,   decision) {
  if (md_pr_decision(text, decision)) {
    end_block()
    block = "pr"
    block_slug = decision["slug"]
    emit(3, "P", decision["slug"], decision["decision"])
    return
  }
  if (substr(text, 1, 4) == "### ") { end_block(); malformed_header(text); return }
  if (block == "pr") body_header(text)
}

function item_line(text,   item, location, anchor) {
  if (md_final_item(text, item)) {
    end_block()
    block = "item"
    start_item(item)
    return
  }
  if (substr(text, 1, 4) == "### ") { end_block(); malformed_header(text); return }
  if (block != "item") return
  if (md_location(text, location)) { add_location(location); return }
  if (location_count > 0 && md_anchor(text, anchor)) {
    location_state[location_count] = anchor["state"]
    location_values[location_count] = anchor["values"]
    return
  }
  body_header(text)
}

function start_item(item) {
  item_open = 1
  item_number = item["number"]
  item_fp = item["fp"]
  item_decision = item["decision"]
  item_slug = item["slug"]
  item_posting = item["posting"]
  item_in_reply_to = item["in_reply_to"]
  item_comment_id = item["comment_id"]
  item_emoji = item["emoji"]
  location_count = 0
  split("", body_lines_count)
}

function add_location(location) {
  location_count++
  location_kind[location_count] = location["kind"]
  location_slug[location_count] = location["slug"]
  location_path[location_count] = location["path"]
  location_side[location_count] = location["side"]
  location_lines[location_count] = location["lines"]
  location_level[location_count] = location["level"]
  location_state[location_count] = ""
  location_values[location_count] = ""
}

# `- Body:` header: text on the line itself, or a fenced block that follows.
function body_header(text,   inline) {
  if (md_body_open(text) < 0) return
  body_target = "item"
  body_index = 0
  if (block == "pr") body_target = "pr"
  else if (md_indent(text) > 0 && location_count > 0) body_index = location_count
  inline = md_body_inline(text)
  if (inline != "") { add_body_line(inline); return }
  body_wanted = 1
}

# After a body header: skip blank lines, then expect the opening fence. Returns 1 when it used the line.
function body_start(text) {
  if (md_trim(text) == "") return 1
  body_wanted = 0
  if (!md_fence(text)) return 0
  if (MD_IN_FENCE) {
    collecting = 1
    body_indent = MD_FENCE_INDENT
  } else {
    add_body_line(one_line_fence(text))
  }
  return 1
}

function one_line_fence(text,   trimmed) {
  trimmed = md_trim(text)
  if (length(trimmed) > 6 && trimmed ~ /^```.+```$/) return substr(trimmed, 4, length(trimmed) - 6)
  return ""
}

function body_content(text) {
  if (md_fence(text)) { finish_body(); return }
  add_body_line(strip_indent(text, body_indent))
}

function finish_body() {
  collecting = 0
  body_wanted = 0
}

function add_body_line(text) {
  if (body_target == "pr") {
    emit(3, "PB", block_slug, md_tsv(text))
    return
  }
  body_lines_count[body_index]++
  body_lines[body_index, body_lines_count[body_index]] = text
}

function end_block(   index_location) {
  if (block == "item" && item_open) {
    emit(9, "I", item_number, item_fp, item_decision, item_slug, item_posting, item_in_reply_to, item_comment_id, item_emoji)
    for (index_location = 1; index_location <= location_count; index_location++) {
      emit(11, "L", item_number, index_location, location_kind[index_location], location_slug[index_location], md_tsv(location_path[index_location]), location_side[index_location], location_lines[index_location], location_level[index_location], location_state[index_location], location_values[index_location])
      print_body(index_location)
    }
    print_body(0)
  }
  item_open = 0
  block = ""
  location_count = 0
  split("", body_lines_count)
}

function print_body(index_location,   index_line) {
  for (index_line = 1; index_line <= body_lines_count[index_location]; index_line++) {
    emit(4, "B", item_number, index_location, md_tsv(body_lines[index_location, index_line]))
  }
}

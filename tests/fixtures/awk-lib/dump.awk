# dump.awk — test driver for bin/awk/lib-md.awk: runs ONE parser over every line of the input.
# Usage : awk -f lib-md.awk -f dump.awk -v parser=NAME -v keys="key1 key2 …" FILE
# Parsers with an array print   <line number> TAB key=value TAB key=value …   for the lines that match
#   (report_finding, location, quote, anchor, proposed_item, final_item, pr_decision, target, sources,
#   discarded, table_row).
# The others print what the function returns:
#   fence        <line number> TAB <returned> TAB <MD_IN_FENCE> [TAB indent=<n> len=<n> on an opening line]
#   section      <line number> TAB <name>            status  <line number> TAB <token>   (matching lines only)
#   body_open    <line number> TAB open=<indent> TAB inline=<text>   (lines where md_body_open >= 0)
#   tsv          md_tsv of every line, then md_tsv of "a" newline "b"
#   scan         findings of a report outside code fences: <number> TAB id TAB severity TAB where
#   final_scan   one tagged record per recognized line of a final-review.md, code fences skipped

function emit_fields(fields,   count, names, index_name, text) {
  count = split(keys, names, " ")
  text = NR
  for (index_name = 1; index_name <= count; index_name++) {
    text = text "\t" names[index_name] "=" fields[names[index_name]]
  }
  print text
}

function scan_report(line) {
  if (md_fence(line)) return
  if (MD_IN_FENCE) return
  if (md_report_finding(line, FINDING)) {
    printf "%d\t%s\t%s\t%s\n", NR, FINDING["id"], FINDING["severity"], FINDING["where"]
  }
}

function scan_final(line,   token, opened) {
  if (md_fence(line)) return
  if (MD_IN_FENCE) return
  token = md_status(line)
  if (token != "") { printf "%d\tS\t%s\n", NR, token; return }
  token = md_section(line)
  if (token != "") { printf "%d\tH\t%s\n", NR, token; return }
  if (md_target(line, TARGET)) { printf "%d\tT\t%s\t%s\n", NR, TARGET["slug"], TARGET["type"]; return }
  if (md_pr_decision(line, PRDEC)) { printf "%d\tP\t%s\t%s\n", NR, PRDEC["slug"], PRDEC["decision"]; return }
  if (md_final_item(line, ITEM)) { printf "%d\tI\t%s\t%s\t%s\n", NR, ITEM["number"], ITEM["decision"], ITEM["slug"]; return }
  if (md_location(line, LOCATION)) { printf "%d\tL\t%s\t%s\t%s\n", NR, LOCATION["kind"], LOCATION["slug"], LOCATION["lines"]; return }
  if (md_quote(line, QUOTE)) { printf "%d\tQ\t%s\n", NR, QUOTE["text"]; return }
  if (md_anchor(line, ANCHOR)) { printf "%d\tA\t%s\n", NR, ANCHOR["state"]; return }
  opened = md_body_open(line)
  if (opened >= 0) printf "%d\tB\t%d\n", NR, opened
}

parser == "fence" {
  returned = md_fence($0)
  text = NR "\t" returned "\t" (MD_IN_FENCE + 0)
  if (returned && MD_IN_FENCE) text = text "\tindent=" MD_FENCE_INDENT " len=" MD_FENCE_LENGTH
  print text
  next
}
parser == "section" { token = md_section($0); if (token != "") print NR "\t" token; next }
parser == "status" { token = md_status($0); if (token != "") print NR "\t" token; next }
parser == "body_open" {
  opened = md_body_open($0)
  if (opened >= 0) print NR "\topen=" opened "\tinline=" md_body_inline($0)
  next
}
parser == "tsv" { print md_tsv($0); next }
parser == "scan" { scan_report($0); next }
parser == "final_scan" { scan_final($0); next }
parser == "report_finding" { if (md_report_finding($0, FIELDS)) emit_fields(FIELDS); next }
parser == "location" { if (md_location($0, FIELDS)) emit_fields(FIELDS); next }
parser == "quote" { if (md_quote($0, FIELDS)) emit_fields(FIELDS); next }
parser == "anchor" { if (md_anchor($0, FIELDS)) emit_fields(FIELDS); next }
parser == "proposed_item" { if (md_proposed_item($0, FIELDS)) emit_fields(FIELDS); next }
parser == "final_item" { if (md_final_item($0, FIELDS)) emit_fields(FIELDS); next }
parser == "pr_decision" { if (md_pr_decision($0, FIELDS)) emit_fields(FIELDS); next }
parser == "target" { if (md_target($0, FIELDS)) emit_fields(FIELDS); next }
parser == "sources" { if (md_sources($0, FIELDS)) emit_fields(FIELDS); next }
parser == "discarded" { if (md_discarded($0, FIELDS)) emit_fields(FIELDS); next }
parser == "table_row" { if (md_table_row($0, FIELDS)) emit_fields(FIELDS); next }
END { if (parser == "tsv") print md_tsv("a" "\n" "b") }

# clear-arrays.awk — test program for lib-md.awk: every array parser must empty its array and return 0
# on a line that does not match. Output: <function> TAB <return value> TAB <number of keys left>.
function leftover(ARR,   key, count) {
  count = 0
  for (key in ARR) count++
  return count
}

function stale(ARR) {
  ARR["stale"] = "x"
}

BEGIN {
  line = "plain text, no parser matches this"
  stale(R); returned = md_report_finding(line, R); print "md_report_finding\t" returned "\t" leftover(R)
  stale(R); returned = md_location(line, R); print "md_location\t" returned "\t" leftover(R)
  stale(R); returned = md_quote(line, R); print "md_quote\t" returned "\t" leftover(R)
  stale(R); returned = md_anchor(line, R); print "md_anchor\t" returned "\t" leftover(R)
  stale(R); returned = md_proposed_item(line, R); print "md_proposed_item\t" returned "\t" leftover(R)
  stale(R); returned = md_final_item(line, R); print "md_final_item\t" returned "\t" leftover(R)
  stale(R); returned = md_pr_decision(line, R); print "md_pr_decision\t" returned "\t" leftover(R)
  stale(R); returned = md_target(line, R); print "md_target\t" returned "\t" leftover(R)
  stale(R); returned = md_sources(line, R); print "md_sources\t" returned "\t" leftover(R)
  stale(R); returned = md_discarded(line, R); print "md_discarded\t" returned "\t" leftover(R)
  stale(R); returned = md_table_row(line, R); print "md_table_row\t" returned "\t" leftover(R)
}

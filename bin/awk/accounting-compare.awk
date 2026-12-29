# accounting-compare.awk — which line-level places of a cited finding did an item drop or downgrade.
# Run: rw_awk accounting-compare.awk <records>
# Input : TSV records in any order (the other record kinds of accounting-proposed.awk are ignored):
#           S <TAB> <item> <TAB> <ref>                                       cited source
#           R <TAB> <ref> <TAB> <slug> <TAB> <path> <TAB> <side> <TAB> <lines>   line-level place of a finding
#           I <TAB> <item> <TAB> <slug> <TAB> <path> <TAB> <side> <TAB> <lines> <TAB> <level>   place of an item
#         The slug and the side of an R record may be `*` (matches any).
# Output: `dropped: <entry>, <entry>` and/or `downgraded: <entry>, …` (each only when not empty), where an
#         entry is `#<item> <ref> → <slug> · <path> · <side> · <lines>` and `-` stands for an any-side place.
#         dropped    = the item carries no place for it; downgraded = the item keeps it only at file or PR level.
#         A place is kept when an item place has the same slug, path and side and its line range overlaps.

function range_start(range,   bounds) {
  split(range, bounds, "-")
  return bounds[1] + 0
}

function range_end(range,   bounds, count) {
  count = split(range, bounds, "-")
  return bounds[count] + 0
}

# Fields of an item place record: slug path side lines level.
function place_state(item, slug, path, side, lines,   position, state, fields) {
  state = "dropped"
  for (position = 1; position <= item_place_count[item]; position++) {
    split(item_places[item, position], fields, "\t")
    if (slug != "*" && fields[1] != slug) continue
    if (fields[5] == "pr") {
      if (state == "dropped") state = "downgraded"
      continue
    }
    if (fields[2] != path) continue
    if (fields[5] == "file") {
      if (state == "dropped") state = "downgraded"
      continue
    }
    if (fields[5] != "line") continue
    if (side != "*" && fields[3] != side) continue
    if (range_start(fields[4]) <= range_end(lines) && range_start(lines) <= range_end(fields[4])) return "ok"
  }
  return state
}

function append_entry(list, entry) {
  return list (list == "" ? "" : ", ") entry
}

BEGIN {
  FS = "\t"
  citation_count = 0
}

$1 == "S" {
  citation_count++
  cited_items[citation_count] = $2
  cited_refs[citation_count] = $3
}

$1 == "R" {
  finding_place_count[$2]++
  finding_places[$2, finding_place_count[$2]] = $3 "\t" $4 "\t" $5 "\t" $6
}

$1 == "I" {
  item_place_count[$2]++
  item_places[$2, item_place_count[$2]] = $3 "\t" $4 "\t" $5 "\t" $6 "\t" $7
}

END {
  dropped_list = ""
  downgraded_list = ""
  for (citation = 1; citation <= citation_count; citation++) {
    item = cited_items[citation]
    ref = cited_refs[citation]
    for (position = 1; position <= finding_place_count[ref]; position++) {
      split(finding_places[ref, position], place, "\t")
      state = place_state(item, place[1], place[2], place[3], place[4])
      if (state == "ok") continue
      entry = "#" item " " ref " → " place[1] " · " place[2] " · " (place[3] == "*" ? "-" : place[3]) " · " place[4]
      if (entry in seen) continue
      seen[entry] = 1
      if (state == "dropped") dropped_list = append_entry(dropped_list, entry)
      else downgraded_list = append_entry(downgraded_list, entry)
    }
  }
  if (dropped_list != "") print "dropped: " dropped_list
  if (downgraded_list != "") print "downgraded: " downgraded_list
}

# accounting-proposed.awk — what proposed-review.md cites, discards and places.
# Run: rw_awk accounting-proposed.awk proposed-review.md
# Input : proposed-review.md; code fences are skipped.
# Output: TSV records on stdout, in file order:
#           S <TAB> <item> <TAB> <ref>                       a source cited by an item (`- Sources:`)
#           U <TAB> <item>                                   an item with no source ref at all
#           D <TAB> <ref>                                    a ref under `## Discarded` / `## Hidden`
#           I <TAB> <item> <TAB> <slug> <TAB> <path> <TAB> <side> <TAB> <lines> <TAB> <level>
#                                                            a `- Location:` / `- Also at:` place of an item
#         A `- Location:` line without five segments is not a place and is not printed.

function close_item() {
  if (item != "" && !has_sources) print "U\t" item
  item = ""
  has_sources = 0
}

BEGIN {
  in_discarded = 0
  item = ""
  has_sources = 0
}

{
  line = $0
  if (md_fence(line)) next
  if (MD_IN_FENCE) next
  section = md_section(line)
  if (section != "") {
    close_item()
    in_discarded = (section ~ /^(Discarded|Hidden)/)
    next
  }
  if (md_proposed_item(line, proposed)) {
    close_item()
    item = proposed["number"]
    next
  }
  if (line ~ /^#### /) {
    close_item()
    next
  }
  if (in_discarded) {
    if (md_discarded(line, discarded)) print "D\t" discarded["ref"]
    next
  }
  if (item == "") next
  if (md_location(line, location)) {
    if (location["level"] != "invalid") {
      print "I\t" item "\t" location["slug"] "\t" location["path"] "\t" location["side"] "\t" location["lines"] "\t" location["level"]
    }
    next
  }
  if (md_sources(line, sources)) {
    for (position = 1; position <= sources["count"]; position++) print "S\t" item "\t" sources[position]
    if (sources["count"] > 0) has_sources = 1
  }
}

END {
  close_item()
}

# lint-internal-ids.awk — finds internal references in text that is about to be published.
# Input : the visible text, one text per run (hidden `<!-- rw:… -->` markers already removed)
# Args  : -v item_numbers="3 4"       display numbers of the items of this run (a bare #n is refused only for these)
#         -v finding_ids="H1 S1"      finding ids of the reviewer reports of this run (refused only when they match)
# Output: one `class<TAB>token` line per violation, in text order. Classes:
#           fingerprint · source-ref · item-ref · design-id · marker        always refused
#           finding-id · item-number                                        refused only for this run's ids
#         Qualified references (`owner/repo#87`), permalinks and look-alikes ("S3 bucket", `#87`) pass.
# Exit: 0 (the violations are the output).

BEGIN {
  OFS = "\t"
  split(item_numbers, item_list, " ")
  for (position in item_list) is_item_number[item_list[position]] = 1
  split(finding_ids, finding_list, " ")
  for (position in finding_list) is_finding_id[finding_list[position]] = 1
  FINGERPRINT = "fp-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]"
  SOURCE_REF = "[a-z][a-z0-9-]*(@[a-z0-9-]+)?:[A-Z][0-9]+"
  ITEM_WORDING = "[Ii]tems? #?[0-9]+"
  DESIGN_ID = "(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+|AF-[0-9]+)"
  FINDING_ID = "[A-Z][0-9]+"
  BARE_NUMBER = "#[0-9]+"
}

{
  text = $0
  sub(/\r$/, "", text)
  gsub(/https?:\/\/[^ \t)>]+/, " ", text)
  if (index(text, "<!--") > 0) print "marker", "<!--"
  scan(text, FINGERPRINT, "fingerprint", "word")
  scan(text, SOURCE_REF, "source-ref", "word")
  scan(text, ITEM_WORDING, "item-ref", "word")
  scan(text, DESIGN_ID, "design-id", "word")
  scan(text, FINDING_ID, "finding-id", "finding")
  scan(text, BARE_NUMBER, "item-number", "number")
}

function word_character(character) {
  return character != "" && character ~ /[A-Za-z0-9_]/
}

# A bare #n counts as a bare number only when it is not part of a qualified reference or a path.
function reference_character(character) {
  return character != "" && character ~ /[A-Za-z0-9_.\/-]/
}

# Reports every occurrence of the regular expression `core` whose neighbours satisfy `check`.
function scan(text, core, class, check,   offset, start, size, token, before, after) {
  offset = 1
  while (offset <= length(text) && match(substr(text, offset), core)) {
    start = offset + RSTART - 1
    size = RLENGTH
    token = substr(text, start, size)
    before = (start > 1) ? substr(text, start - 1, 1) : ""
    after = substr(text, start + size, 1)
    if (accepted(check, token, before, after)) {
      print class, token
      offset = start + size
    } else {
      offset = start + 1
    }
  }
}

function accepted(check, token, before, after) {
  if (check == "number") {
    if (reference_character(before) || word_character(after)) return 0
    return (substr(token, 2) in is_item_number)
  }
  if (word_character(before) || word_character(after)) return 0
  if (check == "finding") return (token in is_finding_id)
  return 1
}

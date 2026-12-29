# numbered-diff.awk — numbered view of a raw patch (formats/numbered-diff.md).
# Input : the raw patch (file argument), loaded together with patch-parse.awk (rw_diff_awk).
# Output: the numbered diff on stdout: header line, `=== <path>  (<kind>)` markers, hunk headers verbatim and
#         `<left> <right> |<marker> <text>` lines.
# Environment: RW_DIFF_HEADER      the complete first output line
#              RW_DIFF_UNAVAILABLE optional file listing, one path per line, the files whose patch GitHub did
#                                  not return; they are marked `patch unavailable`, and the ones the raw patch
#                                  does not mention are appended at the end in list order

BEGIN {
  print ENVIRON["RW_DIFF_HEADER"]
  unavailable_file = ENVIRON["RW_DIFF_UNAVAILABLE"]
  unavailable_count = 0
  if (unavailable_file != "") {
    while ((getline entry < unavailable_file) > 0) {
      sub(/\r$/, "", entry)
      if (entry != "" && !(entry in is_unavailable)) {
        is_unavailable[entry] = 1
        unavailable_count++
        unavailable_order[unavailable_count] = entry
      }
    }
    close(unavailable_file)
  }
}

function on_file(kind, old_path, new_path,   suffix) {
  seen_path[new_path] = 1
  suffix = (new_path in is_unavailable) ? ", patch unavailable" : ""
  if (kind == "renamed" && old_path != new_path && old_path != "") {
    print "=== " old_path " → " new_path "  (renamed" suffix ")"
  } else {
    print "=== " new_path "  (" kind suffix ")"
  }
}

function on_hunk(header, old_start, old_count, new_start, new_count) {
  print header
}

function on_line(old_number, new_number, marker, text) {
  printf "%6s %6s |%s %s\n", old_number, new_number, marker, text
}

function on_no_newline(text) {
  printf "%6s %6s |%s\n", "", "", text
}

function on_file_end() {
}

END {
  patch_finish()
  for (entry_index = 1; entry_index <= unavailable_count; entry_index++) {
    entry = unavailable_order[entry_index]
    if (!(entry in seen_path)) print "=== " entry "  (modified, patch unavailable)"
  }
}

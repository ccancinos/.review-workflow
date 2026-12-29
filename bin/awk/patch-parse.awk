# patch-parse.awk — streaming parser for a unified diff in git format. Functions plus ONE rule that reads
# every input line. Shared by numbered-diff.awk and anchor-resolve.awk (see rw_diff_awk in lib/rw-diff.sh):
#   awk -f lib-md.awk -f <program>.awk -f patch-parse.awk … <patch>
# Input : a raw patch (`diff --git` blocks; rename, binary and no-newline markers understood).
# Output: none by itself; it calls the callbacks the program defines:
#   on_file(kind, old_path, new_path)   once per file, when its header is complete
#                                       (kind: modified | added | deleted | renamed | binary — no lines)
#   on_hunk(header, old_start, old_count, new_start, new_count)
#   on_line(old_number, new_number, marker, text)
#                                       marker is " " (context), "-" (deleted: old_number only) or "+" (added:
#                                       new_number only); the number that does not apply is ""
#   on_no_newline(text)                 a `\ No newline at end of file` line
#   on_file_end()
# The program calls patch_finish() at the start of its END block. The prefix patch_ belongs to this file.

function patch_start_file(line,   rest, rest_length, half, old_name, new_name, split_at) {
  patch_in_file = 1
  patch_reported = 0
  patch_in_hunk = 0
  patch_kind = "modified"
  patch_binary = 0
  patch_skip_binary = 0
  patch_old = ""
  patch_new = ""
  rest = substr(line, 12)
  rest_length = length(rest)
  if (rest_length >= 5 && (rest_length - 5) % 2 == 0) {
    half = (rest_length - 5) / 2
    old_name = substr(rest, 3, half)
    new_name = substr(rest, 6 + half, half)
    if (substr(rest, 1, 2) == "a/" && substr(rest, 3 + half, 3) == " b/" && old_name == new_name) {
      patch_old = old_name
      patch_new = new_name
      return
    }
  }
  split_at = index(rest, " b/")
  if (split_at > 0) {
    patch_old = substr(rest, 1, split_at - 1)
    sub(/^a\//, "", patch_old)
    patch_new = substr(rest, split_at + 3)
  }
}

function patch_kind_name() {
  return patch_binary ? "binary — no lines" : patch_kind
}

function patch_report_file() {
  if (patch_in_file && !patch_reported) {
    patch_reported = 1
    on_file(patch_kind_name(), patch_old, patch_new)
  }
}

function patch_end_file() {
  if (patch_in_file) {
    patch_report_file()
    on_file_end()
  }
  patch_in_file = 0
}

function patch_finish() {
  patch_end_file()
}

function patch_start_hunk(line,   fields, old_range, new_range, parts, old_start, old_count, new_start, new_count) {
  split(line, fields, " ")
  old_range = fields[2]
  new_range = fields[3]
  sub(/^-/, "", old_range)
  sub(/^\+/, "", new_range)
  old_start = old_range
  old_count = 1
  if (index(old_range, ",") > 0) {
    split(old_range, parts, ",")
    old_start = parts[1]
    old_count = parts[2]
  }
  new_start = new_range
  new_count = 1
  if (index(new_range, ",") > 0) {
    split(new_range, parts, ",")
    new_start = parts[1]
    new_count = parts[2]
  }
  old_start += 0
  old_count += 0
  new_start += 0
  new_count += 0
  patch_report_file()
  patch_in_hunk = 1
  patch_old_left = old_count
  patch_new_left = new_count
  patch_old_number = old_start
  patch_new_number = new_start
  on_hunk(line, old_start, old_count, new_start, new_count)
}

function patch_hunk_line(line,   marker) {
  marker = substr(line, 1, 1)
  if (marker == "+") {
    on_line("", patch_new_number, "+", substr(line, 2))
    patch_new_number++
    patch_new_left--
  } else if (marker == "-") {
    on_line(patch_old_number, "", "-", substr(line, 2))
    patch_old_number++
    patch_old_left--
  } else {
    on_line(patch_old_number, patch_new_number, " ", substr(line, 2))
    patch_old_number++
    patch_new_number++
    patch_old_left--
    patch_new_left--
  }
}

function patch_header_line(line,   name) {
  if (patch_skip_binary) return
  if (substr(line, 1, 13) == "new file mode") {
    patch_kind = "added"
  } else if (substr(line, 1, 17) == "deleted file mode") {
    patch_kind = "deleted"
  } else if (substr(line, 1, 12) == "rename from ") {
    patch_old = substr(line, 13)
    patch_kind = "renamed"
  } else if (substr(line, 1, 10) == "rename to ") {
    patch_new = substr(line, 11)
    patch_kind = "renamed"
  } else if (substr(line, 1, 13) == "Binary files ") {
    patch_binary = 1
  } else if (line == "GIT binary patch") {
    patch_binary = 1
    patch_skip_binary = 1
  } else if (substr(line, 1, 4) == "--- ") {
    name = substr(line, 5)
    sub(/\t.*$/, "", name)
    if (substr(name, 1, 2) == "a/") patch_old = substr(name, 3)
  } else if (substr(line, 1, 4) == "+++ ") {
    name = substr(line, 5)
    sub(/\t.*$/, "", name)
    if (substr(name, 1, 2) == "b/") patch_new = substr(name, 3)
  }
}

{
  patch_text = $0
  if (substr(patch_text, 1, 11) == "diff --git ") {
    patch_end_file()
    patch_start_file(patch_text)
    next
  }
  if (!patch_in_file) next
  if (patch_in_hunk) {
    if (substr(patch_text, 1, 1) == "\\") {
      on_no_newline(patch_text)
      next
    }
    if (patch_old_left > 0 || patch_new_left > 0) {
      patch_hunk_line(patch_text)
      next
    }
    patch_in_hunk = 0
  }
  if (substr(patch_text, 1, 3) == "@@ ") {
    patch_start_hunk(patch_text)
    next
  }
  patch_header_line(patch_text)
}

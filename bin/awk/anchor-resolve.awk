# anchor-resolve.awk — resolve one finding location against a raw patch (formats/location.md).
# Input : the raw patch (file argument), loaded together with lib-md.awk and patch-parse.awk (rw_diff_awk).
# Output: mode resolve  — ONE tab-separated line  state path side lines candidates note  (empty values are `-`);
#                         state: valid | corrected | unresolved | outside-diff
#         mode has-line — nothing; exit status 0 when the side line RW_DIFF_LINES of RW_DIFF_PATH is a line of the diff
# Environment: RW_DIFF_MODE        resolve (default) | has-line
#              RW_DIFF_PATH        path of the file
#              RW_DIFF_SIDE        RIGHT | LEFT
#              RW_DIFF_LINES       <n> or <n>-<m> (has-line: <n>)
#              RW_DIFF_QUOTE_FILE  file with the quoted line(s), one per line (resolve only; may be empty)
#              RW_DIFF_REPO, RW_DIFF_SHA   optional: permalink in the note of `outside-diff`
# Whitespace runs and the edges of the quote and of the source lines are normalized before comparing.

BEGIN {
  mode = ENVIRON["RW_DIFF_MODE"]
  path = ENVIRON["RW_DIFF_PATH"]
  side_name = ENVIRON["RW_DIFF_SIDE"]
  side_key = (side_name == "RIGHT") ? "R" : "L"
  lines_spec = ENVIRON["RW_DIFF_LINES"]
  if (index(lines_spec, "-") > 0) {
    split(lines_spec, bounds, "-")
    span_start = bounds[1] + 0
    span_end = bounds[2] + 0
  } else {
    span_start = lines_spec + 0
    span_end = span_start
  }
  file_count = 0
  hunk_count = 0
  if (mode != "has-line") load_quote(ENVIRON["RW_DIFF_QUOTE_FILE"])
}

function normalize_text(text) {
  gsub(/[ \t\r]+/, " ", text)
  return md_trim(text)
}

function load_quote(quote_file,   text, first_line) {
  quote_count = 0
  while ((getline text < quote_file) > 0) quote_lines[++quote_count] = normalize_text(text)
  close(quote_file)
  while (quote_count > 0 && quote_lines[quote_count] == "") quote_count--
  while (quote_count > 0 && quote_lines[1] == "") {
    for (first_line = 1; first_line < quote_count; first_line++) quote_lines[first_line] = quote_lines[first_line + 1]
    quote_count--
  }
}

function on_file(kind, old_path, new_path) {
  file_count++
  file_old[file_count] = old_path
  file_new[file_count] = new_path
  line_count[file_count, "R"] = 0
  line_count[file_count, "L"] = 0
}

function on_hunk(header, old_start, old_count, new_start, new_count) {
  hunk_count++
  hunk_file[hunk_count] = file_count
  hunk_old_start[hunk_count] = old_start
  hunk_old_count[hunk_count] = old_count
  hunk_new_start[hunk_count] = new_start
  hunk_new_count[hunk_count] = new_count
}

function on_line(old_number, new_number, marker, text,   key, number) {
  if (marker == "-") {
    key = "L"
    number = old_number
  } else {
    key = "R"
    number = new_number
  }
  line_count[file_count, key]++
  line_number[file_count, key, line_count[file_count, key]] = number
  line_text[file_count, key, number] = normalize_text(text)
}

function on_no_newline(text) {
}

function on_file_end() {
}

# 1 when the quote starts at line `start` of side `key` in file `file_number`.
function quote_matches_at(file_number, key, start,   offset, cell) {
  if (quote_count == 0) return 0
  for (offset = 0; offset < quote_count; offset++) {
    cell = file_number SUBSEP key SUBSEP (start + offset)
    if (!(cell in line_text)) return 0
    if (line_text[cell] != quote_lines[offset + 1]) return 0
  }
  return 1
}

function line_in_hunk(file_number, key, number,   hunk_index) {
  for (hunk_index = 1; hunk_index <= hunk_count; hunk_index++) {
    if (hunk_file[hunk_index] != file_number) continue
    if (key == "R" && number >= hunk_new_start[hunk_index] && number < hunk_new_start[hunk_index] + hunk_new_count[hunk_index]) return 1
    if (key == "L" && number >= hunk_old_start[hunk_index] && number < hunk_old_start[hunk_index] + hunk_old_count[hunk_index]) return 1
  }
  return 0
}

function span_text(first_line) {
  return (span_end > span_start) ? (first_line "-" (first_line + (span_end - span_start))) : first_line ""
}

function emit(state, state_path, lines, candidates, note) {
  printf "%s\t%s\t%s\t%s\t%s\t%s\n", state, md_tsv(state_path), side_name, lines, candidates, md_tsv(note)
}

function permalink(   repo, sha) {
  repo = ENVIRON["RW_DIFF_REPO"]
  sha = ENVIRON["RW_DIFF_SHA"]
  if (sha == "") return "-"
  if (repo != "") return "https://github.com/" repo "/blob/" sha "/" path "#L" span_start "-L" span_end
  return path "@" substr(sha, 1, 7) ":" span_start "-" span_end
}

# Files named `path` (new or old name): same_files[1..same_count], is_same[file]; their matches: match_lines[1..match_count].
function collect_same_file_matches(   file_number, line_index, number) {
  same_count = 0
  for (file_number = 1; file_number <= file_count; file_number++) {
    if (file_new[file_number] == path || file_old[file_number] == path) {
      same_files[++same_count] = file_number
      is_same[file_number] = 1
    }
  }
  match_count = 0
  for (file_number = 1; file_number <= same_count; file_number++) {
    for (line_index = 1; line_index <= line_count[same_files[file_number], side_key]; line_index++) {
      number = line_number[same_files[file_number], side_key, line_index]
      if (quote_matches_at(same_files[file_number], side_key, number)) match_lines[++match_count] = number
    }
  }
}

# 1 when a state was emitted for the matches inside the stated file.
function resolve_in_same_file(   span_limit, match_index, candidates) {
  span_limit = (span_end > span_start + quote_count - 1) ? span_end : span_start + quote_count - 1
  if (quote_count > 0) {
    for (match_index = 1; match_index <= match_count; match_index++) {
      if (match_lines[match_index] >= span_start && match_lines[match_index] + quote_count - 1 <= span_limit) {
        emit("valid", path, lines_spec, "-", "-")
        return 1
      }
    }
  }
  if (match_count == 1) {
    emit("corrected", path, span_text(match_lines[1]), "-", "-")
    return 1
  }
  if (match_count >= 2) {
    candidates = match_lines[1]
    for (match_index = 2; match_index <= match_count; match_index++) candidates = candidates "," match_lines[match_index]
    emit("unresolved", path, lines_spec, candidates, "-")
    return 1
  }
  return 0
}

# 1 when a state was emitted for the matches in the other files of the same diff.
function resolve_in_other_files(   file_number, line_index, number, other_matches, other_file, other_line, note) {
  other_matches = 0
  for (file_number = 1; file_number <= file_count; file_number++) {
    if (file_number in is_same) continue
    for (line_index = 1; line_index <= line_count[file_number, side_key]; line_index++) {
      number = line_number[file_number, side_key, line_index]
      if (quote_matches_at(file_number, side_key, number)) {
        other_matches++
        other_file = file_number
        other_line = number
      }
    }
  }
  if (other_matches == 1) {
    note = (file_new[other_file] != path) ? ("path " path " → " file_new[other_file]) : "-"
    emit("corrected", file_new[other_file], span_text(other_line), "-", note)
    return 1
  }
  if (other_matches >= 2) {
    emit("unresolved", path, lines_spec, "none", "-")
    return 1
  }
  return 0
}

function resolve(   index_file, inside) {
  collect_same_file_matches()
  if (resolve_in_same_file()) return
  if (resolve_in_other_files()) return
  inside = 0
  for (index_file = 1; index_file <= same_count; index_file++) {
    if (line_in_hunk(same_files[index_file], side_key, span_start)) inside = 1
  }
  if (inside) emit("unresolved", path, lines_spec, "none", "-")
  else emit("outside-diff", path, lines_spec, "-", permalink())
}

# 0 (true for the shell) when side line `span_start` of `path` is a line of the diff.
function line_present(   file_number) {
  for (file_number = 1; file_number <= file_count; file_number++) {
    if (file_new[file_number] != path && file_old[file_number] != path) continue
    if ((file_number SUBSEP side_key SUBSEP span_start) in line_text) return 1
  }
  return 0
}

END {
  patch_finish()
  if (mode == "has-line") exit (line_present() ? 0 : 1)
  resolve()
}

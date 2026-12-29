# remove-persona-block.awk — drop the managed persona block from AGENTS.md / CLAUDE.md.
# Input : one markdown file; run it as  awk -v begin_marker=<line> -v end_marker=<line> -f remove-persona-block.awk FILE
#         (the harness scripts run it through `rw_awk`, which also loads lib-md.awk; it is not needed here).
# Output: the file without the lines from begin_marker to end_marker (inclusive). When the line just
#         before the block is blank (the separator link.sh adds), that one blank line goes too. A block
#         that is never closed is dropped up to the end of the file. Every other line is kept as is.

{ source_line[NR] = $0 }

END {
  kept_count = 0
  for (line_number = 1; line_number <= NR; line_number++) {
    if (source_line[line_number] == begin_marker) {
      if (kept_count > 0 && kept_line[kept_count] == "") kept_count--
      while (line_number <= NR && source_line[line_number] != end_marker) line_number++
      continue
    }
    kept_line[++kept_count] = source_line[line_number]
  }
  for (line_number = 1; line_number <= kept_count; line_number++) print kept_line[line_number]
}

# stats.json -> summary.md (use with -r). Fixed section order, no timestamps
# other than the cursor, so identical stats give byte-identical output.
def cell: tostring | gsub("\\|"; "\\|");

"# PR review memory: \(.repo)",
"",
"- Cursor (last complete sync): \(.cursor)",
"- Memory as of: \(.as_of // "unknown")" + (if .as_of_source == "raw" then " (newest complete raw file; never synced)" else "" end),
"- Generated from: \(.generated_from.prs) PRs, \(.generated_from.comments) comments",
"",
"## Totals",
"",
"| Metric | Value |",
"|---|---|",
"| PRs | \(.totals.prs) |",
"| Human comments | \(.totals.human_comments) |",
"| Bot comments | \(.totals.bot_comments) |",
"| Active PRs (>= \(.totals.threshold) human comments) | \(.totals.active_prs) |",
"",
"## Conventional Comments labels",
"",
(if (.labels | length) == 0 then "No labelled comments." else
  ("| Label | Count |", "|---|---|", (.labels[] | "| \(.label) | \(.count) |"))
end),
"",
"## Blocking comments (newest \(.blocking | length))",
"",
(if (.blocking | length) == 0 then "No blocking comments." else
  (.blocking[] | "- \(.repo)#\(.number) · \(.author // "?") · \(.path // "(conversation)") · \(.at // "?"): \(.body)")
end),
"",
"## Hot spots (paths by human inline comments)",
"",
(if (.hot_spots | length) == 0 then "No inline comments." else
  ("| Path | Human comments | PRs |", "|---|---|---|",
   (.hot_spots[] | "| \(.path | cell) | \(.human_comments) | \(.prs) |"))
end)

# Per-repo status (use with -n -r).
#   --slurpfile info <per-repo info lines> --argjson stats <[{repo, prs, comments}]>
#   --argjson staleness H --argjson gen [<glob>...] --argjson legacy [<dir>...]
#   --argjson json 0|1 --arg data DIR
def runid: if . == null then null else gsub(":"; "") end;

($stats | map({key: .repo, value: .}) | from_entries) as $s
| [$info[]
   | . as $r
   | ($s[$r.repo] // {}) as $st
   | {repo, enabled, account, cursor,
      last_sync: .cursor,
      as_of, as_of_source,
      last_run: (if .newest_partial != null and (.cursor == null or .newest_partial > (.cursor | runid)) then "partial"
                 elif .cursor != null then "complete" else "none" end),
      last_partial: .newest_partial,
      prs: ($st.prs // 0), comments: ($st.comments // 0),
      freshness: (if .cursor == null then "never"
                  elif (now - (.cursor | fromdate)) > ($staleness * 3600) then "stale"
                  else "fresh" end)}] as $rows
| if $json == 1 then {data_dir: $data, staleness_hours: $staleness, generated_patterns: $gen, legacy_dirs: $legacy, repos: $rows}
  else
    (if ($rows | length) == 0 then "no repos configured"
     else
       ([["REPO", "ENABLED", "ACCOUNT", "CURSOR", "LAST_RUN", "PRS", "COMMENTS", "FRESHNESS"]]
        + ($rows | map([.repo, (.enabled | tostring), (.account // "-"), (.cursor // "never"), .last_run,
                        (.prs | tostring), (.comments | tostring), .freshness]))) as $t
       | ([range(0; 8) as $i | ($t | map(.[$i] | length) | max)]) as $w
       | "data dir: \($data)",
         ($t[] | [range(0; 8) as $i | .[$i] + (" " * ($w[$i] - (.[$i] | length) + 2))] | join("") | rtrimstr(" "))
     end),
    ($legacy[] | "legacy layout — delete and re-sync: \(.)")
  end

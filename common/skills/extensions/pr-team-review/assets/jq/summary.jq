# index.ndjson stream -> stats.json (deterministic, streaming: one PR at a time).
#
#   jq -n -c -L assets/jq --arg repo R --arg cursor C --argjson threshold 3 \
#      --arg as_of A --arg as_of_source cursor|raw|"" -f summary.jq index.ndjson
include "util";

def trim_blocking: sort_by([(.at // ""), .number, .id]) | reverse | .[0:50];

reduce inputs as $p (
  {prs: 0, comments: 0, human: 0, bot: 0, active: 0, labels: {}, blocking: [], paths: {}};
  ([$p.comments[] | select(.author_kind == "human")]) as $h
  | .prs += 1
  | .comments += ($p.comments | length)
  | .human += ($h | length)
  | .bot += (($p.comments | length) - ($h | length))
  | .active += (if ($h | length) >= $threshold then 1 else 0 end)
  | reduce ($h[] | .cc_label // empty) as $l (.; .labels[$l] += 1)
  | .blocking += [$h[] | select(.blocking == true)
      | {repo: $p.repo, number: $p.number, id, author, path, at, cc_label, body: (.body | oneline(200))}]
  | (if (.blocking | length) > 100 then .blocking |= trim_blocking else . end)
  | reduce ($h[] | select(.path != null) | .path) as $path (.; .paths[$path].comments += 1)
  | reduce ([$h[] | select(.path != null) | .path] | unique[]) as $path (.; .paths[$path].prs += 1)
)
| {
    repo: $repo,
    cursor: $cursor,
    as_of: (if $as_of == "" then null else $as_of end),
    as_of_source: (if $as_of_source == "" then null else $as_of_source end),
    generated_from: {prs: .prs, comments: .comments},
    totals: {prs: .prs, human_comments: .human, bot_comments: .bot, active_prs: .active, threshold: $threshold},
    labels: (.labels | to_entries | sort_by([-.value, .key]) | map({label: .key, count: .value})),
    blocking: (.blocking | trim_blocking),
    hot_spots: (.paths | to_entries | sort_by([-.value.comments, -.value.prs, .key]) | .[0:30]
                | map({path: .key, human_comments: .value.comments, prs: .value.prs}))
  }

# Merge canonical PR records: existing records first, then delta records, in
# run order. Scalars: last record wins. Comments: union by id, the later
# record wins on conflict (captures edits and resolved flips).
# first_seen_run is kept from the earliest record.
#
#   cat prs/<n>.json ... delta.ndjson | jq -nr -f assets/jq/merge.jq
#
# Output: "<number>\t<compact record>" per PR, number descending.
def union_comments($a; $b):
  ($a + $b) | reverse | unique_by(.id)
  | sort_by([(.at // ""), .kind, .id]);

reduce inputs as $r ({};
  ($r.number | tostring) as $k
  | .[$k] as $prev
  | .[$k] = (
      $r
      + {first_seen_run: ($prev.first_seen_run // $r.first_seen_run),
         comments: union_comments(($prev.comments // []); ($r.comments // []))}
    )
  | .[$k].human_comment_count = ([.[$k].comments[] | select(.author_kind == "human")] | length)
)
| to_entries | sort_by(-(.value.number)) | .[]
| "\(.value.number)\t\(.value | tojson)"

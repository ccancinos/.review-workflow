# Distinct PRs whose human comments match a term (use with -n -r).
#   --arg term T --argjson f <filters> --argjson limit N --argjson min M --argjson json 0|1
# Author replies (any comment by the PR author) and praise never count as
# matches (is_evidence in qfilters.jq). Labels are judged per segment at EVERY
# match of the term (seg_labels): a review summary counts when at least one
# match is not under a praise item, its `labels` hold every non-praise segment
# label (so an embedded `Nit:` reaches the tally even when the term first
# appears in an opening sentence) and it is blocking when any match sits under
# a blocking label.
# blocking_prs = PRs with a matching comment whose label at the match is
# "blocking": the comment's own label, or for a review with embedded labels the
# segment label at the first match (seg_label), so an unrelated blocking item
# in the same review does not count.
# The "likely team convention" line appears only when prs >= min_recurring.
# by_pr is ordered by pr_date, newest first, and capped at --limit; each entry
# carries one matched snippet (from a blocking hit when there is one) so the
# term can be tightened without guessing.
include "util";
include "qfilters";

($f + {text: $term, bots: false}) as $g
| (reduce (inputs | select(pr_ok($g)) | . as $p
           | [.comments[] | select(comment_ok($g; $p)) | row($p)
              | . + {nonpraise: (seg_labels($term) | map(select(. != "praise")))}
              | . + {seg: (if (.nonpraise | index("blocking")) != null then "blocking" else (.nonpraise[0] // "praise") end)}
              | select(is_evidence($p; .seg))]
           | select(length > 0)
           | ((map(select(.seg == "blocking")) + .) | .[0]) as $pick
           | {repo: .[0].repo, number: .[0].number, pr_url: .[0].pr_url, pr_date: .[0].pr_date,
              pr_state: .[0].pr_state, hits: length, blocking: any(.[]; .seg == "blocking"),
              labels: (map(.nonpraise[]) | unique),
              snippet: ($pick.body | snippet_raw($term)), snippet_label: $pick.seg}) as $hit
    ({}; .["\($hit.repo)#\($hit.number)"] = $hit)) as $byk
| ($byk | [.[]]) as $hits
| ($hits | sort_by([(.pr_date // ""), .number]) | reverse) as $sorted
| {term: $term, prs: ($hits | length), blocking_prs: ([$hits[] | select(.blocking)] | length),
   min_recurring: $min, convention: (($hits | length) >= $min),
   by_pr: ($sorted[0:$limit] | map(.snippet |= snippet_fmt))}
| if $json == 1 then tojson
  else
    "recurring \"\(.term)\": \(.prs) distinct PRs, \(.blocking_prs) as blocking (min_recurring \(.min_recurring))",
    (if .prs == 0 then "no results"
     else
       "evidence (newest first):",
       (.by_pr[] | "  \(.repo)#\(.number) · \((.pr_date // "?")[0:10]) · \(.snippet_label) · \"\(.snippet)\""),
       (if .prs > (.by_pr | length) then "  (+\(.prs - (.by_pr | length)) more)" else empty end)
     end),
    (if .convention then "likely team convention: \(.prs) distinct PRs >= \(.min_recurring)" else empty end)
  end

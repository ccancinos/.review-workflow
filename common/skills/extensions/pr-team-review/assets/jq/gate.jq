# Raw envelope -> completeness verdict (use with -c).
# complete == every chunk collected == issueCount (and under the search cap)
#             and every nested totalCount satisfied after follow-ups.
include "nested";
(.followups // []) as $fu
| .chunks as $ch
| [$ch | pr_nodes[] | . as $p | missing($fu)[] | "\($p.number):\(.)"] as $missing
| {
    issueCount: ([$ch[].issueCount] | add // 0),
    collected: ([$ch[].collected] | add // 0),
    prs: ($ch | pr_nodes | length),
    pages: ([$ch[].pages] | add // 0),
    cost: (([$ch[].cost] | add // 0) + ([$fu[].pages[]?.data.rateLimit.cost // 0] | add // 0)),
    chunks: ($ch | length),
    bad_chunks: [$ch[] | select(.collected != .issueCount or .issueCount >= 1000 or (.overflow // false)) | "\(.from)..\(.to)"],
    followups: ($fu | length),
    missing: $missing
  }
| .complete = ((.bad_chunks | length) == 0 and (.missing | length) == 0)

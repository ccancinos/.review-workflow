# Bounded comment query over index.ndjson streams (use with -n -r).
#   --argjson f <filters> --argjson limit N --argjson json 0|1
# Text: 3 lines per row (header, clipped body, blank) => at most limit*3 lines.
# JSON: full rows (schema.md §8), body never clipped.
include "util";
include "qfilters";

[limit($limit; rows($f))] as $rows
| if $json == 1 then ($rows | tojson)
  elif ($rows | length) == 0 then "no results"
  else
    $rows[]
    | "\(.repo)#\(.number)"
      + (if .cc_label then " · \(.cc_label)" + (if .decoration then "(\(.decoration | join(", ")))" else "" end) else "" end)
      + " · \(.author // "?")"
      + (if .path then " · \(.path)" + (if .line then ":\(.line)" else "" end) else " · (\(.kind))" end)
      + (if .resolved == true then " · resolved" else "" end)
      + (if .reply_to != null then " · reply to \(.reply_to.author_kind)" else "" end),
      "  \(.body | oneline(300))",
      ""
  end

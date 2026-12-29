# payload-validate.jq — static checks of a publish payload (malformed payload and the payload-level guards).
# Input : the payload JSON (<run>/.scratch/payload.json)
# Args  : --arg run RUN_ID  (the run folder name; the payload must carry the same id)
# Output: one problem per line (raw strings); no output means the payload is well formed. Lines start with
#         `malformed payload:` (shape, markers) or `guard:` (REQUEST_CHANGES body, unresolved/outside-diff anchor).
# Needs jq 1.6 (no 1.7-only builtins; every `if` has an `else`).

def mk($w): "<!-- rw:\($run):\($w) -->";
def vis: gsub("<!-- rw:[^>]*-->"; "") | gsub("^[ \t\r\n]+"; "") | gsub("[ \t\r\n]+$"; "");
def num: (type == "number") and (. == floor) and (. > 0);
def pr_checks($i):
  (if (.slug | type) == "string" then .slug else "prs[\($i)]" end) as $s
  | [
      (if ((.slug | type) != "string") or ((.slug | test("^[a-z0-9][a-z0-9-]*$")) | not)
        then "malformed payload: \($s): slug is missing or invalid" else empty end),
      (if ((.decision | type) != "string") or (. as $q | ["COMMENT", "APPROVE", "REQUEST_CHANGES", "SKIP"] | index($q.decision) | not)
        then "malformed payload: \($s): decision must be COMMENT, APPROVE, REQUEST_CHANGES or SKIP" else empty end),
      (if .decision == "SKIP" or ((.decision | type) != "string") then empty else
        ( (if ((.repo | type) != "string") or ((.repo | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) | not)
            then "malformed payload: \($s): repo must be owner/repo" else empty end),
          (if (.number | num | not) then "malformed payload: \($s): number must be a positive integer" else empty end),
          (if ((.commit_id | type) != "string") or ((.commit_id | test("^[0-9a-f]{40}$")) | not)
            then "malformed payload: \($s): commit_id must be a 40-hex sha" else empty end),
          (if ((.account | type) != "string") or ((.account | test("^[A-Za-z0-9-]+$")) | not)
            then "malformed payload: \($s): account is missing or invalid" else empty end),
          (if (.body | type) != "string" then "malformed payload: \($s): body is missing"
           elif (.body | contains(mk("\($s):review"))) | not
             then "malformed payload: \($s): body has no hidden marker \(mk("\($s):review"))"
           elif .decision == "REQUEST_CHANGES" and ((.body | vis | length) == 0)
             then "guard: \($s): REQUEST_CHANGES needs a non-empty visible body"
           else empty end),
          ( (.comments // []) as $cs
            | if ($cs | type) != "array" then "malformed payload: \($s): comments must be an array" else
              ( range(0; $cs | length) as $ci | $cs[$ci] as $c
                | ([$cs[0:$ci][] | select(.item == $c.item)] | length + 1) as $k
                | ("\($s): comment[\($ci)]") as $w
                | ( (if ($c.item | num | not) then "malformed payload: \($w): item must be a positive integer" else empty end),
                    (if ($c.path | type) != "string" or ($c.path | length) == 0 then "malformed payload: \($w): path is missing" else empty end),
                    (if ["RIGHT", "LEFT"] | index($c.side) | not then "malformed payload: \($w): side must be RIGHT or LEFT" else empty end),
                    (if ($c.line | num | not) then "malformed payload: \($w): line must be a positive integer" else empty end),
                    (if $c.start_line != null and ($c.start_line | num | not) then "malformed payload: \($w): start_line must be null or a positive integer" else empty end),
                    (($c.anchor // "" | tostring | split(" ")[0]) as $a
                      | if $a == "unresolved" or $a == "outside-diff"
                          then "guard: \($w) (item \($c.item)) has anchor \($a) — unresolved or outside-diff anchors block publishing"
                        elif (["valid", "corrected", "chosen"] | index($a) | not)
                          then "malformed payload: \($w): anchor must be valid, corrected or chosen (got \($c.anchor | tojson))"
                        else empty end),
                    (if ($c.body | type) != "string" then "malformed payload: \($w): body is missing"
                     elif ($c.body | contains(mk("item-\($c.item):\($k)"))) | not
                       then "malformed payload: \($w): body has no hidden marker \(mk("item-\($c.item):\($k)"))"
                     else empty end) ) )
            end ),
          ( (.replies // []) as $rs
            | if ($rs | type) != "array" then "malformed payload: \($s): replies must be an array" else
              ( range(0; $rs | length) as $ri | $rs[$ri] as $r | ("\($s): reply[\($ri)]") as $w
                | ( (if ($r.item | num | not) then "malformed payload: \($w): item must be a positive integer" else empty end),
                    (if ($r.in_reply_to | num | not) then "malformed payload: \($w): in_reply_to must be a positive integer" else empty end),
                    (if ($r.body | type) != "string" then "malformed payload: \($w): body is missing"
                     elif ($r.body | contains(mk("item-\($r.item)"))) | not
                       then "malformed payload: \($w): body has no hidden marker \(mk("item-\($r.item)"))"
                     else empty end) ) )
            end ),
          ( (.reactions // []) as $xs
            | if ($xs | type) != "array" then "malformed payload: \($s): reactions must be an array" else
              ( range(0; $xs | length) as $xi | $xs[$xi] as $x | ("\($s): reaction[\($xi)]") as $w
                | ( (if ($x.comment_id | num | not) then "malformed payload: \($w): comment_id must be a positive integer" else empty end),
                    (if (["+1", "-1", "laugh", "confused", "heart", "hooray", "rocket", "eyes"] | index($x.content)) | not
                       then "malformed payload: \($w): content must be a GitHub reaction (+1, -1, laugh, confused, heart, hooray, rocket, eyes)" else empty end) ) )
            end )
        ) end)
    ];
[ (if .version != 1 then "malformed payload: version \(.version | tojson) is not supported (expected 1)" else empty end),
  (if ((.run | type) != "string") or .run != $run
    then "malformed payload: run \(.run | tojson) does not match the run folder '\($run)'" else empty end),
  (if ((.prs | type) != "array") or ((.prs | length) == 0) then "malformed payload: prs must be a non-empty array" else empty end),
  ( (.prs | if type == "array" then . else [] end) as $ps
    | range(0; $ps | length) as $i | $ps[$i]
    | if type != "object" then "malformed payload: prs[\($i)] is not an object" else pr_checks($i)[] end )
] | .[]

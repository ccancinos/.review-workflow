# Comment label parsing -> {cc_label, decoration, blocking}.
# The output field is cc_label because `label` is a reserved word in jq 1.7.
#
# 1. Conventional Comments: "label (dec1, dec2) (dec3): subject". Several
#    parenthesised groups are allowed; decorations are lowercased and merged.
#    blocking = "blocking" in decorations and not "non-blocking"; null when
#    there is no decoration.
# 2. Severity prefixes (not Conventional Comments), only when 1 does not match:
#      Blocker: / Blocking: / Critical:  -> issue, ["blocking"], blocking true
#      High: / Major:                    -> issue, ["high"],      blocking null
#      Medium: / Moderate:               -> suggestion, ["medium"], blocking null
#      Low: / Minor:                     -> suggestion, ["low"],  blocking false
#    Bold forms (**High:**, **Blocker**:) are accepted.
def cc_parse:
  (if type == "string" then . else "" end) as $b
  | ([$b | capture("\\A\\s*\\**(?<l>issue|nitpick|nit|suggestion|question|thought|praise|note|todo|chore|typo|polish)\\**\\s*(?<d>(?:\\([^)]*\\)\\s*)*)\\**\\s*:"; "i")] | first) as $m
  | ([$b | capture("\\A\\s*\\**(?<s>blocker|blocking|critical|high|major|medium|moderate|low|minor)\\**\\s*:"; "i")] | first) as $v
  | if $m != null then
      ($m.l | ascii_downcase | if . == "nit" then "nitpick" else . end) as $label
      | ([($m.d // "") | match("\\(([^)]*)\\)"; "g") | .captures[0].string | ascii_downcase | splits("[,\\s]+") | select(length > 0)]) as $deco
      | if ($deco | length) == 0 then {cc_label: $label, decoration: null, blocking: null}
        else {cc_label: $label, decoration: $deco,
              blocking: (($deco | index(["blocking"])) != null and ($deco | index(["non-blocking"])) == null)}
        end
    elif $v != null then
      ($v.s | ascii_downcase) as $s
      | if ($s == "blocker" or $s == "blocking" or $s == "critical") then {cc_label: "issue", decoration: ["blocking"], blocking: true}
        elif ($s == "high" or $s == "major") then {cc_label: "issue", decoration: ["high"], blocking: null}
        elif ($s == "medium" or $s == "moderate") then {cc_label: "suggestion", decoration: ["medium"], blocking: null}
        else {cc_label: "suggestion", decoration: ["low"], blocking: false}
        end
    else {cc_label: null, decoration: null, blocking: null}
    end;

# Report label of a canonical comment ("Raised as"): blocking when the
# Conventional Comment is blocking, else its cc_label; unlabelled reviews map
# their state (APPROVED -> approval, CHANGES_REQUESTED -> changes-requested,
# other -> review); any other unlabelled comment is "comment".
def comment_label:
  if .blocking == true then "blocking"
  elif .cc_label != null then .cc_label
  elif .kind == "review" then
    ({"APPROVED": "approval", "CHANGES_REQUESTED": "changes-requested"}[.state // ""] // "review")
  else "comment" end;

# Conventional Comments labels embedded in a (review summary) body: one match
# per line start, optionally behind a list marker (-, *, +, 1., 1)).
# Returns [{cc_label, decoration, blocking, offset}] in body order; offset =
# code-point offset of the line start. Lines inside ``` / ~~~ fences are
# skipped; quote lines (>) never match (the line must start with the label);
# severity prefixes (High:, Blocker:) are not scanned.
# One global regex pass over the body (compiling a regex per line made the
# 16x rebuild too slow); fence spans are computed only when a fence exists.
def cc_embedded:
  (if type == "string" then . else "" end) as $b
  | [$b | match("(?:\\A|\\n)[ \\t]*(?:[-*+]|\\d{1,3}[.)])?[ \\t]*\\**(?<l>issue|nitpick|nit|suggestion|question|thought|praise|note|todo|chore|typo|polish)\\**[ \\t]*(?<d>(?:\\([^)]*\\)[ \\t]*)*)\\**[ \\t]*:"; "gi")] as $ms
  | if ($ms | length) == 0 then []
    else
      (if ($b | contains("```")) or ($b | contains("~~~"))
       then [$b | match("(?:\\A|\\n)[ \\t]*(?:```|~~~)"; "g") | (if $b[.offset:(.offset + 1)] == "\n" then .offset + 1 else .offset end)]
       else [] end) as $fm
      | ([range(0; $fm | length; 2) | {a: $fm[.], b: ($fm[. + 1] // infinite)}]) as $spans
      | [$ms[]
         | {l: .captures[0].string, d: (.captures[1].string // "")} as $c
         | (if $b[.offset:(.offset + 1)] == "\n" then .offset + 1 else .offset end) as $off
         | select(any($spans[]; .a < $off and $off < .b) | not)
         | ($c.l | ascii_downcase | if . == "nit" then "nitpick" else . end) as $label
         | ([($c.d // "") | match("\\(([^)]*)\\)"; "g") | .captures[0].string | ascii_downcase | splits("[,\\s]+") | select(length > 0)]) as $deco
         | if ($deco | length) == 0
           then {cc_label: $label, decoration: null, blocking: null, offset: $off}
           else {cc_label: $label, decoration: $deco,
                 blocking: (($deco | index(["blocking"])) != null and ($deco | index(["non-blocking"])) == null),
                 offset: $off} end]
    end;

# payload-build.jq — the publish payload of a confirmed final-review.md.
# Input : raw text (jq -R -s) of the records printed by `final-items.awk` for final-review.md
# Args  : --arg run RUN_ID
#         --rawfile context_records TEXT   records printed by `final-items.awk -v document=context`
# Output: one JSON object {"payload": {...}, "problems": ["…"]}. `problems` lists everything that makes the
#         final review unpublishable (unknown or non-review slug, orphan item, unknown emoji, missing body …);
#         the caller refuses when it is not empty. The payload shape is `_shared/formats/publish-payload.md` §2.
# Rules : `_shared/formats/publish-payload.md` §3 (items to comments, bullets, replies, reactions) and §4 (markers).
# Needs jq 1.6 (no 1.7-only builtins; every `if` has an `else`).

# ---- records -----------------------------------------------------------------------------------------
def unescape: gsub("\\\\(?<c>[\\\\tn])"; if .c == "n" then "\n" elif .c == "t" then "\t" else "\\" end);
def parse_records: split("\n") | map(select(length > 0) | split("\t") | map(unescape));
def of_type($records; $type): $records | map(select(.[0] == $type));
def trim_block: sub("^\n+"; "") | sub("[ \t\r\n]+$"; "");
def body_text($records; $number; $index):
  of_type($records; "B") | map(select(.[1] == $number and .[2] == $index) | .[3]) | join("\n") | trim_block;

def marker($what): "<!-- rw:\($run):\($what) -->";
def with_marker($text; $what): (if $text == "" then "" else $text + "\n\n" end) + marker($what);

def reaction_content($emoji):
  if $emoji == "👍" then "+1"
  elif $emoji == "👎" then "-1"
  elif $emoji == "😄" then "laugh"
  elif $emoji == "😕" then "confused"
  elif ($emoji | startswith("❤")) then "heart"
  elif $emoji == "🎉" then "hooray"
  elif $emoji == "🚀" then "rocket"
  elif $emoji == "👀" then "eyes"
  else null end;

def bullet($text):
  ($text | split("\n")) as $lines
  | "- " + $lines[0] + ($lines[1:] | map("\n" + (if . == "" then "" else "  " + . end)) | join(""));

# ---- one item ----------------------------------------------------------------------------------------
# Line numbers of a line-level location: the chosen lines (one comment each) or the written line / range.
def line_targets($location):
  if $location[9] == "chosen" and $location[10] != ""
    then ($location[10] | split(",") | map({line: tonumber, start_line: null}))
  elif ($location[7] | test("^[0-9]+-[0-9]+$"))
    then ($location[7] | split("-") | [{line: (.[1] | tonumber), start_line: (.[0] | tonumber)}])
  elif ($location[7] | test("^[0-9]+$"))
    then [{line: ($location[7] | tonumber), start_line: null}]
  else [] end;

# What one location of a publish-new / question item contributes: comments, bullets, problems.
def place_contribution($records; $number; $location):
  body_text($records; $number; $location[2]) as $body
  | $location[5] as $path
  | if $body == "" then {comments: [], bullets: [], problems: ["item \($number): the location \($path) has no Body text"]}
    elif $location[8] == "line" then
      (line_targets($location)) as $targets
      | if ($targets | length) == 0
          then {comments: [], bullets: [], problems: ["item \($number): the lines `\($location[7])` of \($path) are not a line or a range"]}
          else {comments: ($targets | map({item: ($number | tonumber), path: $path, side: $location[6], line: .line, start_line: .start_line, anchor: $location[9], body: $body})),
                bullets: [], problems: []} end
    elif $location[8] == "file" then {comments: [], bullets: ["`\($path)` — \($body)"], problems: []}
    elif $location[8] == "pr" then {comments: [], bullets: [$body], problems: []}
    else {comments: [], bullets: [], problems: ["item \($number): a location line does not follow the grammar (level `\($location[8])`)"]} end;

def publish_contribution($records; $item):
  $item[1] as $number
  | (of_type($records; "L") | map(select(.[1] == $number)) | sort_by(.[2] | tonumber)) as $locations
  | ($locations | map(select(body_text($records; $number; .[2]) != "")) | length) as $with_body
  | (if $item[5] != "" then $item[5] elif $with_body > 1 then "per-place" else "single" end) as $posting
  | (if $posting == "single" then $locations[0:1] else $locations end) as $considered
  | if ($locations | length) == 0 then
      body_text($records; $number; "0") as $body
      | (if $body == "" then {comments: [], bullets: [], problems: ["item \($number): no location and no Body text"]}
         else {comments: [], bullets: [$body], problems: []} end)
    else
      ($considered | map(place_contribution($records; $number; .))) as $parts
      | {comments: ($parts | map(.comments) | add),
         bullets: ($parts | map(.bullets) | add),
         problems: ($parts | map(.problems) | add)}
    end
  | .comments |= (. as $list | [range(0; $list | length) as $position
                               | $list[$position] + {body: with_marker($list[$position].body; "item-\($number):\($position + 1)")}]);

def item_contribution($records; $item):
  ($item[1]) as $number
  | ($item[3]) as $decision
  | if $decision == "publish-new" or $decision == "question" then
      publish_contribution($records; $item) + {replies: [], reactions: []}
    elif $decision == "reply" then
      body_text($records; $number; "0") as $body
      | {comments: [], bullets: [], replies: [], reactions: [], problems: []}
      | if $item[6] == "" then .problems += ["item \($number): a reply needs `in_reply_to <comment id>` in its header"]
        elif $body == "" then .problems += ["item \($number): the reply has no Body text"]
        else .replies += [{item: ($number | tonumber), in_reply_to: ($item[6] | tonumber), body: with_marker($body; "item-\($number)")}] end
    elif ($decision | startswith("react-")) then
      reaction_content($item[8]) as $content
      | {comments: [], bullets: [], replies: [], reactions: [], problems: []}
      | if $item[7] == "" then .problems += ["item \($number): a reaction needs `comment <id>` in its header"]
        elif $content == null then .problems += ["item \($number): unknown reaction emoji \($item[8]) (use 👍 👎 😄 😕 ❤️ 🎉 🚀 👀)"]
        else .reactions += [{item: ($number | tonumber), comment_id: ($item[7] | tonumber), content: $content}] end
    else {comments: [], bullets: [], replies: [], reactions: [], problems: []} end;

def publishes($item): ($item[3] | . == "publish-new" or . == "question" or . == "reply" or startswith("react-"));

# ---- one PR ------------------------------------------------------------------------------------------
def review_body($summary; $bullets; $slug):
  ([$summary, ($bullets | map(bullet(.)) | join("\n"))] | map(select(. != "")) | join("\n\n")) as $visible
  | with_marker($visible; "\($slug):review");

def pr_entry($records; $targets; $accounts; $decision_record):
  $decision_record[1] as $slug
  | ($targets | map(select(.slug == $slug)) | .[0]) as $target
  | ($accounts[$slug] // {account: "", author: ""}) as $who
  | (of_type($records; "PB") | map(select(.[1] == $slug) | .[2]) | join("\n") | trim_block) as $summary
  | (of_type($records; "I") | map(select(.[4] == $slug)) | sort_by(.[1] | tonumber)) as $items
  | ($items | map(item_contribution($records; .))) as $parts
  | ($parts | map(.problems) | add // []) as $item_problems
  | ([ (if $target == null then "\($slug): no `- target: \($slug) · …` line in final-review.md"
        elif $target.type != "pr" then "\($slug): a \($target.type) target cannot be published (only pull requests)"
        elif $target.role != "review" then "\($slug): the target has role `\($target.role)`; only `review` targets are published"
        else empty end),
      (if $target != null and $decision_record[2] != "SKIP" and ($who.account == "" or $who.author == "")
        then "\($slug): the Targets table of context.md has no account or author for this target" else empty end)
    ] + (if $decision_record[2] == "SKIP" then [] else $item_problems end)) as $problems
  | {problems: $problems,
     entry: (if $decision_record[2] == "SKIP" then
        {repo: $target.repo, number: ($target.number | tonumber? // null), slug: $slug, commit_id: $target.head,
         account: $who.account, author: ($who.author | ltrimstr("@")), own: ($target.own == "yes"),
         decision: "SKIP", body: "", comments: [], replies: [], reactions: []}
      else
        {repo: $target.repo, number: ($target.number | tonumber? // null), slug: $slug, commit_id: $target.head,
         account: $who.account, author: ($who.author | ltrimstr("@")), own: ($target.own == "yes"),
         decision: $decision_record[2],
         body: review_body($summary; ($parts | map(.bullets) | add // []); $slug),
         comments: ($parts | map(.comments) | add // []),
         replies: ($parts | map(.replies) | add // []),
         reactions: ($parts | map(.reactions) | add // [])} end)};

# ---- whole review ------------------------------------------------------------------------------------
parse_records as $records
| ($context_records | parse_records) as $context
| (of_type($records; "T") | map({slug: .[1], type: .[2], repo: .[3], number: .[4], head: .[5], role: .[6], own: .[7], publish: .[8]})) as $targets
| (of_type($context; "A") | map({(.[1]): {account: .[2], author: .[3]}}) | add // {}) as $accounts
| of_type($records; "P") as $decisions
| ($decisions | map(.[1])) as $decided_slugs
| ($decisions | map(pr_entry($records; $targets; $accounts; .))) as $prs
| ([ (of_type($records; "X")[] | "final-review.md line \(.[1]): \(.[2])"),
     (if ($decisions | length) == 0 then "final-review.md has no entry under ## PR decisions" else empty end),
     (of_type($records; "I") | group_by(.[1])[] | select(length > 1) | "item \(.[0][1]) is defined more than once"),
     (of_type($records; "I")[] | select(publishes(.) and (.[4] as $slug | $decided_slugs | index($slug) | not))
        | "item \(.[1]): no `### \(.[4]) · <decision>` entry under ## PR decisions"),
     ($prs[].problems[])
   ]) as $problems
| {payload: {version: 1, run: $run, prs: ($prs | map(.entry))}, problems: $problems}

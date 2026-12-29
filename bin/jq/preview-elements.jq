# preview-elements.jq — human preview of a publish payload (full, or only what changed).
# Input : the payload JSON
# Args  : --arg run RUN_ID
#         --argjson previous '[]'            full preview
#         --slurpfile previous PREVIOUS.json  only the NEW / CHANGED / REMOVED elements since that payload
#           (`previous` is always an array: empty = no previous payload, else one payload object)
# Output: the preview text, one line per output line (raw strings). The caller appends `payload-sha256:`.
# Elements: the review of each PR, each line comment, each thread reply, each reaction; an element is
# identified by its key (slug, kind, item, index) and compared by its signature.
# Needs jq 1.6.

def elems:
  [ .prs[] as $p
    | ( {slug: $p.slug, key: "\($p.slug)|review", sig: [$p.decision, $p.commit_id, $p.body, $p.account],
         head: (if $p.decision == "SKIP" then "SKIP — nothing will be posted for this PR"
                else "REVIEW \($p.decision) · commit \(($p.commit_id // "")[0:7]) · account \($p.account) · \(($p.comments // []) | length) line comment(s)" end),
         body: (if $p.decision == "SKIP" then "" else ($p.body // "") end)} ),
      ( if $p.decision == "SKIP" then empty else
        ( ($p.comments // []) as $cs
          | range(0; $cs | length) as $i | $cs[$i] as $c
          | ([$cs[0:$i][] | select(.item == $c.item)] | length + 1) as $k
          | {slug: $p.slug, key: "\($p.slug)|comment|\($c.item)|\($k)",
             sig: [$c.path, $c.side, $c.line, $c.start_line, $c.anchor, $c.body],
             head: "LINE COMMENT item \($c.item) · \($c.path) · \($c.side) \(if $c.start_line != null then "\($c.start_line)-\($c.line)" else "\($c.line)" end) · anchor \($c.anchor)",
             body: ($c.body // "")} ),
        ( ($p.replies // [])[]
          | {slug: $p.slug, key: "\($p.slug)|reply|\(.item)", sig: [.in_reply_to, .body],
             head: "THREAD REPLY item \(.item) · in reply to comment \(.in_reply_to)", body: (.body // "")} ),
        ( ($p.reactions // [])[]
          | {slug: $p.slug, key: "\($p.slug)|react|\(.item)", sig: [.comment_id, .content],
             head: "REACTION \(.content) · on comment \(.comment_id) (item \(.item))", body: ""} )
      end )
  ];
def render($tag):
  (if $tag != "" then "[\($tag)] " else "" end) + "\(.slug) · \(.head)"
  + (if .body != "" then "\n" + (.body | split("\n") | map("    | " + .) | join("\n")) else "" end);

def counts($es; $kind): $es | map(select(.key | test($kind))) | length;

def full_preview($es):
  "Publish preview — run \($run)",
  "\(counts($es; "\\|review$")) PR(s) · \(counts($es; "\\|comment\\|")) line comment(s) · \(counts($es; "\\|reply\\|")) thread repl(ies) · \(counts($es; "\\|react\\|")) reaction(s)",
  "",
  ($es[] | render(""), "");

def changed_preview($current; $old):
  ($old | map({(.key): .sig}) | add // {}) as $old_signatures
  | ($current | map(.key)) as $current_keys
  | [ $current[] | select(($old_signatures[.key] // null) == null) | . + {tag: "NEW"} ] as $added
  | [ $current[] | select(($old_signatures[.key] // null) != null and $old_signatures[.key] != .sig) | . + {tag: "CHANGED"} ] as $changed
  | [ $old[] | select(.key as $key | $current_keys | index($key) | not) | . + {tag: "REMOVED"} ] as $removed
  | "Publish preview — run \($run) — changes since the previous payload",
    "\($added | length) new · \($changed | length) changed · \($removed | length) removed",
    "",
    (if ($added + $changed + $removed | length) == 0 then "No changes since the previous payload." else
       ([$current[] | . as $element | ($added + $changed)[] | select(.key == $element.key)] as $shown
        | ($shown[] | render(.tag), ""), ($removed[] | render("REMOVED"), "")) end);

if ($previous | length) == 0 then full_preview(elems)
else changed_preview(elems; ($previous[0] | elems)) end

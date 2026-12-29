# Query filters shared by query.jq and recurring.jq. $f is the filter object
# built by bin/lib/query.sh; null fields are inactive. All filters AND.
include "util";
include "cc";

def _has($s; $needle): ($s // "" | ascii_downcase) | contains($needle | ascii_downcase);

def pr_ok($f):
  ($f.repo == null or ((.repo // "") | contains($f.repo)))
  and ($f.pr == null or .number == $f.pr)
  and ($f.exclude_pr == null or .number != $f.exclude_pr)
  and ($f.ticket == null or _has(.title; $f.ticket) or _has(.head; $f.ticket) or _has(.body; $f.ticket))
  and ($f.touched == null or (. as $p | any($f.touched[]; . as $t | any(($p.files // [])[]; contains($t)))));

def comment_ok($f; $p):
  ($f.bots or .author_kind == "human")
  and (($f.blocking | not) or .blocking == true)
  and ($f.label == null or (($f.label | ascii_downcase | if . == "nit" then "nitpick" else . end) as $l
                            | .cc_label == $l or any((.labels // [])[]; .cc_label == $l)))
  and ($f.text == null or ((.body // "") | test($f.text; "i")))
  and ($f.author == null or ((.author // "") | ascii_downcase) == ($f.author | ascii_downcase))
  and ($f.file == null or ((.path // "") | contains($f.file)))
  and ($f.since == null or ((.at // ($p.pr_date // ($p | pr_date)) // "") >= $f.since));

# Evidence predicate, defined once for rows, --recurring and --coverage.
#  - author reply: any comment or review written by the PR's own author, thread
#    reply or not (the author quoting a reviewer and answering "done");
#  - evidence: not an author reply and not praise (a praise comment is not
#    evidence that a rule was enforced). $seg = label at the match.
def is_author_reply($p): .author != null and .author == $p.author;
def is_evidence($p; $seg): (is_author_reply($p) | not) and $seg != "praise";

# One flat row per comment. Body is never clipped here (query.jq clips text
# output only). Records indexed before label/comment_url/pr_date existed get
# them derived on the fly (comment_url stays null until re-synced).
def row($p):
  . as $c
  | {id, repo: $p.repo, number: $p.number, url: $p.url,
   pr_url: $p.url, pr_date: ($p.pr_date // ($p | pr_date)), pr_state: $p.state, pr_title: $p.title,
   comment_url: (.comment_url // null), "label": (.label // comment_label),
   author, author_kind, kind, state, cc_label, decoration, blocking,
   blocking_source: (.blocking_source // (if .blocking == true then "label" else null end)),
   labels: (.labels // []),
   pr_author: $p.author,
   author_reply: is_author_reply($p),
   path, line, at, thread_id: (.thread_id // null), resolved: .resolved,
   reply_to: (.reply_to // null), body};

# Label that applies at the first match of $term in a row's body ("segment
# label"): for a review with embedded labels, the last embedded label whose
# offset is <= the match offset (blocking -> "blocking", else its cc_label);
# a match before the first embedded label, no match, no term, or no embedded
# labels -> the row's first-line label. Rows without labels[] (old index)
# keep their own label.
def fl_label:
  if .blocking_source == "embedded"
  then (.cc_label // (if .kind == "review" then ({"APPROVED": "approval", "CHANGES_REQUESTED": "changes-requested"}[.state // ""] // "review") else "comment" end))
  else .label end;
# Segment label at EVERY match of $term, in body order (same rule as above:
# last embedded label with offset <= match offset; before the first label, or no
# embedded labels, the first-line label). A review whose first match precedes an
# embedded `Nit:` line therefore still reports that line's label for a later
# match. Rows without embedded labels cost no regex.
def seg_labels($term):
  . as $r
  | if $term == null or (($r.labels // []) | length) == 0 or $r.body == null then [$r | fl_label]
    else
      ([$r.body | match($term; "gi")]) as $ms
      | if ($ms | length) == 0 then [$r | fl_label]
        else
          [$ms[] | .offset as $o
           | ([$r.labels[] | select(.offset <= $o)] | last) as $l
           | if $l == null then ($r | fl_label)
             elif $l.blocking == true then "blocking"
             else $l.cc_label end]
        end
    end;
# Label at the first match (match_label / snippet_label): unchanged meaning.
def seg_label($term): seg_labels($term) | first;

# Stream of matching comment rows (one PR record at a time from inputs).
# A comment is emitted once even if its PR record appears twice in the input.
def rows($f):
  foreach (inputs | select(pr_ok($f)) | . as $p
           | .comments[] | select(comment_ok($f; $p))
           | row($p)) as $r
    ({seen: {}, emit: null};
     ("\($r.repo)|\($r.id)") as $k
     | if .seen[$k] then .emit = null else .seen[$k] = true | .emit = $r end;
     select(.emit != null) | .emit)
  | . + {match_label: seg_label($f.text)}
  | . + {evidence: ((.author_reply | not) and .match_label != "praise")};

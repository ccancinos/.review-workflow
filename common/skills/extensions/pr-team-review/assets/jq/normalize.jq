# raw file (new GraphQL envelope or legacy prototype payload) -> canonical PR
# records, one compact JSON per line (use with -c).
#
#   jq -c -L assets/jq --argjson bots '["ci-helper"]' -f assets/jq/normalize.jq raw/<runId>.json
#
# Bots are tagged here (raw keeps every author): __typename Bot, a "[bot]"
# login suffix, or a login listed in config bots[]. Blank bodies are dropped.
include "util";
include "cc";

def author_kind($a):
  if $a == null then "bot"
  elif ($a.__typename // "") == "Bot" then "bot"
  elif (($a.login // "") | endswith("[bot]")) then "bot"
  elif ($bots | index([$a.login // ""])) != null then "bot"
  else "human" end;

def legacy_kind($login; $is_bot):
  if $is_bot then "bot" else author_kind({login: $login}) end;

def blank: (. // "") | test("\\A\\s*\\z");

def labels($kind):
  if $kind == "human" then cc_parse else {cc_label: null, decoration: null, blocking: null} end;

def comment($id; $url; $kind; $author; $akind; $at; $state; $thread; $path; $line; $resolved; $body; $hunk):
  ($body | labels($akind)) as $fl
  | (if $kind == "review" and $akind == "human" then ($body | cc_embedded) else [] end) as $emb
  | ($fl.blocking == true) as $fb
  | ($emb | any(.blocking == true)) as $eb
  | {id: $id, comment_url: $url, kind: $kind, author: $author, author_kind: $akind, at: $at, state: $state,
     thread_id: $thread, path: $path, line: $line, resolved: $resolved}
  + $fl
  + {blocking: (if $fb or $eb then true else $fl.blocking end),
     blocking_source: (if $fb then "label" elif $eb then "embedded" else null end),
     labels: $emb}
  | . + {"label": comment_label, body: $body, diff_hunk: ($hunk | clip(1200))};

# reply_to: {id, author, author_kind, inferred} or null.
#  - inline comment that is not the first of its review thread: the thread's
#    first comment (inferred false);
#  - review/issue comment by the PR author whose nearest earlier comment by
#    someone else is a bot: that bot comment (inferred true; GitHub has no
#    parent link for conversation comments).
# Lets a reader tell a reply to a (hidden) bot from an orphan comment.
def add_reply_to:
  . as $pr
  | .comments as $cs
  | (reduce $cs[] as $c ({};
      if $c.thread_id != null and .[$c.thread_id] == null
      then .[$c.thread_id] = {id: $c.id, author: $c.author, author_kind: $c.author_kind} else . end)) as $first
  | .comments = [range(0; ($cs | length)) as $i | $cs[$i] as $c
      | $c + {reply_to:
          (if $c.thread_id != null then
             (if $first[$c.thread_id].id != $c.id then $first[$c.thread_id] + {inferred: false} else null end)
           elif $c.author_kind == "human" and $c.author != null and $c.author == $pr.author then
             ([range($i - 1; -1; -1) | $cs[.] | select(.author != $c.author)] | .[0]) as $prev
             | if $prev != null and $prev.author_kind == "bot"
               then {id: $prev.id, author: $prev.author, author_kind: "bot", inferred: true} else null end
           else null end)}];

def finish:
  .pr_date = pr_date
  | .comments |= sort_by([(.at // ""), .kind, .id])
  | add_reply_to
  | .human_comment_count = ([.comments[] | select(.author_kind == "human")] | length);

# --- new shape -------------------------------------------------------------

def conn_name: {"files": "files", "reviews": "reviews", "comments": "comments", "threads": "reviewThreads"}[.];

def apply_followups($fu):
  . as $pr
  | reduce ($fu[] | select(.number == $pr.number)) as $f ($pr;
      ($f.connection | conn_name) as $c
      | .[$c].nodes = [$f.pages[] | .data.repository.pullRequest[$c].nodes[]?]);

def new_record($run):
  . as $p
  | {repo: $p.repository.nameWithOwner, number: $p.number, title: $p.title, url: $p.url,
     state: $p.state, draft: $p.isDraft, author: ($p.author.login // null),
     base: $p.baseRefName, head: ($p.headRefName // null),
     created_at: $p.createdAt, updated_at: $p.updatedAt, merged_at: $p.mergedAt,
     body: ($p.body | clip(6000)),
     diff_stat: {additions: $p.additions, deletions: $p.deletions, changed_files: $p.changedFiles},
     files: [$p.files.nodes[]?.path],
     first_seen_run: $run, last_seen_run: $run,
     comments: (
       [ ($p.reviews.nodes[]? | select(.body | blank | not)
           | comment(.id; (.url // null); "review"; (.author.login // null); author_kind(.author); .submittedAt; .state;
                     null; null; null; null; .body; null)),
         ($p.reviewThreads.nodes[]? as $t | $t.comments.nodes[]? | select(.body | blank | not)
           | comment(.id; (.url // null); "inline"; (.author.login // null); author_kind(.author); .createdAt; null;
                     $t.id; $t.path; ($t.line // $t.originalLine // null); $t.isResolved; .body; .diffHunk)),
         ($p.comments.nodes[]? | select(.body | blank | not)
           | comment(.id; (.url // null); "issue"; (.author.login // null); author_kind(.author); .createdAt; null;
                     null; null; null; null; .body; null))
       ])}
  | finish;

def new_shape:
  .run_id as $run
  | (.followups // []) as $fu
  | [.chunks[].pages_data[]?.data.search.nodes[]? | select(type == "object" and has("number"))]
  | group_by(.number) | map(max_by(.updatedAt))
  | .[] | apply_followups($fu) | new_record($run);

# --- legacy prototype shape ------------------------------------------------

def lid($c): $c.id // ("\($c.author)|\($c.path // "")|\($c.body)" | fallback_id);

def legacy_shape:
  .run_id as $run
  | .prs[] as $p
  | {repo: $p.repo, number: $p.number, title: $p.title, url: $p.url,
     state: $p.state, draft: $p.draft, author: $p.author,
     base: $p.base, head: ($p.head // null),
     created_at: $p.created_at, updated_at: $p.updated_at, merged_at: $p.merged_at,
     body: ($p.body | clip(6000)), diff_stat: $p.diff_stat, files: ($p.files // []),
     first_seen_run: $run, last_seen_run: $run,
     comments: (
       [ ($p.human_reviews[]? | select(.body | blank | not) as $c | $c
           | comment(lid($c); ($c.url // null); "review"; $c.author; legacy_kind($c.author; false); ($c.at // null); ($c.state // null);
                     null; null; null; null; $c.body; null)),
         ($p.inline_comments[]? | select(.body | blank | not) as $c | $c
           | comment(lid($c); ($c.url // null); "inline"; $c.author; legacy_kind($c.author; false); ($c.at // null); null;
                     null; ($c.path // null); ($c.line // null); ($c.resolved // null); $c.body; ($c.diff_hunk // null))),
         ($p.issue_comments[]? | select(.body | blank | not) as $c | $c
           | comment(lid($c); ($c.url // null); "issue"; $c.author; legacy_kind($c.author; false); ($c.at // null); null;
                     null; null; null; null; $c.body; null)),
         ($p.bot_reviews[]? | select(.body | blank | not) as $c | $c
           | comment(lid($c); ($c.url // null); "review"; $c.author; "bot"; ($c.at // null); null;
                     null; null; null; null; $c.body; null))
       ])}
  | finish;

if (has("profile") or has("cursor_from")) and ((.prs // null) | type) == "array" then legacy_shape
elif (.chunks | type) == "array" then new_shape
else error("unrecognized raw file shape")
end

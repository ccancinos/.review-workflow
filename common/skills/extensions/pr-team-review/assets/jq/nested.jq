# Nested-connection completeness, shared by needs_more.jq and gate.jq.

# Distinct PR nodes of a list of chunk objects ({pages_data: [search pages]}).
def pr_nodes:
  [.[].pages_data[]?.data.search.nodes[]? | select(type == "object" and has("number"))]
  | group_by(.number) | map(max_by(.updatedAt));

def conn_field: {"files": "files", "reviews": "reviews", "comments": "comments", "threads": "reviewThreads"}[.];

# Fetched nodes for one connection, using follow-up pages when present.
def fetched($fu; $conn):
  . as $p | ($conn | conn_field) as $c
  | ([$fu[] | select(.number == $p.number and .connection == $conn)] | first) as $f
  | if $f == null then ($p[$c].nodes // [])
    else [$f.pages[]? | .data.repository.pullRequest[$c].nodes[]?] end;

def total($conn): .[($conn | conn_field)].totalCount // 0;

# Connections of one PR node that are still truncated.
def missing($fu):
  . as $p
  | [("files", "reviews", "comments", "threads") as $conn
     | ($p | fetched($fu; $conn)) as $nodes
     | select(($nodes | length) < ($p | total($conn))
              or ($conn == "threads" and any($nodes[]; ((.comments.nodes // []) | length) < (.comments.totalCount // 0))))
     | $conn];

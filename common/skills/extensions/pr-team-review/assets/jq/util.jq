# Shared helpers. Use with: jq -L assets/jq 'include "util"; ...'

# Code-point safe clip (jq string slices count code points, never UTF-16 units).
def clip($n): if type == "string" then .[0:$n] else . end;

# Collapse whitespace, then clip: one-line previews.
def oneline($n): if type == "string" then (gsub("\\s+"; " ") | ltrimstr(" ") | .[0:$n]) else "" end;

# Modulo with floor: exact for the 31-bit hashes below on any jq version.
def _mod($m): . - ((. / $m) | floor) * $m;

def _hex8: . as $v | [range(7; -1; -1) as $i | (($v / pow(16; $i)) | floor) | _mod(16)]
  | map("0123456789abcdef"[.:(. + 1)]) | add;

# djb2 and sdbm over code points, 31-bit. Two independent hashes give ~62 bits.
def _djb2: reduce explode[] as $c (5381; (. * 33 + $c) | _mod(2147483648));
def _sdbm: reduce explode[] as $c (0; ($c + . * 65599) | _mod(2147483648));

# Fallback comment id for legacy records without a GraphQL id.
def fallback_id: "h:" + (_djb2 | _hex8) + (_sdbm | _hex8);

# "2026-09-01" | full ISO | relative "30d" "2w" "12m" "1y" -> ISO UTC string.
def since_iso:
  if test("\\A[0-9]+[dwmy]\\z") then
    (.[0:-1] | tonumber) as $n
    | ({"d": 86400, "w": 604800, "m": 2629800, "y": 31557600}[.[-1:]]) as $u
    | (now - $n * $u) | floor | todate
  elif test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}\\z") then . + "T00:00:00Z"
  elif test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z") then .
  else error("invalid date: " + .)
  end;

# PR date used to order references: merge time when merged (stable), else the
# last update time.
def pr_date: .merged_at // .updated_at;

# One-line context around the first match of regex $term in a string:
# up to 40 code points either side, whitespace collapsed, "…" at cut ends.
# Two steps so a scan can keep the cheap raw cut for every PR and format only
# the few that are shown. snippet_raw -> null when there is no match.
def snippet_raw($term):
  . as $b
  | (first(match($term; "i")) // null) as $m
  | if $m == null then null
    else
      ([$m.offset - 40, 0] | max) as $s
      | ($m.offset + $m.length + 40) as $e
      | {t: $b[$s:$e], l: ($s > 0), r: ($e < ($b | length))}
    end;
def snippet_fmt:
  if . == null then null
  else (if .l then "…" else "" end) + (.t | gsub("\\s+"; " ") | ltrimstr(" ")) + (if .r then "…" else "" end) end;
def snippet($term): snippet_raw($term) | snippet_fmt;

# Glob (*, **, ?) -> regex body. `**` = any characters, `*` = within one path
# segment, `?` = one character in a segment; everything else is literal.
def glob_re:
  gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\" + .c)
  | gsub("\\*\\*"; "\u0001")
  | gsub("\\*"; "[^/]*")
  | gsub("\\?"; "[^/]")
  | gsub("\u0001"; ".*");

# Does path $p match glob $pat?
#   trailing "/"  -> directory segment anywhere in the path
#   no "/"        -> basename
#   inner "/"     -> anchored full path
def glob_match($pat; $p):
  if ($pat | endswith("/")) then $p | test("(\\A|/)" + ($pat | rtrimstr("/") | glob_re) + "/")
  elif ($pat | contains("/")) then $p | test("\\A" + ($pat | glob_re) + "\\z")
  else $p | test("(\\A|/)" + ($pat | glob_re) + "\\z") end;

def is_generated($pats): . as $p | any($pats[]; glob_match(.; $p));

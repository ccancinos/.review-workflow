# Saved review reports -> selected report objects (use with -R -s; one JSON array out).
# Input: TSV lines "owner repo pr ticket date sha7 path" (branch reports are never fed in).
#   --arg ticket T|""  --argjson pr N|null  --argjson all 0|1  --arg exportdir D|""
# --ticket: exact match on the parsed ticket (ABC-1 != ABC-12), latest per
#   [owner, repo, pr] (max date; the T-form is longer than the plain date, so it
#   sorts after it; ties by path), or every version with --all.
# --pr: every version of that PR (newest first), the PR matched on its number.
# Output sorted by [owner, repo, pr]; versions of one PR newest first.
# With exportdir, each object gets exported_to (flat name, see reviews.sh).
def row: split("\t") | {owner: .[0], repo: .[1], pr: (.[2] | tonumber),
  ticket: (if .[3] == "" then null else .[3] end), date: .[4], sha7: .[5], path: .[6]};

def export_name($all):
  "\(.repo)-\(.pr)" + (if .ticket then "-\(.ticket)" else "" end) + "-\(.date)"
  + (if $all then "-\(.sha7)" else "" end) + ".md";

[split("\n")[] | select(length > 0) | row
 | select(($ticket == "" or .ticket == $ticket) and ($pr == null or .pr == $pr))] as $rows
| (if $all == 1 or $pr != null then $rows
   else ($rows | group_by([.owner, .repo, .pr]) | map(max_by([.date, .path]))) end) as $sel
| ($sel | sort_by([.owner, .repo, .pr]) | group_by([.owner, .repo, .pr])
   | map(sort_by([.date, .path]) | reverse) | flatten) as $out
| if $exportdir == "" then $out
  else $out | map(. + {exported_to: ($exportdir + "/" + export_name($all == 1))}) end

# Slurped chunk objects -> "number\tconnection" lines that need per-PR
# follow-up pagination (use with -s -r).
include "nested";
pr_nodes[] | . as $p | missing([])[] | "\($p.number)\t\(.)"

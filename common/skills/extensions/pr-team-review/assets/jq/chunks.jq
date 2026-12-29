# Split a window into sub-windows: "from\tto" lines (use with -r).
#   jq -nr --arg from F --arg to T --arg unit month|week|day -f chunks.jq
# Months split at UTC month boundaries; weeks/days are fixed 7d/1d steps.
def next_boundary($t):
  if $unit == "month" then ($t | gmtime) as $g | [$g[0], $g[1] + 1, 1, 0, 0, 0, 0, 0] | mktime
  elif $unit == "week" then $t + 604800
  else $t + 86400 end;

($from | fromdate) as $f | ($to | fromdate) as $e
| if $f >= $e then "\($from)\t\($to)"
  else
    [$f | recurse(next_boundary(.); . < $e)] as $starts
    | range(0; $starts | length) as $i
    | ($starts[$i] | todate) as $a
    | (if $i + 1 < ($starts | length) then ($starts[$i + 1] | todate) else $to end) as $b
    | "\($a)\t\($b)"
  end

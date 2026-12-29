# Render selected reports (input: the array from reviews.jq; use with -r).
#   --argjson json 0|1  --arg none "<message when empty>"
if $json == 1 then tojson
elif length == 0 then $none
else .[] | "\(.owner)/\(.repo) · #\(.pr) · \(.date) · \(.sha7) · \(.path)" + (if .exported_to then " → \(.exported_to)" else "" end)
end

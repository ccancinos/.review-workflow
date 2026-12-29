# compare-page.jq — one page of the GitHub compare response (`files[]`) as text.
# Input : the compare JSON object (run with jq -r).
# Argument: --arg output patch | unavailable
# Output: patch       — unified-diff text, one `diff --git` block per file (renames, added and removed files,
#                       a `Binary files … differ` line for a changed file without patch and without line changes)
#         unavailable — the filename of every file that has changes but no patch, one per line
# Uses only the jq 1.6 language.

if $output == "unavailable" then
  .files[]? | select((.patch // "") == "" and ((.changes // 0) > 0)) | .filename
else
  .files[]? as $file
  | ($file.previous_filename // $file.filename) as $old_name
  | $file.filename as $new_name
  | ($file.status // "modified") as $status
  | ($file.patch // "") as $patch
  | "diff --git a/\($old_name) b/\($new_name)",
    (if $status == "added" then "new file mode 100644"
     elif $status == "removed" then "deleted file mode 100644"
     elif $status == "renamed" then "rename from \($old_name)\nrename to \($new_name)"
     else empty end),
    (if $patch != "" then
       "--- \(if $status == "added" then "/dev/null" else "a/\($old_name)" end)",
       "+++ \(if $status == "removed" then "/dev/null" else "b/\($new_name)" end)",
       $patch
     elif (($status == "modified" or $status == "changed") and (($file.changes // 0) == 0)) then
       "Binary files a/\($old_name) and b/\($new_name) differ"
     else empty end)
end

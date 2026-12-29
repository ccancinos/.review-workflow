# Per changed file: human comment history on the file itself and on its
# directory (use with -n -r over index.ndjson streams).
#   --argjson f <filters> --argjson files [<path>...] --argjson gen [<glob>...] --argjson json 0|1
# Filters (--repo, --exclude-pr, --since, --bots, ...) apply as in `query`;
# --file/--text are ignored. Only comments anchored on a path count, and
# author replies (any comment by the PR's own author) never do; praise does.
#   on_file = comments whose path == file          (on_file_prs = distinct PRs)
#   on_dir  = comments under dirname(file)/ at any depth, excluding the file
#   status  = file (on_file > 0) | dir (only on_dir > 0) | none
#             | generated (path matches a `gen` glob: no history computed,
#               excluded from k and m; counted in the footer)
include "util";
include "qfilters";

def dirof: if contains("/") then sub("/[^/]*$"; "") else "" end;
def under($d; $p): if $d == "" then ($p | contains("/") | not) else ($p | startswith($d + "/")) end;

($f + {file: null, text: null}) as $g
| (reduce (inputs | select(pr_ok($g)) | . as $p
           | .comments[] | select(.path != null and comment_ok($g; $p) and (is_author_reply($p) | not)) | .path as $path
           | {path: $path, pr: "\($p.repo)#\($p.number)"}) as $h
    ({}; .[$h.path].c += 1 | .[$h.path].prs[$h.pr] = true)) as $paths
| ($paths | to_entries) as $pe
| [$files[] as $file | ($file | dirof) as $d
   | if ($file | is_generated($gen)) then
       {file: $file, dir: $d, on_file: 0, on_file_prs: 0, on_dir: 0, on_dir_prs: 0, status: "generated"}
     else
       {file: $file, dir: $d, on_file: ($paths[$file].c // 0), on_file_prs: (($paths[$file].prs // {}) | length)}
       + ([$pe[] | select(.key != $file and under($d; .key))] as $in
          | {on_dir: ([$in[].value.c] | add // 0),
             on_dir_prs: ([$in[].value.prs | keys[]] | unique | length)})
       | . + {status: (if .on_file > 0 then "file" elif .on_dir > 0 then "dir" else "none" end)}
     end] as $rows
| ([$rows[] | select(.status == "generated")] | length) as $ngen
| if $json == 1 then ($rows | tojson)
  else
    ([["FILE", "ON_FILE", "ON_DIR", "STATUS"]]
     + ($rows | map([.file, "\(.on_file) (\(.on_file_prs) PRs)", "\(.on_dir) (\(.on_dir_prs) PRs)", .status]))) as $t
    | ([range(0; 4) as $i | ($t | map(.[$i] | length) | max)]) as $w
    | ($t[] | [range(0; 4) as $i | .[$i] + (" " * ($w[$i] - (.[$i] | length) + 2))] | join("") | rtrimstr(" ")),
      "history on the file itself: \([$rows[] | select(.status == "file")] | length)/\($rows | length - $ngen) files"
      + (if $ngen > 0 then " (\($ngen) generated files excluded)" else "" end)
  end

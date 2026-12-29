# frontmatter.awk — flat frontmatter of a markdown file (reviewer manifests, SKILL.md files).
# Input : one file whose first line is `---`; run it as `rw_awk frontmatter.awk FILE` (needs lib-md.awk).
# Output: one `key<TAB>value` line per key, in file order, printed only when the closing `---` exists
#         (no frontmatter, or an unclosed one, prints nothing and still exits 0).
# Rules : `key: value` lines, key = [A-Za-z][A-Za-z0-9_-]*; the first occurrence of a key wins; the value
#         is trimmed and one pair of surrounding quotes is removed; tabs inside a value become spaces.
#         A value that is empty or only a block marker (>, |, >-, |-) takes the next indented line as its
#         value (first line only). Nothing after the closing fence is read.

function store_pair(key, value) {
  if (key in seen) return
  seen[key] = 1
  pair_count++
  pair_keys[pair_count] = key
  gsub(/\t/, " ", value)
  pair_values[pair_count] = value
}

function unquote(value,   first, size) {
  size = length(value)
  first = substr(value, 1, 1)
  if (size >= 2 && (first == "\"" || first == "'") && substr(value, size, 1) == first) {
    return substr(value, 2, size - 2)
  }
  return value
}

function read_pair(line,   key, value) {
  if (pending_key != "") {
    if (line ~ /^[ \t]+[^ \t]/) {
      store_pair(pending_key, unquote(md_trim(line)))
      pending_key = ""
      return
    }
    store_pair(pending_key, "")
    pending_key = ""
  }
  if (match(line, /^[A-Za-z][A-Za-z0-9_-]*:/) == 0) return
  key = substr(line, 1, RLENGTH - 1)
  value = md_trim(substr(line, RLENGTH + 1))
  if (value == "" || value ~ /^[>|][-+]?$/) {
    pending_key = key
    return
  }
  store_pair(key, unquote(value))
}

function print_pairs(   index_pair) {
  if (pending_key != "") store_pair(pending_key, "")
  for (index_pair = 1; index_pair <= pair_count; index_pair++) {
    printf "%s\t%s\n", pair_keys[index_pair], pair_values[index_pair]
  }
}

{ sub(/\r$/, "") }
NR == 1 { if ($0 != "---") exit; next }
$0 == "---" { print_pairs(); exit }
{ read_pair($0) }

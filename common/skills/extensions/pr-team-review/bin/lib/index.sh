#!/bin/bash
# raw -> prs/<n>.json -> index.ndjson -> stats.json -> summary.md
# Sourced by bin/pr-team-review.

# List complete raw files of a raw dir in run order (never *.partial.json).
index_complete_raw() {
  local dir="$1" f
  [ -d "$dir" ] || return 0
  for f in "$dir"/*.json; do
    [ -e "$f" ] || continue
    case "$f" in
      *.partial.json) continue ;;
    esac
    printf '%s\n' "$f"
  done | sort
}

# Memory date of a repo dir: the cursor when set; otherwise (e.g. after an
# offline `index --rebuild` with no sync yet) the run id of the newest complete
# raw file as ISO. Prints "<as_of>\t<source>" (source: cursor|raw), or nothing.
# Usage: index_as_of <raw_dir> <cursor>
index_as_of() {
  local raw="$1" cursor="${2:-}" last b
  case "$cursor" in
    ""|never|fixtures) ;;
    *) printf '%s\tcursor\n' "$cursor"; return 0 ;;
  esac
  last="$(index_complete_raw "$raw" | tail -n 1)"
  [ -n "$last" ] || return 0
  b="$(basename "$last" .json)"
  case "$b" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z)
      printf '%s:%s:%sZ\traw\n' "$(printf '%s' "$b" | cut -c1-13)" "$(printf '%s' "$b" | cut -c14-15)" "$(printf '%s' "$b" | cut -c16-17)" ;;
  esac
}

# Write "<n>\t<json>" lines from a file into a prs dir.
# Mode "atomic": tmp + mv per file (delta apply). Mode "fresh": plain writes
# into a new directory that the caller swaps in (rebuild); awk does the
# splitting because a bash read loop over thousands of long lines is slow.
index_write_prs() {
  local tsv="$1" prs="$2" mode="$3" n json
  mkdir -p "$prs"
  if [ "$mode" != "atomic" ]; then
    awk -F "\t" -v dir="$prs" '$1 ~ /^[0-9]+$/ { f = dir "/" $1 ".json"; print substr($0, length($1) + 2) > f; close(f) }' "$tsv"
    return $?
  fi
  while IFS="$(printf '\t')" read -r n json; do
    [ -n "$n" ] || continue
    printf '%s\n' "$json" >"$prs/$n.json.tmp" || return 1
    mv -f "$prs/$n.json.tmp" "$prs/$n.json" || return 1
  done <"$tsv"
}

# Regenerate index.ndjson (PR number descending), stats.json and summary.md.
# Usage: index_derive <repo_dir> <repo_label> <cursor> [raw_dir]
index_derive() {
  local rdir="$1" label="$2" cursor="$3" raw="${4:-$1/raw}" threshold
  threshold="$(cfg_get '.threshold' "$PTR_DEFAULT_THRESHOLD")"
  index_ndjson "$rdir" || return 1
  index_summary "$rdir" "$label" "$cursor" "$threshold" "$raw"
}

# index.ndjson = prs/*.json concatenated, PR number descending (tmp + mv).
index_ndjson() {
  local rdir="$1"
  mkdir -p "$rdir/prs"
  (
    cd "$rdir/prs" || exit 1
    { ls | grep -E '^[0-9]+\.json$' || true; } | sort -t. -k1,1nr | xargs cat
  ) >"$rdir/index.ndjson.tmp" || return 1
  mv -f "$rdir/index.ndjson.tmp" "$rdir/index.ndjson"
}

# stats.json + summary.md from index.ndjson (streaming, deterministic).
# Usage: index_summary <repo_dir> <repo_label> <cursor> <threshold> [raw_dir]
index_summary() {
  local rdir="$1" label="$2" cursor="$3" threshold="$4" raw="${5:-$1/raw}" as_of src
  as_of="$(index_as_of "$raw" "$cursor")"
  src="$(printf '%s' "$as_of" | cut -f2)"
  as_of="$(printf '%s' "$as_of" | cut -f1)"
  ptr_jq -n -c --arg repo "$label" --arg cursor "$cursor" --argjson threshold "$threshold" \
    --arg as_of "$as_of" --arg as_of_source "$src" \
    -f "$PTR_JQ_DIR/summary.jq" "$rdir/index.ndjson" >"$rdir/stats.json.tmp" || return 1
  mv -f "$rdir/stats.json.tmp" "$rdir/stats.json" || return 1
  ptr_jq -r -f "$PTR_JQ_DIR/summary-md.jq" "$rdir/stats.json" >"$rdir/summary.md.tmp" || return 1
  mv -f "$rdir/summary.md.tmp" "$rdir/summary.md"
}

# Apply complete raw files (in order) to an existing per-PR store.
# Usage: index_apply <repo_dir> <raw file>...
# Leaves "$PTR_TMP/apply.count" = number of PRs touched.
index_apply() {
  local rdir="$1"; shift
  local bots delta existing n
  bots="$(cfg_bots)"
  delta="$PTR_TMP/delta.ndjson"
  existing="$PTR_TMP/existing.ndjson"
  ptr_jq -c --argjson bots "$bots" -f "$PTR_JQ_DIR/normalize.jq" "$@" >"$delta" || return 1
  mkdir -p "$rdir/prs"
  : >"$existing"
  for n in $(jq -r '.number' "$delta" | sort -nu); do
    if [ -f "$rdir/prs/$n.json" ]; then
      cat "$rdir/prs/$n.json" >>"$existing"
    fi
  done
  cat "$existing" "$delta" | jq -nr -f "$PTR_JQ_DIR/merge.jq" >"$PTR_TMP/merged.tsv" || return 1
  index_write_prs "$PTR_TMP/merged.tsv" "$rdir/prs" atomic || return 1
  grep -c . "$PTR_TMP/merged.tsv" >"$PTR_TMP/apply.count" || true
}

# Rebuild prs/ from complete raw files only, then derive.
# Usage: index_rebuild_dir <repo_dir> <raw_dir> <repo_label> <cursor>
index_rebuild_dir() {
  local rdir="$1" raw="$2" label="$3" cursor="$4" bots list
  bots="$(cfg_bots)"
  list="$PTR_TMP/rebuild.list"
  index_complete_raw "$raw" >"$list"
  mkdir -p "$rdir"
  rm -rf "$rdir/prs.new"
  mkdir -p "$rdir/prs.new"
  if [ -s "$list" ]; then
    # One jq process normalizes every file (inputs are processed in order).
    tr '\n' '\0' <"$list" | xargs -0 jq -c -L "$PTR_JQ_DIR" --argjson bots "$bots" -f "$PTR_JQ_DIR/normalize.jq" \
      | jq -nr -f "$PTR_JQ_DIR/merge.jq" >"$PTR_TMP/rebuild.tsv" || return 1
    index_write_prs "$PTR_TMP/rebuild.tsv" "$rdir/prs.new" fresh
  fi
  rm -rf "$rdir/prs.old"
  if [ -d "$rdir/prs" ]; then
    mv "$rdir/prs" "$rdir/prs.old"
  fi
  mv "$rdir/prs.new" "$rdir/prs"
  rm -rf "$rdir/prs.old"
  index_derive "$rdir" "$label" "$cursor" "$raw"
  ptr_jq -r --arg repo "$label" '"\($repo) prs=\(.totals.prs) comments=\(.generated_from.comments)"' "$rdir/stats.json"
}

# CLI: index --rebuild [--repo <name>] [--fixtures <raw dir>]
cmd_index() {
  local rebuild=0 repo="" fixtures=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --rebuild) rebuild=1 ;;
      --repo) [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--repo needs a value"; repo="$2"; shift ;;
      --fixtures) [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--fixtures needs a directory"; fixtures="$2"; shift ;;
      -h|--help) say "usage: $PTR_NAME index --rebuild [--repo <name>] [--fixtures <raw dir>]"; return 0 ;;
      *) die "$PTR_EX_USAGE" "unknown index option: $1" ;;
    esac
    shift
  done
  [ "$rebuild" = 1 ] || die "$PTR_EX_USAGE" "index requires --rebuild"
  ptr_mk_tmp
  if [ -n "$fixtures" ]; then
    [ -d "$fixtures" ] || die "$PTR_EX_USAGE" "not a directory: $fixtures"
    local base
    base="$(basename "$fixtures")"
    ptr_valid_name "$base" || die "$PTR_EX_USAGE" "invalid fixture dir name: $base"
    mkdir -p "$PTR_DATA"
    index_rebuild_dir "$PTR_DATA/_fixtures/$base" "$fixtures" "$base" "fixtures"
    return 0
  fi
  cfg_require
  local found=0 owner name enabled account path rdir cursor
  while IFS="$(printf '\t')" read -r owner name enabled account path; do
    [ -n "$name" ] || continue
    if [ -n "$repo" ] && [ "$repo" != "$name" ] && [ "$repo" != "$owner/$name" ]; then
      continue
    fi
    found=1
    rdir="$(ptr_repo_dir "$owner" "$name")"
    cursor="$(ptr_read_cursor "$rdir")"
    index_rebuild_dir "$rdir" "$rdir/raw" "$owner/$name" "${cursor:-never}"
  done <<EOF
$(cfg_repo_rows all)
EOF
  if [ -n "$repo" ] && [ "$found" = 0 ]; then
    die "$PTR_EX_CONFIG" "unknown repo: $repo"
  fi
}

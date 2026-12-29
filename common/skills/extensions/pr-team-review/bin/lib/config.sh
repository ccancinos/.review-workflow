#!/bin/bash
# config.json access, init (discovery + account probe), repos list|enable|disable.
# Sourced by bin/pr-team-review.

# ---------------------------------------------------------------------------
# Read helpers (defaults applied at read time).

cfg_exists() { [ -f "$PTR_CONFIG" ]; }

cfg_require() {
  cfg_exists || die "$PTR_EX_CONFIG" "not initialized: $PTR_CONFIG not found (run: $PTR_NAME init)"
  jq -e 'type == "object"' "$PTR_CONFIG" >/dev/null 2>&1 \
    || die "$PTR_EX_CONFIG" "invalid JSON in $PTR_CONFIG"
}

# cfg_get <jq path> <default> -> raw value
cfg_get() {
  if cfg_exists; then
    jq -r --arg d "$2" "($1) // \$d" "$PTR_CONFIG"
  else
    printf '%s\n' "$2"
  fi
}

cfg_bots() {
  if cfg_exists; then
    jq -c '[(.bots // [])[] | strings]' "$PTR_CONFIG"
  else
    printf '[]\n'
  fi
}

# Effective generated-file globs (JSON array): config value, else the default.
# An explicit [] disables; init never writes the field.
cfg_generated_patterns() {
  if cfg_exists; then
    jq -c --argjson d "$PTR_DEFAULT_GENERATED_PATTERNS" '[(.generated_patterns // $d)[] | strings]' "$PTR_CONFIG"
  else
    printf '%s\n' "$PTR_DEFAULT_GENERATED_PATTERNS"
  fi
}

# Rows: owner \t name \t enabled \t account \t path  ("-" for null/empty).
# Usage: cfg_repo_rows all|enabled
cfg_repo_rows() {
  cfg_exists || return 0
  jq -r --arg which "$1" '
    (.repos // [])[]
    | select($which == "all" or .enabled == true)
    | [(.owner // "-"), (.name // "-"), (.enabled == true | tostring),
       ((.account // "-") | if . == "" then "-" else . end),
       ((.path // "-") | if . == "" then "-" else . end)]
    | @tsv' "$PTR_CONFIG"
}

# Resolve a config path (absolute, or ROOT-relative) to an absolute path.
cfg_abs_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    .) printf '%s\n' "$PTR_ROOT" ;;
    *) printf '%s\n' "$PTR_ROOT/$1" ;;
  esac
}

# Per-repo data dir: <data_dir>/<owner>/<repo>. Owner/name are validated against
# PTR_NAME_RE before use, so no "/" or ".." can enter the path.
ptr_repo_dir() { printf '%s/%s/%s\n' "$PTR_DATA" "$1" "$2"; }

ptr_read_cursor() {
  if [ -f "$1/cursor" ]; then
    head -n 1 "$1/cursor"
  fi
}

# Write config.json atomically from stdin (always jq-formatted, 2-space indent).
cfg_write() {
  local tmp="$PTR_CONFIG.tmp.$$"
  mkdir -p "$PTR_CFG_DIR"
  jq '.' >"$tmp" && mv -f "$tmp" "$PTR_CONFIG"
}

# ---------------------------------------------------------------------------
# Discovery.

# Parse a git remote URL -> "owner<TAB>name" for github.com remotes, else empty.
# Accepts https/ssh/git URLs and scp-like "user@host:owner/repo". A host other
# than github.com (an ~/.ssh/config alias) is accepted when `ssh -G` resolves
# it to github.com.
ptr_parse_remote() {
  local url="$1" rest hostpart host path resolved
  case "$url" in
    *://*)
      rest="${url#*://}"
      hostpart="${rest%%/*}"
      path="${rest#*/}"
      [ "$path" != "$rest" ] || return 0
      ;;
    *@*:*)
      hostpart="${url%%:*}"
      path="${url#*:}"
      ;;
    *) return 0 ;;
  esac
  host="${hostpart#*@}"
  host="${host%%:*}"
  if [ "$host" != "github.com" ]; then
    command -v ssh >/dev/null 2>&1 || return 0
    resolved="$(ssh -G "$host" 2>/dev/null | sed -n 's/^hostname //p' | head -n 1)"
    [ "$resolved" = "github.com" ] || return 0
  fi
  path="${path%/}"
  path="${path%.git}"
  case "$path" in
    */*/*|*/|/*) return 0 ;;
    */*) printf '%s\t%s\n' "${path%%/*}" "${path#*/}" ;;
  esac
}

# Origin URL as configured (before insteadOf rewriting), else as resolved.
ptr_origin_url() {
  git -C "$1" config --get remote.origin.url 2>/dev/null \
    || git -C "$1" remote get-url origin 2>/dev/null \
    || true
}

# github.com logins known to gh, one per line.
ptr_gh_logins() {
  gh auth status --json hosts 2>/dev/null \
    | jq -r '[(.hosts["github.com"] // [])[] | .login // empty]
      | reduce .[] as $l ([]; if index([$l]) then . else . + [$l] end) | .[]' 2>/dev/null \
    || true
}

# First login (from the list in $2, space separated) that can read owner/name.
ptr_probe_account() {
  local owner="$1" name="$2" logins="$3" login tok errf
  errf="$PTR_TMP/probe.err"
  for login in $logins; do
    tok="$(gh auth token --user "$login" 2>/dev/null || true)"
    [ -n "$tok" ] || continue
    if GH_TOKEN="$tok" ptr_retry "$owner/$name" /dev/null "$errf" gh api "repos/$owner/$name" --silent; then
      tok=""
      printf '%s\n' "$login"
      return 0
    fi
  done
  tok=""
  return 1
}

# Candidate repo paths for the layout: "relpath<TAB>abspath".
ptr_discover() {
  local d
  if [ -e "$PTR_ROOT/.git" ]; then
    printf '.\t%s\n' "$PTR_ROOT"
    return 0
  fi
  for d in "$PTR_ROOT"/*/; do
    d="${d%/}"
    [ -e "$d/.git" ] || continue
    printf '%s\t%s\n' "$(basename "$d")" "$d"
  done
}

cfg_new_doc() {
  local times
  times="$(printf '%s' "$PTR_DEFAULT_SCHEDULE_TIMES" | jq -Rc 'split(",")')"
  jq -n --argjson b "$PTR_DEFAULT_BACKFILL_MONTHS" --argjson t "$PTR_DEFAULT_THRESHOLD" \
    --argjson m "$PTR_DEFAULT_MIN_RECURRING" --argjson s "$PTR_DEFAULT_STALENESS_HOURS" \
    --argjson times "$times" \
    '{repos: [], bots: [], backfill_months: $b, since: null, threshold: $t,
      min_recurring: $m, staleness_hours: $s, data_dir: null, schedule: {times: $times}}'
}

# ---------------------------------------------------------------------------
# init

cmd_init() {
  local gi="ask"
  while [ $# -gt 0 ]; do
    case "$1" in
      --gitignore) gi="yes" ;;
      --no-gitignore) gi="no" ;;
      -h|--help) say "usage: $PTR_NAME init [--gitignore|--no-gitignore]"; return 0 ;;
      *) die "$PTR_EX_USAGE" "unknown init option: $1" ;;
    esac
    shift
  done
  ptr_mk_tmp
  local layout="umbrella"
  [ -e "$PTR_ROOT/.git" ] && layout="single"

  local doc="$PTR_TMP/config.json" changed=0
  if cfg_exists; then
    cfg_require
    cp "$PTR_CONFIG" "$doc"
  else
    cfg_new_doc >"$doc"
    changed=1
  fi

  local logins
  logins="$(ptr_gh_logins | tr '\n' ' ')"
  say "root: $PTR_ROOT ($layout layout)"
  say "gh accounts (github.com): ${logins:-none}"

  local rel abs url parsed owner name idx account enabled n_new=0 n_probe=0 n_found=0
  while IFS="$(printf '\t')" read -r rel abs; do
    [ -n "$abs" ] || continue
    url="$(ptr_origin_url "$abs")"
    parsed="$(ptr_parse_remote "$url")"
    if [ -z "$parsed" ]; then
      warn "skipping $rel: origin is not a github.com remote"
      continue
    fi
    owner="${parsed%%	*}"
    name="${parsed#*	}"
    if ! ptr_valid_name "$owner" || ! ptr_valid_name "$name"; then
      warn "skipping $rel: invalid owner/repo in origin URL"
      continue
    fi
    n_found=$((n_found + 1))
    idx="$(jq -r --arg o "$owner" --arg n "$name" --arg p "$rel" '
      [(.repos // []) | to_entries[] | select((.value.owner == $o and .value.name == $n) or .value.path == $p) | .key]
      | first // -1' "$doc")"
    if [ "$idx" != "-1" ]; then
      # Existing entry: never altered, except re-probing a null account.
      if [ "$(jq -r --argjson i "$idx" '.repos[$i].account == null' "$doc")" = "true" ]; then
        if account="$(ptr_probe_account "$owner" "$name" "$logins")"; then
          jq --argjson i "$idx" --arg a "$account" '.repos[$i].account = $a' "$doc" >"$doc.new" && mv "$doc.new" "$doc"
          changed=1
          n_probe=$((n_probe + 1))
          say "  $owner/$name: account found on re-probe ($account)"
        else
          warn "$owner/$name: still no gh account can read it (tried: ${logins:-none})"
        fi
      else
        say "  $owner/$name: already configured (unchanged)"
      fi
      continue
    fi
    if account="$(ptr_probe_account "$owner" "$name" "$logins")"; then
      :
    else
      account=""
      if [ "$layout" = "single" ]; then
        die "$PTR_EX_AUTH" "no gh account can read $owner/$name (tried: ${logins:-none}). Run 'gh auth login' with an account that has access."
      fi
      warn "$owner/$name: no gh account can read it (tried: ${logins:-none}); added disabled with account null"
    fi
    enabled=false
    [ "$layout" = "single" ] && enabled=true
    jq --arg n "$name" --arg o "$owner" --arg p "$rel" --arg a "$account" --argjson e "$enabled" \
      '.repos = ((.repos // []) + [{name: $n, owner: $o, path: $p, account: (if $a == "" then null else $a end), enabled: $e}])' \
      "$doc" >"$doc.new" && mv "$doc.new" "$doc"
    changed=1
    n_new=$((n_new + 1))
    say "  $owner/$name: added (enabled=$enabled, account=${account:-null})"
  done <<EOF
$(ptr_discover)
EOF

  if [ "$n_found" = 0 ] && [ "$layout" = "single" ]; then
    die "$PTR_EX_CONFIG" "ROOT is a git repo but origin is not a usable github.com remote"
  fi
  if [ "$changed" = 1 ]; then
    cfg_write <"$doc"
    say "wrote $PTR_CONFIG (new: $n_new, re-probed: $n_probe)"
  else
    say "config unchanged: $PTR_CONFIG"
  fi
  init_gitignore "$gi"
}

init_gitignore() {
  local mode="$1" entry gi ans
  [ "$PTR_CFG_DIR" = "$PTR_ROOT/$PTR_DATA_DIR_NAME" ] || return 0
  entry="$PTR_DATA_DIR_NAME/"
  gi="$PTR_ROOT/.gitignore"
  if [ -f "$gi" ] && grep -qxF -e "$entry" -e "$PTR_DATA_DIR_NAME" -e "/$entry" -e "/$PTR_DATA_DIR_NAME" "$gi"; then
    return 0
  fi
  if [ "$mode" = "ask" ]; then
    if [ -t 0 ]; then
      printf 'Add %s to %s? [y/N] ' "$entry" "$gi"
      read -r ans || ans=""
      case "$ans" in y|Y|yes|YES) mode="yes" ;; *) mode="no" ;; esac
    else
      say "hint: add '$entry' to $gi (or re-run: $PTR_NAME init --gitignore)"
      return 0
    fi
  fi
  if [ "$mode" = "yes" ]; then
    if [ -s "$gi" ] && [ -n "$(tail -c 1 "$gi")" ]; then
      printf '\n' >>"$gi"
    fi
    printf '%s\n' "$entry" >>"$gi"
    say "added $entry to $gi"
  fi
}

# ---------------------------------------------------------------------------
# repos list|enable|disable

cmd_repos() {
  local sub="${1:-list}"
  [ $# -gt 0 ] && shift
  case "$sub" in
    list) repos_list "$@" ;;
    enable) repos_toggle true "$@" ;;
    disable) repos_toggle false "$@" ;;
    -h|--help) say "usage: $PTR_NAME repos list [--json] | enable <name> | disable <name>" ;;
    *) die "$PTR_EX_USAGE" "unknown repos subcommand: $sub" ;;
  esac
}

repos_list() {
  local json=0
  [ "${1:-}" = "--json" ] && json=1
  cfg_require
  local owner name enabled account path rdir cursor rows=""
  while IFS="$(printf '\t')" read -r owner name enabled account path; do
    [ -n "$name" ] || continue
    rdir="$(ptr_repo_dir "$owner" "$name")"
    cursor="$(ptr_read_cursor "$rdir")"
    rows="$rows$owner/$name	$enabled	$account	${cursor:--}
"
  done <<EOF
$(cfg_repo_rows all)
EOF
  printf '%s' "$rows" | jq -R -s -r --argjson json "$json" '
    [split("\n")[] | select(length > 0) | split("\t")
     | {repo: .[0], enabled: (.[1] == "true"), account: (if .[2] == "-" then null else .[2] end),
        cursor: (if .[3] == "-" then null else .[3] end)}] as $rows
    | if $json == 1 then $rows
      elif ($rows | length) == 0 then "no repos configured"
      else
        ([["REPO", "ENABLED", "ACCOUNT", "CURSOR"]] + ($rows | map([.repo, (.enabled | tostring), (.account // "-"), (.cursor // "never")]))) as $t
        | ([range(0; 4) as $i | ($t | map(.[$i] | length) | max)]) as $w
        | $t[] | [range(0; 4) as $i | .[$i] + (" " * ($w[$i] - (.[$i] | length) + 2))] | join("") | rtrimstr(" ")
      end' | if [ "$json" = 1 ]; then jq .; else cat; fi
}

repos_toggle() {
  local value="$1" target="${2:-}"
  [ -n "$target" ] || die "$PTR_EX_USAGE" "usage: $PTR_NAME repos enable|disable <name>"
  cfg_require
  local matches
  matches="$(jq -r --arg t "$target" '[(.repos // []) | to_entries[] | select(.value.name == $t or ((.value.owner // "") + "/" + .value.name) == $t) | .key] | map(tostring) | join(" ")' "$PTR_CONFIG")"
  case "$matches" in
    "") die "$PTR_EX_CONFIG" "unknown repo: $target (see: $PTR_NAME repos list)" ;;
    *" "*) die "$PTR_EX_USAGE" "ambiguous repo name: $target (use owner/name)" ;;
  esac
  if [ "$value" = "true" ] && [ "$(jq -r --argjson i "$matches" '.repos[$i].account == null' "$PTR_CONFIG")" = "true" ]; then
    die "$PTR_EX_AUTH" "$target: no gh account has access; re-run '$PTR_NAME init' after 'gh auth login'"
  fi
  jq --argjson i "$matches" --argjson v "$value" '.repos[$i].enabled = $v' "$PTR_CONFIG" | cfg_write
  say "$target: enabled=$value"
}

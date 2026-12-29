#!/bin/bash
# reviews: list / export saved review reports (<data_dir>/_reviews/<owner>/<repo>/*.md).
# Offline and read-only: it reads _reviews/ and writes only the files copied by
# --export <dir>. The CLI never creates or writes inside _reviews/.
# Sourced by bin/pr-team-review.

# Parse a report file name (right to left; ticket keys and dates contain "-").
#   <lead>[-<ticket>]-<date>-<sha7>.md   date = YYYY-MM-DD | YYYY-MM-DDTHHMM
#   lead = <pr digits> | branch-<branch>   ticket = [A-Z][A-Z0-9]+-<digits> (incl. GH-N)
# Sets RV_PR RV_TICKET RV_DATE RV_SHA7. Returns 1 for anything that is not a PR
# report (branch reports, junk). Only one ticket tail is taken.
reviews_parse() {
  local s="${1%.md}" sha7 dd mm yyyy num t key
  RV_PR=""; RV_TICKET=""; RV_DATE=""; RV_SHA7=""
  case "$s" in *-*) ;; *) return 1 ;; esac
  sha7="${s##*-}"; s="${s%-*}"
  case "$sha7" in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
    *) return 1 ;;
  esac
  case "$s" in *-*-*-*) ;; *) return 1 ;; esac
  dd="${s##*-}"; s="${s%-*}"
  mm="${s##*-}"; s="${s%-*}"
  yyyy="${s##*-}"; s="${s%-*}"
  case "$dd" in
    [0-9][0-9]|[0-9][0-9]T[0-9][0-9][0-9][0-9]) ;;
    *) return 1 ;;
  esac
  case "$mm" in [0-9][0-9]) ;; *) return 1 ;; esac
  case "$yyyy" in [0-9][0-9][0-9][0-9]) ;; *) return 1 ;; esac
  case "$s" in
    *-*)
      num="${s##*-}"
      case "$num" in
        ''|*[!0-9]*) ;;
        *)
          t="${s%-*}"
          key="${t##*-}"
          case "$key" in
            *[!A-Z0-9]*|[0-9]*|'') ;;
            *)
              # Lenient on purpose: a PR report's lead is all digits, so even a
              # one-letter key (X-1) is unambiguous here; detection (skill) is stricter.
              RV_TICKET="$key-$num"
              case "$t" in *-*) s="${t%-*}" ;; *) s="" ;; esac ;;
          esac ;;
      esac ;;
  esac
  case "$s" in
    ''|*[!0-9]*) return 1 ;;   # branch-* reports and anything else are not PR reviews
  esac
  RV_PR="$s"; RV_DATE="$yyyy-$mm-$dd"; RV_SHA7="$sha7"
  return 0
}

reviews_usage() {
  cat <<EOF
usage: $PTR_NAME reviews --ticket <KEY> [--all] [--export <dir>] [--json]
       $PTR_NAME reviews --pr <n> --repo <owner/name|name> [--all] [--export <dir>] [--json]

Lists saved review reports (<data_dir>/_reviews/<owner>/<repo>/): latest per PR by
default (--all: every version). --pr lists every version of one PR, newest first.
--export <dir> copies the selected files flat into <dir> (never inside the data
dir), named <repo>-<pr>-<ticket>-<date>.md (no ticket: segment dropped; --all keeps
-<sha7>). Two reports with the same export name abort the export.
EOF
}

# Absolute, symlink-resolved path of a directory that may not exist yet: the
# nearest existing ancestor is resolved with pwd -P, the rest appended lexically.
reviews_abs_dir() {
  local p="$1" rest="" base
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  while [ ! -d "$p" ]; do
    base="${p##*/}"
    case "$base" in
      '') ;;
      .) ;;
      ..) return 1 ;;
      *) rest="/$base$rest" ;;
    esac
    p="${p%/*}"
    [ -n "$p" ] || p="/"
  done
  p="$(cd "$p" && pwd -P)" || return 1
  [ "$p" = "/" ] && p=""
  printf '%s%s\n' "$p" "$rest"
}

cmd_reviews() {
  local ticket="" pr="" repo="" all=0 json=0 export="" have_export=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --json) json=1 ;;
      -h|--help) reviews_usage; return 0 ;;
      --ticket|--pr|--repo|--export)
        [ $# -ge 2 ] || die "$PTR_EX_USAGE" "$1 needs a value"
        case "$1" in
          --ticket) ticket="$2" ;;
          --pr) pr="$2" ;;
          --repo) repo="$2" ;;
          --export) export="$2"; have_export=1 ;;
        esac
        shift ;;
      *) die "$PTR_EX_USAGE" "unknown reviews option: $1 (see: $PTR_NAME reviews --help)" ;;
    esac
    shift
  done
  if [ -n "$ticket" ] && [ -n "$pr" ]; then
    die "$PTR_EX_USAGE" "use exactly one selector: '--ticket <KEY>' or '--pr <n> --repo <name>' (not both)"
  fi
  if [ -z "$ticket" ] && [ -z "$pr" ]; then
    die "$PTR_EX_USAGE" "a selector is required: '--ticket <KEY>' or '--pr <n> --repo <name>'"
  fi
  if [ -n "$pr" ]; then
    ptr_is_uint "$pr" || die "$PTR_EX_USAGE" "--pr must be a number"
    [ -n "$repo" ] || die "$PTR_EX_USAGE" "--pr needs --repo <owner/name|name>"
  else
    [ -z "$repo" ] || die "$PTR_EX_USAGE" "--repo is only used with --pr"
    case "$ticket" in
      -*|*[!A-Za-z0-9-]*) die "$PTR_EX_USAGE" "invalid --ticket: $ticket" ;;
    esac
  fi
  if [ "$have_export" = 1 ] && [ -z "$export" ]; then
    die "$PTR_EX_USAGE" "--export needs a directory"
  fi

  # Absolute export dir, checked against the data dir BEFORE anything is created.
  local exdir="" data
  if [ -n "$export" ]; then
    exdir="$(reviews_abs_dir "$export")" || die "$PTR_EX_USAGE" "cannot resolve --export directory: $export"
    data="$(reviews_abs_dir "$PTR_DATA")" || data="$PTR_DATA"
    if [ "$exdir" = "$data" ]; then
      die "$PTR_EX_USAGE" "--export must not be the data dir or inside it: $exdir"
    fi
    case "$exdir" in
      "$data"/*) die "$PTR_EX_USAGE" "--export must not be the data dir or inside it: $exdir" ;;
    esac
  fi

  ptr_mk_tmp
  local tsv="$PTR_TMP/reviews.tsv" f rdir rname owner name
  : >"$tsv"
  for f in "$PTR_DATA"/_reviews/*/*/*.md; do
    [ -f "$f" ] || continue
    rdir="${f%/*}"
    rname="${rdir##*/}"
    owner="${rdir%/*}"; owner="${owner##*/}"
    case "$owner" in _*|.*|*__*) continue ;; esac
    if [ -n "$repo" ] && ! query_repo_match "$repo" "$owner" "$rname"; then
      continue
    fi
    name="${f##*/}"
    reviews_parse "$name" || continue
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$owner" "$rname" "$RV_PR" "$RV_TICKET" "$RV_DATE" "$RV_SHA7" "$f" >>"$tsv"
  done

  local sel="$PTR_TMP/reviews.sel.json" pr_json="null" none
  [ -n "$pr" ] && pr_json="$pr"
  jq -R -s -c --arg ticket "$ticket" --argjson pr "$pr_json" --argjson all "$all" \
    --arg exportdir "$exdir" -f "$PTR_JQ_DIR/reviews.jq" "$tsv" >"$sel" || die "$PTR_EX_UNEXPECTED" "reviews selection failed"
  if [ -n "$ticket" ]; then none="no reports for $ticket"; else none="no reports for ${repo##*/}#$pr"; fi

  if [ -n "$exdir" ] && [ "$(jq 'length' "$sel")" -gt 0 ]; then
    if [ "$(jq '(map(.exported_to) | length) != (map(.exported_to) | unique | length)' "$sel")" = true ]; then
      die "$PTR_EX_UNEXPECTED" "export names collide (same repo name, PR, ticket and date from different owners or versions); nothing written. Use --all to keep the sha7, or narrow with --repo"
    fi
    mkdir -p "$exdir" || die "$PTR_EX_UNEXPECTED" "cannot create $exdir"
    local src dst
    while IFS="$(printf '\t')" read -r src dst; do
      [ -n "$src" ] || continue
      cp -f "$src" "$dst" || die "$PTR_EX_UNEXPECTED" "cannot write $dst"
    done <<EOF
$(jq -r '.[] | [.path, .exported_to] | @tsv' "$sel")
EOF
  fi
  jq -r --argjson json "$json" --arg none "$none" -f "$PTR_JQ_DIR/reviews-out.jq" "$sel"
}

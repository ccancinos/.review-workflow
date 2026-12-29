#!/bin/bash
# Shared constants and helpers. Sourced by bin/pr-team-review; never executed.
# Targets stock /bin/bash 3.2 (see tests/check.sh lint for the banned constructs).

# ---------------------------------------------------------------------------
# Single source of truth for the data-dir name. Do not repeat it anywhere
# else in bin/ (tests/check.sh counts occurrences).
PTR_DATA_DIR_NAME=".reviews/knowledge/history"
PTR_NAME="pr-team-review"

# Defaults block. config.json values override these at read time (`// $default`),
# so a hand-trimmed config keeps working. Mirrored for humans in
# assets/config.example.json (not a source of truth).
PTR_DEFAULT_BACKFILL_MONTHS=6
PTR_DEFAULT_THRESHOLD=3
PTR_DEFAULT_MIN_RECURRING=4
PTR_DEFAULT_STALENESS_HOURS=24
PTR_DEFAULT_LIMIT=30
PTR_DEFAULT_SCHEDULE_TIMES="10:00,18:00"
# Files treated as generated: skipped for per-file history, excluded from
# coverage k/m. config.json `generated_patterns` replaces this list (an empty
# list disables it); init never writes the field.
PTR_DEFAULT_GENERATED_PATTERNS='["*.generated.*","package-lock.json","bun.lock","bun.lockb","yarn.lock","pnpm-lock.yaml","Cargo.lock","poetry.lock","__snapshots__/"]'
PTR_SEARCH_CAP=1000          # GitHub search returns at most 1,000 results per query
PTR_RATE_RESERVE=180         # 20 nodes x 9 points: wait for reset below this

# Retry policy. Only network errors are retried; secondary limits back off.
PTR_NET_TRIES="${PTR_NET_TRIES:-4}"
PTR_NET_WAIT="${PTR_NET_WAIT:-45}"
PTR_SECONDARY_TRIES="${PTR_SECONDARY_TRIES:-3}"
PTR_SECONDARY_WAIT="${PTR_SECONDARY_WAIT:-60}"
# Primary rate limit (budget exhausted): wait for the reported reset, bounded.
PTR_PRIMARY_TRIES="${PTR_PRIMARY_TRIES:-2}"
PTR_RATE_MAX_WAIT="${PTR_RATE_MAX_WAIT:-3900}"   # 65 min cap per wait
PTR_RATE_MARGIN="${PTR_RATE_MARGIN:-5}"          # seconds added after the reset
PTR_NET_ERROR_RE='failed to resolve|nodename nor servname|name resolution|temporary failure|connection (refused|reset|timed out)|max retries exceeded|network is unreachable|could not resolve host|dial tcp|timeout|stream error|unexpected EOF|HTTP 50[234]'
PTR_PRIMARY_RE='API rate limit exceeded|RATE_LIMITED'
PTR_SECONDARY_RE='secondary rate limit|abuse detection|HTTP 429'

# Exit codes (stable contract for scripts and launchd).
PTR_EX_OK=0
PTR_EX_UNEXPECTED=1
PTR_EX_USAGE=2
PTR_EX_DEP=3
PTR_EX_AUTH=4
PTR_EX_INCOMPLETE=5
PTR_EX_CONFIG=6

# Owner / repo names are composed into search queries: validate first.
PTR_NAME_RE='^[A-Za-z0-9_.-]+$'

# ---------------------------------------------------------------------------
# Logging. Line format: <UTC ts> <LEVEL> <owner/repo|-> key=value ...
# Levels: INFO SKIP WARN INCOMPLETE AUTH-FAIL ERROR. Appended to sync.log when
# PTR_SYNC_LOG is set. Never pass tokens to these functions.
PTR_SYNC_LOG=""

ptr_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

log() {
  local level="$1" scope="$2"; shift 2
  local line
  line="$(ptr_ts) $level ${scope:--} $*"
  printf '%s\n' "$line" >&2
  if [ -n "$PTR_SYNC_LOG" ]; then
    printf '%s\n' "$line" >>"$PTR_SYNC_LOG"
  fi
}

say() { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

die() {
  local code="$1"; shift
  printf 'ERROR: %s\n' "$*" >&2
  exit "$code"
}

# ---------------------------------------------------------------------------
# Small helpers.

ptr_valid_name() {
  printf '%s' "$1" | grep -Eq "$PTR_NAME_RE"
}

ptr_is_uint() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

# Atomic text write: ptr_write_atomic <dest> (content on stdin).
ptr_write_atomic() {
  local dest="$1" tmp
  tmp="$dest.tmp.$$"
  cat >"$tmp" && mv -f "$tmp" "$dest"
}

# jq with the skill's module path.
ptr_jq() {
  jq -L "$PTR_JQ_DIR" "$@"
}

# Resolve a --since value (YYYY-MM-DD, full ISO, or relative Nd|Nw|Nm|Ny) to ISO UTC.
ptr_since_iso() {
  ptr_jq -nr --arg s "$1" 'include "util"; $s | since_iso' 2>/dev/null
}

# Reset time (epoch seconds) of the primary rate limit for the resource the
# failed command used. `gh api rate_limit` is free; GH_TOKEN of the caller's
# per-command prefix is inherited. Prints nothing when unknown.
# Usage: ptr_rate_reset <graphql|core>
ptr_rate_reset() {
  local r
  r="$(gh api rate_limit --jq ".resources.$1.reset" 2>/dev/null || true)"
  case "$r" in
    ''|*[!0-9]*) return 0 ;;
  esac
  printf '%s\n' "$r"
}

# Retry a command on network errors only; wait for the reset on a primary rate
# limit (bounded); back off on secondary rate limits.
# Usage: ptr_retry <label> <outfile> <errfile> cmd...
# Each attempt rewrites <outfile> (stdout) and <errfile> (stderr).
ptr_retry() {
  local label="$1" outf="$2" errf="$3"; shift 3
  local i=1 s=1 p=1 res reset w now
  while :; do
    if "$@" >"$outf" 2>"$errf"; then
      if [ "$p" -gt 1 ]; then
        log INFO "$label" "rate_limit_resumed"
      fi
      return 0
    fi
    if grep -qiE "$PTR_PRIMARY_RE" "$errf"; then
      case " $* " in
        *" graphql "*) res=graphql ;;
        *) res=core ;;
      esac
      reset="$(ptr_rate_reset "$res")"
      if [ -n "$reset" ]; then
        if [ "$p" -gt "$PTR_PRIMARY_TRIES" ]; then
          log ERROR "$label" "primary_rate_limit_retries_exhausted tries=$PTR_PRIMARY_TRIES"
          return 1
        fi
        now="$(date -u +%s)"
        w=$((reset - now + PTR_RATE_MARGIN))
        [ "$w" -ge 1 ] || w=1
        if [ "$w" -gt "$PTR_RATE_MAX_WAIT" ]; then
          log ERROR "$label" "rate_limit_wait_exceeds_cap wait=${w}s cap=${PTR_RATE_MAX_WAIT}s"
          return 1
        fi
        log WARN "$label" "primary_rate_limit resource=$res reset=$(jq -nr --argjson r "$reset" '$r | todate') wait=${w}s try=$p/$PTR_PRIMARY_TRIES"
        sleep "$w"
        p=$((p + 1))
        continue
      fi
    fi
    if grep -qiE "$PTR_SECONDARY_RE|$PTR_PRIMARY_RE" "$errf"; then
      if [ "$s" -ge "$PTR_SECONDARY_TRIES" ]; then
        return 1
      fi
      log WARN "$label" "secondary_limit try=$s/$PTR_SECONDARY_TRIES wait=${PTR_SECONDARY_WAIT}s"
      sleep "$PTR_SECONDARY_WAIT"
      s=$((s + 1))
      continue
    fi
    if ! grep -qiE "$PTR_NET_ERROR_RE" "$errf"; then
      return 1
    fi
    if [ "$i" -ge "$PTR_NET_TRIES" ]; then
      return 1
    fi
    log WARN "$label" "network_error try=$i/$PTR_NET_TRIES wait=${PTR_NET_WAIT}s"
    sleep "$PTR_NET_WAIT"
    i=$((i + 1))
  done
}

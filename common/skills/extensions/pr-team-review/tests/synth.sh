#!/bin/bash
# 16x synthetic scale check (6,416 PRs, ~34,000 comments). Fully synthetic:
# no fixture content is copied. Writes only under a temp dir.
#
#   /bin/bash tests/synth.sh            run and print timings
#   PTR_SYNTH_KEEP=1 ...                keep the temp dir (path printed)
#
# Budgets (spec): delta apply <= 1 s / <= 10 MB RSS; rebuild <= 12 s / <= 500 MB;
# query --file / --text <= 1 s. Summary regeneration is reported separately (R3).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd -P)"
SKILL="$(cd "$HERE/.." && pwd -P)"
BIN="$SKILL/bin/pr-team-review"
PRS="${PTR_SYNTH_PRS:-6416}"
PER_FILE=401

W="$(mktemp -d "${TMPDIR:-/tmp}/ptr-synth.XXXXXX")"
if [ "${PTR_SYNTH_KEEP:-0}" = 1 ]; then echo "keeping $W"; else trap 'rm -rf "$W"' EXIT; fi
export PATH="$HERE/fake-gh:$PATH"
export PR_TEAM_REVIEW_DIR="$W/data"
D="$W/data"
R="$D/acme/big"
mkdir -p "$R/raw"
jq -n '{repos: [{name: "big", owner: "acme", path: ".", account: "alice", enabled: true}], bots: [],
        backfill_months: 6, since: null, threshold: 3, min_recurring: 4, staleness_hours: 24, data_dir: null}' >"$D/config.json"

FAIL=0
# measure <label> <max seconds> <max MB|-> cmd... ; prints one result line
measure() {
  local label="$1" max_s="$2" max_mb="$3"; shift 3
  /usr/bin/time -l "$@" >"$W/m.out" 2>"$W/m.err" || { echo "  FAIL  $label (command failed)"; cat "$W/m.err" >&2; FAIL=$((FAIL + 1)); return 0; }
  local real rss mb verdict="ok"
  real="$(awk '/ real / { print $1 }' "$W/m.err" | tail -n 1)"
  rss="$(awk '/maximum resident set size/ { print $1 }' "$W/m.err" | tail -n 1)"
  mb="$(awk -v b="$rss" 'BEGIN { printf "%.1f", b / 1048576 }')"
  if awk -v r="$real" -v m="$max_s" 'BEGIN { exit !(r > m) }'; then verdict="FAIL"; fi
  if [ "$max_mb" != "-" ] && awk -v r="$mb" -v m="$max_mb" 'BEGIN { exit !(r > m) }'; then verdict="FAIL"; fi
  [ "$verdict" = "ok" ] || FAIL=$((FAIL + 1))
  printf '  %-5s %-34s %6.2f s %7s MB   (budget %s s / %s MB)\n' "$verdict" "$label" "$real" "$mb" "$max_s" "$max_mb"
}

# Synthetic GraphQL search node for PR $n (optionally with an extra comment).
GEN='
def words: ["widget", "cache", "helper", "extract", "rounding", "retry", "config", "flag", "test", "naming", "error", "timeout"];
def text($n; $len): ([range(0; ($len / 8 | floor))] | map(words[(. * 7 + $n) % 12]) | join(" "))[0:$len];
def labels: ["issue (blocking)", "suggestion", "nit", "question", "thought", "praise", "note", "issue", "chore"];
def path($n; $k): "src/mod\(($n * 3 + $k) % 40)/file\(($n + $k * 5) % 10).ts";
def who($n): ["alice", "bob", "carol", "dave", "erin"][$n % 5];
def node($n; $extra):
  (2 + (if $n % 3 == 0 then 1 else 0 end) + $extra) as $threads
  | {number: $n, title: "Change \($n): \(text($n; 40))", url: "https://github.com/acme/big/pull/\($n)",
     state: "MERGED", isDraft: false,
     createdAt: "2026-01-01T00:00:00Z", updatedAt: ("2026-01-01T00:00:00Z" | fromdate + $n * 600 | todate), mergedAt: null,
     body: text($n; 1500), author: {login: who($n + 1), __typename: "User"},
     repository: {nameWithOwner: "acme/big"}, baseRefName: "main", headRefName: "feat/T-\($n)",
     additions: ($n % 300), deletions: ($n % 50), changedFiles: 5,
     files: {totalCount: 5, nodes: [range(0; 5) as $k | {path: path($n; $k)}]},
     reviews: {totalCount: 2, nodes: [
       {id: "R\($n)", url: "https://github.com/acme/big/pull/\($n)#pullrequestreview-\($n)", author: {login: who($n), __typename: "User"}, state: "COMMENTED",
        body: "Thanks!\n\n1. \(labels[$n % 9]): \(text($n; 120))\n2. \(labels[($n + 3) % 9]): \(text($n + 1; 120))\n- \(labels[($n + 5) % 9]): \(text($n + 2; 80))", submittedAt: "2026-02-01T00:00:00Z"},
       {id: "B\($n)", url: "https://github.com/acme/big/pull/\($n)#pullrequestreview-b\($n)", author: {login: "ci-bot", __typename: "Bot"}, state: "COMMENTED",
        body: "Report: \(text($n; 200))", submittedAt: "2026-02-01T00:00:00Z"}]},
     comments: {totalCount: 1, nodes: [{id: "I\($n)", url: "https://github.com/acme/big/pull/\($n)#issuecomment-\($n)", author: {login: who($n + 2), __typename: "User"},
        body: text($n + 1; 200), createdAt: "2026-02-02T00:00:00Z"}]},
     reviewThreads: {totalCount: $threads, nodes: [range(0; $threads) as $k |
       {id: "T\($n)_\($k)", isResolved: ($k % 2 == 0), path: path($n; $k), line: ($k * 10 + 1), originalLine: ($k * 10 + 1),
        comments: {totalCount: 1, nodes: [{id: "C\($n)_\($k)", url: "https://github.com/acme/big/pull/\($n)#discussion_r\($n)\($k)", author: {login: who($n + $k), __typename: "User"},
          body: "\(labels[($n + $k) % 9]): \(text($n + $k; 260))", createdAt: "2026-02-03T00:00:00Z",
          diffHunk: text($n * 2 + $k; 600)}]}}]}};
def envelope($run; $nums; $extra):
  [$nums[] | node(.; $extra)] as $nodes
  | {schema: 1, run_id: $run, repo: "acme/big", window: {from: "2026-01-01T00:00:00Z", to: $run},
     chunks: [{from: "2026-01-01T00:00:00Z", to: "2026-12-01T00:00:00Z", issueCount: ($nodes | length),
       collected: ($nodes | length), pages: (($nodes | length) / 20 | ceil), cost: 1, overflow: false,
       pages_data: [range(0; ($nodes | length); 20) as $i
         | {data: {rateLimit: {cost: 1, remaining: 4000, resetAt: "2030-01-01T00:00:00Z"},
                   search: {issueCount: ($nodes | length), pageInfo: {hasNextPage: false, endCursor: null},
                            nodes: $nodes[$i:($i + 20)]}}}]}],
     followups: [], complete: true};
'

echo "generating $PRS synthetic PRs in $(( (PRS + PER_FILE - 1) / PER_FILE )) raw files..."
i=0
start=1
while [ "$start" -le "$PRS" ]; do
  end=$((start + PER_FILE - 1))
  [ "$end" -le "$PRS" ] || end="$PRS"
  run="$(printf '2026-%02d-01T000000Z' $((i % 12 + 1)))"
  [ "$i" -lt 12 ] || run="$(printf '2026-12-%02dT000000Z' $((i - 10)))"
  jq -nc --arg run "$run" --argjson a "$start" --argjson b "$end" "$GEN"' envelope($run; [range($a; $b + 1)]; 0)' >"$R/raw/$run.json"
  start=$((end + 1))
  i=$((i + 1))
done
printf '2026-12-31T00:00:00Z\n' >"$R/cursor"

# 34-PR delta: 20 existing PRs gain a thread, 14 new PRs.
jq -nc --argjson top "$PRS" "$GEN"'
  envelope("2027-01-01T000000Z"; [range($top - 19; $top + 15)]; 1)' >"$W/delta.json"

# Rebuild budget 12 s (R22): the repair path at 16x measures 9.5-10.0 s; real data ~1.5 s; the daily delta (0.4 s) is unchanged.
measure "index --rebuild ($PRS PRs)" 12 500 /bin/bash "$BIN" index --rebuild --repo acme/big
read -r nprs ncom <<EOF
$(jq -r '"\(.totals.prs) \(.generated_from.comments)"' "$R/stats.json")
EOF
echo "  corpus: $nprs PRs, $ncom comments, index.ndjson $(du -m "$R/index.ndjson" | cut -f1) MB"

cp "$W/delta.json" "$R/raw/2027-01-01T000000Z.json"
cat >"$W/apply.sh" <<EOF
set -euo pipefail
PTR_SOURCE_ONLY=1 . "$BIN"
ptr_mk_tmp
index_apply "$R" "$R/raw/2027-01-01T000000Z.json"
index_ndjson "$R"
EOF
cat >"$W/summary.sh" <<EOF
set -euo pipefail
PTR_SOURCE_ONLY=1 . "$BIN"
index_summary "$R" acme/big 2027-01-01T00:00:00Z 3
EOF
measure "delta apply (34 PRs) + index.ndjson" 1 10 /bin/bash "$W/apply.sh"
echo "  after delta: $(grep -c . "$R/index.ndjson") PRs"
measure "summary regen (R3, report only)" 2 - /bin/bash "$W/summary.sh"
measure "query --file mod7/file3" 1 - /bin/bash "$BIN" query --file mod7/file3
measure "query --text (no match, full scan)" 1 - /bin/bash "$BIN" query --text "zzz-no-such-term"
measure "query --text rounding" 1 - /bin/bash "$BIN" query --text rounding
measure "query --recurring extract (full scan)" 2 - /bin/bash "$BIN" query --recurring extract
COVFILES="package-lock.json src/mod3/__snapshots__/a.snap"
for k in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19; do COVFILES="$COVFILES src/mod$((k * 2))/file$((k % 10)).ts"; done
# shellcheck disable=SC2086
measure "query --coverage (20 files, --exclude-pr)" 1 - /bin/bash "$BIN" query --exclude-pr 5 --coverage $COVFILES
measure "query --recurring extract --exclude-pr" 2 - /bin/bash "$BIN" query --recurring extract --exclude-pr 5
measure "query --touched src/mod7/ (dir prefix)" 1 - /bin/bash "$BIN" query --touched src/mod7/ --limit 10
measure "status" 1 - /bin/bash "$BIN" status

if [ "$FAIL" = 0 ]; then echo "synth: all within budget"; else echo "synth: $FAIL over budget"; fi
[ "$FAIL" = 0 ]

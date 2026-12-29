#!/bin/bash
# Offline checks for pr-team-review. No network: a fake `gh` (tests/fake-gh)
# is prepended to PATH. Everything is written under a temp dir.
#
#   /bin/bash tests/check.sh              lint + unit + CLI checks
#   /bin/bash tests/check.sh --perf       also run tests/synth.sh (16x scale)
#
# Optional fixture parity against prototype payloads (read-only; any layout
# <raw>/<repo>/*.json with matching <index>/<repo>.json):
#   PTR_PARITY_RAW=<raw dir> PTR_PARITY_INDEX=<index dir> /bin/bash tests/check.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd -P)"
SKILL="$(cd "$HERE/.." && pwd -P)"
BIN="$SKILL/bin/pr-team-review"
JQD="$SKILL/assets/jq"
FIX="$HERE/fixtures"
PERF=0
[ "${1:-}" = "--perf" ] && PERF=1

W="$(mktemp -d "${TMPDIR:-/tmp}/ptr-check.XXXXXX")"
trap 'rm -rf "$W"' EXIT

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }
check() { # check <name> <cmd...>
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}
eq() { # eq <name> <expected> <actual>
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (expected '$2', got '$3')"; fi
}
section() { printf '\n== %s\n' "$1"; }

# Run the CLI with the fake gh, a private data dir and a given cwd.
export PATH="$HERE/fake-gh:$PATH"
export PTR_NET_WAIT=0 PTR_SECONDARY_WAIT=0
export FAKE_GH_CALLS="$W/gh-calls.log"
run() { # run <cwd> <data dir> args... ; sets RC, output in $W/out, $W/err
  local cwd="$1" data="$2"; shift 2
  RC=0
  (cd "$cwd" && PR_TEAM_REVIEW_DIR="$data" /bin/bash "$BIN" "$@") >"$W/out" 2>"$W/err" </dev/null || RC=$?
}
mkrepo() { # mkrepo <dir> <remote url>
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" remote add origin "$2"
}
tree_sum() { (cd "$1" && find . -type f | LC_ALL=C sort | xargs cksum) | cksum; }

# ---------------------------------------------------------------------------
section "lint"
for f in "$BIN" "$SKILL"/bin/lib/*.sh "$HERE"/*.sh "$HERE/fake-gh/gh"; do
  check "bash -n $(basename "$f")" /bin/bash -n "$f"
done
n="$({ grep -rEn 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)|&>>|local -n' "$SKILL/bin" || true; } | wc -l | tr -d " ")"
eq "no bash-4 constructs in bin/" 0 "$n"
n="$({ grep -rhoF '.reviews/knowledge/history' "$SKILL/bin" || true; } | wc -l | tr -d " ")"
eq "data-dir name defined exactly once in bin/" 1 "$n"
n="$({ grep -rn 'review-workflow' "$SKILL/bin" || true; } | grep -vc 'ROOT locator' || true)"
eq "no review-workflow reference in bin/ beyond the ROOT locator" 0 "$n"
n="$({ grep -rn 'sdd-workflow' "$SKILL/bin" || true; } | wc -l | tr -d " ")"
eq "no sdd-workflow reference in bin/" 0 "$n"
n="$({ grep -rEn 'gh pr (review|comment|merge|edit)|-X (POST|PATCH|PUT|DELETE)|--method (POST|PATCH|PUT|DELETE)|auth switch' "$SKILL/bin" || true; } | wc -l | tr -d " ")"
eq "no mutating gh calls in bin/" 0 "$n"
if [ -f "$SKILL/SKILL.md" ]; then
  n="$(grep -Ec 'gh pr (review|comment|merge)' "$SKILL/SKILL.md" || true)"
  eq "no posting commands in SKILL.md" 0 "$n"
fi
# Report header v8 is documented; the old header line and footer are gone.
for f in "$SKILL/references/report-format.md"; do
  for k in '^\*\*Pull request\*\*$' '^- Commit: ' '^\*\*This review\*\*$' '^\*\*Verdict: ' '^- Memory note'; do
    check "report-format.md documents '$k'" grep -Eq "$k" "$f"
  done
  n="$({ grep -hE '^\*\*PR:\*\*|^repo: owner/repo · pr: N|^# Review — owner/repo#N: ' "$f" "$SKILL/SKILL.md" || true; } | wc -l | tr -d ' ')"
  eq "no old **PR:** line / footer / titled heading in report docs" 0 "$n"
done
# Group 17 skill/doc rules (K1, K2, K5-K7).
n="$({ grep -rIn 'PR sequence' "$SKILL/SKILL.md" "$SKILL/references" || true; } | wc -l | tr -d ' ')"
eq "no 'PR sequence' left in SKILL.md / references (now Merge dependencies)" 0 "$n"
for k in 'Merge dependencies' 'none open \(searched' 'Needs first' 'Waiting on this' 'Checked and dropped' 'Where to look is free' '--state open' 'exception: `--pr N`|Exception: `--pr N`' 'no `--since`'; do
  check "SKILL.md documents '$k'" grep -Eq -- "$k" "$SKILL/SKILL.md"
done
for k in 'Merge dependencies' 'none open \(searched' 'Needs first' 'Waiting on this' 'Checked and dropped' 'Where to look is free'; do
  check "report-format.md documents '$k'" grep -Eq -- "$k" "$SKILL/references/report-format.md"
done
check "cookbook: --since is the comment time with pr_date fallback" grep -Eq 'comment time `at`.*pr_date' "$SKILL/references/query-cookbook.md"
check "cookbook: --pr exempt from --exclude-pr" grep -Eq 'Exempt from the "always pass `--exclude-pr`"' "$SKILL/references/query-cookbook.md"
check "cookbook + schema explain label vs match_label" sh -c "grep -q 'label. vs .match_label' '$SKILL/references/query-cookbook.md' && grep -q 'match_label. is term-level' '$SKILL/references/schema.md'"
check "cookbook Merge-dependencies recipe uses --state open" grep -q "state open" "$SKILL/references/query-cookbook.md"
# Group 19 skill/doc rules (M3, M4, M6, layout docs).
for k in '_reviews/' 'sha7' 'Previous review' 'never evidence' 'only inside `_reviews/`'; do
  check "SKILL.md documents '$k'" grep -Eq -- "$k" "$SKILL/SKILL.md"
done
n="$({ grep -n 'fixed since' "$SKILL/SKILL.md" || true; } | grep -vc 'no "fixed since"' || true)"
eq "SKILL.md has no 'fixed since' section (only the prohibition)" 0 "$n"
for k in 'Previous review' 'Saved copy'; do
  check "report-format.md documents '$k'" grep -q -- "$k" "$SKILL/references/report-format.md"
done
n="$({ grep -rnE '[A-Za-z0-9_.-]+__[A-Za-z0-9_.-]+/' "$SKILL/references" "$SKILL/SKILL.md" "$SKILL/README.md" || true; } | { grep -vE '__snapshots__|__typename|legacy|Legacy|Migration|migrat|\*__\*|<owner>__<repo>|owner__repo' || true; } | wc -l | tr -d ' ')"
eq "docs show no flat owner__repo path outside legacy/migration text" 0 "$n"
n="$({ grep -rnE '(^|[^a-z])_reviews' "$SKILL/bin" "$SKILL/assets/jq" --exclude=reviews.sh || true; } | { grep -vE ':[0-9]+:\s*#' || true; } | wc -l | tr -d ' ')"
eq "bin/ writes nothing to _reviews (only comments mention it)" 0 "$n"
check "SKILL.md within ~220 lines" test "$(wc -l <"$SKILL/SKILL.md" | tr -d ' ')" -le 220
# Group 20 skill/doc rules (N1, N2, N5, N6).
for f in "$SKILL/SKILL.md" "$SKILL/references/report-format.md"; do
  b="$(basename "$f")"
  check "$b has the <pr>[-<ticket>]-<date>-<sha7>.md grammar" grep -Fq '<pr>[-<ticket>]-<date>-<sha7>.md' "$f"
  check "$b mentions one file per (PR, sha7)" grep -Eq 'One file per|one file per' "$f"
  check "$b finds the previous review via reviews --pr" grep -Fq 'reviews --pr' "$f"
  check "$b mentions the THHMM/T form" grep -Eq 'THHMM' "$f"
done
check "report-format.md documents GH-N detection" grep -Fq 'GH-N' "$SKILL/references/report-format.md"
check "report-format.md: previous review found by name, not mtime" grep -Eq 'by name.*not mtime|not mtime' "$SKILL/references/report-format.md"
check "SKILL.md: previous review by name, not mtime" grep -Eq 'not mtime' "$SKILL/SKILL.md"
n="$({ grep -rIn '<pr>-<sha7>\.md' "$SKILL/SKILL.md" "$SKILL/references" "$SKILL/README.md" || true; } | wc -l | tr -d ' ')"
eq "no old <pr>-<sha7>.md naming left in the docs" 0 "$n"
n="$({ grep -n 'ls -t' "$SKILL/SKILL.md" || true; } | wc -l | tr -d ' ')"
eq "SKILL.md never relies on ls -t / mtime" 0 "$n"
check "runbook documents the reviews command and the 12 s rebuild budget" sh -c "grep -q 'reviews --ticket' '$SKILL/references/runbook.md' && grep -q 'rebuild ≤ 12 s' '$SKILL/references/runbook.md'"
check "cookbook documents the reviews recipes" sh -c "grep -q 'reviews --ticket' '$SKILL/references/query-cookbook.md' && grep -q 'reviews --pr' '$SKILL/references/query-cookbook.md' && grep -q -- '--export' '$SKILL/references/query-cookbook.md'"
check "synth budget for rebuild is 12 s" grep -q 'index --rebuild (\$PRS PRs)" 12 500' "$SKILL/tests/synth.sh"
# Group 18 skill/doc rules (L1 Kind, L2 Previously raised, read-only GraphQL).
for f in "$SKILL/SKILL.md" "$SKILL/references/report-format.md"; do
  b="$(basename "$f")"
  for k in '\*\*Kind:\*\*' 'Previously raised on this PR' 'already addressed' 'state from memory as of'; do
    check "$b documents '$k'" grep -Eq -- "$k" "$f"
  done
  check "$b lists the four kinds in precedence order" grep -Eq 'contradiction.*decision.*reinforcement.*precedent' "$f"
  check "$b has a Kind column after Priority" grep -Eq '\| # \| Priority \| Kind \|' "$f"
done
check "cookbook ships the reviewThreads query (isResolved/isOutdated)" sh -c "grep -q 'reviewThreads' '$SKILL/references/query-cookbook.md' && grep -q 'isResolved' '$SKILL/references/query-cookbook.md' && grep -q 'isOutdated' '$SKILL/references/query-cookbook.md'"
n="$({ grep -rIn 'mutation' "$SKILL/SKILL.md" "$SKILL/references/query-cookbook.md" || true; } | grep -vc -iE 'never (a )?mutation|never mutations|no .*mutation|forbid|not a mutation' || true)"
eq "'mutation' appears in SKILL.md/cookbook only inside the prohibition" 0 "$n"
n="$({ grep -rEn 'gh pr (review|comment|merge|checks)|gh api (-X|--method) |-f query=.*mutation' "$SKILL/bin" "$SKILL/SKILL.md" "$SKILL/references" || true; } | grep -vc 'no `gh pr checks`' || true)"
eq "no mutating gh calls in bin/, SKILL.md or references/" 0 "$n"
n="$({ grep -In 'gh api graphql' "$SKILL/SKILL.md" "$SKILL/references/query-cookbook.md" "$SKILL/references/report-format.md" || true; } | grep -vc 'reviewThreads' || true)"
eq "'gh api graphql' appears in SKILL.md/cookbook/report-format only with reviewThreads" 0 "$n"
n="$({ grep -rn 'isResolved\|isOutdated' "$SKILL/bin" "$SKILL/assets/jq" || true; } | grep -v 'assets/graphql' | grep -c 'isOutdated' || true)"
eq "no isOutdated handling added to bin/ or assets/jq (skill/docs only)" 0 "$n"
# Group 16 skill/doc rules (J1, J4-J8).
if [ -f "$SKILL/SKILL.md" ]; then
  for k in 'N = 1 → at most Minor' '`### PR-level` group comes first' "--search '\"KEY-123\"'" 'Confirm against base' 'contents/<path>\?ref=<base>' 'search/code' '`evidence: false`'; do
    check "SKILL.md documents '$k'" grep -Eq -- "$k" "$SKILL/SKILL.md"
  done
  n="$(grep -hE -- '--limit 50' "$SKILL/SKILL.md" "$SKILL"/references/*.md | grep -vc 'recurring' || true)"
  eq "--limit 50 appears only together with --recurring" 0 "$n"
  n="$({ grep -rEn 'gh api (-X|--method) ' "$SKILL/bin" "$SKILL/SKILL.md" || true; } | wc -l | tr -d ' ')"
  eq "no mutating gh api method in bin/ or SKILL.md" 0 "$n"
fi
check "report-format.md: PR-level group rendered before file groups" sh -c "awk '/^### PR-level/ {p=NR} /^### src\\/path/ {f=NR} END {exit !(p && f && p < f)}' '$SKILL/references/report-format.md'"
# Exact-key search filter shipped in the cookbook behaves as documented.
flt="$(grep -m1 '^| jq --arg k' "$SKILL/references/query-cookbook.md" | sed -E "s/^[^']*'(.*)'[^']*\$/\\1/")"
check "cookbook ships the exact-key jq filter" test -n "$flt"
prs='[{"number":1,"title":"PAY-123 fix","headRefName":"x","body":""},{"number":2,"title":"t","headRefName":"feature/pay-123-x","body":null},{"number":3,"title":"billing 123 thing","headRefName":"a","body":"pay 123"},{"number":4,"title":"PAY-1234 other","headRefName":"b","body":""},{"number":5,"title":"XPAY-123","headRefName":"b","body":""},{"number":6,"title":"t","headRefName":"b","body":"see (pay-123)."}]'
eq "exact key: keeps title/branch/body matches, drops fuzzy and longer/prefixed keys" "1,2,6" "$(printf '%s' "$prs" | jq -r --arg k PAY-123 "$flt | map(.number) | join(\",\")")"
eq "exact key PAY-12 excludes PAY-123" "9" "$(printf '[{"number":8,"title":"PAY-123 other","headRefName":"","body":""},{"number":9,"title":"PAY-12 x","headRefName":"","body":""}]' | jq -r --arg k PAY-12 "$flt | map(.number) | join(\",\")")"
# Group 15 skill rules are documented (static checks of SKILL.md / report-format.md).
if [ -f "$SKILL/SKILL.md" ]; then
  for k in 'Priority\*\* from how the team raised' 'evidence: false' 'No CI\.' 'generated_patterns' 'actively follow|actively follows' 'MAY name PRs'; do
    check "SKILL.md documents '$k'" grep -Eq "$k" "$SKILL/SKILL.md"
  done
  eq "statusCheckRollup only in the SKILL.md prohibition" 1 "$(grep -c 'statusCheckRollup' "$SKILL/SKILL.md" || true)"
  check "statusCheckRollup line is the No-CI prohibition" grep -Eq 'No CI\..*Never fetch.*statusCheckRollup' "$SKILL/SKILL.md"
  eq "SKILL.md within ~220 lines" 1 "$([ "$(wc -l <"$SKILL/SKILL.md" | tr -d ' ')" -le 220 ] && echo 1 || echo 0)"
fi
n="$({ grep -rEn 'gh pr (review|comment|merge|checks)' "$SKILL/bin" "$SKILL/SKILL.md" || true; } | wc -l | tr -d ' ')"
eq "no gh pr review/comment/merge/checks in bin/ or SKILL.md" 0 "$n"
n="$({ grep -rIn 'v[7]\b' "$SKILL" || true; } | wc -l | tr -d ' ')"
eq "no stale report-format version text left in the skill dir" 0 "$n"
for k in 'Severity from team history' 'author replies|Author replies|comment by the PR' 'generated files excluded' 'MAY name PRs' 'N = 1' 'praise' 'Base lookups'; do
  check "report-format.md documents '$k'" grep -Eq "$k" "$SKILL/references/report-format.md"
done
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck" shellcheck -s bash -x "$BIN" "$SKILL"/bin/lib/*.sh
else
  printf '  skip  shellcheck (not installed)\n'
fi

# ---------------------------------------------------------------------------
section "cc.jq labels"
cc() { jq -nrc -L "$JQD" --arg b "$1" 'include "cc"; $b | cc_parse | "\(.cc_label)|\(.decoration // [] | join(","))|\(.blocking)"'; }
eq "**issue (blocking)**:" "issue|blocking|true" "$(cc '**issue (blocking)**: must fix')"
eq "nit: -> nitpick" "nitpick||null" "$(cc 'nit: rename')"
eq "note (non-blocking):" "note|non-blocking|false" "$(cc 'note (non-blocking): fyi')"
eq "Suggestion(blocking, security):" "suggestion|blocking,security|true" "$(cc 'Suggestion(blocking, security): s')"
eq "two decorations: issue (non-blocking) (observability):" "issue|non-blocking,observability|false" "$(cc 'issue (non-blocking) (observability): x')"
eq "Blocker: -> issue blocking" "issue|blocking|true" "$(cc 'Blocker: must fix')"
eq "**Blocker**: bold" "issue|blocking|true" "$(cc '**Blocker**: must fix')"
eq "**High:** -> issue high (not blocking)" "issue|high|null" "$(cc '**High:** retry storm')"
eq "Medium: -> suggestion" "suggestion|medium|null" "$(cc 'Medium: rename')"
eq "Low: -> suggestion low, not blocking" "suggestion|low|false" "$(cc 'Low: typo')"
eq "High level: is not a severity prefix" "null||null" "$(cc 'High level: overview')"
eq "unlabelled" "null||null" "$(cc 'plain text')"
eq "label only at start of body" "null||null" "$(cc 'hello
nit: no')"

# ---------------------------------------------------------------------------
section "normalize.jq (GraphQL sample)"
jq -c -L "$JQD" --argjson bots '["ci-helper"]' -f "$JQD/normalize.jq" "$FIX/graphql-sample.json" >"$W/norm.ndjson"
eq "3 PR records" 3 "$(grep -c . "$W/norm.ndjson")"
eq "follow-up threads applied (PR 12 has 3 threads)" 3 "$(jq -r 'select(.number == 12) | [.comments[] | .thread_id // empty] | unique | length' "$W/norm.ndjson")"
eq "blank review body dropped" 0 "$(jq -r 'select(.number == 12) | [.comments[] | select(.id == "PRR_a2")] | length' "$W/norm.ndjson")"
eq "bots tagged (Bot, [bot], bots[])" "ci-bot,ci-helper,deps-helper[bot]" "$(jq -rs '[.[].comments[] | select(.author_kind == "bot") | .author] | unique | join(",")' "$W/norm.ndjson")"
eq "review keeps id/state/at" "PRR_a1|CHANGES_REQUESTED|2026-09-11T10:00:00Z" "$(jq -r 'select(.number == 12) | .comments[] | select(.id == "PRR_a1") | "\(.id)|\(.state)|\(.at)"' "$W/norm.ndjson")"
eq "inline keeps thread/path/line/resolved" "PRRT_t1|src/tax/calc.ts|42|true" "$(jq -r 'select(.number == 12) | .comments[] | select(.id == "PRRC_1") | "\(.thread_id)|\(.path)|\(.line)|\(.resolved)"' "$W/norm.ndjson")"
eq "human_comment_count" "10:0 11:2 12:5" "$(jq -r '"\(.number):\(.human_comment_count)"' "$W/norm.ndjson" | tr '\n' ' ' | sed 's/ $//')"
eq "comment_url on every GraphQL comment" 0 "$(jq -s '[.[].comments[] | select(.comment_url == null)] | length' "$W/norm.ndjson")"
eq "inline comment_url kept" "https://github.com/acme/widgets/pull/12#discussion_r101" "$(jq -r 'select(.number == 12) | .comments[] | select(.id == "PRRC_1") | .comment_url' "$W/norm.ndjson")"
eq "label: blocking|nitpick|note|question|comment(bot)" "blocking|nitpick|note|question|comment" "$(jq -rs '[.[].comments[]] as $c | [("PRR_a1", "PRRC_3", "PRRC_2", "PRR_c1", "IC_c2") as $i | $c[] | select(.id == $i) | .label] | join("|")' "$W/norm.ndjson")"
eq "pr_date = merged_at, else updated_at" "11:2026-09-20T09:00:00Z 12:2026-09-12T15:00:00Z" "$(jq -r 'select(.number != 10) | "\(.number):\(.pr_date)"' "$W/norm.ndjson" | tr '\n' ' ' | sed 's/ $//')"
eq "outdated thread: line falls back to originalLine" 58 "$(jq -r 'select(.number == 12) | .comments[] | select(.id == "PRRC_4") | .line' "$W/norm.ndjson")"

section "normalize.jq (legacy shape) + merge.jq"
jq -c -L "$JQD" --argjson bots '[]' -f "$JQD/normalize.jq" "$FIX"/legacy/widgets/*.json | jq -nr -f "$JQD/merge.jq" | cut -f2 >"$W/legacy.ndjson"
eq "legacy: 2 PRs / 6 comments" "2/6" "$(jq -rs '"\(length)/\([.[].comments | length] | add)"' "$W/legacy.ndjson")"
eq "legacy: no comment urls, labels derived" "0|blocking,comment,praise,review,suggestion" "$(jq -rs '"\([.[].comments[] | select(.comment_url != null)] | length)|\([.[].comments[].label] | unique | join(","))"' "$W/legacy.ndjson")"
eq "legacy: id-less reviews get h: ids" 2 "$(jq -rs '[.[].comments[] | select(.id | startswith("h:"))] | length' "$W/legacy.ndjson")"
eq "merge: later run wins on resolved flip" true "$(jq -r 'select(.number == 5) | .comments[] | select(.id == "PRRC_L1") | .resolved' "$W/legacy.ndjson")"
eq "merge: first_seen_run kept" "2026-08-01T10:00:00Z" "$(jq -r 'select(.number == 5) | .first_seen_run' "$W/legacy.ndjson")"
cat "$W/legacy.ndjson" "$W/legacy.ndjson" | jq -nr -f "$JQD/merge.jq" | cut -f2 >"$W/legacy2.ndjson"
eq "merge: re-applied delta keeps counts" "2/6" "$(jq -rs '"\(length)/\([.[].comments | length] | add)"' "$W/legacy2.ndjson")"
jq -c '(.comments[] | select(.id == "PRRC_L1") | .resolved) = false | .last_seen_run = "z"' "$W/legacy.ndjson" >"$W/flip.ndjson"
eq "merge: delta wins on conflict" false "$(cat "$W/legacy.ndjson" "$W/flip.ndjson" | jq -nr -f "$JQD/merge.jq" | cut -f2 | jq -r 'select(.number == 5) | .comments[] | select(.id == "PRRC_L1") | .resolved')"

# ---------------------------------------------------------------------------
section "index --rebuild (fixtures, partial files excluded)"
mkdir -p "$W/fx/widgets" "$W/data-fx"
cp "$FIX"/legacy/widgets/*.json "$W/fx/widgets/"
cp "$FIX/legacy/widgets/2026-08-02T100000Z.json" "$W/fx/widgets/2026-08-03T100000Z.partial.json"
jq '.prs[0].number = 99' "$W/fx/widgets/2026-08-03T100000Z.partial.json" >"$W/p" && mv "$W/p" "$W/fx/widgets/2026-08-03T100000Z.partial.json"
run "$W" "$W/data-fx" index --rebuild --fixtures "$W/fx/widgets"
eq "rebuild exit 0" 0 "$RC"
eq "rebuild counts (partial ignored)" "widgets prs=2 comments=6" "$(cat "$W/out")"
eq "prs/<n>.json files" "5.json 6.json" "$(ls "$W/data-fx/_fixtures/widgets/prs" | tr '\n' ' ' | sed 's/ $//')"
eq "index.ndjson sorted by PR desc" "6 5" "$(jq -r .number "$W/data-fx/_fixtures/widgets/index.ndjson" | tr '\n' ' ' | sed 's/ $//')"

section "summary determinism"
cp "$W/data-fx/_fixtures/widgets/summary.md" "$W/s1.md"
cp "$W/data-fx/_fixtures/widgets/stats.json" "$W/s1.json"
run "$W" "$W/data-fx" index --rebuild --fixtures "$W/fx/widgets"
check "summary.md byte-identical" cmp "$W/s1.md" "$W/data-fx/_fixtures/widgets/summary.md"
check "stats.json byte-identical" cmp "$W/s1.json" "$W/data-fx/_fixtures/widgets/stats.json"
for s in "## Totals" "## Conventional Comments labels" "## Blocking comments" "## Hot spots"; do
  check "summary has '$s'" grep -qF "$s" "$W/s1.md"
done

if [ -n "${PTR_PARITY_RAW:-}" ] && [ -n "${PTR_PARITY_INDEX:-}" ]; then
  section "fixture parity (external, read-only)"
  for d in "$PTR_PARITY_RAW"/*/; do
    d="${d%/}"
    b="$(basename "$d")"
    [ -f "$PTR_PARITY_INDEX/$b.json" ] || continue
    exp="$(jq -r '"prs=\(.pr_count) comments=\(.comment_count)"' "$PTR_PARITY_INDEX/$b.json")"
    run "$W" "$W/data-parity" index --rebuild --fixtures "$d"
    eq "parity repo#$(printf '%s' "$b" | cksum | cut -c1-6)" "$b $exp" "$(cat "$W/out")"
  done
fi

# ---------------------------------------------------------------------------
section "init (single repo)"
export FAKE_GH_LOGINS="nobody alice"
export FAKE_GH_ACCESS="alice:acme/widgets alice:acme/gadgets"
mkrepo "$W/single" "git@github.com:acme/widgets.git"
mkdir -p "$W/single/src/deep"
run "$W/single/src/deep" "$W/single-data" init --no-gitignore
eq "init exit 0 from a subdir" 0 "$RC"
eq "single: enabled + account" "widgets|acme|.|alice|true" "$(jq -r '.repos[0] | "\(.name)|\(.owner)|\(.path)|\(.account)|\(.enabled)"' "$W/single-data/config.json")"
eq "single: defaults written" "[]|6|3|4|24" "$(jq -r '"\(.bots)|\(.backfill_months)|\(.threshold)|\(.min_recurring)|\(.staleness_hours)"' "$W/single-data/config.json")"
cp "$W/single-data/config.json" "$W/c1.json"
run "$W/single" "$W/single-data" init --no-gitignore
check "single: re-run leaves config byte-identical" cmp "$W/c1.json" "$W/single-data/config.json"

mkrepo "$W/noacc" "https://github.com/acme/secret.git"
run "$W/noacc" "$W/noacc-data" init --no-gitignore
eq "single: no account -> exit 4" 4 "$RC"
check "single: error names repo and accounts tried" grep -q 'acme/secret.*tried: nobody alice' "$W/err"
check "single: no config written" test ! -f "$W/noacc-data/config.json"

section "init (umbrella) + .gitignore"
mkdir -p "$W/umb"
mkrepo "$W/umb/widgets" "https://github.com/acme/widgets.git"
mkrepo "$W/umb/secret" "https://github.com/acme/secret"
mkdir -p "$W/umb/notes"
run "$W/umb" "$W/umb-data" init --no-gitignore
eq "umbrella: exit 0 despite one unreadable repo" 0 "$RC"
eq "umbrella: all disabled, null account kept" "secret:false:null widgets:false:alice" "$(jq -r '[.repos[] | "\(.name):\(.enabled):\(.account)"] | sort | join(" ")' "$W/umb-data/config.json")"
jq '(.repos[] | select(.name == "widgets")) |= (.enabled = true | .note = "hand edited")' "$W/umb-data/config.json" >"$W/u.json" && mv "$W/u.json" "$W/umb-data/config.json"
jq -c '.repos[] | select(.name == "widgets")' "$W/umb-data/config.json" >"$W/edited.before"
mkrepo "$W/umb/gadgets" "git@github.com:acme/gadgets.git"
run "$W/umb" "$W/umb-data" init --no-gitignore
jq -c '.repos[] | select(.name == "widgets")' "$W/umb-data/config.json" >"$W/edited.after"
check "umbrella re-run: edited entry identical" cmp "$W/edited.before" "$W/edited.after"
eq "umbrella re-run: new repo appended disabled" "gadgets:false:alice" "$(jq -r '.repos[-1] | "\(.name):\(.enabled):\(.account)"' "$W/umb-data/config.json")"
export FAKE_GH_ACCESS="$FAKE_GH_ACCESS alice:acme/secret"
run "$W/umb" "$W/umb-data" init --no-gitignore
eq "umbrella re-run: null account re-probed" "alice:false" "$(jq -r '.repos[] | select(.name == "secret") | "\(.account):\(.enabled)"' "$W/umb-data/config.json")"
mkrepo "$W/gi" "https://github.com/acme/widgets.git"
(cd "$W/gi" && /bin/bash "$BIN" init --gitignore) >/dev/null 2>&1 </dev/null
eq ".gitignore entry added once" 1 "$(grep -c '^\.reviews/knowledge/history/$' "$W/gi/.gitignore" 2>/dev/null || echo 0)"
(cd "$W/gi" && /bin/bash "$BIN" init --gitignore) >/dev/null 2>&1 </dev/null
eq ".gitignore not duplicated" 1 "$(grep -c '^\.reviews/knowledge/history/$' "$W/gi/.gitignore")"
eq "git status clean of data dir" "?? .gitignore" "$(git -C "$W/gi" status --porcelain)"

section "repos list|enable|disable"
run "$W/umb" "$W/umb-data" repos disable widgets
run "$W/umb" "$W/umb-data" repos enable gadgets
eq "enable flips only that entry" "gadgets:true secret:false widgets:false" "$(jq -r '[.repos[] | "\(.name):\(.enabled)"] | sort | join(" ")' "$W/umb-data/config.json")"
run "$W/umb" "$W/umb-data" repos enable nope
eq "unknown repo -> exit 6" 6 "$RC"
jq '(.repos[] | select(.name == "secret")).account = null' "$W/umb-data/config.json" >"$W/u.json" && mv "$W/u.json" "$W/umb-data/config.json"
run "$W/umb" "$W/umb-data" repos enable secret
eq "enable with null account -> exit 4" 4 "$RC"
run "$W/umb" "$W/umb-data" repos list
check "list shows header and cursor column" grep -q '^REPO *ENABLED *ACCOUNT *CURSOR' "$W/out"
check "list shows never for unsynced" grep -q 'acme/gadgets *true *alice *never' "$W/out"

# ---------------------------------------------------------------------------
section "sync guards (offline, fake gh)"
jq '.chunks[0].pages_data' "$FIX/graphql-sample.json" >"$W/search.json"
jq '.followups' "$FIX/graphql-sample.json" >"$W/followups.json"
export FAKE_GH_SEARCH="$W/search.json" FAKE_GH_FOLLOWUPS="$W/followups.json" FAKE_GH_ISSUECOUNT=3
D="$W/single-data"
R="$D/acme/widgets"
jq '.bots = ["ci-helper"]' "$D/config.json" >"$W/c.json" && cp "$W/c.json" "$D/config.json"
: >"$FAKE_GH_CALLS"
run "$W/single" "$D" sync --since 10d
eq "sync complete -> exit 0" 0 "$RC"
check "cursor written" test -s "$R/cursor"
eq "prs/<n>.json written" "10.json 11.json 12.json" "$(ls "$R/prs" | tr '\n' ' ' | sed 's/ $//')"
eq "index.ndjson rows" 3 "$(grep -c . "$R/index.ndjson")"
check "summary.md written" test -s "$R/summary.md"
eq "index rows carry comment_url + label + pr_date" 0 "$(jq -s '[.[] | .pr_date as $d | .comments[] | select(.comment_url == null or .label == null or $d == null)] | length' "$R/index.ndjson")"
eq "raw stored verbatim with followups" "1 true" "$(jq -r '"\(.followups | length) \(.complete)"' "$R"/raw/*.json)"
check "follow-up query issued for busy PR" grep -q 'pr-threads.graphql' "$FAKE_GH_CALLS"
check "sync.log has per-repo stats" grep -Eq 'INFO acme/widgets .*issueCount=[0-9]+ collected=[0-9]+ .*pages=[0-9]+ .*cost=[0-9]+ .*result=complete' "$D/sync.log"
n="$(grep -c 'fake-token' "$D/sync.log" || true)"
eq "no token in sync.log" 0 "$n"
n="$({ grep -rl 'fake-token' "$D" || true; } | wc -l | tr -d " ")"
eq "no token anywhere in data dir" 0 "$n"
CUR1="$(cat "$R/cursor")"
cp "$R/index.ndjson" "$W/idx1"
sleep 1
run "$W/single" "$D" sync --since 10d
eq "re-sync same data: counts unchanged" "$(jq -s '[.[].comments | length] | add' "$W/idx1")" "$(jq -s '[.[].comments | length] | add' "$R/index.ndjson")"

sleep 1
CUR2="$(cat "$R/cursor")"
FAKE_GH_WHOAMI=mallory run "$W/single" "$D" sync
eq "wrong identity -> exit 4" 4 "$RC"
eq "wrong identity: cursor unchanged" "$CUR2" "$(cat "$R/cursor")"
check "wrong identity: AUTH-FAIL logged" grep -q 'AUTH-FAIL acme/widgets reason=login_mismatch' "$D/sync.log"
n="$(ls "$R/raw" | grep -c . || true)"
eq "wrong identity: no new raw" 2 "$n"

sleep 1
FAKE_GH_ISSUECOUNT=13 FAKE_GH_SEARCH="" run "$W/single" "$D" sync
eq "incomplete (13 vs 0) -> exit 5" 5 "$RC"
eq "incomplete: cursor unchanged" "$CUR2" "$(cat "$R/cursor")"
check "incomplete: .partial.json written" sh -c "ls '$R'/raw/*.partial.json"
check "incomplete: INCOMPLETE logged" grep -q 'INCOMPLETE acme/widgets .*issueCount=13 collected=0 .*result=partial' "$D/sync.log"
eq "incomplete: not merged" 3 "$(grep -c . "$R/index.ndjson")"

# Crash recovery: a complete raw newer than the cursor is replayed first.
printf '%s\n' "$CUR1" >"$R/cursor.old"
jq -c '.run_id = "2099-01-01T000000Z" | .window.to = "2099-01-01T00:00:00Z" | (.chunks[0].pages_data[0].data.search.nodes[0].title) = "Replayed title"' "$FIX/graphql-sample.json" >"$R/raw/2099-01-01T000000Z.json"
FAKE_GH_ISSUECOUNT=0 FAKE_GH_SEARCH="" run "$W/single" "$D" sync
eq "replay: newer complete raw merged" "Replayed title" "$(jq -r .title "$R/prs/12.json")"
check "replay logged" grep -q 'replayed=1' "$D/sync.log"
rm -f "$R/raw/2099-01-01T000000Z.json" "$R/cursor.old"
printf '%s\n' "$CUR2" >"$R/cursor"

section "sync: primary rate limit waits for the reported reset (fake gh)"
export FAKE_GH_STATE="$W/fake-state"
rm -f "$FAKE_GH_STATE".*
CURA="$(cat "$R/cursor")"
sleep 1
t0="$(date +%s)"
FAKE_GH_PRIMARY_FAILS=1 FAKE_GH_RESET_IN=2 PTR_RATE_MARGIN=0 FAKE_GH_ISSUECOUNT=3 run "$W/single" "$D" sync --since 10d
t1="$(date +%s)"
eq "W3a: primary limit with reset in 2 s -> sync exit 0" 0 "$RC"
check "W3a: cursor advanced" test "$(cat "$R/cursor")" != "$CURA"
check "W3a: log has primary_rate_limit (resource, reset, wait)" grep -Eq 'WARN acme/widgets primary_rate_limit resource=graphql reset=[0-9T:Z-]+ wait=[0-9]+s try=1/2' "$D/sync.log"
check "W3a: log has rate_limit_resumed" grep -q 'INFO acme/widgets rate_limit_resumed' "$D/sync.log"
check "W3a: waited the reset, not a fixed backoff (< 10 s)" test $((t1 - t0)) -lt 10
n="$(grep -c 'secondary_limit' "$D/sync.log" || true)"
eq "W3a: no secondary backoff used" 0 "$n"
CURB="$(cat "$R/cursor")"
rm -f "$FAKE_GH_STATE".*
sleep 1
t0="$(date +%s)"
FAKE_GH_PRIMARY_FAILS=9 FAKE_GH_RESET_IN=99999 PTR_RATE_MAX_WAIT=3 FAKE_GH_ISSUECOUNT=3 run "$W/single" "$D" sync --since 10d
t1="$(date +%s)"
check "W3b: reset beyond the cap -> non-zero exit" test "$RC" -ne 0
check "W3b: rate_limit_wait_exceeds_cap logged" grep -Eq 'ERROR acme/widgets rate_limit_wait_exceeds_cap wait=[0-9]+s cap=3s' "$D/sync.log"
eq "W3b: cursor unchanged" "$CURB" "$(cat "$R/cursor")"
check "W3b: no long sleep (< 10 s)" test $((t1 - t0)) -lt 10
rm -f "$FAKE_GH_STATE".*
sleep 1
FAKE_GH_SECONDARY_FAILS=1 PTR_SECONDARY_WAIT=0 FAKE_GH_ISSUECOUNT=3 run "$W/single" "$D" sync --since 10d
eq "W3c: secondary limit still backs off and recovers" 0 "$RC"
check "W3c: secondary_limit try=1/3 logged" grep -q 'WARN acme/widgets secondary_limit try=1/3' "$D/sync.log"
rm -f "$FAKE_GH_STATE".*
sleep 1
FAKE_GH_PRIMARY_FAILS=9 FAKE_GH_RESET_IN=1 PTR_RATE_MARGIN=0 FAKE_GH_ISSUECOUNT=3 run "$W/single" "$D" sync --since 10d
check "W3d: primary limit that never lifts stops after 2 waits" grep -q 'primary_rate_limit_retries_exhausted tries=2' "$D/sync.log"
check "W3d: ... and exits non-zero" test "$RC" -ne 0
unset FAKE_GH_STATE
printf '%s\n' "$CUR2" >"$R/cursor"

section "sync: names validated before network; disabled repos skipped"
cp -R "$W/umb-data" "$W/bad-data"
jq '.repos += [{name: "bad name", owner: "acme", path: "x", account: "alice", enabled: true}]' "$W/umb-data/config.json" >"$W/bad-data/config.json"
: >"$FAKE_GH_CALLS"
run "$W/umb" "$W/bad-data" sync
eq "invalid owner/repo -> exit 2" 2 "$RC"
eq "no gh call before validation" 0 "$(grep -c . "$FAKE_GH_CALLS" || true)"
run "$W/umb" "$W/umb-data" sync --since 1d
check "disabled repo SKIP logged" grep -q 'SKIP acme/widgets reason=disabled' "$W/umb-data/sync.log"

# ---------------------------------------------------------------------------
section "status"
run "$W/single" "$D" status
eq "status exit 0" 0 "$RC"
check "status shows partial after complete" grep -Eq 'acme/widgets +true +alice +[0-9T:Z-]+ +partial +3 +[0-9]+ +fresh' "$W/out"
run "$W/single" "$D" status --json
eq "status --json fields" "acme/widgets|true|alice|partial|3|fresh" "$(jq -r '.repos[0] | "\(.repo)|\(.enabled)|\(.account)|\(.last_run)|\(.prs)|\(.freshness)"' "$W/out")"
check "status --json has cursor/last_sync/comments" jq -e '.repos[0] | has("cursor") and has("last_sync") and has("comments")' "$W/out"
cp "$R/cursor" "$W/cursor.keep"
jq -nr '(now - 30 * 3600) | floor | todate' >"$R/cursor"
run "$W/single" "$D" status --json
eq "30h old cursor with staleness 24 -> stale" stale "$(jq -r '.repos[0].freshness' "$W/out")"
cp "$W/cursor.keep" "$R/cursor"
run "$W/umb" "$W/umb-data" status --json
eq "never-synced repo -> never" never "$(jq -r '.repos[] | select(.repo == "acme/secret") | .freshness' "$W/out")"

# ---------------------------------------------------------------------------
section "query"
SUM0="$(tree_sum "$D")"
run "$W/single" "$D" query --file tax/calc
eq "--file: only matching paths" "src/tax/calc.test.ts src/tax/calc.ts" "$(grep -Eo 'src/[^ :]+' "$W/out" | sort -u | tr '\n' ' ' | sed 's/ $//')"
run "$W/single" "$D" query --text "build passed"
eq "bots hidden by default" "no results" "$(head -n 1 "$W/out")"
eq "no results -> exit 0" 0 "$RC"
run "$W/single" "$D" query --text "build passed" --bots
check "--bots shows bots[] login" grep -q 'ci-helper' "$W/out"
run "$W/single" "$D" query --blocking --json
eq "--blocking --json rows" 2 "$(jq 'length' "$W/out")"
eq "--json row fields" "at,author,author_kind,author_reply,blocking,blocking_source,body,cc_label,comment_url,decoration,evidence,id,kind,label,labels,line,match_label,number,path,pr_author,pr_date,pr_state,pr_title,pr_url,reply_to,repo,resolved,state,thread_id,url" "$(jq -r '.[0] | keys | join(",")' "$W/out")"
eq "--blocking rows have label blocking" "blocking" "$(jq -r '[.[].label] | unique | join(",")' "$W/out")"
run "$W/single" "$D" query --touched calc --json
eq "--touched rows carry pr_date/pr_state/pr_url" "2026-09-12T15:00:00Z|MERGED|https://github.com/acme/widgets/pull/12" "$(jq -r '[.[] | "\(.pr_date)|\(.pr_state)|\(.pr_url)"] | unique | join(" ")' "$W/out")"
run "$W/single" "$D" query --touched calc.test --label nit
eq "--touched + --label AND" 1 "$(grep -c '^acme/widgets#12 · nitpick' "$W/out")"
run "$W/single" "$D" query --ticket wid-7 --author BOB
eq "--ticket + --author (case-insensitive)" 2 "$(grep -c '^acme/widgets#12' "$W/out")"
run "$W/single" "$D" query --ticket WID-7 --json
eq "--ticket matches title/branch (#12) and body (#11)" "11 12" "$(jq -r '[.[].number] | unique | map(tostring) | join(" ")' "$W/out")"
run "$W/single" "$D" query --pr 11 --since 2026-09-06
eq "--pr + --since" 2 "$(grep -c '^acme/widgets#11' "$W/out")"
run "$W/single" "$D" query --recurring "extract helper"
check "recurring below threshold: count + blocking shown" grep -q 'recurring "extract helper": 2 distinct PRs, 1 as blocking (min_recurring 4)' "$W/out"
n="$(grep -c 'likely team convention' "$W/out" || true)"
eq "recurring below threshold: no convention line" 0 "$n"
jq '.min_recurring = 2' "$D/config.json" >"$W/c.json" && cp "$W/c.json" "$D/config.json"
run "$W/single" "$D" query --recurring "extract helper"
check "recurring at threshold: convention line" grep -q 'likely team convention' "$W/out"
jq '.min_recurring = 4' "$D/config.json" >"$W/c.json" && cp "$W/c.json" "$D/config.json"
run "$W/single" "$D" query --recurring "extract helper" --json
eq "recurring --json keys" "blocking_prs,by_pr,convention,min_recurring,prs,term" "$(jq -r 'keys | join(",")' "$W/out")"
eq "recurring --json counts" "2|1|false" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.convention)"' "$W/out")"
eq "recurring by_pr newest pr_date first" "11:true 12:false" "$(jq -r '[.by_pr[] | "\(.number):\(.blocking)"] | join(" ")' "$W/out")"
check "recurring by_pr row fields" jq -e '.by_pr[0] | has("pr_url") and has("pr_date") and has("pr_state") and has("hits") and has("labels")' "$W/out"
run "$W/single" "$D" query --text "("
eq "invalid regex -> exit 2" 2 "$RC"

# 500 matches, --limit 10 -> at most 30 lines.
mkdir -p "$W/big/acme/big"
jq -nc '{repos: [{name: "big", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$W/big/config.json"
jq -nc 'range(0; 50) as $p | {repo: "acme/big", number: $p, url: "u", files: ["src/a.ts"],
  comments: [range(0; 10) as $c | {id: "c\($p)_\($c)", kind: "inline", author: "alice", author_kind: "human",
    at: "2026-01-01T00:00:00Z", path: "src/a.ts", cc_label: "issue", decoration: ["blocking"], blocking: true,
    body: ("issue (blocking): line one\nline two " * 40)}]}' >"$W/big/acme/big/index.ndjson"
run "$W" "$W/big" query --blocking --limit 10
eq "500 matches, --limit 10 -> 30 lines" 30 "$(wc -l <"$W/out" | tr -d ' ')"
eq "body clipped to <= 300 chars" 1 "$(awk 'NR == 2 { print (length($0) <= 302) }' "$W/out")"
run "$W" "$W/big" query --blocking --limit 1 --json
eq "--json body never clipped" "$(jq -rs '.[0].comments[0].body | length' "$W/big/acme/big/index.ndjson")" "$(jq -r '.[0].body | length' "$W/out")"
run "$W" "$W/big" query --blocking
eq "default limit 30 -> 90 lines" 90 "$(wc -l <"$W/out" | tr -d ' ')"
run "$W/single" "$D" status
run "$W/single" "$D" query --blocking
eq "status/query leave data dir checksum unchanged" "$SUM0" "$(tree_sum "$D")"

# ---------------------------------------------------------------------------
section "usability fixes (U2 U3 U6 U7 U11 U12 U17)"
U="$W/u-data"
mkdir -p "$U/acme/gadgets/raw"
jq -nc '{repos: [{name: "gadgets", owner: "acme", path: ".", account: "alice", enabled: true}], bots: []}' >"$U/config.json"
cp "$FIX/usability-sample.json" "$U/acme/gadgets/raw/2026-10-05T100000Z.json"
run "$W" "$U" index --rebuild --repo acme/gadgets
eq "usability fixture rebuild" "acme/gadgets prs=3 comments=7" "$(cat "$W/out")"
q() { run "$W" "$U" query "$@"; }
# U6 labels on real index rows
q --json --pr 20 --text "validate"
eq "U6: Blocker: row -> label blocking, cc_label issue" "blocking|issue|true" "$(jq -r '.[0] | "\(.label)|\(.cc_label)|\(.blocking)"' "$W/out")"
q --json --pr 21 --author bob
eq "U6: second decoration kept" "issue|non-blocking,observability|false" "$(jq -r '.[0] | "\(.label)|\(.decoration | join(","))|\(.blocking)"' "$W/out")"
q --json --pr 21 --author alice
eq "U6: **High:** -> issue, not blocking" "issue|high|null" "$(jq -r '.[0] | "\(.label)|\(.decoration | join(","))|\(.blocking)"' "$W/out")"
q --label issue --json
eq "U6: --label issue finds severity-prefixed rows" "4" "$(jq 'length' "$W/out")"
# U7 resolved / thread_id on rows
q --json --pr 20 --file src/a/x.ts
eq "U7: resolved + thread_id on inline rows" "true|PRRT_g20" "$(jq -r '.[0] | "\(.resolved)|\(.thread_id)"' "$W/out")"
q --json --pr 21 --file src/a/x.ts
eq "U7: unresolved thread -> false" "false" "$(jq -r '.[0].resolved' "$W/out")"
q --pr 20 --file src/a/x.ts
check "U7: text row shows resolved" grep -q ' · resolved' "$W/out"
# U3 reply_to
q --json --pr 20 --bots
eq "U3: inline reply -> parent human, not inferred" "human/false/alice" "$(jq -r '.[] | select(.id == "PRRC_g20b") | .reply_to | "\(.author_kind)/\(.inferred)/\(.author)"' "$W/out")"
eq "U3: author reply after bot review -> bot, inferred" "bot/true/ci-bot" "$(jq -r '.[] | select(.id == "IC_g20") | .reply_to | "\(.author_kind)/\(.inferred)/\(.author)"' "$W/out")"
eq "U3: first comments have no reply_to" "null null" "$(jq -r '[.[] | select(.id == "PRRC_g20a" or .id == "PRR_g20") | .reply_to] | map(tostring) | join(" ")' "$W/out")"
q --pr 20 --text "Thanks for the review"
check "U3: text row marks reply to bot" grep -q 'reply to bot' "$W/out"
# U2 --exclude-pr
q --recurring "validate the payload"
check "U2: without exclusion the PR under review counts" grep -q 'recurring "validate the payload": 3 distinct PRs, 2 as blocking' "$W/out"
q --recurring "validate the payload" --exclude-pr 22
check "U2: --exclude-pr drops it from counts" grep -q 'recurring "validate the payload": 2 distinct PRs, 1 as blocking' "$W/out"
q --recurring "validate the payload" --exclude-pr 22 --json
eq "U2: JSON counts + by_pr without #22" "2|1|20,21" "$(jq -r '"\(.prs)|\(.blocking_prs)|\([.by_pr[].number] | sort | join(","))"' "$W/out")"
q --json --file src/a/ --exclude-pr 22
eq "U2: rows exclude the PR" "false" "$(jq '[.[].number] | index(22) != null' "$W/out")"
q --exclude-pr x
eq "U2: non-numeric --exclude-pr -> exit 2" 2 "$RC"
# U12 snippets
q --recurring "validate the payload" --exclude-pr 22 --json
check "U12: by_pr[].snippet contains the matched phrase" jq -e '[.by_pr[].snippet | test("validate the payload")] | all' "$W/out"
eq "U12: snippet taken from the blocking hit" "blocking|issue" "$(jq -r '[.by_pr[] | select(.number == 20) | .snippet_label][0] + "|" + ([.by_pr[] | select(.number == 21) | .snippet_label][0])' "$W/out")"
q --recurring "validate the payload" --exclude-pr 22
check "U12: text evidence line has PR, date, label and snippet" grep -Eq '^  acme/gadgets#21 · 2026-09-10 · issue · ".*validate the payload' "$W/out"
# U11 --touched: directory prefix, repeatable, deduped
q --json --touched src/a/ --exclude-pr 22
eq "U11: dir prefix matches PRs touching files under it" "20 21" "$(jq -r '[.[].number] | unique | map(tostring) | join(" ")' "$W/out")"
q --json --touched src/a/x.ts --touched src/b/ --touched src/a/y.ts --exclude-pr 22
eq "U11: repeated --touched, each row once" "$(jq -r '[.[].id] | length' "$W/out")" "$(jq -r '[.[].id] | unique | length' "$W/out")"
eq "U11: repeated --touched OR-combines (PRs 20 and 21: 5 human rows)" "5" "$(jq 'length' "$W/out")"
mkdir -p "$W/dup/acme/dup"
jq -nc '{repo: "acme/dup", number: 1, url: "u", title: "t", state: "OPEN", files: ["src/a.ts"], updated_at: "2026-01-01T00:00:00Z",
  comments: [{id: "c1", kind: "inline", author: "alice", author_kind: "human", at: "2026-01-01T00:00:00Z", path: "src/a.ts", body: "x"}]}' >"$W/dup/acme/dup/index.ndjson"
cat "$W/dup/acme/dup/index.ndjson" "$W/dup/acme/dup/index.ndjson" >"$W/dup/acme/dup/i2" && mv "$W/dup/acme/dup/i2" "$W/dup/acme/dup/index.ndjson"
jq -nc '{repos: [{name: "dup", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$W/dup/config.json"
run "$W" "$W/dup" query --json --touched src/
eq "U11: duplicate PR record -> one row" 1 "$(jq 'length' "$W/out")"
run "$W" "$W/dup" query --recurring x --json
eq "U11: duplicate PR record -> counted once" 1 "$(jq '.prs' "$W/out")"
# U17 --coverage
q --coverage src/a/x.ts src/a/y.ts src/c/w.ts src/d/none.ts top.ts --exclude-pr 22 --json
eq "U17: statuses" "file dir none none none" "$(jq -r '[.[].status] | join(" ")' "$W/out")"
eq "U17: x.ts on_file 2 comments / 2 PRs (the author's own reply no longer counts)" "2|2" "$(jq -r '.[0] | "\(.on_file)|\(.on_file_prs)"' "$W/out")"
eq "U17: y.ts has no history of its own, dir has x.ts" "0|2|2" "$(jq -r '.[1] | "\(.on_file)|\(.on_dir)|\(.on_dir_prs)"' "$W/out")"
q --coverage src/a/x.ts src/a/y.ts src/c/w.ts --json
eq "U17: without exclusion y.ts counts #22" "1|file" "$(jq -r '.[1] | "\(.on_file)|\(.status)"' "$W/out")"
q --coverage src/a/x.ts src/a/y.ts src/c/w.ts --exclude-pr 22
check "U17: text table header" grep -q '^FILE  *ON_FILE  *ON_DIR  *STATUS' "$W/out"
check "U17: text footer k/m" grep -q '^history on the file itself: 1/3 files' "$W/out"
q --coverage
eq "U17: --coverage without files -> exit 2" 2 "$RC"
q --coverage src/a/x.ts --recurring foo
eq "U17: --coverage + --recurring -> exit 2" 2 "$RC"
q --coverage src/a/x.ts src/a/y.ts --since 2026-09-05 --exclude-pr 22 --json
eq "U17: other filters apply (--since drops #20)" "1|0|1" "$(jq -r '"\(.[0].on_file)|\(.[1].on_file)|\(.[1].on_dir)"' "$W/out")"

# ---------------------------------------------------------------------------
section "Group 15: embedded labels, author replies, match_label"
L="$W/l-data"
mkdir -p "$L/acme/gizmos/raw"
jq -nc '{repos: [{name: "gizmos", owner: "acme", path: ".", account: "alice", enabled: true}], bots: []}' >"$L/config.json"
cp "$FIX/review-labels-sample.json" "$L/acme/gizmos/raw/2026-10-06T100000Z.json"
run "$W" "$L" index --rebuild --repo acme/gizmos
eq "labels fixture rebuild" "acme/gizmos prs=5 comments=6" "$(cat "$W/out")"
lq() { run "$W" "$L" query "$@"; }
lq --json --pr 30
eq "15.2: embedded blocking -> blocking true, label blocking, source embedded" "true|blocking|embedded" "$(jq -r '.[0] | "\(.blocking)|\(.label)|\(.blocking_source)"' "$W/out")"
eq "15.2: labels[] in body order with offsets" "issue:true suggestion:null" "$(jq -r '.[0].labels | map("\(.cc_label):\(.blocking)") | join(" ")' "$W/out")"
check "15.2: offsets increase" jq -e '.[0].labels | .[0].offset < .[1].offset' "$W/out"
eq "15.2: cc_label stays first-line only (null here)" "null" "$(jq -r '.[0].cc_label' "$W/out")"
lq --json --pr 33
eq "15.2: non-blocking embedded keeps label review, not blocking" "review|null|null" "$(jq -r '.[0] | "\(.label)|\(.blocking)|\(.blocking_source)"' "$W/out")"
eq "15.1: fenced, quoted and severity-prefix lines ignored" "suggestion nitpick" "$(jq -r '.[0].labels | map(.cc_label) | join(" ")' "$W/out")"
lq --json --blocking
eq "15.2: --blocking finds embedded-blocking reviews" "30 32" "$(jq -r '[.[].number] | sort | map(tostring) | join(" ")' "$W/out")"
lq --json --label suggestion
eq "15.3: --label matches embedded labels too" "30 31 32 33" "$(jq -r '[.[].number] | sort | map(tostring) | join(" ")' "$W/out")"
# Q1 option B: segment-precise M
lq --recurring "validate input" --json
eq "15.5: PR30 blocking summary + PR31 suggestion -> prs 2, blocking_prs 1" "2|1" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
eq "15.5: PR40 author reply absent from prs/by_pr" "false" "$(jq '[.by_pr[].number] | index(40) != null' "$W/out")"
lq --recurring "buildWidget" --json
eq "15.5: unrelated blocking item in same review -> N counts, M does not" "1|0|suggestion" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.by_pr[0].snippet_label)"' "$W/out")"
lq --recurring "sanitize the tenant" --json
eq "15.5: the blocking item itself counts toward M" "1|1|blocking" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.by_pr[0].snippet_label)"' "$W/out")"
lq --recurring "log the rejected payload" --json
eq "15.5: match under a non-blocking segment after a blocking one -> not blocking" "1|0" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
lq --recurring "Thanks for the work" --json
eq "15.5: match before the first label uses first-line values (review)" "1|0|review" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.by_pr[0].snippet_label)"' "$W/out")"
lq --recurring "validate input" --exclude-pr 30 --json
eq "15.6: --exclude-pr still works with embedded labels" "1|0" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
lq --recurring "validate input"
check "15.6: text evidence shows snippet label" grep -Eq '^  acme/gizmos#30 · 2026-09-05 · blocking · ".*validate input' "$W/out"
# row fields
lq --json --text "buildWidget"
eq "15.4: match_label = segment label, label = whole review" "suggestion|blocking" "$(jq -r '.[0] | "\(.match_label)|\(.label)"' "$W/out")"
lq --json --text "validate input"
eq "15.4: PR31 inline row: match_label = label" "suggestion|suggestion" "$(jq -r '.[] | select(.number == 31) | "\(.match_label)|\(.label)"' "$W/out")"
lq --json --pr 40 --text "validate input"
eq "15.4: author_reply true + pr_author on the reply" "true|dave" "$(jq -r '.[0] | "\(.author_reply)|\(.pr_author)"' "$W/out")"
lq --json --pr 40 --text "why not"
eq "15.4: reviewer row is not an author reply" "false" "$(jq -r '.[0].author_reply' "$W/out")"
lq --pr 40 --text "validate input" --json
eq "15.4: author reply still listed by plain query (only counts exclude it)" "1" "$(jq 'length' "$W/out")"

section "Group 16: praise and author comments are not evidence (J1-J3)"
E="$W/e-data"
mkdir -p "$E/acme/doodads/raw"
jq -nc '{repos: [{name: "doodads", owner: "acme", path: ".", account: "alice", enabled: true}], bots: []}' >"$E/config.json"
cp "$FIX/evidence-sample.json" "$E/acme/doodads/raw/2026-10-07T100000Z.json"
run "$W" "$E" index --rebuild --repo acme/doodads
eq "evidence fixture rebuild" "acme/doodads prs=10 comments=12" "$(cat "$W/out")"
eq_q() { run "$W" "$E" query "$@"; }
eq_q --recurring "validate input" --json
eq "16.4: praise-only PR42 out; PR43 issue, PR44 (praise+issue) once, PR45 item 3 in" "43 44 45" "$(jq -r '[.by_pr[].number] | sort | map(tostring) | join(" ")' "$W/out")"
eq "16.4: N and M (no blocking labels here)" "3|0" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
check "16.4: no praise in by_pr[].labels" jq -e '[.by_pr[].labels[]] | index("praise") == null' "$W/out"
eq "16.4: PR44 counted once as issue, snippet from the issue comment" "issue|1" "$(jq -r '.by_pr[] | select(.number == 44) | "\(.snippet_label)|\(.hits)"' "$W/out")"
check "16.4: PR44 snippet is the issue text" jq -e '.by_pr[] | select(.number == 44) | .snippet | test("before saving")' "$W/out"
eq "16.4: PR45 review summary: counted under the issue item" "issue" "$(jq -r '.by_pr[] | select(.number == 45) | .snippet_label' "$W/out")"
eq_q --recurring "is tidy" --json
eq "16.4: term under the praise item of a mixed review -> not counted" 0 "$(jq '.prs' "$W/out")"
eq_q --recurring "rename it to buildDoodad" --json
eq "16.4: term under the suggestion item -> counted as suggestion" "1|suggestion" "$(jq -r '"\(.prs)|\(.by_pr[0].snippet_label)"' "$W/out")"
eq_q --recurring "sanitize the tenant id" --json
eq "16.4: author's quoted 'done' comment never counts; reviewer's does" "1|46|1" "$(jq -r '"\(.prs)|\(.by_pr[0].number)|\(.by_pr[0].hits)"' "$W/out")"
eq_q --recurring "zanzibar" --json
eq "16.4: author-only PR47 absent from N/M/by_pr" "0|0|0" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.by_pr | length)"' "$W/out")"
eq_q --json --pr 46
eq "16.4: author comment outside a thread: author_reply true, reply_to null" "true|null" "$(jq -r '.[] | select(.id == "I46") | "\(.author_reply)|\(.reply_to)"' "$W/out")"
eq "16.4: reviewer row author_reply false, evidence true" "false|true" "$(jq -r '.[] | select(.id == "C46") | "\(.author_reply)|\(.evidence)"' "$W/out")"
eq "16.4: author row evidence false" "false" "$(jq -r '.[] | select(.id == "I46") | .evidence' "$W/out")"
eq_q --json --text "validate input"
eq "16.4: praise rows carry evidence false" "false false" "$(jq -r '[.[] | select(.id == "C42" or .id == "C44a") | .evidence | tostring] | join(" ")' "$W/out")"
eq "16.4: issue rows carry evidence true" "true true" "$(jq -r '[.[] | select(.id == "C43" or .id == "C44b") | .evidence | tostring] | join(" ")' "$W/out")"
eq_q --json --text "validate input" --pr 45
eq "16.4: review row: evidence follows the segment at the match (issue item)" "issue|true" "$(jq -r '.[0] | "\(.match_label)|\(.evidence)"' "$W/out")"
eq_q --json --text "is tidy" --pr 45
eq "16.4: review row: match under praise item -> evidence false" "praise|false" "$(jq -r '.[0] | "\(.match_label)|\(.evidence)"' "$W/out")"
eq_q --label praise --json
eq "16.4: --label praise still returns praise rows (incl. embedded)" "42 44 45 51" "$(jq -r '[.[].number] | sort | map(tostring) | join(" ")' "$W/out")"
eq_q --recurring "validate input" --exclude-pr 43 --json
eq "16.4: --exclude-pr combines" "2" "$(jq '.prs' "$W/out")"
# coverage (J3)
eq_q --coverage src/e/only_author.ts src/f/a.ts src/f/b.ts src/g/p.ts src/d/a.ts --json
eq "16.5: author-only file -> none; author-only with a reviewed neighbour -> dir; reviewed -> file; praise -> file" "none dir file file file" "$(jq -r '[.[].status] | join(" ")' "$W/out")"
eq "16.5: praise on a file still counts as history" "1|1" "$(jq -r '.[3] | "\(.on_file)|\(.on_file_prs)"' "$W/out")"
eq "16.5: src/f/a.ts dir count excludes its own author comment, includes b.ts" "0|1" "$(jq -r '.[1] | "\(.on_file)|\(.on_dir)"' "$W/out")"
eq_q --coverage src/e/only_author.ts src/f/a.ts src/f/b.ts src/g/p.ts src/d/a.ts
check "16.5: footer k/m follows (3 of 5)" grep -qx 'history on the file itself: 3/5 files' "$W/out"
eq_q --coverage package-lock.json src/f/a.ts --json
eq "16.5: generated status unaffected" "generated dir" "$(jq -r '[.[].status] | join(" ")' "$W/out")"
# 16.6: no index-time change: normalize output has no evidence/author_reply fields, rows derive them
eq "16.6: indexed records carry no author_reply/evidence (query-time only)" "0" "$(jq -s '[.[].comments[] | select(has("author_reply") or has("evidence"))] | length' "$E/acme/doodads/index.ndjson")"
OLDIDX="$W/old-data"
mkdir -p "$OLDIDX/acme/doodads"
cp "$E/config.json" "$OLDIDX/config.json"
jq -c '.comments |= map(del(.reply_to, .labels, .blocking_source))' "$E/acme/doodads/index.ndjson" >"$OLDIDX/acme/doodads/index.ndjson"
run "$W" "$OLDIDX" query --json --pr 46
eq "16.6: an index without the newer fields still yields author_reply/evidence" "true|false" "$(jq -r '.[] | select(.id == "I46") | "\(.author_reply)|\(.evidence)"' "$W/out")"

section "Group 19: nested layout, legacy dirs, _reviews (M1 M2 M5)"
check "19.6: sync wrote the nested dir acme/widgets" test -f "$D/acme/widgets/index.ndjson"
check "19.6: no flat acme__widgets dir was created" test ! -e "$D/acme__widgets"
n="$({ grep -rhoF '.reviews/knowledge/history' "$SKILL/bin" || true; } | wc -l | tr -d ' ')"
eq "19.6: data-dir name still defined once in bin/" 1 "$n"
N="$W/nest-data"
mkdir -p "$N/acme/widgets" "$N/other/widgets" "$N/acme/empty" "$N/_reviews/acme/widgets" "$N/_fixtures/zzz" "$N/.hidden/x"
jq -nc '{repos: [{name: "widgets", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$N/config.json"
mk_idx() { jq -nc --arg r "$1" '{repo: $r, number: 1, url: "u", title: "t", state: "OPEN", files: ["a.ts"], updated_at: "2026-01-01T00:00:00Z",
  comments: [{id: "c1", kind: "inline", author: "alice", author_kind: "human", at: "2026-01-01T00:00:00Z", path: "a.ts", body: "x"}]}' >"$2/index.ndjson"; }
mk_idx acme/widgets "$N/acme/widgets"; mk_idx other/widgets "$N/other/widgets"
printf '# Review\n' >"$N/_reviews/acme/widgets/12-abc1234.md"
mk_idx bad/decoy "$N/_fixtures/zzz"; mk_idx hid/den "$N/.hidden/x"
run "$W" "$N" query --json
eq "19.6: query lists only real owner/repo dirs (not _reviews, _fixtures, hidden, empty)" "acme/widgets other/widgets" "$(jq -r '[.[].repo] | sort | join(" ")' "$W/out")"
run "$W" "$N" query --json --repo widgets
eq "19.6: --repo widgets matches two owners" "acme/widgets other/widgets" "$(jq -r '[.[].repo] | sort | join(" ")' "$W/out")"
run "$W" "$N" query --json --repo acme/widgets
eq "19.6: --repo acme/widgets matches one" "acme/widgets" "$(jq -r '[.[].repo] | sort | join(" ")' "$W/out")"
run "$W" "$N" query --json --repo wid
eq "19.6: --repo is no longer a substring match" "0" "$(jq 'length' "$W/out")"
run "$W" "$N" query --json --repo _reviews
eq "19.6: --repo _reviews matches nothing" "0" "$(jq 'length' "$W/out")"
run "$W" "$N" status --json
eq "19.6: status lists configured repos only; legacy_dirs [] when none (_reviews not flagged)" "1|[]" "$(jq -r '"\(.repos | length)|\(.legacy_dirs | tojson)"' "$W/out")"
mkdir -p "$N/acme/widgets/raw"
run "$W" "$N" index --rebuild --repo acme/widgets
eq "19.6: index --rebuild works on the nested dir" 0 "$RC"
check "19.6: rebuild wrote under acme/widgets" test -f "$N/acme/widgets/summary.md"
check "19.6: _reviews untouched by index --rebuild" test "$(cat "$N/_reviews/acme/widgets/12-abc1234.md")" = "# Review"
# legacy flat dir: reported, ignored, never touched
mkdir -p "$N/acme__widgets/raw" "$N/other__thing"
mk_idx legacy/widgets "$N/acme__widgets"
echo "keep" >"$N/other__thing/marker"
LSUM="$(tree_sum "$N/acme__widgets")$(tree_sum "$N/other__thing")"
run "$W" "$N" status --json
eq "19.6: status --json legacy_dirs lists both legacy dirs" '["acme__widgets","other__thing"]' "$(jq -c '.legacy_dirs | sort' "$W/out")"
run "$W" "$N" status
check "19.6: status text line per legacy dir" grep -qx 'legacy layout — delete and re-sync: acme__widgets' "$W/out"
check "19.6: both legacy lines printed" grep -qx 'legacy layout — delete and re-sync: other__thing' "$W/out"
check "19.6: legacy dirs are not in the repo table" sh -c "! grep -E '^acme__|^other__' '$W/out' | grep -v legacy"
run "$W" "$N" query --json
eq "19.6: query ignores legacy dirs (acme/widgets was just rebuilt empty)" "other/widgets" "$(jq -r '[.[].repo] | sort | join(" ")' "$W/out")"
run "$W" "$N" index --rebuild --repo acme/widgets
eq "19.6: legacy dirs byte-identical after status/query/index --rebuild" "$LSUM" "$(tree_sum "$N/acme__widgets")$(tree_sum "$N/other__thing")"
# no data at all -> clean "no results", no crash
mkdir -p "$W/nest-empty"
jq -nc '{repos: [{name: "widgets", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$W/nest-empty/config.json"
run "$W" "$W/nest-empty" query
eq "19.6: query without any nested data: exit 0" 0 "$RC"
mkdir -p "$W/nest-leg/acme__widgets"
jq -nc '{repos: [{name: "widgets", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$W/nest-leg/config.json"
run "$W" "$W/nest-leg" query
eq "19.6: only a legacy dir: query -> no results, exit 0" "0|no results" "$RC|$(head -n 1 "$W/out")"
check "19.6: ... with the run-sync hint on stderr" grep -q 'run: pr-team-review sync' "$W/err"
run "$W" "$W/nest-leg" status
eq "19.6: only a legacy dir: status exit 0" 0 "$RC"
check "19.6: ... and reports it" grep -q 'legacy layout — delete and re-sync: acme__widgets' "$W/out"
# re-sync after deleting the legacy dir starts from since/backfill (no cursor in the nested dir)
check "19.6: nested dir starts without a cursor after legacy removal" test ! -e "$W/nest-leg/acme/widgets/cursor"
run "$W" "$N" query --help
check "19.2: query --help describes --repo as owner/name or name" grep -q -- '--repo <owner/name|name>' "$W/out"

section "Group 20: reviews command, report names (N1-N3)"
rp() { (PTR_SOURCE_ONLY=1 /bin/bash -c ". '$BIN'; if reviews_parse '$1'; then echo \"\$RV_PR|\$RV_TICKET|\$RV_DATE|\$RV_SHA7\"; else echo SKIP; fi"); }
eq "20.6 parse: with ticket" "753|WID-885|2026-11-12|f41b2a9" "$(rp 753-WID-885-2026-11-12-f41b2a9.md)"
eq "20.6 parse: no ticket" "788||2026-11-12|ab12c3d" "$(rp 788-2026-11-12-ab12c3d.md)"
eq "20.6 parse: GH-N" "5|GH-123|2026-11-12|abcdef0" "$(rp 5-GH-123-2026-11-12-abcdef0.md)"
eq "20.6 parse: THHMM date" "753|WID-885|2026-11-12T1530|c0ffee1" "$(rp 753-WID-885-2026-11-12T1530-c0ffee1.md)"
eq "20.6 parse: T-form without ticket" "9||2026-01-02T0905|0123456" "$(rp 9-2026-01-02T0905-0123456.md)"
eq "20.6 parse: ticket with digits in the key" "42|AB2-7|2026-11-12|aaaaaaa" "$(rp 42-AB2-7-2026-11-12-aaaaaaa.md)"
eq "20.6 parse: branch report (even ending in a ticket) is skipped" "SKIP" "$(rp branch-feature-PAY-1-x-PAY-1-2026-11-12-9f8e7d6.md)"
eq "20.6 parse: branch report without ticket skipped" "SKIP" "$(rp branch-main-2026-11-12-9f8e7d6.md)"
eq "20.6 parse: non-hex sha7 skipped" "SKIP" "$(rp 753-2026-11-12-zzzzzzz.md)"
eq "20.6 parse: short sha7 skipped" "SKIP" "$(rp 753-2026-11-12-abc123.md)"
eq "20.6 parse: junk skipped" "SKIP" "$(rp notes.md)"
eq "20.6 parse: too few segments skipped" "SKIP" "$(rp 753-abc1234.md)"
eq "20.6 parse: bad date skipped" "SKIP" "$(rp 753-2026-1x-12-abc1234.md)"
eq "20.6 parse: lowercase key is not a ticket (lead not numeric -> skipped)" "SKIP" "$(rp 753-fix-12-2026-11-12-abc1234.md)"
RV="$W/rv-data"
mkdir -p "$RV/_reviews/acme/widgets" "$RV/_reviews/acme/api" "$RV/_reviews/other/widgets" "$RV/_reviews/_x/y" "$RV/acme/widgets"
for f in acme/widgets/753-WID-885-2026-11-10-aaa1111 acme/widgets/753-WID-885-2026-11-12-bbb2222 acme/api/90-WID-885-2026-11-11-ccc3333 \
  acme/widgets/42-2026-11-09-aaa1111 acme/widgets/42-X-1-2026-11-12-aaa1111 acme/widgets/42-X-1-2026-11-12T1430-bbb2222 acme/widgets/43-ABC-12-2026-11-12-ddd4444 \
  acme/widgets/75-2026-11-12-eee5555 acme/widgets/branch-feature-X-1-X-1-2026-11-10-9f8e7d6 acme/widgets/5-GH-9-2026-11-12-fff6666; do
  printf 'report %s\n' "$f" >"$RV/_reviews/$f.md"
done
printf 'junk\n' >"$RV/_reviews/acme/widgets/README.md"; printf 'x\n' >"$RV/_reviews/_x/y/1-2026-11-12-aaa1111.md"
rv() { run "$W" "$RV" reviews "$@"; }
RVSUM="$(tree_sum "$RV")"
rv --ticket WID-885
eq "20.6 latest per PR by ticket: 2 lines" "2" "$(wc -l <"$W/out" | tr -d ' ')"
RVP="$(cd "$RV" && pwd -P)"
check "20.6 line format api" grep -Eq "^acme/api · #90 · 2026-11-11 · ccc3333 · $RVP/_reviews/acme/api/90-WID-885-2026-11-11-ccc3333\.md$" "$W/out"
check "20.6 line format widgets (newer wins)" grep -Eq "^acme/widgets · #753 · 2026-11-12 · bbb2222 · " "$W/out"
rv --ticket WID-885 --all --json
eq "20.6 --all: 3 objects with the contract keys" "3|owner,pr,path,date,repo,sha7,ticket" "$(jq -r '"\(length)|\(.[0] | keys_unsorted | join(","))"' "$W/out" | sed 's/owner,repo,pr,ticket,date,sha7,path/owner,pr,path,date,repo,sha7,ticket/')"
eq "20.6 --json types: pr number, ticket string, path absolute" "number|string|true" "$(jq -r '.[0] | "\(.pr | type)|\(.ticket | type)|\(.path | startswith("/"))"' "$W/out")"
eq "20.6 --all: versions of one PR newest first" "bbb2222 aaa1111" "$(jq -r '[.[] | select(.pr == 753) | .sha7] | join(" ")' "$W/out")"
rv --ticket X-1
eq "20.6 T1430 beats the plain same-day file" "bbb2222" "$(awk -F ' · ' '{print $4}' "$W/out")"
eq "20.6 branch report not listed" "1" "$(wc -l <"$W/out" | tr -d ' ')"
rv --ticket ABC-1
eq "20.6 --ticket exact: ABC-1 does not match ABC-12" "no reports for ABC-1" "$(cat "$W/out")"
eq "20.6 empty -> exit 0" 0 "$RC"
rv --ticket ABC-1 --json
eq "20.6 empty --json is []" "[]" "$(cat "$W/out")"
rv --ticket GH-9
check "20.6 GH-N ticket found" grep -q '#5 · 2026-11-12 · fff6666' "$W/out"
rv --pr 42 --repo widgets --json
eq "20.6 --pr lists versions newest first" "bbb2222:X-1 aaa1111:X-1 aaa1111:" "$(jq -r '[.[] | "\(.sha7):\(.ticket // "")"] | join(" ")' "$W/out")"
rv --pr 7 --repo widgets
eq "20.6 --pr 7 does not match 75-..." "no reports for widgets#7" "$(cat "$W/out")"
eq "20.6 ... exit 0" 0 "$RC"
rv --pr 75 --repo acme/widgets
check "20.6 --pr 75 --repo owner/name" grep -q '#75 · 2026-11-12 · eee5555' "$W/out"
rv --pr 75 --repo other/widgets
eq "20.6 --repo owner/name is exact" "no reports for widgets#75" "$(cat "$W/out")"
run "$W" "$W/rv-none" reviews --ticket NOPE-1
eq "20.6 _reviews absent -> no reports, exit 0" "0|no reports for NOPE-1" "$RC|$(cat "$W/out")"
eq "20.6 data dir checksum unchanged after reviews (no export)" "$RVSUM" "$(tree_sum "$RV")"
# export
OUT="$W/rv-out"
rv --ticket WID-885 --export "$OUT"
eq "20.6 export latest: exit 0" 0 "$RC"
eq "20.6 export names (latest, sha7 dropped)" "api-90-WID-885-2026-11-11.md widgets-753-WID-885-2026-11-12.md" "$(ls "$OUT" | tr '\n' ' ' | sed 's/ $//')"
check "20.6 text line ends with the target" grep -q " → $(cd "$OUT" && pwd -P)/widgets-753-WID-885-2026-11-12.md\$" "$W/out"
check "20.6 export content equals original" cmp "$OUT/widgets-753-WID-885-2026-11-12.md" "$RV/_reviews/acme/widgets/753-WID-885-2026-11-12-bbb2222.md"
eq "20.6 originals byte-identical after export" "$RVSUM" "$(tree_sum "$RV")"
rv --ticket WID-885 --export "$OUT" --json
eq "20.6 --json carries exported_to" "2" "$(jq '[.[] | select(.exported_to != null)] | length' "$W/out")"
rm -rf "$OUT"
rv --ticket WID-885 --all --export "$OUT"
eq "20.6 export --all keeps sha7" "api-90-WID-885-2026-11-11-ccc3333.md widgets-753-WID-885-2026-11-10-aaa1111.md widgets-753-WID-885-2026-11-12-bbb2222.md" "$(ls "$OUT" | tr '\n' ' ' | sed 's/ $//')"
rv --pr 75 --repo acme/widgets --export "$W/rv-out2"
eq "20.6 export without a ticket drops the segment" "widgets-75-2026-11-12.md" "$(ls "$W/rv-out2")"
rv --pr 42 --repo widgets --export "$W/rv-out3"
eq "20.6 --pr export (distinct names without sha7)" "widgets-42-2026-11-09.md widgets-42-X-1-2026-11-12.md widgets-42-X-1-2026-11-12T1430.md" "$(ls "$W/rv-out3" | tr '\n' ' ' | sed 's/ $//')"
rv --pr 42 --repo widgets --all --export "$W/rv-out4"
eq "20.6 --pr --all export keeps sha7" "widgets-42-2026-11-09-aaa1111.md widgets-42-X-1-2026-11-12-aaa1111.md widgets-42-X-1-2026-11-12T1430-bbb2222.md" "$(ls "$W/rv-out4" | tr '\n' ' ' | sed 's/ $//')"
# collision: two owners, same repo name and PR
mkdir -p "$RV/_reviews/other/widgets"
printf 'other\n' >"$RV/_reviews/other/widgets/753-WID-885-2026-11-12-abc9999.md"
rm -rf "$W/rv-coll"
rv --ticket WID-885 --export "$W/rv-coll"
check "20.6 collision: exit non-zero" test "$RC" -ne 0
check "20.6 collision: nothing written (dir not created)" test ! -e "$W/rv-coll"
check "20.6 collision: message hints --all/--repo" grep -q 'collide' "$W/err"
rm -f "$RV/_reviews/other/widgets/753-WID-885-2026-11-12-abc9999.md"
# export inside the data dir
rv --ticket WID-885 --export "$RV/exports"
eq "20.6 export inside the data dir -> exit 2" 2 "$RC"
check "20.6 ... nothing created" test ! -e "$RV/exports"
rv --ticket WID-885 --export "$RV"
eq "20.6 export = the data dir -> exit 2" 2 "$RC"
rv --ticket WID-885 --export "$RV/_reviews/acme/x"
eq "20.6 export under _reviews -> exit 2" 2 "$RC"
# usage errors
rv
eq "20.6 no selector -> exit 2" 2 "$RC"
check "20.6 ... message names both forms" grep -q -- "--ticket <KEY>.*--pr <n> --repo" "$W/err"
rv --ticket A-1 --pr 3 --repo widgets
eq "20.6 both selectors -> exit 2" 2 "$RC"
check "20.6 ... message names both forms" grep -q -- "--ticket <KEY>.*--pr <n> --repo" "$W/err"
rv --pr 5
eq "20.6 --pr without --repo -> exit 2" 2 "$RC"
rv --ticket A-1 --export
eq "20.6 --export without a value -> exit 2" 2 "$RC"
rv --ticket A-1 --bogus
eq "20.6 unknown option -> exit 2" 2 "$RC"
rv --ticket 'A 1'
eq "20.6 invalid ticket -> exit 2" 2 "$RC"
check "20.6 no export dir created on usage errors" test ! -e "$W/never-created"
rv --help
check "20.3 reviews --help prints both usage lines and the naming rule" sh -c "grep -q -- '--ticket <KEY>' '$W/out' && grep -q -- '--pr <n> --repo' '$W/out' && grep -q 'named <repo>-<pr>-<ticket>-<date>.md' '$W/out'"
check "20.6 reviews.sh: bash 3.2 clean (no bash-4 constructs, no =~)" sh -c "! grep -En 'declare -A|mapfile|readarray|=~|BASH_REMATCH' '$SKILL/bin/lib/reviews.sh'"
check "20.6 reviews.sh: no network (no gh calls)" sh -c "! grep -En 'gh pr|gh api|gh auth' '$SKILL/bin/lib/reviews.sh'"
check "20.6 reviews.sh: nothing writes inside _reviews (only cp to the export dir)" sh -c "! grep -En '> *\"?\$PTR_DATA|>> *\"?\$PTR_DATA|mkdir.*_reviews' '$SKILL/bin/lib/reviews.sh'"

section "Group 17: all-match segment labels, --since, label vs match_label (K3 K4 K6)"
K="$W/k-data"
mkdir -p "$K/acme/knicks/raw"
jq -nc '{repos: [{name: "knicks", owner: "acme", path: ".", account: "alice", enabled: true}], bots: []}' >"$K/config.json"
cp "$FIX/tally-sample.json" "$K/acme/knicks/raw/2026-10-08T100000Z.json"
run "$W" "$K" index --rebuild --repo acme/knicks
eq "tally fixture rebuild" "acme/knicks prs=7 comments=8" "$(cat "$W/out")"
kq() { run "$W" "$K" query "$@"; }
kq --recurring description --pr 61 --json
eq "17.3: Nit under a changes-requested review reaches the tally" "1|0" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
check "17.3: by_pr labels hold nitpick (and the review state)" jq -e '.by_pr[0].labels | index("nitpick") != null and index("changes-requested") != null' "$W/out"
kq --recurring description --pr 62 --json
eq "17.3: same body with issue (blocking) -> blocking_prs 1" "1|1" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
kq --recurring description --pr 63 --json
eq "17.3: praise instead of Nit -> still counts, labels have no tally weight" "1|0|changes-requested" "$(jq -r '"\(.prs)|\(.blocking_prs)|\(.by_pr[0].labels | join(","))"' "$W/out")"
kq --recurring zebra --json
eq "17.3: only match under praise -> not counted" "0" "$(jq -r '.prs' "$W/out")"
kq --recurring description --json
eq "17.3: all three variants together" "3|1" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
# first-match label (match_label / snippet_label) keeps its meaning
kq --json --pr 61 --text description
eq "17.1: match_label stays the label at the FIRST match" "changes-requested" "$(jq -r '.[0].match_label' "$W/out")"
# K6
kq --json --pr 60 --since 2026-10-01
eq "17.4: --since compares the comment's own time" "C60b" "$(jq -r '[.[].id] | join(",")' "$W/out")"
mkdir -p "$W/legacy-since/acme/old"
jq -nc '{repo: "acme/old", number: 7, url: "u", title: "t", state: "MERGED", merged_at: "2026-09-01T00:00:00Z", updated_at: "2026-09-02T00:00:00Z", pr_date: "2026-09-01T00:00:00Z", files: [],
  comments: [{id: "n1", kind: "inline", author: "alice", author_kind: "human", at: null, path: "a.ts", body: "x"}]}' >"$W/legacy-since/acme/old/index.ndjson"
jq -nc '{repos: [{name: "old", owner: "acme", path: ".", account: "alice", enabled: true}]}' >"$W/legacy-since/config.json"
run "$W" "$W/legacy-since" query --json --since 2026-10-01
eq "17.4: null at falls back to pr_date -> omitted after it" "0" "$(jq 'length' "$W/out")"
run "$W" "$W/legacy-since" query --json --since 2026-08-01
eq "17.4: null at falls back to pr_date -> returned before it" "1" "$(jq 'length' "$W/out")"
# K4
kq --json --pr 65 --text "helper name"
eq "17.5: row label blocking (review-level), match_label note (segment)" "blocking|note" "$(jq -r '.[0] | "\(.label)|\(.match_label)"' "$W/out")"
kq --recurring "helper name" --json
eq "17.5: counts toward N, not M, for that term" "2|0" "$(jq -r '"\(.prs)|\(.blocking_prs)"' "$W/out")"
check "17.5: summary.md blocking list is row-level (includes the review)" grep -q 'acme/knicks#65' "$K/acme/knicks/summary.md"
kq --json --pr 66 --text "helper name"
eq "17.5: inline suggestion: match_label == label" "suggestion|suggestion" "$(jq -r '.[0] | "\(.label)|\(.match_label)"' "$W/out")"

section "Group 15: generated_patterns (U-I7)"
eq "15.7: nine defaults" 9 "$(PTR_SOURCE_ONLY=1 /bin/bash -c ". '$BIN'; cfg_generated_patterns" | jq 'length')"
DEFAULTS="$(PTR_SOURCE_ONLY=1 /bin/bash -c ". '$BIN'; printf '%s' \"\$PTR_DEFAULT_GENERATED_PATTERNS\"")"
eq "15.7: defaults list" "*.generated.*,package-lock.json,bun.lock,bun.lockb,yarn.lock,pnpm-lock.yaml,Cargo.lock,poetry.lock,__snapshots__/" "$(printf '%s' "$DEFAULTS" | jq -r 'join(",")')"
gm() { jq -nr -L "$JQD" --argjson p "$1" --arg f "$2" 'include "util"; $f | is_generated($p)'; }
for f in web/__snapshots__/a.snap api/schema.generated.ts apps/x/pnpm-lock.yaml package-lock.json crates/a/Cargo.lock; do
  eq "15.10: default matches $f" true "$(gm "$DEFAULTS" "$f")"
done
for f in src/lockfile.ts src/generated.ts docs/snapshots.md; do
  eq "15.10: default does not match $f" false "$(gm "$DEFAULTS" "$f")"
done
eq "15.10: [\"dist/\"] matches src/dist/a.js" true "$(gm '["dist/"]' src/dist/a.js)"
eq "15.10: [\"dist/\"] replaces defaults (package-lock.json no)" false "$(gm '["dist/"]' package-lock.json)"
eq "15.10: [] disables" false "$(gm '[]' package-lock.json)"
eq "15.10: ? and ** globs" "true|true|false" "$(gm '["a?.txt"]' ab.txt)|$(gm '["src/**/gen.ts"]' src/a/b/gen.ts)|$(gm '["a?.txt"]' a/b.txt)"
GD="$W/g-data"
mkdir -p "$GD"
cp "$U/config.json" "$GD/config.json"
mkdir -p "$GD/acme"
cp -R "$U/acme/gadgets" "$GD/acme/gadgets"
run "$W" "$GD" status --json
eq "15.9: status --json lists the effective defaults when config omits the field" 9 "$(jq '.generated_patterns | length' "$W/out")"
jq '.generated_patterns = ["dist/"]' "$GD/config.json" >"$W/gc.json" && cp "$W/gc.json" "$GD/config.json"
run "$W" "$GD" status --json
eq "15.9: configured list replaces defaults" '["dist/"]' "$(jq -c '.generated_patterns' "$W/out")"
jq '.generated_patterns = []' "$GD/config.json" >"$W/gc.json" && cp "$W/gc.json" "$GD/config.json"
run "$W" "$GD" status --json
eq "15.9: [] disables" '[]' "$(jq -c '.generated_patterns' "$W/out")"
jq 'del(.generated_patterns)' "$GD/config.json" >"$W/gc.json" && cp "$W/gc.json" "$GD/config.json"
# coverage with generated files
run "$W" "$GD" query --exclude-pr 22 --coverage src/a/x.ts src/a/y.ts package-lock.json web/__snapshots__/a.snap src/d/none.ts --json
eq "15.8: statuses incl. generated" "file dir generated generated none" "$(jq -r '[.[].status] | join(" ")' "$W/out")"
run "$W" "$GD" query --exclude-pr 22 --coverage src/a/x.ts src/a/y.ts package-lock.json web/__snapshots__/a.snap src/d/none.ts
check "15.8: text footer excludes generated from k/m and states the count" grep -q '^history on the file itself: 1/3 files (2 generated files excluded)' "$W/out"
check "15.8: text row shows generated status" grep -Eq "^package-lock\.json .*generated *\$" "$W/out"
run "$W" "$GD" query --exclude-pr 22 --coverage src/a/x.ts src/a/y.ts
check "15.8: no generated -> footer unchanged" grep -qx 'history on the file itself: 1/2 files' "$W/out"
jq '.generated_patterns = []' "$GD/config.json" >"$W/gc.json" && cp "$W/gc.json" "$GD/config.json"
run "$W" "$GD" query --coverage package-lock.json --json
eq "15.8: [] disables generated status" "none" "$(jq -r '.[0].status' "$W/out")"
SUMG="$(tree_sum "$GD/acme/gadgets/prs")"
run "$W" "$GD" index --rebuild --repo acme/gadgets
eq "15.10: patterns do not change prs/ (index unchanged)" "$SUMG" "$(tree_sum "$GD/acme/gadgets/prs")"
check "15.10: init never writes generated_patterns" test "$(jq 'has("generated_patterns")' "$W/single-data/config.json")" = false

section "as_of after rebuild (no cursor)"
A="$W/asof-data"
mkdir -p "$A/acme/widgets/raw"
cp "$D/config.json" "$A/config.json"
for f in "$R"/raw/*.json; do
  case "$f" in *.partial.json) ;; *) cp "$f" "$A/acme/widgets/raw/" ;; esac
done
for f in "$R"/raw/*.partial.json; do cp "$f" "$A/acme/widgets/raw/9999-12-31T000000Z.partial.json"; break; done
newest="$(ls "$A/acme/widgets/raw" | grep -v partial | sort | tail -n 1 | sed -E 's/^(.{13})(..)(..)Z\.json$/\1:\2:\3Z/')"
run "$W/single" "$A" index --rebuild --repo acme/widgets
eq "rebuild without cursor exit 0" 0 "$RC"
run "$W/single" "$A" status --json
eq "status: as_of from newest complete raw" "never|$newest|raw" "$(jq -r '.repos[0] | "\(.freshness)|\(.as_of)|\(.as_of_source)"' "$W/out")"
check "summary.md: memory as of newest raw" grep -qF "Memory as of: $newest (newest complete raw file" "$A/acme/widgets/summary.md"
eq "stats.json as_of" "$newest|raw" "$(jq -r '"\(.as_of)|\(.as_of_source)"' "$A/acme/widgets/stats.json")"
run "$W/single" "$D" status --json
eq "status: as_of = cursor when synced" "$(cat "$R/cursor")|cursor" "$(jq -r '.repos[0] | "\(.as_of)|\(.as_of_source)"' "$W/out")"

# ---------------------------------------------------------------------------
section "runtime"
mkdir -p "$W/nojq"
for t in bash sh dirname basename cat grep git mkdir mktemp rm mv date pwd; do
  p="$(command -v "$t" || true)"
  [ -n "$p" ] && ln -s "$p" "$W/nojq/$t"
done
ln -s "$HERE/fake-gh/gh" "$W/nojq/gh"
RC=0
(cd "$W/single" && PATH="$W/nojq" /bin/bash "$BIN" status) >"$W/out" 2>"$W/err" || RC=$?
eq "jq missing -> exit 3" 3 "$RC"
check "jq missing -> brew install jq hint" grep -q 'brew install jq' "$W/err"
run "$W" "$W/none" help
check "help output equals the golden (exact equality)" cmp "$FIX/help.golden" "$W/out"
run "$W/single" "$D" frobnicate
eq "unknown command -> exit 2" 2 "$RC"
run "$W/single" "$W/empty-data" status
eq "not initialized -> exit 6" 6 "$RC"

section "schedule (dry run only)"
run "$W/single" "$D" schedule install --dry-run --at 09:30,17:05
eq "schedule dry-run exit 0" 0 "$RC"
check "plist has absolute bin path" grep -q "<string>$SKILL/bin/pr-team-review</string>" "$W/out"
check "plist has 09:30 slot" grep -q '<integer>9</integer><key>Minute</key><integer>30</integer>' "$W/out"
check "plist RunAtLoad false" grep -q '<false/>' "$W/out"
sed -n '/^<?xml/,/^<\/plist>/p' "$W/out" >"$W/job.plist"
if command -v plutil >/dev/null 2>&1; then check "plist lints" plutil -lint "$W/job.plist"; fi
run "$W/single" "$D" schedule install --dry-run --at 25:00
eq "invalid --at -> exit 2" 2 "$RC"
run "$W/single" "$D" schedule uninstall --dry-run
eq "uninstall dry-run exit 0" 0 "$RC"

section "harness migration: root marker, default data path"
WP="$(cd "$W" && pwd -P)"
mkdir -p "$WP/ws/.review-workflow" "$WP/ws/pkg/deep" "$WP/ws2/.sdd-workflow" "$WP/ws2/sub"
dflt() { # dflt <cwd> args... : run the CLI with NO data-dir override; sets RC, $W/out, $W/err
  local cwd="$1"; shift
  RC=0
  (cd "$cwd" && env -u PR_TEAM_REVIEW_DIR /bin/bash "$BIN" "$@") >"$W/out" 2>"$W/err" </dev/null || RC=$?
}
dflt "$WP/ws/pkg/deep" status
eq "default path: ROOT = dir holding .review-workflow/, data in .reviews/knowledge/history" 6 "$RC"
check "default path names <ROOT>/.reviews/knowledge/history/config.json" grep -qF "$WP/ws/.reviews/knowledge/history/config.json" "$W/err"
dflt "$WP/ws2/sub" status
check ".sdd-workflow is no longer a ROOT marker" grep -qF "$WP/ws2/sub/.reviews/knowledge/history/config.json" "$W/err"
run "$WP/ws" "$W/override-data" status
check "PR_TEAM_REVIEW_DIR still overrides (tests)" grep -qF "$W/override-data/config.json" "$W/err"
dflt "$WP/ws" help
check "help documents the ghread subcommand and the default data dir" sh -c "grep -q 'ghread --repo <owner/name> --' '$W/out' && grep -q 'reviews/knowledge/history' '$W/out'"

# ---------------------------------------------------------------------------
section "ghread subcommand: read-only, mapped account (HIS-5, D-PTR-4)"
GHD="$W/gh-data"
mkdir -p "$GHD"
jq -nc '{repos: [
  {name: "widgets", owner: "acme", path: ".", account: "alice", enabled: true},
  {name: "bobs", owner: "acme", path: ".", account: "bob", enabled: true},
  {name: "swapped", owner: "acme", path: ".", account: "bob", enabled: true}]}' >"$GHD/config.json"
export FAKE_GH_LOGINS="nobody alice bob"
export FAKE_GH_ACCESS="alice:acme/widgets bob:acme/bobs alice:acme/swapped"
run "$W" "$GHD" ghread --repo acme/widgets -- api repos/acme/widgets
eq "ghread: allowed read with the mapped account (alice token)" 0 "$RC"
run "$W" "$GHD" ghread --repo acme/bobs -- api repos/acme/bobs
eq "ghread: other repo uses its own mapped account (bob token)" 0 "$RC"
run "$W" "$GHD" ghread --repo acme/swapped -- api repos/acme/swapped
eq "ghread: mapped account without access is not replaced by another login" 1 "$RC"
run "$W" "$GHD" ghread --repo acme/widgets -- api repos/acme/widgets -X GET
eq "ghread: explicit GET is allowed" 0 "$RC"
run "$W" "$GHD" ghread --repo acme/widgets -- api graphql --paginate --slurp -F "query=@$SKILL/assets/graphql/probe.graphql" -f "q=repo:acme/widgets is:pr"
eq "ghread: read-only graphql query file is allowed" 0 "$RC"
run "$W" "$GHD" ghread --repo acme/widgets -- pr view 1
eq "ghread: pr view passes the allowlist (fake gh has no handler -> gh exit 1)" 1 "$RC"
check "ghread: pr view is pinned to the repo (-R added)" grep -qF 'pr view 1 -R acme/widgets' "$FAKE_GH_CALLS"
run "$W" "$GHD" ghread --repo acme/widgets -- api repos/acme/widgets -H 'Accept: application/vnd.github+json' --jq .full_name
eq "ghread: an ordinary header and --jq are allowed" 0 "$RC"
run "$W" "$GHD" ghread --repo acme/widgets -- pr view 1 -R ACME/Widgets
eq "ghread: the repo flag may name the repo (case-insensitive)" 1 "$RC"
: >"$FAKE_GH_CALLS"
refused() { # refused <desc> <gh args...>
  local d="$1"; shift
  run "$W" "$GHD" ghread --repo acme/widgets -- "$@"
  eq "ghread: $d -> exit 2" 2 "$RC"
}
refused "mutation via -f query" api graphql -f 'query=mutation { addComment }'
refused "mutation in mixed case" api graphql -f 'query=MuTaTiOn { x }'
printf 'Mutation { x }\n' >"$W/mut.graphql"
refused "mutation inside an @file query" api graphql -F "query=@$W/mut.graphql"
refused "graphql without a query pair" api graphql -f 'owner=acme'
refused "graphql --input" api graphql --input "$W/mut.graphql"
refused "api POST" api -X POST repos/acme/widgets/issues
refused "api --method=DELETE" api --method=DELETE repos/acme/widgets
refused "api -XPATCH" api -XPATCH repos/acme/widgets
refused "api with -f field" api repos/acme/widgets -f title=x
refused "api with --raw-field" api repos/acme/widgets --raw-field title=x
refused "api with --input" api repos/acme/widgets --input "$W/mut.graphql"
refused "api unknown flag" api repos/acme/widgets --unknown-flag
refused "api unknown short flag" api -z repos/acme/widgets
refused "api flag with an inline value it does not take" api --paginate=true repos/acme/widgets
refused "api --hostname" api --hostname evil.example repos/acme/widgets
refused "api --hostname=" api --hostname=evil.example repos/acme/widgets
refused "api method-override header" api repos/acme/widgets -H 'X-HTTP-Method-Override: DELETE'
refused "api method-override header, lower case" api repos/acme/widgets -H 'x-http-method-override: PUT'
refused "api method-override --header=" api repos/acme/widgets --header=X-HTTP-Method-Override:PATCH
refused "api method-override -H glued" api repos/acme/widgets -HX-HTTP-Method-Override:PUT
refused "api two endpoints" api repos/acme/widgets repos/acme/gadgets
refused "api URL endpoint" api https://evil.example/repos/acme/widgets
refused "api without an endpoint" api --paginate
refused "api -- separator" api -- repos/acme/widgets
refused "api graphql query file that cannot be read" api graphql -F "query=@$W/no-such-file.graphql"
refused "api graphql query from stdin" api graphql -F 'query=@-'
refused "pr view of another repo (-R)" pr view 1 -R acme/gadgets
refused "pr view of another repo (--repo=)" pr view 1 --repo=acme/gadgets
refused "repo view of another repo" repo view acme/gadgets
refused "pr comment" pr comment 1 --body x
refused "pr merge" pr merge 1
refused "auth token" auth token
refused "repo delete" repo delete acme/widgets
check "ghread: refused calls never reached gh" test ! -s "$FAKE_GH_CALLS"
run "$W" "$GHD" ghread --repo acme/nomap -- pr view 1
eq "ghread: unmapped repo -> exit 4" 4 "$RC"
check "ghread: unmapped repo error names the repo" grep -q 'acme/nomap' "$W/err"
run "$W" "$W/none-gh-data" ghread --repo acme/widgets -- pr view 1
eq "ghread: no config at all -> exit 4" 4 "$RC"
run "$W" "$GHD" ghread -- pr view 1
eq "ghread: missing --repo -> exit 2" 2 "$RC"
run "$W" "$GHD" ghread --repo widgets -- pr view 1
eq "ghread: --repo without owner -> exit 2" 2 "$RC"
run "$W" "$GHD" ghread --repo -acme/widgets -- pr view 1
eq "ghread: --repo with a leading dash -> exit 2" 2 "$RC"
run "$W" "$GHD" ghread --repo acme/widgets --
eq "ghread: no gh arguments -> exit 2" 2 "$RC"
check "ghread: nothing reached gh for the usage errors" test ! -s "$FAKE_GH_CALLS"
run "$W" "$GHD" ghread --repo acme/widgets -- api repos/acme/widgets
n="$({ cat "$W/out" "$W/err" "$FAKE_GH_CALLS" || true; } | grep -c 'fake-token' || true)"
eq "ghread: token never appears in output or the call log" 0 "$n"
n="$({ grep -rEn 'GH_TOKEN=.*export|export +GH_TOKEN' "$SKILL/bin" || true; } | wc -l | tr -d ' ')"
eq "ghread: token is never exported by bin/" 0 "$n"

if [ "$PERF" = 1 ]; then
  section "16x synthetic scale"
  /bin/bash "$HERE/synth.sh" || FAIL=$((FAIL + 1))
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
printf '== pr-team-review check: %d passed, %d failed\n' "$PASS" "$FAIL"  # summary line parsed by the harness tests/run-all.sh
[ "$FAIL" = 0 ]

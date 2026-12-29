#!/bin/bash
# tests/test-anchor.sh — review-anchor.sh resolve (all states) and check (exit 0/1/2/3).
# Fixture patch: fixtures/diff/anchor.patch (RIGHT: b=11 c=12 d=13 dup=14 e=15; go()=41 dup=42 go2=43;
# LEFT: b=11; renamed src/a.ts → src/b.ts; binary assets/logo.png; src/multi.ts with a tab and a CR).
# check re-fetches a missing pr diff through the real review-diff.sh and gh-ro, inside a copy of the
# harness (a temp ROOT with config.json); gh is the stub of tests/stubs.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
# shellcheck source=fixtures/diff/workspace.sh
. "$HERE/fixtures/diff/workspace.sh"
t_init test-anchor

FX="$HERE/fixtures/diff"
WS="$(diff_workspace)"
RA="$WS/.review-workflow/bin/review-anchor.sh"
[ -x "$RA" ] || { t_fail "T-A0 bin/review-anchor.sh exists and is executable"; t_done; }

cd "$WS" || exit 1
W="$WS/work"
mkdir -p "$W"
TAB="$(printf '\t')"
PATCH="$FX/anchor.patch"
diff_gh_init

# T-H: help
t_run -- "$RA" --help
t_rc "T-H1 --help exits 0" 0
t_contains "T-H1 --help prints the header block on stdout" "$T_OUT" "review-anchor.sh"
t_contains "T-H1 the header lists the exit codes" "$T_OUT" "Exit 0 consistent and nothing pending"
t_eq "T-H1 --help writes nothing on stderr" "" "$T_ERR"
t_run -- "$RA" -h
t_rc "T-H2 -h exits 0" 0
t_run -- "$RA" help
t_rc "T-H2 help exits 0" 0
t_eq "T-H3 --help has no side effects (no gh call, no file)" "0 0" "$(t_gh_calls | wc -l | tr -d ' ') $(find "$W" -type f | wc -l | tr -d ' ')"
t_run -- "$RA" --help
ids="$(printf '%s\n' "$T_OUT" | grep -nE '(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+|WP[0-9]+|T-[A-Z]+-?[0-9]+)([^A-Za-z0-9_]|$)|design(\.md)? §|contract C[0-9]+|decisions\.md|tasks\.md')"
t_eq "T-H4 the help text has no traceability ids" "" "$ids"
t_run -- "$RA"
t_rc "T-H5 no subcommand → exit 2" 2
hooks="$(grep -lE 'RW_GH_RO|RW_GIT_RO|RW_SLEEP' "$T_HARNESS/bin/review-anchor.sh" "$T_HARNESS/bin/lib/rw-diff.sh")"
t_eq "T-X1 no test hooks in the anchor code" "" "$hooks"

# res PATH SIDE LINE QUOTE… (one quoted line per argument; no quote → empty quote file)
res() {
  local path="$1" side="$2" line="$3" q
  shift 3
  : >"$W/q.txt"
  for q in "$@"; do printf '%s\n' "$q" >>"$W/q.txt"; done
  t_run -- "$RA" resolve --patch "$PATCH" --path "$path" --side "$side" --line "$line" --quote-file "$W/q.txt" $RES_EXTRA
}
RES_EXTRA=""

# ---------------------------------------------------------------------------------------------
# valid
res src/orders.ts RIGHT 12 "const c = 4;"
t_rc "T-A1 valid: exit 0" 0
t_eq "T-A1 valid: quote at the stated line" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}-" "$T_OUT"

res src/orders.ts RIGHT 12 "   const    c   =  4;   "
t_eq "T-A2 whitespace runs and edges are normalized" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}-" "$T_OUT"

printf 'const c = 4;\r\n' >"$W/qcr.txt"
t_run -- "$RA" resolve --patch "$PATCH" --path src/orders.ts --side RIGHT --line 12 --quote-file "$W/qcr.txt"
t_eq "T-A2 trailing CR in the quote file is ignored" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}-" "$T_OUT"

res src/multi.ts RIGHT 2 "line two"
t_eq "T-A2 tab/CR/double-space in the source line match the normalized quote" "valid${TAB}src/multi.ts${TAB}RIGHT${TAB}2${TAB}-${TAB}-" "$T_OUT"

res src/orders.ts RIGHT 13-14 "const d = 5;" "const dup = 1;"
t_eq "T-A3 multi-line quote at the stated span" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}13-14${TAB}-${TAB}-" "$T_OUT"

res src/orders.ts RIGHT 12-14 "const dup = 1;"
t_eq "T-A3 a quote inside the stated span is valid" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}12-14${TAB}-${TAB}-" "$T_OUT"

# corrected: exactly one match elsewhere
res src/orders.ts RIGHT 58 "const c = 4;"
t_eq "T-A4 corrected: unique match elsewhere in the file (stated line outside the diff)" "corrected${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}-" "$T_OUT"
res src/orders.ts RIGHT 11 "const c = 4;"
t_eq "T-A4 corrected: stated line inside a hunk but the quote is one line below" "corrected${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}-" "$T_OUT"
res src/orders.ts RIGHT 20-21 "const d = 5;" "const dup = 1;"
t_eq "T-A4 corrected multi-line quote" "corrected${TAB}src/orders.ts${TAB}RIGHT${TAB}13-14${TAB}-${TAB}-" "$T_OUT"
res src/orders.ts RIGHT 57-59 "const c = 4;"
t_eq "T-A4 corrected keeps the length of a stated span" "corrected${TAB}src/orders.ts${TAB}RIGHT${TAB}12-14${TAB}-${TAB}-" "$T_OUT"

# corrected across a changed path (quote is in another file of the target's diff)
res src/zzz.ts RIGHT 5 "new"
t_eq "T-A5 corrected across a path change (unique match in the whole diff)" "corrected${TAB}src/b.ts${TAB}RIGHT${TAB}2${TAB}-${TAB}path src/zzz.ts → src/b.ts" "$T_OUT"
res src/a.ts RIGHT 2 "new"
t_eq "T-A5 the old name of a renamed file addresses the same file" "valid${TAB}src/a.ts${TAB}RIGHT${TAB}2${TAB}-${TAB}-" "$T_OUT"
res src/b.ts RIGHT 9 "const c = 4;"
t_eq "T-A5 a quote found only in another file → corrected with that file" "corrected${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}-${TAB}path src/b.ts → src/orders.ts" "$T_OUT"

# ambiguous → unresolved, nothing chosen
res src/orders.ts RIGHT 20 "const dup = 1;"
t_eq "T-A6 ambiguous quote → unresolved with both candidates, nothing chosen" "unresolved${TAB}src/orders.ts${TAB}RIGHT${TAB}20${TAB}14,42${TAB}-" "$T_OUT"
t_rc "T-A6 unresolved still exits 0 (state is in the TSV)" 0
res src/orders.ts RIGHT 14 "const dup = 1;"
t_eq "T-A6 the same quote at its real line is valid" "valid${TAB}src/orders.ts${TAB}RIGHT${TAB}14${TAB}-${TAB}-" "$T_OUT"

# quote not found, stated line inside a hunk → unresolved (none)
res src/orders.ts RIGHT 12 "this text is nowhere"
t_eq "T-A7 0 matches and the stated line is inside a hunk → unresolved, candidates none" "unresolved${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}none${TAB}-" "$T_OUT"
# a quote that exists only on the other side is not a match
res src/orders.ts RIGHT 11 "const b = 2;"
t_eq "T-A7 a deleted line is not a RIGHT match" "unresolved${TAB}src/orders.ts${TAB}RIGHT${TAB}11${TAB}none${TAB}-" "$T_OUT"
res src/orders.ts LEFT 11 "const b = 2;"
t_eq "T-A7 LEFT: deleted line, old numbering" "valid${TAB}src/orders.ts${TAB}LEFT${TAB}11${TAB}-${TAB}-" "$T_OUT"
res src/orders.ts LEFT 12 "const d = 5;"
t_eq "T-A7 LEFT only matches deleted lines (context is RIGHT)" "unresolved${TAB}src/orders.ts${TAB}LEFT${TAB}12${TAB}none${TAB}-" "$T_OUT"

# outside-diff with permalink notes
res src/orders.ts RIGHT 200 "this text is nowhere"
t_eq "T-A8 outside-diff without repo/sha → note '-'" "outside-diff${TAB}src/orders.ts${TAB}RIGHT${TAB}200${TAB}-${TAB}-" "$T_OUT"
SHA40="0123456789abcdef0123456789abcdef01234567"
RES_EXTRA="--repo acme/api --sha $SHA40"
res src/orders.ts RIGHT 200-205 "this text is nowhere"
t_eq "T-A8 outside-diff permalink at the reviewed SHA" "outside-diff${TAB}src/orders.ts${TAB}RIGHT${TAB}200-205${TAB}-${TAB}https://github.com/acme/api/blob/$SHA40/src/orders.ts#L200-L205" "$T_OUT"
RES_EXTRA="--sha $SHA40"
res src/orders.ts RIGHT 200 "this text is nowhere"
t_eq "T-A8 outside-diff local form <path>@<sha7>:<a>-<b>" "outside-diff${TAB}src/orders.ts${TAB}RIGHT${TAB}200${TAB}-${TAB}src/orders.ts@0123456:200-200" "$T_OUT"
RES_EXTRA=""
res src/untouched.ts RIGHT 7 "const q = 1;"
t_eq "T-A8 file not in the diff → outside-diff" "outside-diff${TAB}src/untouched.ts${TAB}RIGHT${TAB}7${TAB}-${TAB}-" "$T_OUT"

# history locations: no quote
res src/orders.ts RIGHT 12
t_eq "T-A9 empty quote, stated line in the diff → unresolved (never valid)" "unresolved${TAB}src/orders.ts${TAB}RIGHT${TAB}12${TAB}none${TAB}-" "$T_OUT"
res src/orders.ts RIGHT 300
t_eq "T-A9 empty quote, stated line outside the diff → outside-diff" "outside-diff${TAB}src/orders.ts${TAB}RIGHT${TAB}300${TAB}-${TAB}-" "$T_OUT"

# binary and renamed files
res assets/logo.png RIGHT 3 "x"
t_eq "T-A10 binary file: no lines → outside-diff" "outside-diff${TAB}assets/logo.png${TAB}RIGHT${TAB}3${TAB}-${TAB}-" "$T_OUT"
res src/b.ts RIGHT 1 "keep"
t_eq "T-A10 renamed file, context line" "valid${TAB}src/b.ts${TAB}RIGHT${TAB}1${TAB}-${TAB}-" "$T_OUT"
res src/b.ts LEFT 2 "old"
t_eq "T-A10 renamed file, deleted line (LEFT)" "valid${TAB}src/b.ts${TAB}LEFT${TAB}2${TAB}-${TAB}-" "$T_OUT"

# usage / IO errors
t_run -- "$RA" resolve --patch "$W/missing.patch" --path a --side RIGHT --line 1 --quote-file "$W/q.txt"
t_rc "T-A11 missing patch → exit 2" 2
t_run -- "$RA" resolve --patch "$PATCH" --path a --side MIDDLE --line 1 --quote-file "$W/q.txt"
t_rc "T-A11 bad side → exit 2" 2
t_run -- "$RA" resolve --patch "$PATCH" --path a --side RIGHT --line x --quote-file "$W/q.txt"
t_rc "T-A11 bad line → exit 2" 2
t_run -- "$RA" resolve --patch "$PATCH" --path a --side RIGHT --line 1 --quote-file "$W/nope.txt"
t_rc "T-A11 missing quote file → exit 2" 2
t_run -- "$RA" resolve --patch "$PATCH"
t_rc "T-A11 missing flags → exit 2" 2
t_run -- "$RA" bogus
t_rc "T-A11 unknown subcommand → exit 2" 2
t_run -- "$RA" resolve --patch
t_rc "T-A11 an option without a value → exit 2" 2
t_run -- "$RA" resolve --bogus
t_rc "T-A11 unknown option → exit 2" 2

# ---------------------------------------------------------------------------------------------
# check
mkrun() { # mkrun NAME → run dir with context.md (Targets table) and the scratch diff
  local d="$W/$1"
  mkdir -p "$d/.scratch"
  cp "$PATCH" "$d/.scratch/acme-api-298.patch"
  cat >"$d/context.md" <<EOF
# Context — PROJ-142 · run 2026-12-08T1030
## Targets
| slug | type | repo | ref | base sha | head sha | role | state | author | own | provenance | account | publish | diff |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| acme-api-298 | pr | acme/api | #298 | 1111111111111111111111111111111111111111 | 2222222222222222222222222222222222222222 | review | open | @john | no | tracker | acct-work | enabled | .scratch/acme-api-298.patch |
| acme-web-wip-main | wip | acme/web | main | - | - | review | local | - | - | local | acct-work | never | diff-acme-web-wip-main.patch |
## Sources
- none
EOF
  printf '%s\n' "$d"
}

proposed() { # proposed RUN BODY… : write proposed-review.md with the given item blocks
  local run="$1"
  shift
  {
    printf '# Proposed review — PROJ-142 · run 2026-12-08T1030\n## Target — acme-api-298 (review)\n'
    printf '%s\n' "$@"
    printf '## Discarded\n- skills@acme-api-298:S4 — not introduced by this PR\n'
  } >"$run/proposed-review.md"
}

item() { # item N LOCATION-LINE QUOTE ANCHOR
  printf '#### %s · finding · Major · confidence: high\n- fp: fp-1a2b3c4d\n- Location: %s\n  - Quote: %s\n  - Fix: do the thing\n' "$1" "$2" "$3"
  [ -n "$4" ] && printf '  - Anchor: %s\n' "$4"
  printf -- '- Comment: ```issue: something```\n- Sources: skills@acme-api-298:S1\n'
}

RUN="$(mkrun ok)"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid')" \
  "$(item 2 'acme-api-298 · src/orders.ts · RIGHT · 58-60 · line' 'const c = 4;' 'corrected 58 → 12')" \
  "$(item 3 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'corrected 58 → 12')" \
  "$(item 4 'acme-api-298 · src/orders.ts · LEFT · 11 · line' 'const b = 2;' 'chosen 11')" \
  "$(printf '#### 5 · finding · Nit\n- Location: acme-api-298 · src/orders.ts · - · - · file\n- Location: acme-api-298 · - · - · - · pr\n')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A12 check: all anchors consistent, nothing pending → exit 0" 0
t_contains "T-A12 summary line" "$T_OUT" "Anchors: 1 valid · 2 corrected · 0 unresolved · 0 outside-diff · 1 chosen · 2 n/a"

# mismatch → 1
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'something else entirely' 'valid')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 recorded valid but the quote no longer matches → exit 1" 1
t_contains "T-A13 the mismatch is listed" "$T_OUT" "mismatch: item 1"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' '')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 no Anchor recorded for a line location → exit 1" 1
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'n/a')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 a line-level location can never be n/a → exit 1" 1
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 58 · line' 'const c = 4;' 'corrected 58 → 99')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 recorded correction disagrees with the resolver → exit 1" 1
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'chosen 500')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 chosen line outside the diff → exit 1" 1
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'chosen 11')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 chosen RIGHT 11 is an added line of the diff → exit 0" 0
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid' | sed 's/^- Location: acme-api-298/- Location: acme-ghost-1/')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A13 unknown target slug → exit 1" 1

# pending → 3
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 20 · line' 'const dup = 1;' 'unresolved (candidates: 14, 42)')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A14 unresolved anchor (consistent) → exit 3" 3
t_contains "T-A14 pending line names the candidates" "$T_OUT" "pending: item 1"
t_contains "T-A14 pending line names the candidates (list)" "$T_OUT" "14,42"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 200 · line' 'no such text' 'outside-diff')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A14 undecided outside-diff → exit 3" 3
t_contains "T-A14 summary counts it" "$T_OUT" "1 outside-diff"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid')" \
  "$(item 2 'acme-api-298 · src/orders.ts · RIGHT · 200 · line' 'no such text' 'outside-diff')" \
  "$(item 3 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'something else' 'valid')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A14 mismatch wins over pending → exit 1" 1

# Also at: each place is checked
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid'; printf -- '- Also at: acme-api-298 · src/orders.ts · RIGHT · 42 · line\n  - Quote: const dup = 1;\n  - Anchor: valid\n')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A15 Also at locations are checked too (valid) → exit 0" 0
t_contains "T-A15 both counted" "$T_OUT" "Anchors: 2 valid"

# final-review: only items with a publish decision count
FR() { # FR DECISION ANCHORLINE [LINE] [QUOTE]
  local ln="${3:-20}" qt="${4:-const dup = 1;}"
  cat >"$RUN/final-review.md" <<EOF
# Final review — PROJ-142 · run 2026-12-08T1030
- status: confirmed 2026-12-08T11:02
- target: acme-api-298 · pr acme/api#298 · head 2222222222222222222222222222222222222222 · role review · own no · publish enabled
## PR decisions
### acme-api-298 · COMMENT
## Decisions
### 3 · fp-1a2b3c4d · $1 · acme-api-298 · posting single
- Priority: Major · Sources: skills@acme-api-298:S1
- Location: acme-api-298 · src/orders.ts · RIGHT · $ln · line
  - Quote: $qt
  - Anchor: $2
  - Body:
    \`\`\`
    issue: something
      - Quote: not a real quote inside a fence
    \`\`\`
## Publish results
## Errors
EOF
}
FR publish-new 'unresolved (candidates: 14, 42)'
t_run -- "$RA" check "$RUN" "$RUN/final-review.md"
t_rc "T-A16 final-review: unresolved on a publish-new item → exit 3" 3
FR question 'outside-diff' 200 'no such text'
t_run -- "$RA" check "$RUN" "$RUN/final-review.md"
t_rc "T-A16 final-review: outside-diff on a question item → exit 3" 3
FR discard 'unresolved (candidates: 14, 42)'
t_run -- "$RA" check "$RUN" "$RUN/final-review.md"
t_rc "T-A16 final-review: unresolved on a discarded item does not block → exit 0" 0
FR reply 'valid'
t_run -- "$RA" check "$RUN" "$RUN/final-review.md"
t_rc "T-A16 final-review: items that post no comment are not checked → exit 0" 0
FR publish-new 'chosen 14'
t_run -- "$RA" check "$RUN" "$RUN/final-review.md"
t_rc "T-A16 final-review: user-chosen line inside the diff → exit 0" 0
t_contains "T-A16 chosen counted; fenced body text is not parsed as a quote" "$T_OUT" "Anchors: 0 valid · 0 corrected · 0 unresolved · 0 outside-diff · 1 chosen"

# grammar problems and unknown anchors are mismatches
proposed "$RUN" "$(printf '#### 1 · finding · Major\n- Location: acme-api-298 · src/orders.ts · RIGHT · 12\n  - Quote: const c = 4;\n  - Anchor: valid\n')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A19 a location line with the wrong number of segments → exit 1" 1
t_contains "T-A19 the mismatch names the grammar" "$T_OUT" "does not follow the grammar"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'looks fine to me')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A19 an unrecognized Anchor → exit 1" 1
t_contains "T-A19 the mismatch names the Anchor" "$T_OUT" "unrecognized Anchor 'looks fine to me'"
proposed "$RUN" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · hunk' 'const c = 4;' 'valid')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A19 an unknown location level → exit 1" 1
proposed "$RUN" "$(printf '#### 1 · finding · Nit\n- Location: acme-api-298 · src/orders.ts · - · - · file\n  - Anchor: valid\n')"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A19 a file-level location recorded as valid → exit 1" 1

# relative file argument (resolved against the run folder)
t_run -- "$RA" check "$RUN" final-review.md
t_rc "T-A16 file given relative to the run folder" 0

# missing scratch diff is re-fetched via review-diff.sh pr (stub reader + fake gh)
RUN2="$(mkrun refetch)"
rm -f "$RUN2/.scratch/acme-api-298.patch"
proposed "$RUN2" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid')"
cat >"$W/refetch.script" <<EOF
match: api repos/acme/api/compare/1111111111111111111111111111111111111111\.\.\.2222222222222222222222222222222222222222 -H Accept: application/vnd.github.diff
status: 200
body: @$PATCH
EOF
diff_gh_init "$W/refetch.script"
t_run -- "$RA" check "$RUN2" "$RUN2/proposed-review.md"
t_rc "T-A17 missing scratch diff re-fetched at the recorded SHAs → exit 0" 0
t_ok "T-A17 the diff is back in .scratch/" test -s "$RUN2/.scratch/acme-api-298.patch"
t_contains "T-A17 the diff was fetched through gh-ro with the mapped account's token" "$(t_gh_calls)" "tok=tok-$DIFF_ACCOUNT"
t_contains "T-A17 one compare call at the recorded SHAs" "$(t_gh_calls)" "compare/1111111111111111111111111111111111111111...2222222222222222222222222222222222222222"

# diff that cannot be re-fetched → exit 2
RUN3="$(mkrun nofetch)"
rm -f "$RUN3/.scratch/acme-api-298.patch"
cat >"$W/404.script" <<'EOF'
match: compare/
status: 404
body: {"message":"Not Found"}
EOF
diff_gh_init "$W/404.script"
proposed "$RUN3" "$(item 1 'acme-api-298 · src/orders.ts · RIGHT · 12 · line' 'const c = 4;' 'valid')"
t_run -- "$RA" check "$RUN3" "$RUN3/proposed-review.md"
t_rc "T-A18 diff missing and re-fetch fails → exit 2" 2
t_contains "T-A18 error explains" "$T_ERR" "re-fetching it failed"

RUN4="$(mkrun wip)"
proposed "$RUN4" "$(item 1 'acme-web-wip-main · src/x.ts · RIGHT · 1 · line' 'x' 'valid')"
t_run -- "$RA" check "$RUN4" "$RUN4/proposed-review.md"
t_rc "T-A18 missing wip diff (persisted, cannot be re-fetched) → exit 2" 2

t_run -- "$RA" check "$W/no-such-run" "$RUN/proposed-review.md"
t_rc "T-A18 missing run folder → exit 2" 2
t_run -- "$RA" check "$RUN" "$RUN/none.md"
t_rc "T-A18 missing review file → exit 2" 2
rm -f "$RUN/context.md"
t_run -- "$RA" check "$RUN" "$RUN/proposed-review.md"
t_rc "T-A18 missing context.md → exit 2" 2
t_run -- "$RA" check
t_rc "T-A18 usage → exit 2" 2

t_done

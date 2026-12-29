#!/bin/bash
# tests/test-publish-build.sh — `gh-publish build`: the payload built from a confirmed final-review.md, the
# internal-reference lint and the refusal record.
#   T-PB1  base fixture builds the expected payload · T-PB2 single vs per-place · T-PB3 `chosen a, b`
#   T-PB4  range → start_line · T-PB5 file/pr-level text → summary bullets · T-PB6 SKIP, reply, reactions,
#   T-PB14 refusals (not confirmed, non-review slug, orphan item, bad header, unknown emoji)
#   T-PB7..PB9 lint refusals and what stays allowed · T-PB12 lint precision · T-PB13 one record per problem set
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-publish-build

GHP=".review-workflow/bin/gh-publish"
FIX="$HERE/fixtures/publish"
RUNID="2026-12-08T1030"
[ -f "$T_HARNESS/bin/gh-publish" ] || { t_fail "T-PB0 bin/gh-publish exists"; t_done; }

ws="$(t_workspace --copy)"
cd "$ws" || exit 2
mkdir -p .reviews
cp "$FIX/config.json" .reviews/config.json
export RW_NOW="2026-12-08T11:05"

# ---- helpers ------------------------------------------------------------------------------------------
# new_run [FINAL_FIXTURE]: a run folder with final-review.md, context.md and the reviewer reports
new_run() {
  local d
  d="$(t_tmp)"
  RUN="$d/$RUNID"
  mkdir -p "$RUN/.scratch"
  cp "$FIX/${1:-final-review.md}" "$RUN/final-review.md"
  cp "$FIX/context.md" "$RUN/context.md"
  cp -R "$FIX/reviewers" "$RUN/reviewers"
  P="$RUN/.scratch/payload.json"
}
fr_edit() { sed "$1" "$RUN/final-review.md" >"$RUN/final-review.md.tmp" && mv "$RUN/final-review.md.tmp" "$RUN/final-review.md"; }
build() { t_run -- "$GHP" build "$RUN"; }
pj() { jq -r "$1" "$P"; }
pjc() { jq -c "$1" "$P"; }
records() { grep -c '^### E' "$RUN/final-review.md"; }
refused() { # refused ID NEEDLE: build exit 2, the problem on stderr, no payload
  build
  t_rc "$1 build refuses (exit 2)" 2
  t_contains "$1 names the problem" "$T_ERR" "$2"
  t_ok "$1 writes no payload" test ! -e "$P"
}

# ---- T-PB1 the base fixture ---------------------------------------------------------------------------
new_run
build
t_rc "T-PB1 build exits 0" 0
t_eq "T-PB1 prints the payload path" "payload: $P" "$(printf '%s\n' "$T_OUT" | sed -n '1p')"
t_eq "T-PB1 prints the payload sha256" "payload-sha256: $(shasum -a 256 "$P" | cut -d' ' -f1)" "$(printf '%s\n' "$T_OUT" | sed -n '2p')"
t_eq "T-PB1 the payload is the expected one" "$(jq -S . "$FIX/payload.json")" "$(jq -S . "$P")"
t_eq "T-PB1 no temp file is left behind" "payload.json" "$(ls -A "$RUN/.scratch")"
t_eq "T-PB1 final-review.md is untouched" "$(cat "$FIX/final-review.md")" "$(cat "$RUN/final-review.md")"
build
t_eq "T-PB1 building again gives the same payload" "$(jq -S . "$FIX/payload.json")" "$(jq -S . "$P")"

# ---- T-PB2..PB6 the rich fixture ----------------------------------------------------------------------
new_run final-review-rich.md
build
t_rc "T-PB2 rich fixture builds" 0
t_eq "T-PB2 PR order follows ## PR decisions" "acme-web-87 acme-api-298" "$(pj '[.prs[].slug] | join(" ")')"
t_eq "T-PB2 account, author and commit come from context.md and the target line" "acct-work laura aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa false" \
  "$(pj '.prs[0] | "\(.account) \(.author) \(.commit_id) \(.own)"')"
t_eq "T-PB2 single: one comment at the primary, with the primary Body only" '[{"item":1,"path":"src/a.ts","line":20,"body":"issue: first line.\nsecond line.\n\n<!-- rw:2026-12-08T1030:item-1:1 -->"}]' \
  "$(pjc '[.prs[0].comments[] | select(.item == 1) | {item, path, line, body}]')"
t_eq "T-PB2 per-place: one comment per place, markers item-n:k" "src/a.ts:item-2:1 src/b.ts:item-2:2" \
  "$(pj '[.prs[0].comments[] | select(.item == 2) | "\(.path):" + (.body | capture("rw:[^:]*:(?<w>[^ ]*) ").w)] | join(" ")')"
t_eq "T-PB2 per-place: each place keeps its own Body" "issue: first place. | issue: second place." \
  "$(pj '[.prs[0].comments[] | select(.item == 2) | .body | split("\n")[0]] | join(" | ")')"
t_eq "T-PB3 chosen a, b: one comment per chosen line, same Body, no range" "20,30 question: why twice? null,null" \
  "$(pj '[.prs[0].comments[] | select(.item == 3)] | "\(map(.line) | join(",")) \(.[0].body | split("\n")[0]) \(map(.start_line | tostring) | join(","))"')"
t_eq "T-PB3 chosen: the anchor is the state token" "chosen" "$(pj '[.prs[0].comments[] | select(.item == 3)][0].anchor')"
t_eq "T-PB4 a range becomes start_line and line" "7 8 corrected" "$(pj '[.prs[0].comments[] | select(.item == 2)][1] | "\(.start_line) \(.line) \(.anchor)"')"
t_eq "T-PB4 a single line has start_line null" "null" "$(pj '[.prs[0].comments[] | select(.item == 1)][0].start_line')"
t_eq "T-PB5 file and PR level text go to the review body as bullets" 'Two things to look at.
Thanks for the quick turnaround.

- `src/z.ts` — suggestion: split this module.
- the same pattern is used elsewhere in the PR.

<!-- rw:2026-12-08T1030:acme-web-87:review -->' "$(pj '.prs[0].body')"
t_eq "T-PB5 single with a file-level primary: the whole item is one bullet, no comment" "0" "$(pj '[.prs[0].comments[] | select(.item == 4)] | length')"
t_eq "T-PB5 per-place PR-level place is a bullet, the line place stays a comment" "1 0" \
  "$(pj '"\([.prs[0].comments[] | select(.item == 5)] | length) \([.prs[0].comments[] | select(.item == 5 and .path == null)] | length)"')"
t_eq "T-PB6 SKIP: an entry with empty arrays and no body" "SKIP  0 0 0" "$(pj '.prs[1] | "\(.decision) \(.body) \(.comments | length) \(.replies | length) \(.reactions | length)"')"
t_eq "T-PB6 reply: in_reply_to, Body and marker item-n" '{"item":6,"in_reply_to":555,"body":"Fixed in the latest commit, thanks.\n\n<!-- rw:2026-12-08T1030:item-6 -->"}' "$(pjc '.prs[0].replies[0]')"
t_eq "T-PB6 reactions follow the emoji table" "heart:777 eyes:778" "$(pj '[.prs[0].reactions[] | "\(.content):\(.comment_id)"] | join(" ")')"
t_eq "T-PB6 discard, defer, follow-up and todo-local post nothing" "0" "$(pj '[.prs[0].comments[], .prs[0].replies[], .prs[0].reactions[] | select(.item >= 9)] | length')"
t_eq "T-PB6 comments are numbered in item order" "1 2 2 3 3 5" "$(pj '[.prs[0].comments[].item] | join(" ")')"

new_run
fr_edit 's/ · react-👍 · / · react-👎 · /'
build
t_eq "T-PB6 👎 maps to -1" "-1" "$(pj '.prs[0].reactions[0].content')"
fr_edit 's/ · react-👎 · / · react-🔥 · /'
rm -f "$P"
refused T-PB6 "unknown reaction emoji"

# ---- T-PB14 refusals ----------------------------------------------------------------------------------
new_run
fr_edit 's/^- status: confirmed .*/- status: draft/'
refused T-PB14 "not confirmed"
new_run
fr_edit '/^- status:/d'
refused T-PB14 "not confirmed"
new_run
fr_edit 's/^### acme-api-298 · COMMENT/### acme-web-branch-feat-x · COMMENT/'
refused T-PB14 "a branch target cannot be published"
t_contains "T-PB14 …and the orphan item of the PR that lost its decision" "$T_ERR" "item 7: no \`### acme-api-298 · <decision>\` entry"
new_run
fr_edit '/^### acme-api-298 · COMMENT/d'
refused T-PB14 "item 7: no \`### acme-api-298 · <decision>\` entry under ## PR decisions"
new_run
fr_edit 's/^### acme-api-298 · COMMENT/### acme-ghost-1 · COMMENT/'
refused T-PB14 "no \`- target: acme-ghost-1"
new_run
fr_edit 's/^- target: acme-api-298 · \(.*\) · role review · /- target: acme-api-298 · \1 · role context · /'
refused T-PB14 "role \`context\`"
new_run
fr_edit 's/ · publish-new · acme-web-87/ · publish-neww · acme-web-87/'
refused T-PB14 "not a valid decision header"
new_run
fr_edit 's/ · publish-new · acme-api-298 · posting single/ · publish-new · Acme_Api · posting single/'
refused T-PB14 "not a valid decision header"
new_run
fr_edit '/^### 4 · /,/^### 5 · / { /^  ```/d; /^  Fixed in the latest commit, thanks\./d; }'
refused T-PB14 "item 4: the reply has no Body text"
new_run
fr_edit 's/ · in_reply_to 123456//'
refused T-PB14 "item 4: a reply needs"
new_run
fr_edit 's/ · comment 123999//'
refused T-PB14 "item 5: a reaction needs"
new_run
rm "$RUN/context.md"
refused T-PB14 "context.md not found"
new_run
fr_edit '/^## PR decisions/,/^## Decisions/ { /^### /d; }'
refused T-PB14 "no entry under ## PR decisions"
new_run
fr_edit 's/^  - Anchor: corrected 58 → 61$/  - Anchor: unresolved (candidates: 12, 40)/'
refused T-PB14 "anchor unresolved"
new_run
rm "$RUN/final-review.md"
build
t_rc "T-PB14 no final-review.md → exit 2" 2
t_run -- "$GHP" build "$RUN/nope"
t_rc "T-PB14 missing run folder → exit 2" 2
t_run -- "$GHP" build
t_rc "T-PB14 missing run → usage exit 2" 2

# ---- T-PB7..PB9 lint ----------------------------------------------------------------------------------
BODY='issue: the total is computed before the discount.'
lint_case() { # lint_case ID TEXT TOKEN [SCOPE]
  new_run
  fr_edit "s/$BODY/$2/"
  build
  t_rc "$1 \"$2\" is refused" 2
  t_contains "$1 names \`$3\`" "$T_ERR" "\`$3\`"
  t_contains "$1 names ${4:-item 3}" "$T_ERR" "${4:-item 3}:"
  t_ok "$1 no payload is written" test ! -e "$P"
  t_eq "$1 ONE error record" "1" "$(records)"
  t_contains "$1 the record is a [you] rewording fix" "$(.review-workflow/bin/review-error.sh open "$RUN/final-review.md")" "[you] reword ${4:-item 3} at the gate: remove \`$3\`"
  t_contains "$1 the record says nothing was posted" "$(cat "$RUN/final-review.md")" "- Posted: nothing"
}
lint_case T-PB7 'same as S1' S1
lint_case T-PB7 'see skills@acme-web-87:S1 for the rule' 'skills@acme-web-87:S1'
lint_case T-PB7 'duplicate of fp-1a2b3c4d' fp-1a2b3c4d
lint_case T-PB7 'see item 3' 'item 3'
lint_case T-PB7 'see AD-4 for why' AD-4
lint_case T-PB7 'also H1, H2 and more' H1
lint_case T-PB7 'the same as #3' '#3'
lint_case T-PB7 'see Items #4' 'Items #4'
lint_case T-PB7 'per D-FU-28 we stop' D-FU-28
lint_case T-PB7 'covered by PUB-7' PUB-7
lint_case T-PB7 'retry (AF-2)' AF-2
# the review summary is linted too
new_run
fr_edit 's/One blocking issue: see the line comment on src\/x.ts\./Same as S1 and item 4./'
build
t_rc "T-PB9 a reviewer id in the summary → 2" 2
t_contains "T-PB9 names the summary" "$T_ERR" "the review summary of acme-web-87"
t_contains "T-PB9 …with both references" "$T_ERR" "\`item 4\`"
t_eq "T-PB9 one record" "1" "$(records)"
# a reply is linted too
new_run
fr_edit 's/Fixed in the latest commit, thanks\./Fixed, see fp-0a1b2c3d./'
build
t_rc "T-PB9 a fingerprint in a reply → 2" 2
t_contains "T-PB9 names item 4" "$T_ERR" "item 4:"

# allowed: qualified references, permalinks, the hidden marker
new_run
fr_edit "s/$BODY/see acme\/web#87 and https:\/\/github.com\/acme\/web\/pull\/87#discussion_r12 for context./"
build
t_rc "T-PB8 acme/web#87 and a permalink pass" 0
t_contains "T-PB8 …unchanged in the comment" "$(pj '.prs[0].comments[0].body')" "see acme/web#87 and https://github.com/acme/web/pull/87#discussion_r12 for context."
t_contains "T-PB8 …with the hidden marker" "$(pj '.prs[0].comments[0].body')" "<!-- rw:$RUNID:item-3:1 -->"
t_eq "T-PB8 no record" "0" "$(records)"
new_run
fr_edit "s/$BODY/see <!-- rw:$RUNID:item-3:1 --> acme\/api#298./"
build
t_rc "T-PB8 a pasted hidden marker is allowed" 0

# ---- T-PB12 precision (finding ids and item numbers of THIS run only) -------------------------------------
new_run
fr_edit "s/$BODY/the S3 bucket policy, see #87, H5 and (A1)./"
build
t_rc "T-PB12 S3, #87, H5 (no such finding) and A1 pass" 0
new_run
fr_edit "s/$BODY/the same cause as #3./"
build
t_rc "T-PB12 #3 is refused when item 3 exists" 2
new_run
fr_edit 's/^### 7 · fp-7a7a7a7a · publish-new · acme-api-298/### 7 · fp-7a7a7a7a · discard · acme-api-298/'
fr_edit "s/$BODY/the same cause as #7./"
build
t_rc "T-PB12 #7 is refused while item 7 exists (any decision)" 2
new_run
fr_edit "s/$BODY/the same cause as #8./"
build
t_rc "T-PB12 #8 passes: no item 8 in this run" 0
new_run
rm -rf "$RUN/reviewers"
fr_edit "s/$BODY/same as H1 and S1./"
build
t_rc "T-PB12 without reports no reviewer id is known: H1 and S1 pass" 0
new_run
build
t_rc "T-PB12 the reports of the run are read" 0
fr_edit "s/$BODY/same as H2./"
build
t_rc "T-PB12 H2 is a finding of this run (second report) → 2" 2

# ---- T-PB13 one record per problem set ----------------------------------------------------------------
new_run
fr_edit "s/$BODY/same as S1./"
build
build
build
t_eq "T-PB13 the same problem set is recorded once while its fixes are open" "1" "$(records)"
t_eq "T-PB13 …and keeps ONE open fix" "1" "$(.review-workflow/bin/review-error.sh open "$RUN/final-review.md" | wc -l | tr -d ' ')"
fr_edit "s/same as S1\./same as S1 and fp-1a2b3c4d./"
build
t_eq "T-PB13 a different problem set gets its own record" "2" "$(records)"
.review-workflow/bin/review-error.sh resolve "$RUN/final-review.md" 1 >/dev/null
.review-workflow/bin/review-error.sh resolve "$RUN/final-review.md" 2 >/dev/null
.review-workflow/bin/review-error.sh resolve "$RUN/final-review.md" 3 >/dev/null
build
t_eq "T-PB13 once the fixes are resolved the same problems are recorded again" "3" "$(records)"
t_contains "T-PB13 the record header names the payload" "$(cat "$RUN/final-review.md")" "### E1 · publish · payload · 2026-12-08T11:05"

t_done

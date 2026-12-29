#!/bin/bash
# tests/test-gh-publish.sh — `gh-publish preview` and `gh-publish post`, the only GitHub writer.
# Part 1: guards (exit 2, nothing posted) T-R4..T-R6, T-R8..T-R10, T-R14, T-R14b, T-R16, malformed payloads,
#         guard 9 (lint), preview and its kept copy T-PB10, `--help`, `rebuild-preview` removed.
# Part 2: posting, retries, duplicate check, results/errors, re-entry T-R7, T-R11..T-R13, T-R15, T-PB11.
# GitHub is the stub gh (tests/stubs, first on PATH); `sleep` is the stub that logs and returns at once; the real
# gh-ro runs inside the copied harness against <ROOT>/.reviews/config.json.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-gh-publish

GHP=".review-workflow/bin/gh-publish"
FIX="$HERE/fixtures/publish"
[ -f "$T_HARNESS/bin/gh-publish" ] || { t_fail "T-PUB-0 bin/gh-publish exists"; t_done; }

A="$(printf 'a%.0s' $(seq 1 40))"
B="$(printf 'b%.0s' $(seq 1 40))"
D="$(printf 'd%.0s' $(seq 1 40))"
RUNID="2026-12-08T1030"

ws="$(t_workspace --copy)"
cd "$ws" || exit 2
mkdir -p .reviews
cp "$FIX/config.json" .reviews/config.json

STUB_SLEEP_LOG="$(t_tmp)/sleep.log"
export STUB_SLEEP_LOG RW_NOW="2026-12-08T11:05"
: >"$STUB_SLEEP_LOG"

# ---- helpers --------------------------------------------------------------------------------------
# stub_anchor EXIT [LINE…]: the sibling review-anchor.sh of this workspace prints LINEs and exits EXIT
stub_anchor() {
  local code="$1" line
  shift
  {
    printf '#!/bin/bash\n'
    for line in "$@"; do printf 'echo %q\n' "$line"; done
    printf 'exit %s\n' "$code"
  } >.review-workflow/bin/review-anchor.sh
  chmod +x .review-workflow/bin/review-anchor.sh
}
stub_anchor 0 "Anchors: 0 valid · 0 corrected · 0 unresolved · 0 outside-diff"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
edit() { jq "$1" "$P" >"$P.tmp" && mv "$P.tmp" "$P"; }
fr_edit() { sed "$1" "$RUN/final-review.md" >"$RUN/final-review.md.tmp" && mv "$RUN/final-review.md.tmp" "$RUN/final-review.md"; }
set_dec() { edit ".prs[$1].decision = \"$3\""; }
new_run() {
  local d
  d="$(t_tmp)"
  RUN="$d/$RUNID"
  mkdir -p "$RUN/.scratch"
  cp "$FIX/final-review.md" "$RUN/final-review.md"
  cp "$FIX/context.md" "$RUN/context.md"
  cp -R "$FIX/reviewers" "$RUN/reviewers"
  P="$RUN/.scratch/payload.json"
  cp "$FIX/payload.json" "$P"
}

defaults_text() {
  cat <<EOF
match: ^api repos/acme/web/pulls/87\$
body: {"state":"${WEB_STATE:-open}","merged":${WEB_MERGED:-false},"draft":${WEB_DRAFT:-false},"head":{"sha":"${WEB_HEAD:-$A}"},"user":{"login":"${WEB_AUTHOR:-laura}"}}

match: ^api repos/acme/api/pulls/298\$
body: {"state":"open","merged":false,"draft":false,"head":{"sha":"$B"},"user":{"login":"john"}}

match: ^api repos/acme/(web|api)/pulls/[0-9]+/(reviews|comments) --paginate\$
body: []

match: ^api repos/acme/web/pulls/comments/123999/reactions --paginate\$
body: []

match: -X POST repos/acme/web/pulls/87/reviews
status: 200
body: {"id":900,"html_url":"https://example.test/r/900"}

match: -X POST repos/acme/api/pulls/298/reviews
status: 200
body: {"id":901,"html_url":"https://example.test/r/901"}

match: -X POST repos/acme/web/pulls/87/comments/123456/replies
status: 201
body: {"id":950,"html_url":"https://example.test/c/950"}

match: -X POST repos/acme/web/pulls/comments/123999/reactions
status: 201
body: {"id":960,"content":"+1"}
EOF
}

# setup_gh [SCENARIO_TEXT]: fresh stub gh; scenario blocks come before the defaults (first match wins)
setup_gh() {
  local s
  s="$(t_tmp)/replay.txt"
  if [ -n "${1:-}" ]; then
    printf '%s\n\n' "$1" >"$s"
  else
    : >"$s"
  fi
  defaults_text >>"$s"
  t_fake_gh_init --accounts acct-work,acct-personal --script "$s"
  : >"$STUB_SLEEP_LOG"
}

npost() { t_gh_calls | grep -c -- ' -X POST '; }
npost_to() { t_gh_calls | grep -c -- "-X POST $1 "; }
ngets() { t_gh_calls | grep -c -- "^[0-9]*|api $1"; }
post_paths() { t_gh_calls | grep -- ' -X POST ' | sed 's/.*-X POST \([^ ]*\) .*/\1/'; }
call_no() { t_gh_calls | grep -- "-X POST $1 " | head -1 | cut -d'|' -f1; }
body_of() { cat "$FAKE_GH_LOG.bodies/$1"; }
records() { grep -c '^### E' "$RUN/final-review.md"; }
open_fixes() { .review-workflow/bin/review-error.sh open "$RUN/final-review.md"; }

do_post() { t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")" "$@"; }

refused_post() { # refused_post ID NEEDLE [post args…]
  local id="$1" needle="$2" before
  shift 2
  before="$(cat "$RUN/final-review.md")"
  t_fake_gh_reset
  do_post "$@"
  t_rc "$id exit 2 (refused by a guard)" 2
  t_contains "$id says why" "$T_ERR" "$needle"
  t_eq "$id nothing was posted" "0" "$(npost)"
  t_eq "$id final-review.md untouched" "$before" "$(cat "$RUN/final-review.md")"
}

# ======================================================================================================
# PART 1 — guards
# ======================================================================================================
new_run
setup_gh
do_post
t_rc "T-PUB-1 baseline: the fixture posts cleanly" 0
t_eq "T-PUB-1 baseline stdout" "posted review acme-web-87 https://example.test/r/900
posted reply acme-web-87 https://example.test/c/950
posted react acme-web-87 https://github.com/acme/web/pull/87#discussion_r123999
posted review acme-api-298 https://example.test/r/901" "$T_OUT"

# T-R4 not confirmed
new_run; setup_gh
fr_edit 's/^- status: confirmed .*/- status: draft/'
refused_post T-R4 "not confirmed"
new_run; setup_gh
fr_edit '/^- status:/d'
refused_post T-R4 "not confirmed"

# T-R5 sha mismatch
new_run; setup_gh
t_fake_gh_reset
t_run -- "$GHP" post "$RUN" --sha "$(printf '0%.0s' $(seq 1 64))"
t_rc "T-R5 wrong --sha → 2" 2
t_contains "T-R5 says the payload changed" "$T_ERR" "--sha does not match"
t_eq "T-R5 nothing posted" "0" "$(npost)"
t_run -- "$GHP" post "$RUN"
t_rc "T-R5 missing --sha → 2" 2
t_run -- "$GHP" post "$RUN" --sha nothex
t_rc "T-R5 --sha that is not a sha256 → 2" 2
# the sha is the hash of the file's bytes: a changed payload is refused with the OLD sha
old="$(sha "$P")"
edit '.prs[1].comments[0].body += " "'
t_fake_gh_reset
t_run -- "$GHP" post "$RUN" --sha "$old"
t_rc "T-R5 payload changed after the preview → 2" 2
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P" | tr a-f A-F)"
t_rc "T-R5 an upper-case sha is accepted" 0

# T-R6 local / closed / context targets
new_run; setup_gh
fr_edit "s/^- target: acme-web-87 · .*/- target: acme-web-87 · branch · head $A · publish never/"
refused_post T-R6 "local target"
new_run; setup_gh
fr_edit '/^- target: acme-web-87/d'
refused_post T-R6 "no '- target: acme-web-87"
new_run; setup_gh
fr_edit "s/^- target: acme-web-87 · .*/- target: acme-web-87 · pr acme\/web#87 · head $A · role context · own no · publish disabled(context)/"
refused_post T-R6 "context only"
new_run; setup_gh
fr_edit "s/^- target: acme-web-87 · .*/- target: acme-web-87 · pr acme\/web#87 · head $A · role context · own no · publish disabled(merged)/"
refused_post T-R6 "needs --allow-closed"
setup_gh
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")" --allow-closed
t_rc "T-R6 merged target + --allow-closed posts" 0
new_run
WEB_STATE=closed setup_gh
refused_post T-R6 "closed"
WEB_STATE=closed setup_gh
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")" --allow-closed
t_rc "T-R6 closed PR + --allow-closed posts" 0
new_run
WEB_STATE=closed WEB_MERGED=true setup_gh
refused_post T-R6 "merged"

# draft
new_run
WEB_DRAFT=true setup_gh
refused_post T-PUB-2 "draft"
WEB_DRAFT=true setup_gh
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")" --allow-draft
t_rc "T-PUB-2 draft + --allow-draft posts" 0

# T-R8 own PR: author == mapped account login
new_run
WEB_AUTHOR=acct-work setup_gh
set_dec 0 acme-web-87 APPROVE
refused_post T-R8 "own PR"
set_dec 0 acme-web-87 REQUEST_CHANGES
refused_post T-R8 "own PR"
set_dec 0 acme-web-87 COMMENT
t_fake_gh_reset
do_post
t_rc "T-R8 own PR + COMMENT is allowed" 0
t_eq "T-R8 …as a COMMENT review" "COMMENT" "$(body_of "$(call_no repos/acme/web/pulls/87/reviews)" | jq -r .event)"

# T-R16 author is ANOTHER logged-in account → not own
new_run
WEB_AUTHOR=acct-personal setup_gh
edit '.prs[0].author = "acct-personal"'
set_dec 0 acme-web-87 APPROVE
do_post
t_rc "T-R16 author = other logged-in account → APPROVE allowed" 0
t_eq "T-R16 …event APPROVE" "APPROVE" "$(body_of "$(call_no repos/acme/web/pulls/87/reviews)" | jq -r .event)"

# T-R9 REQUEST_CHANGES with an empty visible body
new_run; setup_gh
edit ".prs[0].body = \"<!-- rw:$RUNID:acme-web-87:review -->\""
refused_post T-R9 "non-empty visible body"
set_dec 0 acme-web-87 COMMENT
t_fake_gh_reset
do_post
t_rc "T-R9 …but COMMENT with a marker-only body is fine" 0
t_eq "T-R9 …body is the marker only" "<!-- rw:$RUNID:acme-web-87:review -->" "$(body_of "$(call_no repos/acme/web/pulls/87/reviews)" | jq -r .body)"

# T-R10 unresolved / outside-diff anchors
new_run; setup_gh
edit '.prs[0].comments[0].anchor = "unresolved (candidates: 12, 40)"'
refused_post T-R10 "anchor unresolved"
edit '.prs[0].comments[0].anchor = "outside-diff"'
refused_post T-R10 "anchor outside-diff"
edit '.prs[0].comments[0].anchor = "n/a"'
refused_post T-R10 "anchor must be valid, corrected or chosen"
edit '.prs[0].comments[0].anchor = "chosen 40"'
t_fake_gh_reset
do_post
t_rc "T-R10 chosen anchor posts" 0

# T-R14 head moved: refused, the explicit choice is a [you] fix; T-R14b the choice pins the review to the reviewed SHA
new_run
WEB_HEAD="$D" setup_gh
t_fake_gh_reset
do_post
t_rc "T-R14 head moved → exit 2" 2
t_contains "T-R14 says the head moved" "$T_ERR" "head moved since the review (aaaaaaa → ddddddd)"
t_eq "T-R14 nothing was posted" "0" "$(npost)"
t_eq "T-R14 ONE error record" "1" "$(records)"
t_contains "T-R14 the record is a publish error" "$(cat "$RUN/final-review.md")" "### E1 · publish · guards · 2026-12-08T11:05"
t_contains "T-R14 a [you] fix names --allow-moved" "$(open_fixes)" "[you] Post against the reviewed commit"
t_contains "T-R14 …with the flag" "$(open_fixes)" "--allow-moved"
t_contains "T-R14 the record is shown on stderr" "$T_ERR" "### E1 · publish · guards"
do_post
t_eq "T-R14 asking again does not add a second record" "1" "$(records)"
do_post --allow-moved
t_rc "T-R14b --allow-moved posts" 0
t_eq "T-R14b …against the REVIEWED commit" "$A" "$(body_of "$(call_no repos/acme/web/pulls/87/reviews)" | jq -r .commit_id)"
t_eq "T-R14b …and the comments are placed on that commit" "src/x.ts" "$(body_of "$(call_no repos/acme/web/pulls/87/reviews)" | jq -r '.comments[0].path')"
new_run
WEB_HEAD="$D" setup_gh
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")" --allow-draft --allow-closed
t_rc "T-R14 the other --allow flags do not allow a moved head" 2

# mapping guards
new_run; setup_gh
edit '.prs[0].account = "acct-personal"'
refused_post T-PUB-3 "not the account mapped"
new_run; setup_gh
edit '.prs[0].repo = "acme/zzz"'
refused_post T-PUB-3 "no gh account is mapped"

# malformed payloads
new_run; setup_gh
edit '.version = 2'
refused_post T-PUB-4 "version 2"
new_run; setup_gh
edit '.run = "2026-01-01T0000"'
refused_post T-PUB-4 "does not match the run folder"
new_run; setup_gh
edit '.prs[0].body = "no marker here"'
refused_post T-PUB-4 "no hidden marker"
new_run; setup_gh
edit '.prs[0].comments[0].body = "no marker"'
refused_post T-PUB-4 "item-3:1"
new_run; setup_gh
edit '.prs[0].replies[0].body = "no marker"'
refused_post T-PUB-4 "item-4"
new_run; setup_gh
edit '.prs[0].decision = "MERGE"'
refused_post T-PUB-4 "decision must be"
new_run; setup_gh
edit '.prs[0].commit_id = "abc"'
refused_post T-PUB-4 "commit_id"
new_run; setup_gh
edit '.prs[0].reactions[0].content = "tada"'
refused_post T-PUB-4 "GitHub reaction"
new_run; setup_gh
edit '.prs[0].comments += [{"item":3,"path":"src/z.ts","side":"RIGHT","line":5,"start_line":null,"anchor":"valid","body":"x\n\n<!-- rw:2026-12-08T1030:item-3:1 -->"}]'
refused_post T-PUB-4 "item-3:2"
new_run; setup_gh
printf '{not json' >"$P"
t_run -- "$GHP" post "$RUN" --sha "$(sha "$P")"
t_rc "T-PUB-4 not JSON → 2" 2
rm "$P"
t_run -- "$GHP" post "$RUN" --sha "$(printf '0%.0s' $(seq 1 64))"
t_rc "T-PUB-4 no payload (nothing built) → 2" 2
t_run -- "$GHP" post "$RUN/nope" --sha "$(printf '0%.0s' $(seq 1 64))"
t_rc "T-PUB-4 missing run folder → 2" 2
t_run -- "$GHP" frobnicate "$RUN"
t_rc "T-PUB-4 unknown subcommand → 2" 2
t_run -- "$GHP" rebuild-preview "$RUN"
t_rc "T-PUB-4 rebuild-preview is gone → usage error 2" 2
t_contains "T-PUB-4 …named as an unknown subcommand" "$T_ERR" "unknown subcommand 'rebuild-preview'"
t_run -- "$GHP" post "$RUN" --sha "$(printf '0%.0s' $(seq 1 64))" --against y
t_rc "T-PUB-4 --against only valid with preview → 2" 2
t_run -- "$GHP" preview "$RUN" --sha x
t_rc "T-PUB-4 --sha only valid with post → 2" 2
t_run -- "$GHP" preview "$RUN" /some/payload.json
t_rc "T-PUB-4 the payload path argument of the old CLI is refused → 2" 2
t_run -- "$GHP" preview "$RUN" --against
t_rc "T-PUB-4 --against needs a value → 2" 2

# several violations are all listed
new_run; setup_gh
fr_edit 's/^- status: confirmed .*/- status: draft/'
edit '.prs[0].comments[0].anchor = "outside-diff"'
t_fake_gh_reset
do_post
t_contains "T-PUB-5 lists the unconfirmed status" "$T_ERR" "not confirmed"
t_contains "T-PUB-5 lists the anchor too" "$T_ERR" "outside-diff"
t_contains "T-PUB-5 says nothing was posted" "$T_ERR" "nothing was posted"

# the payload is the one built from final-review.md: there is no cross-check of its entries
new_run; setup_gh
edit '.prs[0].comments[0].body = "issue: reworded after the preview.\n\n<!-- rw:2026-12-08T1030:item-3:1 -->"'
do_post
t_rc "T-PB10 a payload entry that differs from final-review.md is not cross-checked" 0

# T-PB9 guard 9: internal references in the payload are refused by post (tampered payload)
new_run; setup_gh
edit '.prs[0].comments[0].body = "same as S1\n\n<!-- rw:2026-12-08T1030:item-3:1 -->"'
refused_post T-PB9 "item 3: internal reference \`S1\` (finding-id)"
edit '.prs[0].comments[0].body = "duplicate of fp-1a2b3c4d\n\n<!-- rw:2026-12-08T1030:item-3:1 -->"'
refused_post T-PB9 "internal reference \`fp-1a2b3c4d\` (fingerprint)"
edit '.prs[0].body = "see item 4\n\n<!-- rw:2026-12-08T1030:acme-web-87:review -->"'
refused_post T-PB9 "the review summary of acme-web-87: internal reference \`item 4\`"
edit '.prs[0].comments[0].body = "the S3 bucket, see #87 and acme/api#298\n\n<!-- rw:2026-12-08T1030:item-3:1 -->"
  | .prs[0].body = "One blocking issue: see the line comment on src/x.ts.\n\n<!-- rw:2026-12-08T1030:acme-web-87:review -->"'
t_fake_gh_reset
do_post
t_rc "T-PB9 look-alikes and qualified references pass guard 9" 0

# ---- preview ---------------------------------------------------------------------------------------
new_run; setup_gh
t_run -- "$GHP" preview "$RUN"
t_rc "T-PUB-6 preview exit 0" 0
t_eq "T-PUB-6 preview ends with the payload sha" "payload-sha256: $(sha "$P")" "$(printf '%s\n' "$T_OUT" | tail -n 1)"
t_contains "T-PUB-6 shows the review decision" "$T_OUT" "REVIEW REQUEST_CHANGES · commit aaaaaaa"
t_contains "T-PUB-6 shows the line comment" "$T_OUT" "LINE COMMENT item 3 · src/x.ts · RIGHT 61 · anchor corrected"
t_contains "T-PUB-6 shows the multi-line comment span" "$T_OUT" "RIGHT 10-12 · anchor valid"
t_contains "T-PUB-6 shows the reply" "$T_OUT" "THREAD REPLY item 4 · in reply to comment 123456"
t_contains "T-PUB-6 shows the reaction" "$T_OUT" "REACTION +1 · on comment 123999 (item 5)"
t_contains "T-PUB-6 shows the body verbatim" "$T_OUT" "issue: the total is computed before the discount."
t_eq "T-PUB-6 preview never calls gh" "" "$(t_gh_calls)"
t_eq "T-PUB-6 preview writes nothing to final-review.md" "$(cat "$FIX/final-review.md")" "$(cat "$RUN/final-review.md")"
t_eq "T-PUB-6 the payload is the one built from final-review.md" "$(jq -S . "$FIX/payload.json")" "$(jq -S . "$P")"
fr_edit 's/^### acme-api-298 · COMMENT/### acme-api-298 · SKIP/'
t_run -- "$GHP" preview "$RUN"
t_contains "T-PUB-6 SKIP is announced" "$T_OUT" "SKIP — nothing will be posted for this PR"

# preview rebuilds: an out-of-date payload.json is replaced
new_run; setup_gh
printf '{"version":1}\n' >"$P"
t_run -- "$GHP" preview "$RUN"
t_rc "T-PB10 preview builds the payload again (a stale payload.json does not matter)" 0
t_eq "T-PB10 …and the payload is the fresh one" "$(jq -S . "$FIX/payload.json")" "$(jq -S . "$P")"

# T-PB10 the kept copy and the sha of an older preview
new_run; setup_gh
t_run -- "$GHP" preview "$RUN"
hash1="$(printf '%s\n' "$T_OUT" | tail -n 1 | sed 's/^payload-sha256: //')"
kept1="$RUN/.scratch/payload.$(printf '%s' "$hash1" | cut -c1-7).json"
t_ok "T-PB10 preview keeps payload.<sha7>.json" test -f "$kept1"
t_eq "T-PB10 …a copy of the previewed payload" "$hash1" "$(sha "$kept1")"
# --against: only what changed
t_run -- "$GHP" preview "$RUN" --against "$kept1"
t_rc "T-PUB-7 --against identical" 0
t_contains "T-PUB-7 identical → no changes" "$T_OUT" "No changes since the previous payload."
t_eq "T-PUB-7 still ends with the sha" "payload-sha256: $hash1" "$(printf '%s\n' "$T_OUT" | tail -n 1)"
fr_edit 's/^    issue: the total is computed before the discount\.$/    issue: reworded./'
fr_edit 's/ · react-👍 · acme-web-87 · comment 123999/ · discard · acme-web-87 · reason: test/'
T_BLOCK='### 9 · fp-9d9d9d9d · reply · acme-web-87 · thread https://example.test/t/9 · in_reply_to 777
- Body:
  ```
  Thanks.
  ```' awk '/^## Amendments/ { print ENVIRON["T_BLOCK"] } { print }' "$RUN/final-review.md" >"$RUN/final-review.md.tmp" && mv "$RUN/final-review.md.tmp" "$RUN/final-review.md"
t_run -- "$GHP" preview "$RUN" --against "$kept1"
t_rc "T-PUB-7 preview of the changed review" 0
t_contains "T-PUB-7 changed comment" "$T_OUT" "[CHANGED] acme-web-87 · LINE COMMENT item 3"
t_contains "T-PUB-7 new reply" "$T_OUT" "[NEW] acme-web-87 · THREAD REPLY item 9"
t_contains "T-PUB-7 removed reaction" "$T_OUT" "[REMOVED] acme-web-87 · REACTION +1"
t_not_contains "T-PUB-7 unchanged PR is not shown" "$T_OUT" "acme-api-298"
t_not_contains "T-PUB-7 unchanged reply is not shown" "$T_OUT" "item 4"
hash2="$(sha "$P")"
t_eq "T-PUB-7 sha is the NEW payload's" "payload-sha256: $hash2" "$(printf '%s\n' "$T_OUT" | tail -n 1)"
t_ok "T-PB10 the second preview keeps its own copy" test -f "$RUN/.scratch/payload.$(printf '%s' "$hash2" | cut -c1-7).json"
t_ok "T-PB10 …and the first copy stays" test -f "$kept1"
t_run -- "$GHP" preview "$RUN" --against "$RUN/missing.json"
t_rc "T-PUB-7 missing --against file → 2" 2
printf '{}' >"$RUN/bad.json"
t_run -- "$GHP" preview "$RUN" --against "$RUN/bad.json"
t_rc "T-PUB-7 malformed --against file → 2" 2
# post with the sha of the OLDER preview is refused; with the current one it posts
t_fake_gh_reset
t_run -- "$GHP" post "$RUN" --sha "$hash1"
t_rc "T-PB10 post with the sha of an older preview → 2" 2
t_contains "T-PB10 …says the payload changed" "$T_ERR" "--sha does not match"
t_eq "T-PB10 …and posts nothing" "0" "$(npost)"
setup_gh 'match: -X POST repos/acme/web/pulls/87/comments/777/replies
status: 201
body: {"id":951,"html_url":"https://example.test/c/951"}'
t_run -- "$GHP" post "$RUN" --sha "$hash2"
t_rc "T-PB10 post with the sha of the current preview → 0" 0

# preview applies the static guards (no network) and the build refusals
new_run; setup_gh
fr_edit 's/^- status: confirmed .*/- status: draft/'
t_run -- "$GHP" preview "$RUN"
t_rc "T-PUB-8 preview refuses an unconfirmed review" 2
new_run; setup_gh
fr_edit 's/^  - Anchor: corrected 58 → 61$/  - Anchor: unresolved (candidates: 12, 40)/'
t_run -- "$GHP" preview "$RUN"
t_rc "T-PUB-8 preview refuses an unresolved anchor" 2
t_eq "T-PUB-8 …stdout stays empty" "" "$T_OUT"
new_run; setup_gh
fr_edit "s/^- target: acme-web-87 · .*/- target: acme-web-87 · pr acme\/web#87 · head $A · role review · own no · publish never/"
t_run -- "$GHP" preview "$RUN"
t_rc "T-PUB-8 preview refuses a target that is never published (guard 3)" 2
new_run; setup_gh
printf '{"version":1,"repos":{}}\n' >.reviews/config.json
t_run -- "$GHP" preview "$RUN"
t_rc "T-PUB-8 preview refuses a repo without a mapped account" 2
t_contains "T-PUB-8 …naming the repo" "$T_ERR" "no gh account is mapped to acme/web"
cp "$FIX/config.json" .reviews/config.json
# guard 9 in preview: the build refuses a lint hit, and so does the preview
new_run; setup_gh
fr_edit 's/issue: the total is computed before the discount\./same as S1./'
t_run -- "$GHP" preview "$RUN"
t_rc "T-PB9 preview refuses an internal reference" 2
t_contains "T-PB9 …naming it" "$T_ERR" "internal reference \`S1\`"
t_eq "T-PB9 …printing no preview" "" "$T_OUT"

# --help and usage
t_run -- "$GHP" --help
t_rc "T-HELP --help exits 0" 0
t_contains "T-HELP prints the header block" "$T_OUT" "gh-publish build   <run>"
t_contains "T-HELP …with the exit codes" "$T_OUT" "Exit: 0 done"
t_run -- "$GHP" post --help
t_rc "T-HELP post --help exits 0" 0
t_run -- "$GHP"
t_rc "T-HELP no argument → usage on stderr, exit 2" 2
t_contains "T-HELP …the usage is on stderr" "$T_ERR" "gh-publish build   <run>"

# ======================================================================================================
# PART 2 — posting
# ======================================================================================================
echo
echo "# part 2: posting"

# ---- happy path: order, bodies, results, exit 0 ------------------------------------------------------
new_run; setup_gh
do_post
t_rc "T-PUB-9 full post exits 0" 0
t_eq "T-R15 order: review → reply → reaction, then the next PR" "repos/acme/web/pulls/87/reviews
repos/acme/web/pulls/87/comments/123456/replies
repos/acme/web/pulls/comments/123999/reactions
repos/acme/api/pulls/298/reviews" "$(post_paths)"
n1="$(call_no repos/acme/web/pulls/87/reviews)"
b="$(body_of "$n1")"
t_eq "T-PUB-9 review event" "REQUEST_CHANGES" "$(printf '%s' "$b" | jq -r .event)"
t_eq "T-PUB-9 review commit_id is the reviewed sha" "$A" "$(printf '%s' "$b" | jq -r .commit_id)"
t_eq "T-PUB-9 review has the atomic comments[]" "1" "$(printf '%s' "$b" | jq '.comments | length')"
t_eq "T-PUB-9 comment line/side/path" "61 RIGHT src/x.ts" "$(printf '%s' "$b" | jq -r '.comments[0] | "\(.line) \(.side) \(.path)"')"
t_eq "T-PUB-9 single-line comment has no start_line" "false" "$(printf '%s' "$b" | jq '.comments[0] | has("start_line")')"
t_contains "T-PUB-9 review body carries the marker" "$(printf '%s' "$b" | jq -r .body)" "<!-- rw:$RUNID:acme-web-87:review -->"
n2="$(call_no repos/acme/api/pulls/298/reviews)"
b2="$(body_of "$n2")"
t_eq "T-PUB-9 multi-line comment start_line/start_side" "10 12 RIGHT" "$(printf '%s' "$b2" | jq -r '.comments[0] | "\(.start_line) \(.line) \(.start_side)"')"
t_eq "T-PUB-9 api review event" "COMMENT" "$(printf '%s' "$b2" | jq -r .event)"
nr="$(call_no repos/acme/web/pulls/87/comments/123456/replies)"
t_eq "T-PUB-9 reply body" "Fixed in the latest commit, thanks.

<!-- rw:$RUNID:item-4 -->" "$(body_of "$nr" | jq -r .body)"
nx="$(call_no repos/acme/web/pulls/comments/123999/reactions)"
t_eq "T-PUB-9 reaction body" '{"content":"+1"}' "$(body_of "$nx" | jq -c .)"
t_contains "T-PUB-9 posts use the mapped account token, per command" "$(t_gh_calls | grep -- '-X POST' | head -1)" "tok=tok-acct-work"
fr="$(cat "$RUN/final-review.md")"
t_contains "T-PUB-9 result: review line" "$fr" "- 2026-12-08T11:05 · acme-web-87 · review https://example.test/r/900 · REQUEST_CHANGES · 1 comments · commit aaaaaaa"
t_contains "T-PUB-9 result: reply line" "$fr" "- 2026-12-08T11:05 · acme-web-87 · reply item 4 https://example.test/c/950"
t_contains "T-PUB-9 result: react line" "$fr" "- 2026-12-08T11:05 · acme-web-87 · react item 5 https://github.com/acme/web/pull/87#discussion_r123999"
t_contains "T-PUB-9 result: api review line" "$fr" "· acme-api-298 · review https://example.test/r/901 · COMMENT · 1 comments · commit bbbbbbb"
pr_line="$(grep -n '^## Publish results' "$RUN/final-review.md" | cut -d: -f1)"
er_line="$(grep -n '^## Errors' "$RUN/final-review.md" | cut -d: -f1)"
t_ok "T-PUB-9 results stay in their section, before ## Errors" test "$pr_line" -lt "$er_line"
t_eq "T-PUB-9 one results heading" "1" "$(grep -c '^## Publish results' "$RUN/final-review.md")"
t_eq "T-PUB-9 no error record" "0" "$(records)"

# results section created when the template lacks it
new_run; setup_gh
fr_edit '/^## Publish results/d'
do_post
t_rc "T-PUB-10 missing results section" 0
t_ok "T-PUB-10 section created before ## Errors" test "$(grep -n '^## Publish results' "$RUN/final-review.md" | cut -d: -f1)" -lt "$(grep -n '^## Errors' "$RUN/final-review.md" | cut -d: -f1)"
t_eq "T-PUB-10 …with its four result lines" "4" "$(grep -c '^- 2026-12-08T11:05 · ' "$RUN/final-review.md")"
new_run; setup_gh
fr_edit '/^## Publish results/d; /^## Errors/d'
do_post
t_eq "T-PUB-10 section created at the end when there is no ## Errors" "## Publish results" "$(grep '^## Publish' "$RUN/final-review.md")"

# SKIP posts nothing for that PR
new_run; setup_gh
set_dec 1 acme-api-298 SKIP
do_post
t_rc "T-PUB-11 SKIP exits 0" 0
t_contains "T-PUB-11 SKIP result line on stdout" "$T_OUT" "skipped review acme-api-298 SKIP"
t_eq "T-PUB-11 nothing posted for the SKIP PR" "0" "$(npost_to repos/acme/api/pulls/298/reviews)"
t_contains "T-PUB-11 recorded in the results" "$(cat "$RUN/final-review.md")" "· acme-api-298 · skipped (decision SKIP)"
setup_gh
do_post
t_eq "T-PUB-11 SKIP line is not duplicated on re-entry" "1" "$(grep -c 'acme-api-298 · skipped (decision SKIP)' "$RUN/final-review.md")"

# ---- T-R11: 422 → no retry, error record, nothing posted for that PR ------------------------------------
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 422
body: {"message":"Unprocessable Entity","errors":["Pull request review thread line must be part of the diff"]}'
do_post
t_rc "T-R11 422 → exit 5" 5
t_eq "T-R11 no retry: one POST to the review" "1" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_eq "T-R11 no duplicate-check lookups for a 422" "0" "$(ngets repos/acme/web/pulls/87/reviews)"
t_eq "T-R11 replies/reactions of the failed PR are not posted" "00" "$(npost_to 'repos/acme/web/pulls/87/comments/123456/replies')$(npost_to repos/acme/web/pulls/comments/123999/reactions)"
t_eq "T-R11 the other PR is still posted" "1" "$(npost_to repos/acme/api/pulls/298/reviews)"
fr="$(cat "$RUN/final-review.md")"
t_contains "T-R11 error record heading" "$fr" "### E1 · publish · acme-web-87 · 2026-12-08T11:05"
t_contains "T-R11 What: nothing posted for that PR" "$fr" "- What: GitHub rejected the review — nothing was posted for acme-web-87"
t_contains "T-R11 Why keeps the raw status and message" "$fr" "  - Raw: 422 Unprocessable Entity: Pull request review thread line must be part of the diff"
t_contains "T-R11 Posted: nothing for the failed PR, the other PR's review" "$fr" "- Posted: acme-web-87 nothing · acme-api-298 review https://example.test/r/901"
t_contains "T-R11 a [you] fix is offered" "$fr" "[you] Re-anchor or edit the comment GitHub could not place"
t_contains "T-R11 result: FAILED review" "$fr" "· acme-web-87 · FAILED review · see E1"
t_contains "T-R11 result: replies not attempted" "$fr" "· acme-web-87 · FAILED reply item 4 · not attempted · see E1"
t_contains "T-R11 result: reactions not attempted" "$fr" "· acme-web-87 · FAILED react item 5 · not attempted · see E1"
t_contains "T-R11 stdout: failed review" "$T_OUT" "failed review acme-web-87 E1"
t_contains "T-R11 stdout: the other PR posted" "$T_OUT" "posted review acme-api-298 https://example.test/r/901"
t_contains "T-R11 error record is shown on stderr" "$T_ERR" "### E1 · publish · acme-web-87"
t_eq "T-R11 the fix list is readable by review-error.sh (a passing anchor check adds nothing)" "1 [you] Re-anchor or edit the comment GitHub could not place (the line/path must be part of the diff at the reviewed commit): fix it at the gate, run review-anchor.sh check, then confirm again" "$(open_fixes)"

# ---- T-PB11: a 422 about a line makes post run the anchor check and add its fixes -----------------------
stub_anchor 1 "mismatch: item 3 · acme-web-87 · src/x.ts:61 — recorded 'corrected 58 → 61', resolver: corrected 63" \
  "pending: item 7 · acme-api-298 · src/y.ts:12 — anchor unresolved (candidates: 12, 40)" \
  "Anchors: 0 valid · 1 corrected · 1 unresolved · 0 outside-diff"
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 422
body: {"message":"Unprocessable Entity","errors":["Pull request review thread line must be part of the diff"]}'
do_post
t_rc "T-PB11 422 → exit 5" 5
t_eq "T-PB11 ONE record carries every fix" "1" "$(records)"
t_contains "T-PB11 the generic [you] fix stays" "$(open_fixes)" "[you] Re-anchor or edit the comment GitHub could not place"
t_contains "T-PB11 AF-1 [auto] fix from the corrected line" "$(open_fixes)" "[auto] AF-1: item 3: line 61 → 63 (unique quote match)"
t_contains "T-PB11 [you] fix for the unresolved location" "$(open_fixes)" "[you] item 7: anchor unresolved (candidates: 12, 40)"
# a 422 that is not about a line gets no anchor fixes
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 422
body: {"message":"Validation Failed","errors":["body is too long"]}'
do_post
t_eq "T-PB11 a 422 about something else: the generic fix only" "1 [you] Read the GitHub message above, fix the offending item at the gate (or don't post this PR), then confirm again" "$(open_fixes)"
stub_anchor 0 "Anchors: 0 valid · 0 corrected · 0 unresolved · 0 outside-diff"

# ---- T-R12: transient errors, retries, duplicate check -----------------------------------------------------
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 503
times: 2'
do_post
t_rc "T-R12 5xx x2 then 200 → exit 0" 0
t_eq "T-R12 three attempts on the review" "3" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_eq "T-R12 backoff from defaults (2 then 8)" "2
8" "$(cat "$STUB_SLEEP_LOG")"
t_eq "T-R12 the marker was looked up before each retry" "2" "$(ngets repos/acme/web/pulls/87/reviews)"
t_contains "T-R12 posted in the end" "$T_OUT" "posted review acme-web-87 https://example.test/r/900"
t_eq "T-R12 no error record" "0" "$(records)"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
mode: post-then-timeout
times: 1

match: ^api repos/acme/web/pulls/87/reviews --paginate$
body: @created'
do_post
t_rc "T-R12 post-then-timeout → exit 0" 0
t_eq "T-R12 marker found: the review was NOT posted twice" "1" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_contains "T-R12 recorded with the url of the existing review" "$T_OUT" "posted review acme-web-87 https://github.com/fake/created/"
t_eq "T-R12 one result line for the review" "1" "$(grep -c ' · acme-web-87 · review ' "$RUN/final-review.md")"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 503
body: {"message":"Service Unavailable"}'
do_post
t_rc "T-R12 5xx forever → exit 5" 5
t_eq "T-R12 stops at publish_max_attempts (3)" "3" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_contains "T-R12 error says how many attempts" "$(cat "$RUN/final-review.md")" "after 3 attempts"
t_contains "T-R12 raw status kept" "$(cat "$RUN/final-review.md")" "  - Raw: 503 Service Unavailable"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
mode: post-then-timeout

match: ^api repos/acme/web/pulls/87/reviews --paginate$
body: []
times: 2

match: ^api repos/acme/web/pulls/87/reviews --paginate$
body: @created'
do_post
t_rc "T-R12 timeouts, marker only visible after the last attempt → found by the final check → exit 0" 0
t_eq "T-R12 …three attempts at most" "3" "$(npost_to repos/acme/web/pulls/87/reviews)"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 403
body: {"message":"Resource not accessible by integration"}'
do_post
t_rc "T-R12 plain 403 → not transient → exit 5" 5
t_eq "T-R12 plain 403 is not retried" "1" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_contains "T-R12 plain 403 fix names the account" "$(cat "$RUN/final-review.md")" "Check the permissions of gh account acct-work on acme/web"

# ---- T-R13: rate limits ------------------------------------------------------------------------------------
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 429
headers: retry-after: 7
body: {"message":"You have exceeded a secondary rate limit"}
times: 1'
do_post
t_rc "T-R13 429 with retry-after → exit 0" 0
t_eq "T-R13 retry-after is honored" "7" "$(cat "$STUB_SLEEP_LOG")"
t_eq "T-R13 two attempts" "2" "$(npost_to repos/acme/web/pulls/87/reviews)"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 403
headers: retry-after: 3
body: {"message":"You have exceeded a secondary rate limit"}
times: 1'
do_post
t_rc "T-R13 403 rate limit → treated as transient" 0
t_eq "T-R13 403 retry-after honored" "3" "$(cat "$STUB_SLEEP_LOG")"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 403
headers: x-ratelimit-remaining: 0
body: {"message":"API rate limit exceeded"}
times: 1'
do_post
t_rc "T-R13 403 with x-ratelimit-remaining 0 → transient" 0

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 403
body: {"message":"You have triggered an abuse detection mechanism: rate limit"}
times: 1'
do_post
t_rc "T-R13 403 whose message says rate limit → transient" 0

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 429
headers: retry-after: 600
body: {"message":"API rate limit exceeded"}'
do_post
t_rc "T-R13 wait over publish_max_wait_seconds → exit 5" 5
t_eq "T-R13 no sleeping, no retry" "1" "$(npost_to repos/acme/web/pulls/87/reviews)"
t_eq "T-R13 sleep never called" "" "$(cat "$STUB_SLEEP_LOG")"
t_eq "T-R13 the rest of the run is not attempted" "0" "$(npost_to repos/acme/api/pulls/298/reviews)"
fr="$(cat "$RUN/final-review.md")"
t_contains "T-R13 [auto] AF-2 fix" "$fr" "[auto] AF-2: wait 600 s"
t_contains "T-R13 What explains the stop" "$fr" "the wait (600 s) is longer than the allowed 120 s"
t_contains "T-R13 raw 429 kept" "$fr" "  - Raw: 429 API rate limit exceeded"
t_contains "T-R13 the other PR is listed as not attempted" "$fr" "· acme-api-298 · FAILED review · not attempted · see E1"
t_eq "T-R13 one error record only" "1" "$(records)"
t_contains "T-R13 the [auto] fix is machine-addressable" "$(open_fixes)" "[auto] AF-2: wait 600 s"
# …and the re-run after the wait resumes: nothing was posted, so everything is posted now
setup_gh
do_post
t_rc "T-R13 re-run after the wait posts everything" 0
t_eq "T-R13 re-run posts review+reply+react+api review" "4" "$(npost)"

# ---- T-R15: review → reply → reaction, reaction post-then-timeout, partial failures --------------------------
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/comments/123999/reactions
mode: post-then-timeout
times: 1

match: ^api repos/acme/web/pulls/comments/123999/reactions --paginate$
body: @created'
do_post
t_rc "T-R15 reaction post-then-timeout → exit 0" 0
t_eq "T-R15 the reaction is found by account+content, not posted twice" "1" "$(npost_to repos/acme/web/pulls/comments/123999/reactions)"
t_contains "T-R15 recorded as posted" "$T_OUT" "posted react acme-web-87 https://github.com/acme/web/pull/87#discussion_r123999"

new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/comments/123456/replies
status: 422
body: {"message":"Validation Failed","errors":["in_reply_to does not exist"]}'
do_post
t_rc "T-R15 reply failing after the review posted → exit 5" 5
fr="$(cat "$RUN/final-review.md")"
t_contains "T-R15 the review stays posted (no rollback)" "$fr" "· acme-web-87 · review https://example.test/r/900 · REQUEST_CHANGES"
t_contains "T-R15 the reply is recorded as failed" "$fr" "· acme-web-87 · FAILED reply item 4 · see E1"
t_contains "T-R15 What says the review is not rolled back" "$fr" "- What: GitHub rejected the reply item 4 on acme-web-87 — the review itself is not rolled back"
t_contains "T-R15 Posted: shows the review and what was NOT posted" "$fr" "- Posted: acme-web-87 review https://example.test/r/900 + 1 reaction · acme-api-298 review https://example.test/r/901 — NOT posted: acme-web-87 reply item 4"
t_contains "T-R15 the reaction is still posted after a failed reply" "$fr" "· acme-web-87 · react item 5 "
t_contains "T-R15 stdout" "$T_OUT" "failed reply acme-web-87 E1"
# idempotent re-entry: only the missing element is posted
setup_gh
do_post
t_rc "T-R15 re-entry completes the run" 0
t_eq "T-R15 re-entry posts ONLY the reply" "repos/acme/web/pulls/87/comments/123456/replies" "$(post_paths)"
t_contains "T-R15 re-entry reports what it skipped" "$T_OUT" "skipped review acme-web-87 already-posted"
t_contains "T-R15 re-entry reports the reaction as skipped" "$T_OUT" "skipped react acme-web-87 already-posted"
t_eq "T-R15 one review line per PR" "1" "$(grep -c ' · acme-web-87 · review ' "$RUN/final-review.md")"
t_eq "T-R15 the reply now has a posted line" "1" "$(grep -c '· acme-web-87 · reply item 4 https' "$RUN/final-review.md")"
setup_gh
do_post
t_rc "T-R15 a third run is a no-op" 0
t_eq "T-R15 …posting nothing" "0" "$(npost)"

# ---- T-R7: the token never shows up ---------------------------------------------------------------------------
new_run
setup_gh 'match: -X POST repos/acme/web/pulls/87/reviews
status: 422
body: {"message":"Unprocessable Entity"}'
do_post
out1="$T_OUT$T_ERR"
setup_gh
do_post
out2="$T_OUT$T_ERR"
t_run -- "$GHP" preview "$RUN"
out3="$T_OUT$T_ERR"
t_not_contains "T-R7 token absent from stdout/stderr (failure run)" "$out1" "tok-"
t_not_contains "T-R7 token absent from stdout/stderr (re-entry run)" "$out2" "tok-"
t_not_contains "T-R7 token absent from the preview" "$out3" "tok-"
t_eq "T-R7 token absent from every run file" "" "$(grep -rl 'tok-' "$RUN" 2>/dev/null)"
t_ok "T-R7 the per-command token was actually used by gh" grep -q 'tok=tok-acct-work' "$FAKE_GH_LOG"

t_done

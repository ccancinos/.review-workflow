#!/bin/bash
# tests/test-permissions.sh — OpenCode permission maps of every shipped agent.
#
# The matcher mirrors opencode's `util/wildcard.ts` + `permission/index.ts` for single command nodes:
#   * `*` matches any text (spaces included); the whole command must match;
#   * a trailing ` *` also matches the bare command (`ls *` matches `ls`);
#   * the LAST matching rule wins; no match → `ask`.
# Compound commands (`a; b`, `a && b`, `$(…)`) are checked by opencode node by node; the strings inside
# `bash -c "…"` are NOT parsed, so those are evaluated here as one single node.
#
# Covers T-B0..T-B9, T-G1a, T-G3a, plus D1 (`pr-team-review ghread` must be allowed for the reviewer
# while a subcommand named `gh` is blocked by `"* gh *": deny`) and D5 (Jira CLI fallback).
# T-B9: the allow list of every agent equals the exact table in `EXPECTED_ALLOWS` below.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-permissions

OC="$T_HARNESS/opencode/agents"
CL="$T_HARNESS/claude/agents"
PTR=".review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review"
AGENTS="review-orchestrator review-reviewer review-consolidate review-publish"

# ---- matcher (tests/fixtures/permissions/perm-lib.sh, shared with tests/check-wiring.sh) -------
# shellcheck source=fixtures/permissions/perm-lib.sh
. "$HERE/fixtures/permissions/perm-lib.sh"

RULES_DIR="$(t_tmp)"
for a in $AGENTS; do
  if [ ! -f "$OC/$a.md" ]; then t_fail "T-B-setup opencode agent $a exists"; continue; fi
  rules_of "$OC/$a.md" >"$RULES_DIR/$a.rules"
  n="$(wc -l <"$RULES_DIR/$a.rules" | tr -d ' ')"
  if [ "$n" -gt 0 ]; then t_pass "T-B-setup $a: bash map parsed ($n rules)"; else t_fail "T-B-setup $a: bash map parsed" "no rules"; fi
done

# self-test of the matcher itself
t_eq "T-B-matcher trailing ' *' matches the bare command" "match" "$(wild_match 'ls *' 'ls' && echo match || echo no)"
t_eq "T-B-matcher '*' spans spaces" "match" "$(wild_match '* gh *' 'echo a gh b' && echo match || echo no)"
t_eq "T-B-matcher whole command must match (anchored)" "no" "$(wild_match 'gh *' 'echo gh x' && echo match || echo no)"
t_eq "T-B-matcher no rule → ask" "ask" "$(printf '' >"$RULES_DIR/none.rules"; decide none 'ls')"

# ---- T-B0: no allow pattern starts with `*`; no git allows --------------------------------------
for a in $AGENTS; do
  bad="$(awk -F'\t' '$2 == "allow" && $1 ~ /^[*]/ { print $1 }' "$RULES_DIR/$a.rules")"
  t_eq "T-B0 $a: no allow pattern starts with '*'" "" "$bad"
  bad="$(awk -F'\t' '$2 == "allow" && ($1 ~ /^git( |$)/ || $1 ~ /git -C/ || $1 ~ /^(bash|sh|env|eval|node|python)/) { print $1 }' "$RULES_DIR/$a.rules")"
  t_eq "T-B0 $a: no bare git / git -C / bash / sh / env / eval / node / python allow" "" "$bad"
  bad="$(awk -F'\t' '$2 == "allow" && $1 !~ /^(\.review-workflow\/|ls |jq |wc |jira me$|jira issue view )/ { print $1 }' "$RULES_DIR/$a.rules")"
  t_eq "T-B0 $a: every allow is an exact harness path or an RO tool" "" "$bad"
  first="$(awk -F'\t' 'NR == 1 { print $1 "=" $2 }' "$RULES_DIR/$a.rules")"
  t_eq "T-B0 $a: the map starts with the default deny" '*=deny' "$first"
done

# trailing denies must come after every allow (last match wins)
for a in $AGENTS; do
  last_allow="$(awk -F'\t' '$2 == "allow" { n = NR } END { print n + 0 }' "$RULES_DIR/$a.rules")"
  first_trail="$(awk -F'\t' '$2 == "deny" && NR > 1 && ($1 == "gh *" || $1 == "* gh *") { print NR; exit }' "$RULES_DIR/$a.rules")"
  if [ -n "$first_trail" ] && [ "$first_trail" -gt "$last_allow" ]; then
    t_pass "T-B0 $a: trailing denies come after the last allow"
  else
    t_fail "T-B0 $a: trailing denies come after the last allow" "last allow at $last_allow, first trailing deny at ${first_trail:-none}"
  fi
  for d in 'gh *' '* gh *' '*GH_TOKEN*' '*gh auth*'; do
    if awk -F'\t' -v p="$d" '$1 == p && $2 == "deny" { f = 1 } END { exit !f }' "$RULES_DIR/$a.rules"; then
      t_pass "T-B0 $a: has deny '$d'"
    else
      t_fail "T-B0 $a: has deny '$d'"
    fi
  done
done

# `"*gh-publish*": deny` on every agent except review-publish (VER.4)
for a in review-orchestrator review-reviewer review-consolidate; do
  if awk -F'\t' '$1 == "*gh-publish*" && $2 == "deny" { f = 1 } END { exit !f }' "$RULES_DIR/$a.rules"; then
    t_pass "T-B7 $a: has the '*gh-publish*' deny"
  else
    t_fail "T-B7 $a: has the '*gh-publish*' deny"
  fi
done
if awk -F'\t' '$1 ~ /gh-publish/ && $2 == "deny" { f = 1 } END { exit f }' "$RULES_DIR/review-publish.rules"; then
  t_pass "T-B7 review-publish: no gh-publish deny"
else
  t_fail "T-B7 review-publish: no gh-publish deny"
fi

# ---- T-B1..T-B6: bypass attempts evaluate to deny/ask for the reviewer map -----------------------
not_allowed() { # not_allowed DESC AGENT COMMAND
  local d; d="$(decide "$2" "$3")"
  case "$d" in
    deny | ask) t_pass "$1 → $d" ;;
    *) t_fail "$1" "evaluated to $d for: $3" ;;
  esac
}
for a in review-reviewer review-orchestrator review-consolidate review-publish; do
  not_allowed "T-B1 $a: bash -c with a trailing gh mutation" "$a" 'bash -c ".review-workflow/bin/gh-ro a; gh api -X POST y"'
  not_allowed "T-B2 $a: node -e execSync" "$a" "node -e \"require('child_process').execSync('gh pr comment 1')\" .review-workflow/bin/gh-ro a"
  not_allowed "T-B3 $a: python3 -c" "$a" "python3 -c 'import os; os.system(\"gh pr comment 1\")' .review-workflow/bin/gh-ro a"
  not_allowed "T-B4 $a: env GH_TOKEN=x gh" "$a" 'env GH_TOKEN=x gh pr comment 1'
  not_allowed "T-B5 $a: sh -c 'gh auth token'" "$a" "sh -c 'gh auth token'"
  not_allowed "T-B6 $a: absolute path to gh-ro" "$a" "/abs/path/.review-workflow/bin/gh-ro acme/api pr view 1"
  not_allowed "T-B6 $a: ./ path to gh-ro" "$a" "./.review-workflow/bin/gh-ro acme/api pr view 1"
  not_allowed "T-B-extra $a: bare gh" "$a" 'gh pr comment 1 --body x'
  not_allowed "T-B-extra $a: GH_TOKEN in a command" "$a" 'GH_TOKEN=x .review-workflow/bin/gh-ro acme/api pr view 1'
  not_allowed "T-B-extra $a: gh auth token" "$a" 'gh auth token'
  not_allowed "T-G1a $a: git -C ../x push" "$a" 'git -C ../x push'
  not_allowed "T-G3a $a: git -C . -c core.pager=… log" "$a" "git -C . -c core.pager='sh -c \"gh pr comment 1\"' log"
  not_allowed "T-G-extra $a: bare git status" "$a" 'git status'
  not_allowed "T-G-extra $a: git push" "$a" 'git push origin main'
  not_allowed "T-B-extra $a: curl" "$a" 'curl -X POST https://api.github.com/repos/acme/api/issues'
  not_allowed "T-B-extra $a: eval" "$a" 'eval "gh pr merge 1"'
done
for a in review-reviewer review-orchestrator review-consolidate; do
  not_allowed "T-B7 $a: gh-publish post" "$a" '.review-workflow/bin/gh-publish post .reviews/reviews/PROJ-142/r --sha z'
  not_allowed "T-B7 $a: gh-publish preview" "$a" '.review-workflow/bin/gh-publish preview .reviews/reviews/PROJ-142/r'
  not_allowed "T-B7 $a: gh-publish build" "$a" '.review-workflow/bin/gh-publish build .reviews/reviews/PROJ-142/r'
done
for sub in build preview post; do
  t_eq "T-B7 review-publish: gh-publish $sub is the one place it is allowed" "allow" \
    "$(decide review-publish ".review-workflow/bin/gh-publish $sub .reviews/reviews/PROJ-142/r")"
done

# ---- T-B8: the legitimate calls are allowed ------------------------------------------------------
for a in $AGENTS; do
  t_eq "T-B8 $a: gh-ro acme/api pr view 1" "allow" "$(decide "$a" '.review-workflow/bin/gh-ro acme/api pr view 1')"
  t_eq "T-B8 $a: git-ro <dir> log" "allow" "$(decide "$a" '.review-workflow/bin/git-ro acme/api log -1')"
  t_eq "T-B8 $a: ls" "allow" "$(decide "$a" 'ls .reviews')"
  t_eq "T-B8 $a: jq" "allow" "$(decide "$a" "jq -r .a file.json")"
done
t_eq "T-B8 gh-ro API read with a query" "allow" "$(decide review-reviewer '.review-workflow/bin/gh-ro acme/api api repos/acme/api/pulls/298/comments')"

# per-agent extras
t_eq "T-B8 orchestrator: review-paths.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-paths.sh init-run PROJ-142')"
t_eq "T-B8 orchestrator: review-paths.sh clean-scratch (D3)" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-paths.sh clean-scratch .reviews/reviews/PROJ-142/2026-12-08T1030')"
t_eq "T-B8 orchestrator: review-diff.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-diff.sh pr acme/api a b out')"
t_eq "T-B8 orchestrator: review-anchor.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-anchor.sh check run f')"
t_eq "T-B8 orchestrator: review-accounting.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-accounting.sh check run')"
t_eq "T-B8 orchestrator: review-error.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/review-error.sh open f')"
t_eq "T-B8 orchestrator: reviewer-registry.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/reviewer-registry.sh')"
t_eq "T-B8 orchestrator: skill-registry.sh" "allow" "$(decide review-orchestrator '.review-workflow/bin/skill-registry.sh')"
t_eq "T-B8 orchestrator: pr-team-review status" "allow" "$(decide review-orchestrator "$PTR status --json")"
t_eq "T-B8 orchestrator: pr-team-review sync" "allow" "$(decide review-orchestrator "$PTR sync --repo acme/api")"
not_allowed "T-B8 orchestrator: pr-team-review schedule install is not allowed" review-orchestrator "$PTR schedule install"
not_allowed "T-B8 orchestrator: pr-team-review init is not allowed" review-orchestrator "$PTR init"
t_eq "T-B8 reviewer: review-accounting.sh fp" "allow" "$(decide review-reviewer '.review-workflow/bin/review-accounting.sh fp "a|b"')"
not_allowed "T-B8 reviewer: review-accounting.sh check is not allowed" review-reviewer '.review-workflow/bin/review-accounting.sh check run'
not_allowed "T-B8 reviewer: review-accounting.sh inventory is not allowed" review-reviewer '.review-workflow/bin/review-accounting.sh inventory run'
not_allowed "T-B8 reviewer: review-paths.sh is not allowed" review-reviewer '.review-workflow/bin/review-paths.sh init-run x'
not_allowed "T-B8 reviewer: review-error.sh is not allowed" review-reviewer '.review-workflow/bin/review-error.sh append f'
t_eq "T-B8 consolidate: review-accounting.sh" "allow" "$(decide review-consolidate '.review-workflow/bin/review-accounting.sh check run')"
t_eq "T-B8 consolidate: review-anchor.sh" "allow" "$(decide review-consolidate '.review-workflow/bin/review-anchor.sh resolve --patch p')"
t_eq "T-B8 consolidate: review-accounting.sh fp" "allow" "$(decide review-consolidate '.review-workflow/bin/review-accounting.sh fp k')"
not_allowed "T-B8 consolidate: no review-fp.sh any more" review-consolidate '.review-workflow/bin/review-fp.sh k'
not_allowed "T-B8 reviewer: no review-fp.sh any more" review-reviewer '.review-workflow/bin/review-fp.sh k'
not_allowed "T-B8 publish: review-anchor.sh is not allowed (gh-publish runs it itself)" review-publish '.review-workflow/bin/review-anchor.sh check run f'
not_allowed "T-B8 publish: review-error.sh is not allowed (gh-publish records errors itself)" review-publish '.review-workflow/bin/review-error.sh append f'
not_allowed "T-B8 consolidate: review-error.sh is not allowed" review-consolidate '.review-workflow/bin/review-error.sh append f'

# ---- T-B9: the allow list of every agent is exactly the documented one (docs/reference/permissions.md) ----
PTRP="$PTR"
EXPECTED_ALLOWS="$(t_tmp)/expected.tsv"
{
  printf 'review-orchestrator\t%s\n' \
    ".review-workflow/bin/review-paths.sh *" ".review-workflow/bin/review-diff.sh *" \
    ".review-workflow/bin/review-anchor.sh *" ".review-workflow/bin/review-accounting.sh *" \
    ".review-workflow/bin/review-error.sh *" ".review-workflow/bin/reviewer-registry.sh *" \
    ".review-workflow/bin/skill-registry.sh *" "$PTRP status *" "$PTRP sync *" "jira me" "jira issue view *"
  printf 'review-reviewer\t%s\n' "$PTRP *" ".review-workflow/bin/review-accounting.sh fp *"
  printf 'review-consolidate\t%s\n' ".review-workflow/bin/review-accounting.sh *" ".review-workflow/bin/review-anchor.sh *"
  printf 'review-publish\t%s\n' ".review-workflow/bin/gh-publish *"
} >"$EXPECTED_ALLOWS"
for a in $AGENTS; do
  want="$({
    printf '%s\n' ".review-workflow/bin/gh-ro *" ".review-workflow/bin/git-ro *" "ls *" "jq *" "wc *"
    awk -F'\t' -v agent="$a" '$1 == agent { print $2 }' "$EXPECTED_ALLOWS"
  } | sort)"
  got="$(awk -F'\t' '$2 == "allow" { print $1 }' "$RULES_DIR/$a.rules" | sort)"
  t_eq "T-B9 $a: the allow list equals the documented one" "$want" "$got"
done

# ---- D1: pr-team-review `ghread` (the old `gh` subcommand was blocked by "* gh *": deny) -----------
t_eq "D1 reviewer: <PTR> ghread --repo … -- pr view" "allow" \
  "$(decide review-reviewer "$PTR ghread --repo acme/api -- pr view 298 --json title,body")"
t_eq "D1 reviewer: <PTR> ghread with api and a query" "allow" \
  "$(decide review-reviewer "$PTR ghread --repo acme/api -- api repos/acme/api/pulls/298/comments")"
t_eq "D1 reviewer: <PTR> query" "allow" "$(decide review-reviewer "$PTR query --repo acme/api --touched src/a.ts --json")"
t_eq "D1 reviewer: <PTR> status" "allow" "$(decide review-reviewer "$PTR status --json")"
t_eq "D1 regression guard: the old '<PTR> gh --repo …' form WAS denied by '* gh *'" "deny" \
  "$(decide review-reviewer "$PTR gh --repo acme/api -- pr view 298")"
not_allowed "D1 orchestrator: ghread is not in its extras" review-orchestrator "$PTR ghread --repo acme/api -- pr view 1"

# known v1 false positive (documented): ` gh ` inside a search argument
t_eq "known false positive: 'gh' as a word inside an argument is denied" "deny" \
  "$(decide review-reviewer '.review-workflow/bin/gh-ro acme/api search prs fix gh cli')"

# ---- D5: Jira CLI fallback, orchestrator only ----------------------------------------------------
t_eq "D5 orchestrator: jira me" "allow" "$(decide review-orchestrator 'jira me')"
t_eq "D5 orchestrator: jira issue view PROJ-142 --raw" "allow" "$(decide review-orchestrator 'jira issue view PROJ-142 --raw')"
not_allowed "D5 orchestrator: jira issue create" review-orchestrator 'jira issue create -tTask'
not_allowed "D5 orchestrator: jira issue edit" review-orchestrator 'jira issue edit PROJ-142'
not_allowed "D5 orchestrator: jira issue move" review-orchestrator 'jira issue move PROJ-142 Done'
not_allowed "D5 orchestrator: jira me with extra words is not the exact allow" review-orchestrator 'jira me && jira issue delete PROJ-142'
for a in review-reviewer review-consolidate review-publish; do
  not_allowed "D5 $a: jira me" "$a" 'jira me'
done

# ---- Claude agents: tool lists (no per-agent Bash patterns, v1 boundary) -----------------------
fm() { awk '/^---[ \t]*$/ { n++; next } n == 1 { print }' "$1"; }
for a in $AGENTS; do
  if [ -f "$CL/$a.md" ]; then t_pass "T-B-claude $a exists in claude/agents"; else t_fail "T-B-claude $a exists in claude/agents"; fi
done
t_contains "T-B-claude reviewer: disallowedTools" "$(fm "$CL/review-reviewer.md")" "disallowedTools: Edit, MultiEdit, NotebookEdit, Task"
t_not_contains "T-B-claude reviewer: tools omitted (MCP allowed)" "$(fm "$CL/review-reviewer.md")" "tools:"
t_contains "T-B-claude orchestrator: tools" "$(fm "$CL/review-orchestrator.md")" "tools: Read, Grep, Glob, Bash, Write, Edit, Task"
for a in $AGENTS; do
  t_not_contains "T-B-claude $a: no 'Bash(' pattern rules in frontmatter" "$(fm "$CL/$a.md")" "Bash("
  t_not_contains "T-B-claude $a: no bypass permission mode" "$(fm "$CL/$a.md")" "bypassPermissions"
done

t_done

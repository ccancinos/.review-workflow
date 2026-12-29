#!/bin/bash
# tests/check-wiring.sh — static wiring check plus cross-package integration checks.
#
#   /bin/bash tests/check-wiring.sh
#
# Static: every `.review-workflow/...` path and every `_shared`, skill or script name used in an agent,
#   skill, command or doc exists; the five formats and four templates exist; reviewer manifests validate and
#   carry `evidence`; the Plan table `evidence` column is wired from the template through preflight and the
#   registry to the consolidator; every opencode agent has its model line; script subcommands named in prose
#   exist in the script's own `--help`; no retired name (`conventions.md`, `review-fp`, `set-agent-models`,
#   `rebuild-preview`, the old `shared/` folder) is referenced; the sibling harness is mentioned only where
#   allowed and never read, sourced or executed.
# Runtime: the readers accept every call the other packages make (real gh-ro and git-ro behind
#   review-diff.sh and review-anchor.sh, stub gh); a final-review.md built from the shipped template and gate
#   grammar is accepted by review-anchor.sh, review-paths.sh and gh-publish build/preview; every documented
#   gh-ro call is accepted by gh-ro AND by every agent's permission map; a fresh install, a live foreign link
#   and a dangling foreign link behave as documented.
# Prints the usual `== check-wiring: P passed, F failed` summary; exit 1 on any failure.
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
# shellcheck source=fixtures/permissions/perm-lib.sh
. "$HERE/fixtures/permissions/perm-lib.sh"
t_init check-wiring

H="$T_HARNESS"
FIXTURES="$HERE/fixtures"
SDD_NAME=".sdd-""workflow" # built at run time so this file does not itself mention the name
RETIRED_NAMES='conventions\.md|review-fp|set-agent-models|rebuild-preview|common/skills/shared|(^|[^_A-Za-z])shared/(formats|templates)'
AGENTS="review-orchestrator review-reviewer review-consolidate review-publish"
SHA_A="1111111111111111111111111111111111111111"
SHA_B="2222222222222222222222222222222222222222"
SUBCOMMAND_STOP_WORDS=" only and or is to in on for with then the as a an if "
PTR_PROSE_SKIP="skill memory cli copy the in is extension reviewer tests skills check"

TMPW=""
WORKSPACE=""

# ---- scope: the markdown that agents, skills, commands and docs are made of ---------------------------------
md_files() {
  {
    ls "$H"/opencode/agents/*.md "$H"/claude/agents/*.md "$H"/common/commands/*.md 2>/dev/null
    find "$H/common/skills" -name '*.md' ! -path '*/extensions/pr-team-review/*' 2>/dev/null
    find "$H/common/persona" -name '*.md' 2>/dev/null
    [ -f "$H/README.md" ] && echo "$H/README.md"
    [ -d "$H/docs" ] && find "$H/docs" -name '*.md'
    find "$H/common/skills/extensions/pr-team-review" -maxdepth 1 -name 'SKILL.md' 2>/dev/null
  } | sort -u
}

# grep_md PATTERN → every `file:line:text` of the scope that matches the extended regex
grep_md() {
  local file
  while IFS= read -r file; do
    grep -nE -- "$1" "$file" 2>/dev/null | sed "s|^|$(basename "$file"):|"
  done <"$TMPW/md.list"
}

# all_matches PATTERN → every match of the pattern in the scope, one per line
all_matches() {
  local file
  while IFS= read -r file; do
    grep -oE -- "$1" "$file" 2>/dev/null
  done <"$TMPW/md.list"
}

# ---- W-1: paths, names and retired references ---------------------------------------------------------------
check_paths() {
  local path rel count=0 missing="" file ref
  all_matches '\.review-workflow/[A-Za-z0-9_./<>*{}-]*' | sed -E 's/[.,;:)]+$//' | sort -u >"$TMPW/paths.list"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    case "$path" in *"<"* | *">"* | *"*"* | *"{"* | *"}"*) continue ;; esac
    case "$path" in .review-workflow/.link-manifest | .review-workflow/.skill-registry.md | .review-workflow/.reviewer-registry.md) continue ;; esac
    count=$((count + 1))
    rel="${path#.review-workflow}"
    [ -e "$H/${rel#/}" ] || missing="$missing $path"
  done <"$TMPW/paths.list"
  t_eq "W-1 every .review-workflow/... path named in agents, skills, commands, docs exists ($count paths)" "" "$missing"

  missing=""
  while IFS= read -r file; do
    for ref in $(grep -oE '(formats|templates)/[a-z0-9-]+\.md' "$file" 2>/dev/null | sort -u); do
      [ -f "$H/common/skills/_shared/$ref" ] || missing="$missing $(basename "$file"):$ref"
    done
    for ref in $(grep -oE '(workflow|reviewers|trackers)/[a-z0-9-]+/SKILL\.md' "$file" 2>/dev/null | sort -u); do
      [ -f "$H/common/skills/$ref" ] || missing="$missing $(basename "$file"):$ref"
    done
  done <"$TMPW/md.list"
  t_eq "W-1 relative references to formats/, templates/ and workflow|reviewers|trackers skills exist" "" "$missing"
}

check_script_names() {
  local name missing="" file
  for name in $(all_matches '[a-z][a-z0-9-]*\.sh' | sort -u); do
    case "$name" in check.sh | synth.sh | run-all.sh | check-wiring.sh | test-*.sh | build-repo.sh | tests.sh) continue ;; esac
    [ -e "$H/bin/$name" ] || [ -e "$H/bin/lib/$name" ] || [ -e "$H/common/skills/extensions/pr-team-review/bin/lib/$name" ] ||
      [ -e "$H/tests/$name" ] || missing="$missing $name"
  done
  t_eq "W-1 every *.sh named in prose exists (bin/, bin/lib/, extension lib/)" "" "$missing"
  missing=""
  for file in "$H"/bin/*; do
    [ -f "$file" ] && { [ -x "$file" ] || missing="$missing $(basename "$file")"; }
  done
  t_eq "W-1 every bin/ script is executable" "" "$missing"
  t_eq "W-1 no prose, agent or skill names a retired file or folder" "" "$(grep_md "$RETIRED_NAMES")"
  t_ok "W-1 the old shared/ folder and conventions.md are gone" test ! -e "$H/common/skills/shared"
  t_ok "W-1 bin/review-fp.sh and bin/set-agent-models.sh are gone" test ! -e "$H/bin/review-fp.sh" -a ! -e "$H/bin/set-agent-models.sh"
}

# ---- W-2: shared component, manifests, evidence, agents, models ---------------------------------------------
check_shared_layout() {
  local formats templates section missing=""
  formats="$(ls "$H/common/skills/_shared/formats" | tr '\n' ' ')"
  templates="$(ls "$H/common/skills/_shared/templates" | tr '\n' ' ')"
  t_eq "W-2 _shared/formats holds exactly the five formats" \
    "error-record.md location.md manifest.md numbered-diff.md publish-payload.md " "$formats"
  t_eq "W-2 _shared/templates holds exactly the four templates" \
    "context.md final-review.md proposed-review.md reviewer-report.md " "$templates"
  for section in A B C D E F G; do
    grep -qE "^## $section\. " "$H/common/skills/_shared/review-common.md" || missing="$missing $section"
  done
  t_eq "W-2 review-common.md has sections A..G" "" "$missing"
  t_eq "W-2 the shared formats index (§G) names every format and template" "" "$(
    for f in $formats $templates; do
      grep -q "$f" "$H/common/skills/_shared/review-common.md" || printf ' %s' "$f"
    done
  )"
}

check_registry_and_evidence() {
  local registry reviewer evidence_cell empty=""
  t_run -- .review-workflow/bin/reviewer-registry.sh
  t_rc "W-2 reviewer-registry.sh exits 0 on the shipped reviewers" 0
  registry="$(cat .review-workflow/.reviewer-registry.md 2>/dev/null)"
  for reviewer in history skills requirements sdd integration; do
    t_contains "W-2 reviewer '$reviewer' registered" "$registry" "| $reviewer |"
  done
  for reviewer in jira github-issues; do t_contains "W-2 tracker '$reviewer' registered" "$registry" "| $reviewer |"; done
  t_contains "W-2 Invalid section is 'none'" "$(printf '%s\n' "$registry" | awk '/^## Invalid/{f=1;next} f && NF {print; exit}')" "none"
  t_contains "W-2 the registry carries the evidence column" "$registry" "| requires | evidence | path |"
  for reviewer in history skills requirements sdd integration; do
    evidence_cell="$(printf '%s\n' "$registry" | awk -F'|' -v id="$reviewer" '{ gsub(/ /, "", $2) } $2 == id { gsub(/^ +| +$/, "", $10); print $10; exit }')"
    [ -n "$evidence_cell" ] || empty="$empty $reviewer"
  done
  t_eq "W-2 every shipped reviewer declares a non-empty evidence cell" "" "$empty"
  t_eq "W-2 reviewer prefixes: five distinct" "5" "$(printf '%s\n' "$registry" | awk -F'|' '/^\| (history|skills|requirements|sdd|integration) \|/ { gsub(/ /, "", $3); print $3 }' | sort -u | wc -l | tr -d ' ')"
}

check_plan_evidence_wiring() {
  local want="| unit | agent | skills | evidence | output | status |"
  t_contains "W-2 evidence: the context template Plan table has the column" "$(cat "$H/common/skills/_shared/templates/context.md")" "$want"
  t_contains "W-2 evidence: preflight writes the Plan table with the column" "$(cat "$H/common/skills/workflow/preflight/SKILL.md")" "\`| unit | agent | skills | evidence | output | status |\`"
  t_contains "W-2 evidence: preflight copies it from the registry" "$(cat "$H/common/skills/workflow/preflight/SKILL.md")" ".reviewer-registry.md"
  t_contains "W-2 evidence: the manifest format makes it a required key" "$(cat "$H/common/skills/_shared/formats/manifest.md")" "| \`evidence\` | yes |"
  t_contains "W-2 evidence: the consolidator reads it in triage" "$(cat "$H/common/skills/workflow/consolidate/SKILL.md")" "\`evidence\` column"
  t_contains "W-2 evidence: the consolidator never ranks reviewers" "$(cat "$H/common/skills/workflow/consolidate/SKILL.md")" "never ranked"
}

check_agents_and_models() {
  local file agent missing="" model after
  for file in "$H"/opencode/agents/*.md; do
    [ -f "$H/claude/agents/$(basename "$file")" ] || missing="$missing $(basename "$file")"
  done
  for file in "$H"/claude/agents/*.md; do
    [ -f "$H/opencode/agents/$(basename "$file")" ] || missing="$missing $(basename "$file")"
  done
  t_eq "W-2 opencode and claude agent sets are identical" "" "$missing"
  missing=""
  for file in "$H"/common/skills/reviewers/*/SKILL.md; do
    agent="$(awk '/^---/{n++; next} n==1 && /^agent:/ { sub(/^agent:[ \t]*/, ""); print; exit }' "$file")"
    [ -n "$agent" ] || continue
    [ -f "$H/opencode/agents/$agent.md" ] && [ -f "$H/claude/agents/$agent.md" ] || missing="$missing $agent"
  done
  t_eq "W-2 agent files named in manifests exist in both agent dirs" "" "$missing"
  missing=""
  for file in "$H"/opencode/agents/*.md; do
    case "$(basename "$file" .md)" in review-*) ;; *) missing="$missing $(basename "$file")" ;; esac
  done
  t_eq "W-2 every opencode agent is named review-* (the orchestrator's task allow is review-*)" "" "$missing"
  for agent in $AGENTS; do
    file="$H/opencode/agents/$agent.md"
    model="$(awk '/^---/{n++; next} n==1 && /^model:/ { sub(/^model:[ \t]*/, ""); print; exit }' "$file")"
    after="$(awk '/^---/{n++; next} n==1 { if (previous ~ /^mode:/) { print $0; exit } previous = $0 }' "$file")"
    if [ -n "$model" ]; then t_pass "W-2 $agent: has a model line"; else t_fail "W-2 $agent: has a model line"; fi
    case "$after" in model:*) t_pass "W-2 $agent: model: directly after mode:" ;; *) t_fail "W-2 $agent: model: directly after mode:" "got '$after'" ;; esac
    grep -q "$model" "$H/docs/reference/models.md" && t_pass "W-2 $agent: model value is the documented tier value" ||
      t_fail "W-2 $agent: model value is the documented tier value" "$model not in docs/reference/models.md"
  done
  missing=""
  for file in "$H"/claude/agents/*.md; do grep -q '^model:' "$file" && missing="$missing $(basename "$file")"; done
  t_eq "W-2 claude agents carry no model line" "" "$missing"
}

# ---- W-3: subcommands named in prose exist in the script's help ---------------------------------------------
check_subcommands() {
  local script usage_text words word missing ptr_help ptr_bin
  for script in review-paths.sh review-diff.sh review-anchor.sh review-accounting.sh review-error.sh gh-publish; do
    usage_text="$("$H/bin/$script" --help 2>&1 || true)"
    words="$(all_matches "$script \`?[a-z][a-z-]*" | sed -E "s/^$script \`?//" | sort -u)"
    missing=""
    for word in $words; do
      case "$SUBCOMMAND_STOP_WORDS" in *" $word "*) continue ;; esac
      printf '%s\n' "$usage_text" | grep -qE "(^|[^a-z-])$word([^a-z-]|$)" || missing="$missing $word"
    done
    t_eq "W-3 subcommands named for $script exist in its --help" "" "$missing"
  done
  ptr_bin="$H/common/skills/extensions/pr-team-review/bin/pr-team-review"
  ptr_help="$("$ptr_bin" help 2>&1 || true)"
  missing=""
  for word in $(all_matches 'pr-team-review `?[a-z][a-z-]*' | sed -E 's/^pr-team-review `?//' | sort -u); do
    case " $PTR_PROSE_SKIP " in *" $word "*) continue ;; esac
    case "$SUBCOMMAND_STOP_WORDS" in *" $word "*) continue ;; esac
    printf '%s\n' "$ptr_help" | grep -qE "(^|[^a-z-])$word([^a-z-]|$)" || missing="$missing $word"
  done
  t_eq "W-3 pr-team-review subcommands named in prose exist in its help" "" "$missing"
  t_eq "W-3 no 'pr-team-review gh' subcommand is named anywhere (it is ghread)" "" "$(grep_md 'pr-team-review (`)?gh( |$)')"
  t_contains "W-3 the history CLI help lists ghread" "$ptr_help" "ghread --repo"
  t_not_contains "W-3 the history CLI help lists no bare gh subcommand" "$ptr_help" "  gh --repo"
  t_contains "W-3 review-accounting.sh --help names fp" "$("$H/bin/review-accounting.sh" --help 2>&1)" "fp"
  t_contains "W-3 gh-publish --help names build, preview and post" "$("$H/bin/gh-publish" --help 2>&1)" "build"
}

# ---- W-4: mentions of the sibling harness -------------------------------------------------------------------
check_sibling_mentions() {
  local file bad="" count
  (cd "$H" && grep -rlF -- "$SDD_NAME" . 2>/dev/null | grep -v '^\./\.git/' | sed 's|^\./||' | sort) >"$TMPW/sdd.list"
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    case "$file" in
      bin/link.sh | tests/test-link.sh | tests/test-registry.sh) ;;
      common/skills/extensions/pr-team-review/README.md | common/skills/extensions/pr-team-review/references/install.md | common/skills/extensions/pr-team-review/references/runbook.md) ;;
      common/skills/extensions/pr-team-review/tests/check.sh) ;; # asserts the CLI has no such reference
      *) bad="$bad $file" ;;
    esac
  done <"$TMPW/sdd.list"
  t_eq "W-4 the sibling harness is mentioned only in allowed files" "" "$bad"
  bad=""
  for file in "$H"/bin/* "$H"/bin/lib/* "$H"/bin/awk/* "$H"/bin/jq/* "$H"/common/skills/extensions/pr-team-review/bin/* "$H"/common/skills/extensions/pr-team-review/bin/lib/*; do
    [ -f "$file" ] || continue
    if grep -nE "(^|[;&|[:space:]])(source|\.|bash|sh|exec|cat|jq|grep|sed|awk|cp|mv|ln|rm|cd|ls|test|\[) +[^#]*$SDD_NAME" "$file" 2>/dev/null |
      grep -vE '^[0-9]+:[[:space:]]*(echo|printf|warn|say|rw_warn|rw_die)' | grep -q .; then
      bad="$bad $(basename "$file")"
    fi
  done
  t_eq "W-4 no harness script sources, executes or reads the sibling harness" "" "$bad"
  count="$(grep -n -- "$SDD_NAME" "$H/bin/link.sh" | grep -vcE 'echo|printf|warn|#')"
  t_eq "W-4 link.sh mentions the sibling harness in warning text only" "0" "$count"
  bad=""
  for file in "$H"/opencode/agents/*.md "$H"/claude/agents/*.md "$H"/common/skills/workflow/*/SKILL.md "$H"/common/skills/_shared/*.md; do
    grep -qF -- "$SDD_NAME" "$file" && bad="$bad $(basename "$file")"
  done
  t_eq "W-4 no agent, procedure skill or shared file mentions the sibling harness" "" "$bad"
}

# ---- W-5a: the readers accept every call the other packages make --------------------------------------------
check_readers_for_diff() {
  local rd=".review-workflow/bin/review-diff.sh" fx="$FIXTURES/diff" base head_sha
  STUB_SCRIPTS="$(t_tmp)"
  mkdir -p .reviews
  printf '{"version":1,"repos":{"acme/api":{"account":"acct-work"},"acme/web":{"account":"acct-work"}}}\n' >.reviews/config.json
  "$fx/build-repo.sh" staged-only "$WORKSPACE/wip1"
  t_run -- "$rd" wip wip1 "$WORKSPACE/wip1.patch"
  t_rc "W-5 review-diff.sh wip (staged-only) through the real git-ro → 0" 0
  t_contains "W-5 wip staged change present" "$(cat "$WORKSPACE/wip1.patch" 2>/dev/null)" "+TWO"
  "$fx/build-repo.sh" untracked "$WORKSPACE/wip2"
  t_run -- "$rd" wip wip2 "$WORKSPACE/wip2.patch"
  t_rc "W-5 review-diff.sh wip (untracked) through the real git-ro → 0" 0
  t_contains "W-5 wip untracked file present with a/ b/ paths" "$(cat "$WORKSPACE/wip2.patch" 2>/dev/null)" "+++ b/src/new.ts"
  t_not_contains "W-5 wip diff has no absolute paths" "$(cat "$WORKSPACE/wip2.patch" 2>/dev/null)" "$WORKSPACE"
  "$fx/build-repo.sh" empty "$WORKSPACE/wip3"
  t_run -- "$rd" wip wip3 "$WORKSPACE/wip3.patch"
  t_rc "W-5 review-diff.sh wip (clean) → 3 (empty)" 3
  "$fx/build-repo.sh" no-upstream "$WORKSPACE/br1"
  t_run -- "$rd" branch br1 feat/x auto "$WORKSPACE/br1.patch"
  t_rc "W-5 review-diff.sh branch auto through the real git-ro → 0" 0
  t_contains "W-5 branch diff has the branch change" "$(cat "$WORKSPACE/br1.patch" 2>/dev/null)" "+export const z = 3;"
  base="$(git -C "$WORKSPACE/br1" rev-parse main)"
  head_sha="$(git -C "$WORKSPACE/br1" rev-parse feat/x)"
  t_run -- "$rd" number "$WORKSPACE/br1.patch" "$WORKSPACE/br1.num" --slug acme-api-branch-feat-x --base "$base" --head "$head_sha"
  t_rc "W-5 review-diff.sh number → 0" 0
  t_contains "W-5 numbered header" "$(head -1 "$WORKSPACE/br1.num" 2>/dev/null)" "# numbered-diff v1 · acme-api-branch-feat-x · base ${base:0:7} · head ${head_sha:0:7}"
  BRANCH_BASE="$base"
  BRANCH_HEAD="$head_sha"
}

check_pr_diff_ladder() {
  local rd=".review-workflow/bin/review-diff.sh" fx="$FIXTURES/diff"
  cp "$fx/anchor.patch" "$WORKSPACE/pr.patch"
  cat >"$STUB_SCRIPTS/pr.script" <<EOF
match: api repos/acme/api/compare/$SHA_A\.\.\.$SHA_B -H Accept: application/vnd.github.diff
status: 200
body: @$WORKSPACE/pr.patch
EOF
  t_fake_gh_init --accounts acct-work --script "$STUB_SCRIPTS/pr.script"
  t_run -- "$rd" pr acme/api "$SHA_A" "$SHA_B" "$WORKSPACE/pr-out.patch"
  t_rc "W-5 review-diff.sh pr through the real gh-ro (compare diff, Accept header) → 0" 0
  t_eq "W-5 pr diff written verbatim" "$(cat "$WORKSPACE/pr.patch")" "$(cat "$WORKSPACE/pr-out.patch" 2>/dev/null)"
  t_contains "W-5 the call carries the mapped account's token" "$(t_gh_calls)" "tok=tok-acct-work"
  cat >"$STUB_SCRIPTS/f1.script" <<EOF
match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: {"message":"diff too large"}
EOF
  t_fake_gh_init --accounts acct-work --script "$STUB_SCRIPTS/f1.script"
  t_run -- "$rd" pr acme/api "$BRANCH_BASE" "$BRANCH_HEAD" "$WORKSPACE/f1.patch" --repo-dir br1
  t_rc "W-5 pr fallback 1: local clone through the real git-ro → 0" 0
  t_contains "W-5 fallback 1 diff content" "$(cat "$WORKSPACE/f1.patch" 2>/dev/null)" "+export const z = 3;"
  cat >"$STUB_SCRIPTS/f2.script" <<EOF
match: per_page=100&page=1
status: 200
body: @$fx/compare-small.json

match: compare/[0-9a-f]+\.\.\.[0-9a-f]+ -H Accept
status: 406
body: {"message":"diff too large"}
EOF
  t_fake_gh_init --accounts acct-work --script "$STUB_SCRIPTS/f2.script"
  t_run -- "$rd" pr acme/api "$BRANCH_BASE" "$BRANCH_HEAD" "$WORKSPACE/f2.patch"
  t_rc "W-5 pr fallback 2: paged compare through the real gh-ro → 0" 0
  t_contains "W-5 fallback 2 lists unavailable files" "$(cat "$WORKSPACE/f2.patch.unavailable" 2>/dev/null)" "src/big.ts"
}

# ---- W-5b: a final-review built from the shipped grammar is accepted by every parser ------------------------
skeleton() { # skeleton FILE → the first ````markdown fenced block
  awk '/^````markdown/ { in_block = 1; next } /^````/ { if (in_block) exit } in_block' "$1"
}

gate_target_line() { # gate_target_line SLUG OWNER/REPO N ROLE OWN PUBLISH → the gate skill's grammar, instantiated
  local grammar
  grammar="$(grep -m1 'Target line per target:' "$H/common/skills/workflow/gate/SKILL.md" | sed -E 's/^[^`]*`([^`]*)`.*$/\1/')"
  printf '%s' "$grammar" | sed -e "s|<slug>|$1|" -e "s|<owner/repo>|$2|" -e "s|<n>|$3|" \
    -e "s|<sha40>|$SHA_B|" -e "s/<review|context>/$4/" -e "s/<yes|no>/$5/" \
    -e "s/<enabled|disabled(<reason>)|warn-draft>/$6/"
}

write_final() { # write_final FILE API-TARGET-LINE STATUS_LINE DECISION…
  local out="$1" api_line="$2" status_line="$3"
  shift 3
  {
    printf '# Final review — PROJ-142 · run 2026-12-08T1030\n%s\n' "$status_line"
    printf '%s\n%s\n%s\n' "$TARGET_WEB" "$api_line" "$TARGET_BRANCH"
    printf '%s\n' "$PR_DECISIONS"
    printf '## Decisions\n'
    printf '%s\n' "$@"
    printf '## Amendments\n## Publish results\n## Errors\n'
  } >"$out"
}

DECISION_THREE='### 3 · fp-1a2b3c4d · publish-new · acme-web-87 · posting per-place
- Priority: Major · Sources: skills@acme-web-87:S1
- Location: acme-web-87 · src/orders.ts · RIGHT · 12 · line
  - Quote: const c = 4;
  - Anchor: valid
  - Body:
    ```
    issue: the total is wrong.
    ```
- Also at: acme-web-87 · src/orders.ts · RIGHT · 42 · line
  - Quote: const dup = 1;
  - Anchor: chosen 42
  - Body:
    ```
    issue: same here.
    ```'
DECISION_EIGHT='### 8 · fp-0a1b2c3d · discard · acme-web-87 · reason: not actionable'

prepare_run_from_templates() {
  local skeleton_file
  export RW_NOW="2026-12-08T10:30"
  RUN="$(.review-workflow/bin/review-paths.sh init-run PROJ-142)"
  mkdir -p "$RUN/.scratch"
  skeleton "$H/common/skills/_shared/templates/context.md" |
    awk -v a="$SHA_A" -v b="$SHA_B" '/^\| acme-/ { for (n = 0; n < 2 && match($0, /<sha40>/); n++) { $0 = substr($0, 1, RSTART - 1) (n == 0 ? a : b) substr($0, RSTART + RLENGTH) } } { print }' >"$RUN/context.md"
  t_contains "W-5 context template skeleton has the Targets table the resolver reads" "$(cat "$RUN/context.md")" "| slug | type | repo | ref | base sha | head sha | role | state | author | own | provenance | account | publish | diff |"
  cp "$FIXTURES/diff/anchor.patch" "$RUN/.scratch/acme-web-87.patch"
  cp "$FIXTURES/diff/anchor.patch" "$RUN/.scratch/acme-api-298.patch"
  skeleton_file="$(skeleton "$H/common/skills/_shared/templates/final-review.md")"
  TARGET_WEB="$(printf '%s\n' "$skeleton_file" | grep -m1 '^- target: acme-web-87 · ' | sed "s|<sha40>|$SHA_B|")"
  TARGET_BRANCH="$(printf '%s\n' "$skeleton_file" | grep -m1 '^- target: acme-web-branch-feat-x · ' | sed "s|<sha40>|3333333333333333333333333333333333333333|")"
  PR_DECISIONS="$(printf '%s\n' "$skeleton_file" | awk '/^## PR decisions$/ { f = 1; print; next } /^## Decisions$/ { f = 0 } f')"
  TARGET_API="$(gate_target_line acme-api-298 acme/api 298 review no enabled)"
}

check_final_grammar() {
  prepare_run_from_templates
  t_eq "W-5 the gate grammar instantiates to a full target line" \
    "- target: acme-api-298 · pr acme/api#298 · head $SHA_B · role review · own no · publish enabled" "$TARGET_API"
  write_final "$RUN/.scratch/final-review.md" "$TARGET_API" "- status: confirmed 2026-12-08T11:02" "$DECISION_THREE" "$DECISION_EIGHT"
  t_run -- .review-workflow/bin/review-anchor.sh check "$RUN" "$RUN/.scratch/final-review.md"
  t_rc "W-5 review-anchor.sh check on .scratch/final-review.md (built from the shipped grammar) → 0" 0
  t_contains "W-5 the check read both locations" "$T_OUT" "Anchors:"
  cp "$RUN/.scratch/final-review.md" "$RUN/final-review.md"
  t_run -- .review-workflow/bin/review-paths.sh finals acme-web-87
  t_eq "W-5 review-paths.sh finals finds the final by the gate's target line" "$RUN/final-review.md" "$T_OUT"
  t_run -- .review-workflow/bin/review-paths.sh finals acme-api-298
  t_eq "W-5 finals finds the second target" "$RUN/final-review.md" "$T_OUT"
  t_run -- .review-workflow/bin/review-paths.sh finals acme-web-branch-feat-x
  t_eq "W-5 finals finds the local target line (publish never)" "$RUN/final-review.md" "$T_OUT"
  rm -f "$RUN/.scratch/acme-web-87.patch"
  cat >"$STUB_SCRIPTS/refetch.script" <<EOF
match: api repos/acme/web/compare/$SHA_A\.\.\.$SHA_B -H Accept: application/vnd.github.diff
status: 200
body: @$FIXTURES/diff/anchor.patch
EOF
  t_fake_gh_init --accounts acct-work --script "$STUB_SCRIPTS/refetch.script"
  t_run -- .review-workflow/bin/review-anchor.sh check "$RUN" "$RUN/.scratch/final-review.md"
  t_rc "W-5 check re-fetches a missing scratch diff via review-diff.sh pr → real gh-ro → 0" 0
  t_ok "W-5 scratch diff restored" test -s "$RUN/.scratch/acme-web-87.patch"
}

check_publish_accepts_final() {
  t_run -- .review-workflow/bin/gh-publish build "$RUN"
  t_rc "W-5 gh-publish build accepts the final built from the template and gate target lines → 0" 0
  t_contains "W-5 build prints the payload path" "$T_OUT" "payload: $RUN/.scratch/payload.json"
  t_eq "W-5 the payload holds both comments of the per-place item" "2" "$(jq '[.prs[].comments[]] | length' "$RUN/.scratch/payload.json" 2>/dev/null)"
  t_run -- .review-workflow/bin/gh-publish preview "$RUN"
  t_rc "W-5 gh-publish preview → 0" 0
  t_contains "W-5 preview ends with payload-sha256" "$T_OUT" "payload-sha256:"
  t_ok "W-5 preview kept a payload.<sha7>.json copy" test -n "$(ls "$RUN"/.scratch/payload.???????.json 2>/dev/null)"
  write_final "$RUN/final-review.md" "$(gate_target_line acme-api-298 acme/api 298 context no 'disabled(merged)')" "- status: confirmed 2026-12-08T11:02" "$DECISION_THREE"
  t_run -- .review-workflow/bin/gh-publish build "$RUN"
  t_rc "W-5 gh-publish build refuses a decision on a context/disabled(merged) target → 2" 2
  write_final "$RUN/final-review.md" "- target: acme-api-298 · branch · head $SHA_B · publish never" "- status: confirmed 2026-12-08T11:02" "$DECISION_THREE"
  t_run -- .review-workflow/bin/gh-publish build "$RUN"
  t_rc "W-5 gh-publish build refuses a local (publish never) target with a decision → 2" 2
  write_final "$RUN/final-review.md" "$TARGET_API" "- status: pending" "$DECISION_THREE"
  t_run -- .review-workflow/bin/gh-publish build "$RUN"
  t_rc "W-5 gh-publish build refuses a final that is not confirmed → 2" 2
  rm -f "$RUN/.scratch/payload.json"
  t_run -- .review-workflow/bin/gh-publish preview "$RUN"
  t_rc "W-5 gh-publish preview of an unconfirmed final is refused as well → 2" 2
}

# ---- W-5c: the grammar the skills and formats describe is the one the scripts speak -------------------------
check_skill_grammar() {
  local gate consolidate preflight publish payload_format id missing=""
  gate="$(cat "$H/common/skills/workflow/gate/SKILL.md")"
  consolidate="$(cat "$H/common/skills/workflow/consolidate/SKILL.md")"
  preflight="$(cat "$H/common/skills/workflow/preflight/SKILL.md")"
  publish="$(cat "$H/common/skills/workflow/publish/SKILL.md")"
  payload_format="$(cat "$H/common/skills/_shared/formats/publish-payload.md")"
  t_contains "W-5 gate: a set-level item that is not posted uses the first review target's slug" "$gate" "uses the first review target's slug"
  t_contains "W-5 gate: a set-level item posting to several PRs gets one block per PR" "$gate" "one block per PR"
  missing=""
  for id in workflow/gate workflow/publish workflow/consolidate workflow/preflight; do
    grep -nE '(publish-new|reply|question|discard|defer|follow-up|todo-local|react-.+) · (set|PROJ-[0-9]+|<set>)( |$)' "$H/common/skills/$id/SKILL.md" >/dev/null 2>&1 && missing="$missing $id"
  done
  for id in "$H"/common/skills/_shared/templates/*.md "$H"/common/skills/_shared/formats/*.md; do
    grep -nE '(publish-new|reply|question|discard|defer|follow-up|todo-local|react-.+) · (set|PROJ-[0-9]+|<set>)( |$)' "$id" >/dev/null 2>&1 && missing="$missing $(basename "$id")"
  done
  t_eq "W-5 no document gives set-level decisions a set name instead of a target slug" "" "$missing"
  t_contains "W-5 publish skill runs gh-publish build" "$publish" ".review-workflow/bin/gh-publish build <run>"
  t_contains "W-5 publish skill runs gh-publish preview with against" "$publish" "gh-publish preview <run>"
  t_contains "W-5 publish skill runs gh-publish post with the confirmed sha" "$publish" "gh-publish post <run> --sha <sha>"
  t_contains "W-5 publish skill never builds JSON itself" "$publish" "write no JSON"
  t_contains "W-5 gate handles a moved head with an explicit choice" "$gate" "--allow-moved"
  t_contains "W-5 gate: AF-4 relaunches preview with against" "$gate" "against:"
  t_contains "W-5 payload format documents the internal-reference guard" "$payload_format" "internal"
  t_contains "W-5 payload format documents build, preview and post" "$payload_format" "gh-publish post"
  t_contains "W-5 consolidate skill explains dropped:/downgraded:" "$consolidate" "dropped:"
  t_contains "W-5 consolidate skill computes fingerprints with review-accounting.sh fp" "$consolidate" "review-accounting.sh fp"
  t_contains "W-5 preflight records the dropped:/downgraded: accounting lines" "$preflight" "\`dropped:\` / \`downgraded:\`"
  t_contains "W-5 history reviewer reads existing reviews from ## Threads" "$(cat "$H/common/skills/extensions/pr-team-review/SKILL.md")" "come from its \`## Threads\` section"
  t_contains "W-5 context template has the ## Threads section" "$(cat "$H/common/skills/_shared/templates/context.md")" "## Threads"
  t_contains "W-5 preflight step 8 has a Probed-when column" "$preflight" "| Token | Probed when | Check |"
  t_contains "W-5 an unreferenced optional source gets a 'not needed' row, no error record" "$preflight" "not needed (set does not reference it)"
  t_contains "W-5 manifest format documents optional access tokens" "$(cat "$H/common/skills/_shared/formats/manifest.md")" "**optional** and probed only when the set references that source"
  t_contains "W-5 gate closes via review-paths.sh clean-scratch" "$gate" "review-paths.sh clean-scratch"
  t_contains "W-5 review-paths.sh has the clean-scratch subcommand" "$("$H/bin/review-paths.sh" --help 2>&1)" "clean-scratch"
}

check_af_catalogue() {
  local catalogue id missing=""
  catalogue="$(cat "$H/common/skills/_shared/formats/error-record.md")"
  for id in AF-1 AF-2 AF-3 AF-4 AF-5; do
    t_contains "W-5 $id is in the auto-fix catalogue" "$catalogue" "| $id |"
    t_contains "W-5 $id is handled in the gate skill" "$(cat "$H/common/skills/workflow/gate/SKILL.md")" "| $id |"
  done
  t_contains "W-5 preflight references AF-5 for the access re-probe" "$(cat "$H/common/skills/workflow/preflight/SKILL.md")" "AF-5"
  for id in $(all_matches 'AF-[0-9]+' | sort -u); do
    case "$catalogue" in *"| $id |"*) ;; *) missing="$missing $id" ;; esac
  done
  t_eq "W-5 every AF-n named anywhere is in the catalogue" "" "$missing"
}

# ---- W-6: every documented gh-ro call is accepted by gh-ro AND by every agent's permission map --------------
normalize_call() { # one documented call → runnable command (placeholders substituted)
  printf '%s' "$1" | sed -e 's/^`//' -e 's/`$//' -e 's/ | .*$//' \
    -e 's|<owner/repo>|acme/api|g' -e 's|<repo>|acme/api|g' -e 's|<owner>|acme|g' -e 's|<name>|api|g' \
    -e 's|<o>|acme|g' -e 's|<r>|api|g' -e 's|<N>|1|g' -e 's|<n>|1|g' \
    -e 's|<sha40>|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|g' -e 's|<oid>|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|g' \
    -e 's|<sha>|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|g' -e 's|<path>|src/x.ts|g' -e 's|<ID>|PROJ-142|g' \
    -e 's|…||g' -e 's|<[^>]*>|x|g'
}

check_documented_ro_calls() {
  local span command_text agent total=0 bad_ro="" bad_perm=""
  RULES_DIR="$(t_tmp)"
  for agent in $AGENTS; do rules_of "$H/opencode/agents/$agent.md" >"$RULES_DIR/$agent.rules"; done
  printf 'match: .\nstatus: 200\nbody: {}\n' >"$STUB_SCRIPTS/any.script"
  t_fake_gh_init --accounts acct-work --script "$STUB_SCRIPTS/any.script"
  all_matches '`[^`]*gh-ro (--accounts|--login|--probe|<owner/repo> |<repo> |acme/api )[^`]*`' | sort -u >"$TMPW/calls.list"
  while IFS= read -r span; do
    [ -n "$span" ] || continue
    command_text="$(normalize_call "$span" | sed -e 's/[[:space:]]*$//')"
    case "$command_text" in
      *"gh-ro acme/api x"* | *"gh-ro acme/api" | *"gh-ro --probe" | *"api graphql") continue ;; # descriptions, not calls
      *'search "fix gh cli"'*) continue ;;                                                     # the documented false positive
    esac
    case "$command_text" in gh-ro\ *) command_text=".review-workflow/bin/$command_text" ;; esac
    total=$((total + 1))
    t_fake_gh_reset
    t_run -- /bin/bash -c "$command_text"
    [ "$T_RC" = 0 ] || bad_ro="$bad_ro [rc=$T_RC] $command_text"
    for agent in $AGENTS; do
      [ "$(decide "$agent" "$command_text")" = "allow" ] || bad_perm="$bad_perm [$agent] $command_text"
    done
  done <"$TMPW/calls.list"
  if [ "$total" -ge 8 ]; then t_pass "W-6 extracted $total documented gh-ro calls from agents, skills, commands"; else t_fail "W-6 extracted documented gh-ro calls" "only $total"; fi
  t_eq "W-6 gh-ro accepts every documented call (exit 0 through the stub gh)" "" "$bad_ro"
  t_eq "W-6 every agent's bash map allows every documented gh-ro call" "" "$bad_perm"
}

check_documented_git_calls() {
  local sub
  "$FIXTURES/diff/build-repo.sh" remote-head "$WORKSPACE/gitro"
  for sub in "status" "log -1" "show HEAD" "rev-parse HEAD" "diff HEAD~1 HEAD" "ls-files" "cat-file -e HEAD" "merge-base main HEAD" "for-each-ref" "remote get-url origin"; do
    # shellcheck disable=SC2086
    t_run -- .review-workflow/bin/git-ro gitro $sub
    t_rc "W-6 git-ro gitro $sub accepted → 0" 0
    if [ "$(decide review-reviewer ".review-workflow/bin/git-ro gitro $sub")" = "allow" ]; then
      t_pass "W-6 reviewer map allows git-ro gitro $sub"
    else
      t_fail "W-6 reviewer map allows git-ro gitro $sub"
    fi
  done
  t_run -- .review-workflow/bin/gh-ro --accounts
  t_rc "W-6 gh-ro --accounts → 0" 0
  t_run -- .review-workflow/bin/gh-ro --login acme/api
  t_rc "W-6 gh-ro --login <repo> → 0 (mapped account)" 0
}

# ---- W-7: integration runs in temp workspaces with the REAL harness -----------------------------------------
new_install_workspace() {
  INSTALL_WS="$(t_workspace --copy)"
  INSTALL_HARNESS="$INSTALL_WS/.review-workflow"
  rm -f "$INSTALL_HARNESS/.link-manifest" "$INSTALL_HARNESS/.reviewer-registry.md" "$INSTALL_HARNESS/.skill-registry.md"
  cd "$INSTALL_WS" || exit 2
}

manifest_resolves() { # every symlink recorded in the manifest resolves into the harness copy
  local line bad=0
  while IFS= read -r line; do
    case "$line" in persona:* | "") continue ;; esac
    [ -L "$line" ] && [ -e "$line" ] || bad=1
    case "$(readlink "$line")" in "$INSTALL_WS/.review-workflow/"*) ;; *) bad=1 ;; esac
  done <"$INSTALL_HARNESS/.link-manifest"
  return $bad
}

check_standalone_install() {
  local slot=".opencode/skills/pr-team-review" slot_claude=".claude/skills/pr-team-review" link left
  new_install_workspace
  t_run -- .review-workflow/bin/link.sh
  t_rc "W-7a link.sh in a workspace without the sibling harness → 0" 0
  t_eq "W-7a clean install prints no warning" "" "$T_ERR"
  t_ok "W-7a the sibling harness is absent" test ! -e "$INSTALL_WS/$SDD_NAME"
  t_eq "W-7a manifest records 16 links (4 agents + 3 commands + 1 skill, per tool)" "16" "$(grep -c . "$INSTALL_HARNESS/.link-manifest")"
  t_ok "W-7a every recorded link resolves into the harness" manifest_resolves
  for link in .opencode/agents/review-orchestrator.md .opencode/agents/review-publish.md .opencode/commands/review-start.md \
    .claude/agents/review-reviewer.md .claude/commands/review-rerun.md "$slot" "$slot_claude"; do
    t_ok "W-7a resolves: $link" test -L "$INSTALL_WS/$link" -a -e "$INSTALL_WS/$link"
  done
  t_ok "W-7a the pr-team-review CLI is reachable through the linked skill" test -x "$INSTALL_WS/$slot/bin/pr-team-review"
  t_run -- .review-workflow/bin/reviewer-registry.sh
  t_rc "W-7a reviewer-registry.sh → 0 (5 reviewers + 2 trackers)" 0
  t_contains "W-7a registry summary" "$T_OUT" "5 reviewers, 2 trackers, 0 invalid"
  t_run -- .review-workflow/bin/skill-registry.sh
  t_rc "W-7a skill-registry.sh → 0" 0
  t_contains "W-7a skill registry lists pr-team-review as claimed by history" "$(cat "$INSTALL_HARNESS/.skill-registry.md")" "claimed:history"
  t_run -- .review-workflow/bin/unlink.sh
  t_rc "W-7a unlink.sh → 0" 0
  left="$(find "$INSTALL_WS/.opencode" "$INSTALL_WS/.claude" -type l 2>/dev/null | wc -l | tr -d ' ')"
  t_eq "W-7a unlink.sh removes every link it created" "0" "$left"
}

check_foreign_links() {
  local slot=".opencode/skills/pr-team-review" slot_claude=".claude/skills/pr-team-review" foreign old_target
  new_install_workspace
  foreign="$INSTALL_WS/$SDD_NAME/common/skills/extensions/pr-team-review"
  mkdir -p "$foreign" "$INSTALL_WS/.opencode/skills"
  printf -- '---\nname: pr-team-review\n---\n' >"$foreign/SKILL.md"
  ln -s "$foreign" "$INSTALL_WS/$slot"
  t_run -- .review-workflow/bin/link.sh
  t_rc "W-7b link.sh with a live foreign link on the slot → 0" 0
  t_contains "W-7b warning names the slot" "$T_ERR" "$slot"
  t_contains "W-7b warning gives the remove-then-relink instruction" "$T_ERR" "re-run .review-workflow/bin/link.sh"
  t_eq "W-7b the foreign link is untouched" "$foreign" "$(readlink "$INSTALL_WS/$slot")"
  t_ok "W-7b the other links were still created" test -L "$INSTALL_WS/.opencode/agents/review-orchestrator.md" -a -L "$INSTALL_WS/$slot_claude"
  t_not_contains "W-7b the skipped slot is not in the manifest" "$(cat "$INSTALL_HARNESS/.link-manifest")" "$slot"
  t_run -- .review-workflow/bin/unlink.sh
  t_eq "W-7b unlink.sh leaves the skipped (foreign) slot alone" "$foreign" "$(readlink "$INSTALL_WS/$slot" 2>/dev/null)"

  new_install_workspace
  mkdir -p "$INSTALL_WS/.opencode/skills"
  ln -s "$INSTALL_WS/$SDD_NAME/common/skills/extensions/pr-team-review" "$INSTALL_WS/$slot" # target does not exist
  t_ok "W-7c precondition: the slot is dangling" test -L "$INSTALL_WS/$slot" -a ! -e "$INSTALL_WS/$slot"
  old_target="$(readlink "$INSTALL_WS/$slot")"
  t_run -- .review-workflow/bin/link.sh
  t_rc "W-7c link.sh with a dangling link on the slot → 0" 0
  t_contains "W-7c replacement reported with slot and old target" "$T_OUT" "replaced dangling link: $slot -> $old_target"
  t_ok "W-7c the slot now resolves into the harness" test -e "$INSTALL_WS/$slot" -a "$(readlink "$INSTALL_WS/$slot")" = "$INSTALL_WS/.review-workflow/common/skills/extensions/pr-team-review"
  t_contains "W-7c the replacement is recorded in the manifest" "$(cat "$INSTALL_HARNESS/.link-manifest")" "$slot"
  t_run -- .review-workflow/bin/unlink.sh
  t_ok "W-7c unlink.sh removes the replaced link" test ! -e "$INSTALL_WS/$slot" -a ! -L "$INSTALL_WS/$slot"
}

check_doc_links() {
  local file dir link bad=""
  for file in "$H/README.md" $(find "$H/docs" -name '*.md' 2>/dev/null); do
    [ -f "$file" ] || continue
    dir="$(dirname "$file")"
    for link in $(grep -oE '\]\([^)#]+' "$file" | sed 's/^](//' | sort -u); do
      case "$link" in http*) continue ;; esac
      [ -e "$dir/$link" ] || bad="$bad $(basename "$file"):$link"
    done
  done
  t_eq "W-7 relative links in README.md and docs/** resolve" "" "$bad"
}

main() {
  local count
  TMPW="$(t_tmp)"
  md_files >"$TMPW/md.list"
  count="$(wc -l <"$TMPW/md.list" | tr -d ' ')"
  if [ "$count" -gt 20 ]; then t_pass "W-0 found $count markdown files to scan"; else t_fail "W-0 markdown files to scan" "only $count"; fi

  check_paths
  check_script_names
  check_shared_layout
  check_plan_evidence_wiring

  WORKSPACE="$(t_workspace --copy)"
  cd "$WORKSPACE" || exit 2
  check_registry_and_evidence
  check_agents_and_models
  check_subcommands
  check_sibling_mentions

  WORKSPACE="$(t_workspace)"
  cd "$WORKSPACE" || exit 2
  check_readers_for_diff
  check_pr_diff_ladder
  check_final_grammar
  check_publish_accepts_final
  check_skill_grammar
  check_af_catalogue
  check_documented_ro_calls
  check_documented_git_calls

  check_standalone_install
  check_foreign_links
  check_doc_links
  t_done
}

main "$@"

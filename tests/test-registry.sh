#!/bin/bash
# test-registry.sh — reviewer-registry.sh (manifests, evidence column, trackers, Invalid) and
# skill-registry.sh (scan order, Status). Uses t_workspace --copy; the harness copy's
# reviewers/trackers/extensions/agents are replaced by fixtures so results do not depend on other
# work packages. Mentions of the other harness below are fixtures only.
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib.sh"
t_init test-registry

FX="$HERE/fixtures/registry"

new_ws() {
  WS="$(t_workspace --copy)"
  H="$WS/.review-workflow"
  rm -rf "$H/common/skills/reviewers" "$H/common/skills/trackers" "$H/common/skills/extensions" \
         "$H/common/skills/workflow" "$H/opencode/agents" "$H/claude/agents" "$H/.reviewer-registry.md" "$H/.skill-registry.md"
  mkdir -p "$H/common/skills/reviewers" "$H/common/skills/trackers" "$H/common/skills/extensions" \
           "$H/common/skills/workflow" "$H/opencode/agents" "$H/claude/agents"
  cd "$WS" || exit 1
}
reviewer_registry() { t_run -- /bin/bash "$WS/.review-workflow/bin/reviewer-registry.sh"; }
skill_registry() { t_run -- /bin/bash "$WS/.review-workflow/bin/skill-registry.sh"; }
REG() { cat "$H/.reviewer-registry.md"; }
SREG() { cat "$H/.skill-registry.md"; }

put_file() { # put_file FIXTURE DEST-FILE
  mkdir -p "$(dirname "$2")"
  cp "$FX/$1" "$2"
}
put_rev() { put_file "${2:-manifest-base.md}" "$H/common/skills/reviewers/$1/SKILL.md"; }
# put_variant FOLDER ID PREFIX [sed-expr]: base manifest with id/prefix replaced and an optional edit
put_variant() {
  mkdir -p "$H/common/skills/reviewers/$1"
  sed -e "s/^name: .*/name: reviewer-$1/" -e "s/^id: .*/id: $2/" -e "s/^prefix: .*/prefix: $3/" ${4:+-e "$4"} "$FX/manifest-base.md" \
    > "$H/common/skills/reviewers/$1/SKILL.md"
}
agent_files() { # agent_files NAME [opencode] [claude]
  local n="$1"; shift
  local t
  for t in "$@"; do printf -- '---\nname: %s\ndescription: fixture\nmode: subagent\n---\nbody\n' "$n" > "$H/$t/agents/$n.md"; done
}

# --- 1. valid manifests -------------------------------------------------------------------------
new_ws
put_rev integration
put_rev history manifest-history.md
put_file tracker-jira.md "$H/common/skills/trackers/jira/SKILL.md"
put_file tracker-gh.md "$H/common/skills/trackers/github-issues/SKILL.md"
reviewer_registry
t_rc "T-RR1 valid manifests exit 0" 0
t_contains "T-RR1 reports counts" "$T_OUT" "2 reviewers, 2 trackers, 0 invalid"
t_ok "T-RR1 registry written in the harness" test -f "$H/.reviewer-registry.md"
t_eq "T-RR1 no stderr when all valid" "" "$T_ERR"
t_contains "T-RR1 reviewers header has all columns" "$(REG)" "| id | prefix | scope | default | agent | needs-access | uses-skills | requires | evidence | path |"
t_contains "T-RR1 integration row (empty cells are -)" "$(REG)" '| integration | I | set | on | - | gh | - | diff,targets>=2 | producer/consumer code at pinned SHAs across the set | `.review-workflow/common/skills/reviewers/integration/SKILL.md` |'
t_contains "T-RR1 history row keeps uses-skills" "$(REG)" '| history | H | target | on | - | gh,pr-team-review-memory | pr-team-review | memory | what this team has enforced in past reviews | `.review-workflow/common/skills/reviewers/history/SKILL.md` |'
first_row="$(grep -n '^| history ' "$H/.reviewer-registry.md" | cut -d: -f1)"
second_row="$(grep -n '^| integration ' "$H/.reviewer-registry.md" | cut -d: -f1)"
t_ok "T-RR1 rows sorted by id" test "$first_row" -lt "$second_row"
t_contains "T-RR1 Trackers table header" "$(REG)" "| id | id-pattern | needs-access | path |"
t_contains "T-RR1 jira tracker row" "$(REG)" '| jira | `[A-Z][A-Z0-9]+-[0-9]+` | jira,network | `.review-workflow/common/skills/trackers/jira/SKILL.md` |'
t_contains "T-RR1 github-issues tracker row" "$(REG)" '| github-issues | `([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#[0-9]+` | gh | `.review-workflow/common/skills/trackers/github-issues/SKILL.md` |'
t_eq "T-RR1 Invalid section is 'none'" "none" "$(REG | awk '/^## Invalid/{f=1;next} f && NF {print; exit}')"

# a new folder is discovered with no other edit
put_variant skills skills S
reviewer_registry
t_rc "T-RR2 new folder: exit 0" 0
t_contains "T-RR2 new folder discovered" "$(REG)" "| skills | S | set |"

# pipes in `requires` (ticket|pr-description) must not break the table
put_variant requirements requirements R 's/^requires: .*/requires: ticket|pr-description/'
reviewer_registry
t_contains "T-RR2 pipe in a cell is escaped" "$(REG)" 'ticket\|pr-description'

# dedicated agent present in both tools is valid and shown in the agent column
put_variant dedicated dedicated D 's/^agent:.*/agent: review-dedicated/'
agent_files review-dedicated opencode claude
reviewer_registry
t_rc "T-RR2 agent present in both tools: exit 0" 0
t_contains "T-RR2 agent column shows the agent" "$(REG)" "| dedicated | D | set | on | review-dedicated |"

# --- 2. invalid manifests -----------------------------------------------------------------------
new_ws
put_rev integration                                                        # valid control
put_variant noid noid N '/^id:/d'                                          # missing id
put_variant noscope noscope O '/^scope:/d'                                 # missing scope
put_variant badprefix badprefix 'Ab'                                        # bad prefix
put_variant wrongfolder not-the-folder W                                    # id != folder
put_variant dupa dupa Q                                                     # first of a duplicate prefix pair
put_variant dupb dupb Q                                                     # second: duplicate prefix
put_variant noagent noagent X 's/^agent:.*/agent: review-ghost/'           # agent file missing everywhere
put_variant halfagent halfagent Y 's/^agent:.*/agent: review-half/'        # agent file in one tool only
agent_files review-half opencode
put_variant badname badname Z 's/^name: .*/name: reviewer-other/'         # name != reviewer-<folder> 
put_variant badscope badscope B 's/^scope: .*/scope: everyone/'
put_variant baddefault baddefault C 's/^default: .*/default: maybe/'
put_variant badagentname badagentname E 's/^agent:.*/agent: Reviewer_X/'
mkdir -p "$H/common/skills/reviewers/nomanifest"; printf '# no frontmatter here\n' > "$H/common/skills/reviewers/nomanifest/SKILL.md"
mkdir -p "$H/common/skills/reviewers/nofile"                                # folder without SKILL.md
reviewer_registry
t_rc "T-RR3 any invalid manifest exits 1" 1
INV="$(REG | awk '/^## Invalid/{f=1;next} f && NF')"
TBL="$(REG | awk '/^## Reviewers/{f=1;next} /^## Trackers/{f=0} f')"
t_contains "T-RR3 missing id listed" "$INV" "noid/SKILL.md: missing required key 'id'"
t_contains "T-RR3 missing scope listed" "$INV" "noscope/SKILL.md: missing required key 'scope'"
t_contains "T-RR3 bad prefix listed" "$INV" "badprefix/SKILL.md: prefix 'Ab' must be one capital letter"
t_contains "T-RR3 id != folder listed" "$INV" "id 'not-the-folder' must equal the folder name 'wrongfolder'"
t_contains "T-RR3 duplicate prefix listed with the first owner" "$INV" "dupb/SKILL.md: duplicate prefix 'Q' (already used by reviewer 'dupa')"
t_contains "T-RR3 missing agent file listed (opencode)" "$INV" "agent file missing: opencode/agents/review-ghost.md"
t_contains "T-RR3 missing agent file listed (claude)" "$INV" "agent file missing: claude/agents/review-ghost.md"
t_contains "T-RR3 agent missing in one tool only" "$INV" "agent file missing: claude/agents/review-half.md"
t_not_contains "T-RR3 half agent not flagged for the tool that has it" "$INV" "opencode/agents/review-half.md"
t_contains "T-RR3 name != reviewer-<id> listed" "$INV" "badname/SKILL.md: name 'reviewer-other' must be 'reviewer-badname'"
t_contains "T-RR3 bad scope listed" "$INV" "scope 'everyone' must be target or set"
t_contains "T-RR3 bad default listed" "$INV" "default 'maybe' must be on or off"
t_contains "T-RR3 bad agent name listed" "$INV" "agent 'Reviewer_X' must match"
t_contains "T-RR3 manifest without frontmatter listed" "$INV" "nomanifest/SKILL.md: no frontmatter"
t_contains "T-RR3 folder without SKILL.md listed" "$INV" "nofile/SKILL.md: SKILL.md is missing"
t_contains "T-RR3 invalid paths are workspace-relative" "$INV" "- .review-workflow/common/skills/reviewers/noid/SKILL.md:"
t_contains "T-RR3 stderr carries the errors" "$T_ERR" "noid/SKILL.md: missing required key 'id'"
t_contains "T-RR3 stderr names every invalid reviewer" "$T_ERR" "wrongfolder/SKILL.md"
t_contains "T-RR3 valid control still listed" "$TBL" "| integration | I |"
t_contains "T-RR3 first of the duplicate pair stays valid" "$TBL" "| dupa | Q |"
for bad in noid noscope badprefix badname wrongfolder dupb noagent halfagent badscope baddefault badagentname nomanifest nofile; do
  t_not_contains "T-RR3 invalid '$bad' excluded from the Reviewers table" "$TBL" "reviewers/$bad/SKILL.md"
done
t_contains "T-RR3 summary counts invalid" "$T_OUT" "invalid)"
t_not_contains "T-RR3 Invalid section is not 'none'" "$INV" "none"

# fixing the manifests makes the registry clean again (nothing sticky)
rm -rf "$H/common/skills/reviewers"
mkdir -p "$H/common/skills/reviewers"; put_rev integration
reviewer_registry
t_rc "T-RR3 after fixing: exit 0" 0

# --- 3. internal folders are never scanned as reviewers ----------------------------------------
new_ws
put_rev integration
for internal in workflow/preflight _shared/formats extensions/pr-team-review; do
  put_variant_dir="$H/common/skills/$internal"
  mkdir -p "$put_variant_dir"
  sed -e 's/^id: .*/id: ghost/' -e 's/^prefix: .*/prefix: G/' "$FX/manifest-base.md" > "$put_variant_dir/SKILL.md"
done
for internal in workflow _shared trackers extensions; do     # reviewers/<internal> folders are skipped too
  mkdir -p "$H/common/skills/reviewers/$internal"
  printf 'not a manifest\n' > "$H/common/skills/reviewers/$internal/SKILL.md"
done
reviewer_registry
t_rc "T-RR4 internal dirs ignored: exit 0" 0
t_not_contains "T-RR4 internal folder manifests not listed as reviewers" "$(REG)" "ghost"
t_contains "T-RR4 only the real reviewer listed" "$T_OUT" "1 reviewers, 0 trackers, 0 invalid"
t_eq "T-RR4 internal folders do not appear under Invalid" "none" "$(REG | awk '/^## Invalid/{f=1;next} f && NF {print; exit}')"

# an invalid tracker is reported too (never silently ignored)
put_file tracker-jira.md "$H/common/skills/trackers/wrong/SKILL.md"           # id jira != folder wrong
reviewer_registry
t_rc "T-RR5 invalid tracker exits 1" 1
t_contains "T-RR5 invalid tracker listed" "$(REG)" "trackers/wrong/SKILL.md: id 'jira' must equal the folder name 'wrong'"

# --- 4. skill registry --------------------------------------------------------------------------
new_ws
put_rev history manifest-history.md
put_file skill-docx.md "$WS/.claude/skills/docx/SKILL.md"
put_file skill-react.md "$WS/.opencode/skills/react-19/SKILL.md"
mkdir -p "$WS/.claude/skills/react-19"
printf -- '---\nname: react-19\ndescription: first copy wins\n---\n' > "$WS/.claude/skills/react-19/SKILL.md"
mkdir -p "$H/common/skills/extensions/pr-team-review" "$H/common/skills/extensions/tool-x"
printf -- '---\nname: pr-team-review\ndescription: Team review memory\n---\n' > "$H/common/skills/extensions/pr-team-review/SKILL.md"
printf -- '---\nname: tool-x\ndescription: Toolkit skill nobody claims\n---\n' > "$H/common/skills/extensions/tool-x/SKILL.md"
mkdir -p "$H/common/skills/workflow/internal-one" "$H/common/skills/_shared/internal-two"
printf -- '---\nname: internal-one\ndescription: internal\n---\n' > "$H/common/skills/workflow/internal-one/SKILL.md"
printf -- '---\nname: internal-two\ndescription: internal\n---\n' > "$H/common/skills/_shared/internal-two/SKILL.md"
skill_registry
t_rc "T-SR1 skill registry exits 0" 0
t_ok "T-SR1 registry written in the harness" test -f "$H/.skill-registry.md"
t_contains "T-SR1 header has the Status column" "$(SREG)" "| Skill | Scope | Status | Trigger / description | Path |"
t_contains "T-SR1 extension claimed by the history manifest" "$(SREG)" '| `pr-team-review` | toolkit | claimed:history | Team review memory | `.review-workflow/common/skills/extensions/pr-team-review/SKILL.md` |'
t_contains "T-SR1 excluded by defaults" "$(SREG)" '| `docx` | project | excluded:defaults | Word documents | `.claude/skills/docx/SKILL.md` |'
t_contains "T-SR1 first name wins (.claude before .opencode)" "$(SREG)" '| `react-19` | project | candidate | first copy wins | `.claude/skills/react-19/SKILL.md` |'
t_not_contains "T-SR1 duplicate name dropped" "$(SREG)" ".opencode/skills/react-19"
t_contains "T-SR1 unclaimed extension is a candidate" "$(SREG)" '| `tool-x` | toolkit | candidate |'
t_not_contains "T-SR1 internal workflow skills never scanned" "$(SREG)" "internal-one"
t_not_contains "T-SR1 internal shared skills never scanned" "$(SREG)" "internal-two"
t_not_contains "T-SR1 reviewer folders are not skills" "$(SREG)" "reviewers/history"
t_eq "T-SR1 four skills indexed" "4" "$(grep -c '^| `' "$H/.skill-registry.md" | tr -d ' ')"

# claim comes from ALL manifests, on or off; several claimers → first id alphabetically
put_variant zeta zeta Z 's/^uses-skills:.*/uses-skills: tool-x, pr-team-review/;s/^default: .*/default: off/'
skill_registry
t_contains "T-SR2 an off manifest still claims" "$(SREG)" '| `tool-x` | toolkit | claimed:zeta |'
t_contains "T-SR2 several claimers: first id alphabetically" "$(SREG)" '| `pr-team-review` | toolkit | claimed:history |'

# skills_exclude comes from defaults.conf in the harness (via rw_conf_get)
sed -i '' 's/^skills_exclude=.*/skills_exclude=react-19/' "$H/defaults.conf"
skill_registry
t_contains "T-SR2 skills_exclude is read from defaults.conf" "$(SREG)" '| `react-19` | project | excluded:defaults |'
t_contains "T-SR2 previously excluded skill is a candidate now" "$(SREG)" '| `docx` | project | candidate |'

# pipes in descriptions are escaped; harness links in the project dirs are not double-counted
new_ws
put_file skill-react.md "$WS/.opencode/skills/react-19/SKILL.md"
mkdir -p "$H/common/skills/extensions/pr-team-review" "$H/common/commands" "$H/opencode/agents" "$H/claude/agents"
printf -- '---\nname: pr-team-review\ndescription: Team review memory\n---\n' > "$H/common/skills/extensions/pr-team-review/SKILL.md"
t_run -- /bin/bash "$WS/.review-workflow/bin/link.sh"
skill_registry
t_contains "T-SR3 pipe in a description is escaped" "$(SREG)" 'React 19 patterns \| hooks and actions'
t_eq "T-SR3 linked extension appears once" "1" "$(grep -c 'pr-team-review' "$H/.skill-registry.md" | tr -d ' ')"
t_contains "T-SR3 linked extension keeps scope toolkit" "$(SREG)" '| `pr-team-review` | toolkit |'
t_not_contains "T-SR3 linked extension is not a project skill" "$(SREG)" '.claude/skills/pr-team-review'

# --- 5. evidence column ---------------------------------------------------------------------------
manifest_evidence() { sed -n 's/^evidence: *//p' "$1" | head -n 1; }
new_ws
put_rev integration
put_rev history manifest-history.md
put_variant billing billing B 's/^evidence: .*/evidence: invoice totals recomputed from the diff | with a pipe/'
reviewer_registry
t_rc "T-EV1 manifests with evidence exit 0" 0
for id in integration history billing; do
  want="$(manifest_evidence "$H/common/skills/reviewers/$id/SKILL.md")"
  want_cell="${want//|/\\|}"
  row="$(REG | grep -F "| $id |")"
  t_contains "T-EV1 row of $id carries the manifest evidence text" "$row" "| $want_cell | \`.review-workflow/common/skills/reviewers/$id/SKILL.md\` |"
done
rows="$(REG | awk '/^## Reviewers/{f=1;next} /^## Trackers/{f=0} f && /^\| [a-z]/ && !/^\| id /' | wc -l | tr -d ' ')"
t_eq "T-EV1 every reviewer row has an evidence cell (10 columns)" "3" "$(REG | awk -F' [|] ' '/^\| [a-z]/ && !/^\| id / && NF == 10 { n++ } END { print n + 0 }')"
t_eq "T-EV1 three reviewer rows in the table" "3" "$rows"

# a new reviewer folder shows its evidence with no other edit
put_variant extra extra X 's/^evidence: .*/evidence: tests that exercise the changed branches/'
reviewer_registry
t_rc "T-EV1 new folder: exit 0" 0
t_contains "T-EV1 new folder shows its evidence" "$(REG)" '| extra | X | set | on | - | gh | - | diff,targets>=2 | tests that exercise the changed branches | `.review-workflow/common/skills/reviewers/extra/SKILL.md` |'

# a manifest without evidence (or with an empty one) is Invalid and left out of the table
put_variant noevidence noevidence N '/^evidence:/d'
put_variant emptyevidence emptyevidence M 's/^evidence: .*/evidence:/'
reviewer_registry
t_rc "T-EV2 missing evidence exits 1" 1
t_contains "T-EV2 missing evidence listed under Invalid" "$(REG)" "noevidence/SKILL.md: missing required key 'evidence'"
t_contains "T-EV2 empty evidence listed under Invalid" "$(REG)" "emptyevidence/SKILL.md: key 'evidence' is empty"
t_not_contains "T-EV2 reviewer without evidence is not in the table" "$(REG | awk '/^## Reviewers/{f=1;next} /^## Trackers/{f=0} f')" "reviewers/noevidence/SKILL.md"
t_not_contains "T-EV2 reviewer with empty evidence is not in the table" "$(REG | awk '/^## Reviewers/{f=1;next} /^## Trackers/{f=0} f')" "reviewers/emptyevidence/SKILL.md"
t_contains "T-EV2 the other reviewers stay valid" "$(REG)" "| integration | I |"

# first folder in sort order wins a duplicate prefix
new_ws
put_variant aaa aaa Q
put_variant bbb bbb Q
reviewer_registry
t_rc "T-EV3 duplicate prefix exits 1" 1
t_contains "T-EV3 first folder keeps the prefix" "$(REG)" "| aaa | Q |"
t_contains "T-EV3 second folder is invalid and names the first" "$(REG)" "bbb/SKILL.md: duplicate prefix 'Q' (already used by reviewer 'aaa')"

# --- 6. --help and hygiene ----------------------------------------------------------------------
new_ws
for script in reviewer-registry.sh skill-registry.sh; do
  t_run -- /bin/bash "$H/bin/$script" --help
  t_rc "T-HY3 $script --help exits 0" 0
  t_contains "T-HY3 $script help has the usage line" "$T_OUT" "Usage:"
  t_not_contains "T-HY3 $script help stops at the header" "$T_OUT" "set -uo pipefail"
  t_eq "T-HY3 $script help writes nothing to stderr" "" "$T_ERR"
  t_ok "T-HY3 $script --help writes no registry" test ! -e "$H/.reviewer-registry.md" -a ! -e "$H/.skill-registry.md"
  t_run -- /bin/bash "$H/bin/$script" --nope
  t_rc "T-HY3 $script unknown argument exits 2" 2
  t_contains "T-HY3 $script unknown argument is named" "$T_ERR" "unknown argument: --nope"
  leaked="$(/bin/bash "$H/bin/$script" --help | grep -nE '(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+)([^A-Za-z0-9_]|$)|design(\.md)? §' || true)"
  t_eq "T-HY3 $script help carries no internal ids" "" "$leaked"
done
for f in reviewer-registry.sh skill-registry.sh; do
  t_eq "T-HY1 $f has no reference to the other harness" "" "$(grep -n '\.sdd-workflow' "$HERE/../bin/$f" || true)"
done
t_contains "T-HY2 generated registries are git-ignored" "$(cat "$HERE/../.gitignore")" ".reviewer-registry.md"
t_contains "T-HY2 skill registry is git-ignored" "$(cat "$HERE/../.gitignore")" ".skill-registry.md"
t_contains "T-HY2 link manifest is git-ignored" "$(cat "$HERE/../.gitignore")" ".link-manifest"
t_ok "T-HY4 no model-tier script remains" test ! -e "$HERE/../bin/set-agent-models.sh"

t_done

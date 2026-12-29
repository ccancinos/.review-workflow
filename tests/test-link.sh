#!/bin/bash
# test-link.sh — link.sh / unlink.sh: standalone install, coexistence, slot ownership, persona
# block, manifest, --help. Uses t_workspace --copy with a seeded harness copy.
# Mentions of the other harness below are test fixtures only.
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib.sh"
t_init test-link

SEED="$HERE/fixtures/link"
SLOT_OC=".opencode/skills/pr-team-review"
SLOT_CL=".claude/skills/pr-team-review"

# new_ws: fresh workspace with a private copy of the harness whose linkable sources are replaced by
# the fixture seed (so assertions do not depend on what other work packages have added).
new_ws() {
  WS="$(t_workspace --copy)"
  H="$WS/.review-workflow"
  rm -rf "$H/opencode" "$H/claude" "$H/common/commands" "$H/common/skills/extensions" "$H/.link-manifest"
  mkdir -p "$H/opencode" "$H/claude" "$H/common/commands" "$H/common/skills/extensions"
  cp -R "$SEED/." "$H/"
  cd "$WS" || exit 1
}
link() { t_run -- /bin/bash "$WS/.review-workflow/bin/link.sh" "$@"; }
unlink_() { t_run -- /bin/bash "$WS/.review-workflow/bin/unlink.sh" "$@"; }

# fake_sdd: another harness owns the pr-team-review slot in opencode (live link) + an agent link
fake_sdd() {
  mkdir -p "$WS/.sdd-workflow/common/skills/extensions/pr-team-review" "$WS/.sdd-workflow/opencode/agents" "$WS/.opencode/skills" "$WS/.opencode/agents"
  printf -- '---\nname: pr-team-review\n---\n' > "$WS/.sdd-workflow/common/skills/extensions/pr-team-review/SKILL.md"
  printf -- '---\nname: sdd-orchestrator\n---\n' > "$WS/.sdd-workflow/opencode/agents/sdd-orchestrator.md"
  ln -s "$WS/.sdd-workflow/common/skills/extensions/pr-team-review" "$WS/$SLOT_OC"
  ln -s "$WS/.sdd-workflow/opencode/agents/sdd-orchestrator.md" "$WS/.opencode/agents/sdd-orchestrator.md"
}

all_links_resolve() { # every manifest symlink entry exists (resolves) and points into the harness
  local line bad=0
  while IFS= read -r line; do
    case "$line" in persona:*|"") continue ;; esac
    [ -L "$line" ] && [ -e "$line" ] || bad=1
    case "$(readlink "$line")" in "$WS/.review-workflow/"*) ;; *) bad=1 ;; esac
  done < "$WS/.review-workflow/.link-manifest"
  return $bad
}

# --- 1. standalone install (no other harness at all) ------------------------------------------
new_ws
link
t_rc "T-L1 standalone link exits 0" 0
t_ok "T-L1 no .sdd-workflow in the workspace" test ! -e "$WS/.sdd-workflow"
for p in .opencode/agents/review-orchestrator.md .opencode/agents/review-reviewer.md \
         .opencode/commands/review-start.md "$SLOT_OC" \
         .claude/agents/review-orchestrator.md .claude/agents/review-publish.md \
         .claude/commands/review-start.md "$SLOT_CL"; do
  t_ok "T-L1 resolves: $p" test -L "$WS/$p" -a -e "$WS/$p"
done
t_ok "T-L1 every manifest link resolves into the harness" all_links_resolve
t_eq "T-L1 manifest has exactly the 12 created links" "12" "$(wc -l < "$WS/.review-workflow/.link-manifest" | tr -d ' ')"
t_eq "T-L1 manifest lives in the harness" "yes" "$([ -f "$WS/.review-workflow/.link-manifest" ] && echo yes || echo no)"
t_eq "T-L1 clean run prints no warning" "" "$T_ERR"
t_ok "T-L1 precondition: the internal _shared folder exists" test -f "$WS/.review-workflow/common/skills/_shared/review-common.md"
t_ok "T-L1 _shared is never linked (opencode)" test ! -e "$WS/.opencode/skills/_shared" -a ! -L "$WS/.opencode/skills/_shared"
t_ok "T-L1 _shared is never linked (claude)" test ! -e "$WS/.claude/skills/_shared" -a ! -L "$WS/.claude/skills/_shared"
t_not_contains "T-L1 _shared is not in the manifest" "$(cat "$WS/.review-workflow/.link-manifest")" "_shared"

# idempotent: re-run reconciles our own links silently
before="$(cat "$WS/.review-workflow/.link-manifest")"
link
t_rc "T-L2 re-run exits 0" 0
t_eq "T-L2 re-run keeps the same manifest" "$before" "$(cat "$WS/.review-workflow/.link-manifest")"
t_eq "T-L2 re-run of our own links does not warn" "" "$T_ERR"
t_not_contains "T-L2 own links are not reported as replaced" "$T_OUT" "replaced dangling"

# per-tool flags
new_ws
link --opencode
t_ok "T-L2 --opencode links opencode" test -L "$WS/.opencode/agents/review-orchestrator.md"
t_ok "T-L2 --opencode leaves claude alone" test ! -e "$WS/.claude"
new_ws
link --claude
t_ok "T-L2 --claude links claude" test -L "$WS/.claude/agents/review-orchestrator.md"
t_ok "T-L2 --claude leaves opencode alone" test ! -e "$WS/.opencode"
link --nope
t_rc "T-L2 unknown flag exits 1" 1
t_contains "T-L2 unknown flag is named" "$T_ERR" "unknown flag: --nope"

# --help: the header block of the script, exit 0, no side effect
new_ws
link --nope
t_ok "T-L2 unknown flag links nothing and writes no manifest" test ! -e "$WS/.review-workflow/.link-manifest" -a ! -e "$WS/.opencode" -a ! -e "$WS/.claude"
link --help
t_rc "T-L12 link.sh --help exits 0" 0
t_contains "T-L12 link.sh help has the usage line" "$T_OUT" "Usage:"
t_contains "T-L12 link.sh help lists --persona" "$T_OUT" "--persona"
t_not_contains "T-L12 link.sh help stops at the header" "$T_OUT" "set -uo pipefail"
t_eq "T-L12 link.sh help writes nothing to stderr" "" "$T_ERR"
t_ok "T-L12 link.sh --help creates no manifest and no links" test ! -e "$WS/.review-workflow/.link-manifest" -a ! -e "$WS/.opencode" -a ! -e "$WS/.claude"
link -h
t_rc "T-L12 link.sh -h exits 0" 0
unlink_ --help
t_rc "T-L12 unlink.sh --help exits 0" 0
t_contains "T-L12 unlink.sh help has the usage line" "$T_OUT" "Usage:"
t_not_contains "T-L12 unlink.sh help stops at the header" "$T_OUT" "set -uo pipefail"
unlink_ --nope
t_rc "T-L12 unlink.sh unknown argument exits 1" 1
t_contains "T-L12 unlink.sh unknown argument is named" "$T_ERR" "unknown argument: --nope"
for script in link.sh unlink.sh; do
  help_text="$(/bin/bash "$HERE/../bin/$script" --help)"
  leaked="$(printf '%s\n' "$help_text" | grep -nE '(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+)([^A-Za-z0-9_]|$)' || true)"
  t_eq "T-L12 $script help carries no internal ids" "" "$leaked"
done

# unlink of a standalone install removes everything and prunes empty dirs
new_ws
link
unlink_
t_rc "T-L3 unlink exits 0" 0
t_ok "T-L3 links gone" test ! -e "$WS/.opencode/agents/review-orchestrator.md" -a ! -L "$WS/$SLOT_CL"
t_ok "T-L3 empty .opencode and .claude pruned" test ! -e "$WS/.opencode" -a ! -e "$WS/.claude"
t_eq "T-L3 manifest emptied" "0" "$(wc -c < "$WS/.review-workflow/.link-manifest" | tr -d ' ')"
t_ok "T-L3 harness sources untouched" test -f "$WS/.review-workflow/common/commands/review-start.md"
unlink_
t_rc "T-L3 unlink twice is harmless" 0

new_ws
rm -f "$WS/.review-workflow/.link-manifest"
unlink_
t_rc "T-L3 unlink without manifest exits 0" 0
t_contains "T-L3 unlink without manifest says so" "$T_OUT" "No manifest found"

# --- 2. coexistence: both harnesses linked, unlink removes only ours ---------------------------
new_ws
mkdir -p "$WS/.sdd-workflow/opencode/agents" "$WS/.opencode/agents"
printf -- '---\nname: sdd-orchestrator\n---\n' > "$WS/.sdd-workflow/opencode/agents/sdd-orchestrator.md"
ln -s "$WS/.sdd-workflow/opencode/agents/sdd-orchestrator.md" "$WS/.opencode/agents/sdd-orchestrator.md"
link
t_rc "T-L4 coexistence: link exits 0" 0
unlink_
t_rc "T-L4 coexistence: unlink exits 0" 0
t_ok "T-L4 other harness link intact" test -L "$WS/.opencode/agents/sdd-orchestrator.md" -a -e "$WS/.opencode/agents/sdd-orchestrator.md"
t_ok "T-L4 review links removed" test ! -L "$WS/.opencode/agents/review-orchestrator.md" -a ! -L "$WS/.opencode/commands/review-start.md"
t_ok "T-L4 .opencode kept (still holds the other harness)" test -d "$WS/.opencode/agents"
t_ok "T-L4 empty .claude pruned" test ! -e "$WS/.claude"

# --- 3. live foreign link on the pr-team-review slot: untouched + warning ----------------------
new_ws
fake_sdd
old_target="$(readlink "$WS/$SLOT_OC")"
link
t_rc "T-L5 link exits 0 despite the occupied slot" 0
t_eq "T-L5 occupied slot untouched" "$old_target" "$(readlink "$WS/$SLOT_OC")"
t_contains "T-L5 warning names the slot" "$T_ERR" "$SLOT_OC"
t_contains "T-L5 warning says remove from the other harness" "$T_ERR" ".sdd-workflow/common/skills/extensions/pr-team-review/"
t_contains "T-L5 warning says re-run link.sh" "$T_ERR" ".review-workflow/bin/link.sh"
t_contains "T-L5 warning mentions the other harness link.sh" "$T_ERR" ".sdd-workflow/bin/link.sh"
t_ok "T-L5 other links still created (opencode agent)" test -L "$WS/.opencode/agents/review-orchestrator.md"
t_ok "T-L5 other links still created (claude slot, not occupied)" test -L "$WS/$SLOT_CL"
t_not_contains "T-L5 skipped slot not in manifest" "$(cat "$WS/.review-workflow/.link-manifest")" "$WS/$SLOT_OC"
t_contains "T-L5 created claude slot recorded" "$(cat "$WS/.review-workflow/.link-manifest")" "$WS/$SLOT_CL"
unlink_
t_eq "T-L5 skipped slot survives unlink" "$old_target" "$(readlink "$WS/$SLOT_OC")"
t_ok "T-L5 foreign agent link survives unlink" test -L "$WS/.opencode/agents/sdd-orchestrator.md"
t_ok "T-L5 our claude slot removed by unlink" test ! -L "$WS/$SLOT_CL"

# --- 4. dangling foreign link on the slot: replaced and reported -------------------------------
new_ws
fake_sdd
old_target="$(readlink "$WS/$SLOT_OC")"
rm -rf "$WS/.sdd-workflow/common/skills/extensions/pr-team-review"
t_ok "T-L6 precondition: slot is dangling" test -L "$WS/$SLOT_OC" -a ! -e "$WS/$SLOT_OC"
link
t_rc "T-L6 link exits 0" 0
t_eq "T-L6 slot now links into the harness" "$WS/.review-workflow/common/skills/extensions/pr-team-review" "$(readlink "$WS/$SLOT_OC")"
t_ok "T-L6 replaced slot resolves" test -e "$WS/$SLOT_OC/SKILL.md"
t_contains "T-L6 replacement reported with slot and old target" "$T_OUT" "replaced dangling link: $SLOT_OC -> $old_target"
t_eq "T-L6 no warning for a dangling replacement" "" "$T_ERR"
t_contains "T-L6 replaced link recorded in the manifest" "$(cat "$WS/.review-workflow/.link-manifest")" "$WS/$SLOT_OC"
unlink_
t_ok "T-L6 unlink removes the replaced link" test ! -L "$WS/$SLOT_OC"
t_ok "T-L6 foreign live agent link survives" test -L "$WS/.opencode/agents/sdd-orchestrator.md"

# --- 5. live foreign link / file / dir at any other slot: warn + skip --------------------------
new_ws
mkdir -p "$WS/elsewhere" "$WS/.opencode/agents" "$WS/.opencode/commands" "$WS/.claude/agents"
printf 'mine\n' > "$WS/elsewhere/other.md"
ln -s "$WS/elsewhere/other.md" "$WS/.opencode/agents/review-reviewer.md"       # live foreign link
printf 'user file\n' > "$WS/.opencode/commands/review-start.md"                # regular file
mkdir -p "$WS/.claude/agents/review-publish.md"                                  # directory
link
t_rc "T-L7 link exits 0" 0
t_eq "T-L7 live foreign link untouched" "$WS/elsewhere/other.md" "$(readlink "$WS/.opencode/agents/review-reviewer.md")"
t_contains "T-L7 foreign link warning names the slot" "$T_ERR" ".opencode/agents/review-reviewer.md"
t_eq "T-L7 regular file untouched" "user file" "$(cat "$WS/.opencode/commands/review-start.md")"
t_contains "T-L7 file warning names the slot" "$T_ERR" ".opencode/commands/review-start.md"
t_ok "T-L7 directory untouched" test -d "$WS/.claude/agents/review-publish.md" -a ! -L "$WS/.claude/agents/review-publish.md"
t_contains "T-L7 directory warning names the slot" "$T_ERR" ".claude/agents/review-publish.md"
t_not_contains "T-L7 generic slot gets no pr-team-review hint" "$T_ERR" "pr-team-review/, then"
t_ok "T-L7 remaining links created" test -L "$WS/.opencode/agents/review-orchestrator.md" -a -L "$WS/.claude/agents/review-reviewer.md"
t_not_contains "T-L7 skipped slots not in manifest" "$(cat "$WS/.review-workflow/.link-manifest")" "$WS/.opencode/agents/review-reviewer.md"
unlink_
t_eq "T-L7 unlink leaves the foreign link" "$WS/elsewhere/other.md" "$(readlink "$WS/.opencode/agents/review-reviewer.md")"
t_eq "T-L7 unlink leaves the user file" "user file" "$(cat "$WS/.opencode/commands/review-start.md")"
t_ok "T-L7 unlink leaves the directory" test -d "$WS/.claude/agents/review-publish.md"

# a recorded link that was repointed elsewhere after link.sh ran is not removed
new_ws
link
rm -f "$WS/.opencode/agents/review-reviewer.md"
mkdir -p "$WS/elsewhere"; printf 'x\n' > "$WS/elsewhere/x.md"
ln -s "$WS/elsewhere/x.md" "$WS/.opencode/agents/review-reviewer.md"
unlink_
t_rc "T-L8 unlink exits 0" 0
t_ok "T-L8 repointed link not removed" test -L "$WS/.opencode/agents/review-reviewer.md"
t_ok "T-L8 other recorded links removed" test ! -L "$WS/.opencode/agents/review-orchestrator.md"

# a recorded link whose harness source disappeared (dangling) is removed; nothing else is touched
new_ws
link
rm -f "$WS/.review-workflow/opencode/agents/review-publish.md"
t_ok "T-L8 precondition: recorded link is dangling" test -L "$WS/.opencode/agents/review-publish.md" -a ! -e "$WS/.opencode/agents/review-publish.md"
unlink_
t_rc "T-L8 unlink with a dangling recorded link exits 0" 0
t_ok "T-L8 dangling recorded link removed" test ! -L "$WS/.opencode/agents/review-publish.md"
t_ok "T-L8 everything pruned afterwards" test ! -e "$WS/.opencode" -a ! -e "$WS/.claude"

# --- 6. persona block -------------------------------------------------------------------------
new_ws
printf '# Team rules\nbe nice\n' > "$WS/AGENTS.md"
printf '<!-- sdd-workflow:persona -->\n@.sdd-workflow/common/persona/persona.md\n<!-- /sdd-workflow:persona -->\n' > "$WS/CLAUDE.md"
link --persona
t_rc "T-L9 link --persona exits 0" 0
t_contains "T-L9 AGENTS.md has the review block" "$(cat "$WS/AGENTS.md")" "<!-- review-workflow:persona -->"
t_contains "T-L9 AGENTS.md references the harness persona" "$(cat "$WS/AGENTS.md")" "@.review-workflow/common/persona/persona.md"
t_contains "T-L9 AGENTS.md closes the block" "$(cat "$WS/AGENTS.md")" "<!-- /review-workflow:persona -->"
t_contains "T-L9 AGENTS.md keeps user content" "$(cat "$WS/AGENTS.md")" "be nice"
t_contains "T-L9 CLAUDE.md gets its block next to the other harness's" "$(cat "$WS/CLAUDE.md")" "<!-- review-workflow:persona -->"
t_contains "T-L9 other harness persona block kept" "$(cat "$WS/CLAUDE.md")" "<!-- sdd-workflow:persona -->"
link --persona
t_eq "T-L9 re-run does not duplicate the block" "1" "$(grep -cF '<!-- review-workflow:persona -->' "$WS/AGENTS.md" | tr -d ' ')"
t_contains "T-L9 manifest records persona files" "$(cat "$WS/.review-workflow/.link-manifest")" "persona:existed:$WS/AGENTS.md"
unlink_
t_rc "T-L9 unlink exits 0" 0
t_not_contains "T-L9 block removed from AGENTS.md" "$(cat "$WS/AGENTS.md")" "review-workflow:persona"
t_eq "T-L9 AGENTS.md user content intact" "$(printf '# Team rules\nbe nice')" "$(cat "$WS/AGENTS.md")"
t_not_contains "T-L9 block removed from CLAUDE.md" "$(cat "$WS/CLAUDE.md")" "<!-- review-workflow:persona -->"
t_contains "T-L9 other harness persona block survives unlink" "$(cat "$WS/CLAUDE.md")" "<!-- sdd-workflow:persona -->"

new_ws
link --persona
t_ok "T-L9 persona files created when absent" test -f "$WS/AGENTS.md" -a -f "$WS/CLAUDE.md"
unlink_
t_ok "T-L9 files we created and left empty are removed" test ! -e "$WS/AGENTS.md" -a ! -e "$WS/CLAUDE.md"

# --opencode --persona only touches AGENTS.md
new_ws
link --opencode --persona
t_ok "T-L9 --opencode --persona writes AGENTS.md only" test -f "$WS/AGENTS.md" -a ! -e "$WS/CLAUDE.md"

# --- 7. dir-name check ------------------------------------------------------------------------
new_ws
cp -R "$WS/.review-workflow" "$WS/wrong-name"
t_run -- /bin/bash "$WS/wrong-name/bin/link.sh"
t_rc "T-L10 harness dir must be named .review-workflow" 1
t_contains "T-L10 error says why" "$T_ERR" ".review-workflow"

# --- 8. dependency check: scripts never source/exec/read the other harness --------------------
for f in link.sh unlink.sh; do
  hits="$(grep -n '\.sdd-workflow' "$HERE/../bin/$f" | grep -v 'rw_warn' | grep -vE '^[0-9]+:[[:space:]]*#' || true)"
  t_eq "T-L11 $f mentions the other harness only in warning text/comments" "" "$hits"
done
t_eq "T-L11 the help text of link.sh does not mention the other harness" "" "$(/bin/bash "$HERE/../bin/link.sh" --help | grep -F '.sdd-workflow' || true)"
for f in link.sh unlink.sh skill-registry.sh reviewer-registry.sh; do
  t_eq "T-L13 $f starts with #!/bin/bash" "#!/bin/bash" "$(head -n 1 "$HERE/../bin/$f")"
  t_eq "T-L13 $f ends with main \"\$@\"" 'main "$@"' "$(tail -n 1 "$HERE/../bin/$f")"
done
t_eq "T-L11 persona.md carries no internal ids" "" "$(grep -nE '(^|[^A-Za-z0-9_-])(AD-[0-9]+|D-[A-Z]+-[0-9]+|(HAR|PLG|PRE|PUB|CON|REV|SET|HIS)-[0-9]+|WP[0-9]+)([^A-Za-z0-9_]|$)|design(\.md)? §|decisions\.md|tasks\.md' "$HERE/../common/persona/persona.md" || true)"
t_ok "T-L13 set-agent-models.sh is gone" test ! -e "$HERE/../bin/set-agent-models.sh"
t_not_contains "T-L11 persona.md has no reference to the other harness" "$(cat "$HERE/../common/persona/persona.md")" ".sdd-workflow"

t_done

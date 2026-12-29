# Install

Requirements, all macOS defaults except `gh`: `/bin/bash` 3.2, BSD `awk`, `git`, `jq`, and `gh` (logged in to
the accounts you review with; every PR feature needs it), plus OpenCode and/or Claude Code. No Homebrew bash,
no node, no package installs.

`jq` ships with macOS 15 and later as `/usr/bin/jq`. **On macOS before 15** install it once (for example
`brew install jq`, or download the binary from the jq releases page into a folder on your `PATH`); the
harness only needs a `jq` 1.6 or newer.

## 1. Quick install (fresh workspace)

From the workspace root (the folder that contains `.review-workflow/`):

```bash
.review-workflow/bin/link.sh && \
.review-workflow/bin/reviewer-registry.sh && \
.review-workflow/bin/skill-registry.sh
```

| Step | What it does |
|---|---|
| `link.sh [--opencode] [--claude] [--persona]` | Symlinks agents, commands and the `pr-team-review` skill into `.opencode/` and `.claude/`. Records only what it created in `.link-manifest`. Re-run any time. `--persona` also references `common/persona/persona.md` from `AGENTS.md` / `CLAUDE.md`. |
| `reviewer-registry.sh` | Validates every reviewer manifest and writes `.reviewer-registry.md` (with the `evidence` column the Plan table copies). Exit 1 lists the invalid ones. |
| `skill-registry.sh` | Scans the workspace skills for the `skills` reviewer and writes `.skill-registry.md`. |

**Models (manual step).** No script sets models. Open each file in `.review-workflow/opencode/agents/` and
check or edit its `model:` line (directly after `mode:`) as described in
[../reference/models.md](../reference/models.md). Claude agents carry no model line.

`link.sh` never overwrites a destination it does not own: a live foreign link or file is skipped with a
warning that names the slot. A **dangling** link is replaced and reported. `unlink.sh` removes only the
links recorded in `.link-manifest`. There is no `--force`.

The generated files (`.link-manifest`, `.skill-registry.md`, `.reviewer-registry.md`) are git-ignored.

## 2. Moving from the older `pr-team-review` copy (do the steps in this order)

The history memory skill used to live in the other harness. This repo ships a migrated copy, and the
link slot `pr-team-review` is shared, so the order matters (the launchd job points at the old path):

1. Review the diff and **commit it yourself** in `.review-workflow/` (and any workspace artifacts).
   Nothing is committed for you.
2. Schedule, **before** removing the old source: with the OLD `pr-team-review` run
   `schedule uninstall`.
3. Free the link slot: delete the old skill folder under the other harness
   (`common/skills/extensions/pr-team-review/`). Its link is now dangling; no `unlink.sh` is needed.
4. Install this harness: the command of section 1 (add `--persona` if wanted). `link.sh` replaces the
   dangling `pr-team-review` link and reports `replaced dangling link: <slot> -> <old target>`.
5. Re-run the other harness's `link.sh` (same flags as before, plus its `skill-registry.sh`) so its
   manifest drops the `pr-team-review` entry.
6. History data: move or keep your old data by hand under `<ROOT>/.reviews/knowledge/history/`
   (same format, no conversion), then with the NEW copy run `schedule install`.
7. `.reviews/config.json` fills itself on the first preflight (it maps each repo to the `gh` account that
   can read it). Trusting the workspace is not needed in v1.
8. Run the manual end-to-end checklist in [workflow.md](workflow.md).

If a live link from the other harness still occupies the slot, `link.sh` warns, skips that slot and links
everything else. Remove the skill from the other harness first, then re-run `link.sh`.

## 3. Rollback

`.review-workflow/bin/unlink.sh`, remove `.review-workflow/`, restore the other harness's copy of
`pr-team-review`, and reinstall the old schedule.

## 4. Checks

```bash
/bin/bash .review-workflow/tests/run-all.sh
/bin/bash .review-workflow/tests/check-wiring.sh
```

Both must be green before you rely on a review. They run in temp workspaces, with a system-only `PATH`
(macOS tools plus stub `gh` and `sleep`), and never touch your data. `run-all.sh` includes the permission
matcher test, the hygiene test (`tests/test-hygiene.sh`) and the history CLI's own check.

# Permissions

What the harness enforces, what it does not, and what is deferred. Short version: **GitHub writes can
only happen through `gh-publish`, which refuses without your confirmed review. That is a strong guard
on the publish path and a best-effort boundary everywhere else.**

The evidence behind the OpenCode rules (OpenCode 1.19.0 and Claude Code 2.1.332 behaviour, measured on the
installed versions) is in `openspec/changes/review-workflow/research-permissions.md`.

## 1. The three entry points

| Tool | Does | Refuses |
|---|---|---|
| `gh-ro <owner/repo> <args>` | The only GitHub **read** path. Token = the repo's mapped account, passed per command, never exported, printed or logged | everything not on the allowlist (§2): `pr comment`, `pr merge`, `auth token`, `api -X POST`, `api -f/-F/--input`, graphql `mutation`, … (exit 2) |
| `git-ro <dir> <sub> …` | The only **git** path; `<dir>` must resolve under ROOT | everything but the subcommands of §3 (exit 2) |
| `gh-publish build\|preview\|post` | The only GitHub **writer**. `build` writes the payload from `final-review.md`; `preview` shows it; `post` posts it | see the guards below (exit 2, nothing posted) |

`gh-publish` guards. Static (`preview` and `post`): `final-review.md` is `status: confirmed`; no `unresolved` or
`outside-diff` anchor; `REQUEST_CHANGES` has a visible body; the payload is well formed with a mapped
account; no visible text holds an internal reference (reviewer ids, item numbers, fingerprints, decision
ids). Live (`post` only): the payload sha equals the one you confirmed; the PR is open, not a draft, role
`review` and not a local target (`--allow-draft`, `--allow-closed`); own-PR rule (no Approve / Request
changes on your own PR); the head has not moved (`--allow-moved`, only when you choose to post against the
reviewed commit).

## 2. Read allowlists

**`gh-ro <owner/repo> <gh args…>`** allows: `pr view|diff|list` · `issue view|list` · `search
prs|issues|code` · `repo view` · `api <path>` only as GET (no `-X/--method` other than GET; no
`-f/-F/--field/--raw-field/--input`; `-H` is fine, except a header naming `X-HTTP-Method-Override`) ·
`api graphql` only with a `query=` pair (`-f`/`-F`; an `@file` value is read and checked) that contains no
`mutation` (case-insensitive); other `-f/-F key=value` pairs are variables. `--hostname` and unknown flags are
refused. Everything else (`pr comment`, `pr merge`, `auth token`, `repo delete`, …) exits 2. The token is a
per-command `GH_TOKEN` taken from the account mapped to the repo. Extra modes: `gh-ro --accounts` (logins
known to gh), `gh-ro --probe <owner/repo>` (first account with access), `gh-ro --login <owner/repo>` (login of
the mapped account only; a PR is "own" only when its author equals it).

`pr-team-review ghread` applies the same allowlist; `tests/test-ro-allowlist-sync.sh` runs one case table
through both tools and requires equal answers.

## 3. `git-ro <repo-dir> <subcommand> [args…]`

`<repo-dir>` must resolve (realpath) under ROOT. Subcommands: `status diff log show rev-parse merge-base
for-each-ref ls-files cat-file`, and `remote get-url`. It runs `git -C <abs> -c core.pager=cat --no-pager
<sub>`, adding `--no-ext-diff --no-textconv` to diff, log and show. Refused (exit 2): `-c`, `--config-env`,
`--output*`, `--ext-diff`, `--textconv`, `--exec*`, `--upload-pack*`, `-O` / `--open-files-in-pager`, any
other subcommand (for example `push`), and `diff --no-index` unless it compares `/dev/null` with a path
inside the repo.

## 4. OpenCode: exact-path allow lists

Every agent has `permission.bash` with `"*": deny` first, then **allows that are exact script paths**, then
trailing denies (OpenCode: last matching rule wins; no match → ask):

```
"*": deny
".review-workflow/bin/gh-ro *": allow
".review-workflow/bin/git-ro *": allow
"ls *": allow   "jq *": allow   "wc *": allow
<agent extras: exact .review-workflow/bin/<script> *>
"gh *": deny   "* gh *": deny   "*GH_TOKEN*": deny   "*gh auth*": deny
"*gh-publish*": deny            # every agent except review-publish
```

| Agent | Mode | write / edit | Extras (allow) | task |
|---|---|---|---|---|
| review-orchestrator | primary | allow / allow | `review-paths.sh *`, `review-diff.sh *`, `review-anchor.sh *`, `review-accounting.sh *`, `review-error.sh *`, `reviewer-registry.sh *`, `skill-registry.sh *`, `pr-team-review status *`, `pr-team-review sync *`, `jira me`, `jira issue view *` (read-only Jira CLI fallback) | map `"*": deny`, `"review-*": allow` |
| review-reviewer | subagent | allow / deny | `pr-team-review *` (history memory; its GitHub reads use `ghread`), `review-accounting.sh fp *` | deny |
| review-consolidate | subagent | allow / allow | `review-accounting.sh *` (includes `fp`), `review-anchor.sh *` | deny |
| review-publish | subagent | allow / allow | `gh-publish *` (and no `*gh-publish*` deny) | deny |

Every script extra is prefixed `.review-workflow/bin/`; the `pr-team-review` CLI is
`.review-workflow/common/skills/extensions/pr-team-review/bin/pr-team-review`.

Rules that follow from the research:

- **No allow pattern starts with `*`.** A leading `*` (for example `*/bin/gh-ro *`) was proven to allow
  `bash -c "x/bin/gh-ro a; gh api -X POST y"`, `node -e …` and `python3 -c …` smuggling a write.
- `bash`, `sh`, `python`, `node`, `env`, `eval`, bare `git`, `git -C *` are never allowed.
- Agents call scripts only as `.review-workflow/bin/<name>` (workspace-relative, no `./`, no absolute path).
  Any other spelling falls to the default deny.
- OpenCode checks every command node of `a && b`, `a; b`, `a | b`, `$(…)`, so a trailing `; gh …` is denied.
  The string inside `bash -c "…"` is not parsed, which is why `bash` is never allowed.
- **Why the history CLI's GitHub subcommand is `ghread`, not `gh`:** a subcommand named `gh` puts the word
  between spaces in the command text, so the `"* gh *"` deny matches and the history reviewer could not read
  GitHub. `ghread` does not contain the word. The same deny blocks harmless text such as a search for
  "fix gh cli": a known false positive; rephrase the query.

`tests/test-permissions.sh` mirrors OpenCode's matcher and checks all of this (bypass attempts, the exact
extras per agent, the `ghread` case and the Jira fallback).

## 5. Agent file contract

One thin file per agent per tool (`opencode/agents/<name>.md`, `claude/agents/<name>.md`) pointing to the
procedure skills. Agents: `review-orchestrator` (primary), `review-reviewer`, `review-consolidate`,
`review-publish` (subagents), plus an optional dedicated `review-<id>` named by a reviewer manifest.

**OpenCode frontmatter**, in this order: `name`, `description`, `mode` (`primary|subagent`), `model:`
(directly after `mode:`, set by hand: see [models.md](models.md)), then `permission:`:

```
permission:
  read: allow
  glob: allow
  grep: allow
  write: allow|deny
  edit: allow|deny
  task: deny                     # orchestrator: a map
  bash:
    "*": deny
    ".review-workflow/bin/gh-ro *": allow
    ".review-workflow/bin/git-ro *": allow
    "ls *": allow
    "jq *": allow
    "wc *": allow
    # agent extras (table above)
    "gh *": deny
    "* gh *": deny
    "*GH_TOKEN*": deny
    "*gh auth*": deny
    "*gh-publish*": deny          # every agent EXCEPT review-publish
```

Bash map rules: one `"<pattern>": allow|deny` per line; order = `"*": deny`, the read-only set, the agent's
extras, then the trailing denies (last match wins). MCP tools stay available (the OpenCode default).

**Claude frontmatter**: `name`, `description`, `mode`, `tools:` (`Read, Grep, Glob, Bash, Write, Edit, Task`
for the orchestrator; `Read, Grep, Glob, Bash, Write, Edit` for consolidate and publish). The generic reviewer
omits `tools` (so MCP stays available) and carries `disallowedTools: Edit, MultiEdit, NotebookEdit, Task`.
Claude has **no per-agent Bash patterns**: permission rules live in `settings.json` and are session-wide. The
boundary there is the wrappers, the `gh-publish` guards and the written instructions. No `settings.json`
snippet is shipped or applied.

## 6. Accepted risk

A misbehaving reviewer could still write to GitHub through (a) a shell bypass on Claude, (b) an MCP tool with
write capability on either tool (MCP is on by default), or (c) reading the keyring token with `gh auth token`
(any agent with arbitrary shell as your OS user can). `gh-publish` guards protect **only** the publish path.
Mitigation today: reviewers run on a read-focused agent with instructions that forbid writes, and every post
you see went through a preview you confirmed.

## 7. Deferred

- Claude per-agent `PreToolUse` hooks applying the same allowlist, with a warning when the workspace is not
  trusted (project hooks are skipped until it is).
- Per-reviewer read-only MCP allowlists in the manifest (Figma and Atlassian MCP have write tools).
- Denying the GitHub MCP for reviewers (`github_*` in OpenCode, `disallowedTools: mcp__github` in Claude).
- A read-only fine-grained token for `gh-ro`, with the full-power keyring account reserved for `gh-publish`.
- Claude sandbox network rules (not evaluated).

Rejected: a workspace-wide `Bash(gh:*)` deny (bypassable through `/opt/homebrew/bin/gh` or `sh -c`, and it
breaks other workflows).

# Model tiers

OpenCode agents carry a `model:` line, directly after `mode:` in the frontmatter. Claude agents carry no model
line. No script writes it: you set the line by hand after `link.sh` and the registries (the files under
`opencode/agents/` are the ones OpenCode reads through the links).

| Tier | Agents | Why | Value shipped |
|---|---|---|---|
| HEAVY | `review-orchestrator`, `review-consolidate` | They judge: plan, consolidation, thread and previous-run classification, conflicts | `anthropic/claude-opus-5-5` |
| BALANCED | `review-reviewer` and any dedicated `review-<id>` reviewer agent | Focused reading of a diff against one method | `anthropic/claude-sonnet-5-5` |
| FAST | `review-publish` | Runs commands for a payload you already confirmed; no judgment | `anthropic/claude-haiku-4-5` |

## Manual step: change a model

1. Open `.review-workflow/opencode/agents/<agent>.md`.
2. Edit (or add) the `model: <provider>/<model>` line so that it sits directly after `mode:`.
3. Repeat for every agent of the tier. A new agent named `review-*` is BALANCED unless you decide otherwise.

To switch provider, replace the value of every line of a tier with the matching model of the new provider.
Keep the three tiers apart: judgment agents on the strongest model, the publisher on the cheapest.

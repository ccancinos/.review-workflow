---
description: Start a multi-reviewer review of one or more PRs, a ticket, a local branch or wip
agent: review-orchestrator
---

Start a new review for: "$ARGUMENTS".

`$ARGUMENTS` may be PR references (`acme/api#298`, a PR URL), a ticket id (`PROJ-142`), "my work for
PROJ-142", a local branch or wip, plus free-text context ("this reverts the change in acme/api#290").

Hand over to the review orchestrator: read `.review-workflow/common/skills/_shared/review-common.md`, then
follow `.review-workflow/common/skills/workflow/preflight/SKILL.md` and, after the consolidation,
`.review-workflow/common/skills/workflow/gate/SKILL.md`. Write `context.md`, present the plan as a short
summary and **STOP**: no reviewer starts until the user approves the plan.

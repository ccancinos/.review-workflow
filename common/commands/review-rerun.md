---
description: Re-run one reviewer unit in an existing review run (e.g. after a failure)
agent: review-orchestrator
---

Re-run one reviewer unit: "$ARGUMENTS".

`$ARGUMENTS` = `<unit> [run]`, where `<unit>` is a Plan-table unit of the run (`skills@acme-api-298`,
`integration`, `skill-react-19@acme-web-87`) and `[run]` is a run folder path or set name. Without
`[run]`, use the newest run and say which one you picked.

Hand over to the review orchestrator: follow the "Re-run one unit" section of
`.review-workflow/common/skills/workflow/preflight/SKILL.md`. Only that unit runs; nothing else in the
run changes. If the unit or run cannot be resolved safely, ask the user to choose and STOP.

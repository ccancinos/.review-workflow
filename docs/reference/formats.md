# Formats index

The formats are the contract between scripts, agents and your files. They are defined once, in
`.review-workflow/common/skills/_shared/`, and not repeated anywhere else. This page only tells you where to
look. The runtime rules every agent follows (paths, wrappers, statuses, absolute rules, launch blocks, errors,
ids) are `_shared` §A–F in [`review-common.md`](../../common/skills/_shared/review-common.md); its §G is the
index below in short form.

| Format | Defines | Parsed by |
|---|---|---|
| [`review-common.md`](../../common/skills/_shared/review-common.md) | paths, run folder, slugs, wrappers, statuses and severities, absolute rules, launch blocks, errors, ids | agents and skills (cited as "`_shared` §X") |
| [`formats/manifest.md`](../../common/skills/_shared/formats/manifest.md) | reviewer manifest, `.reviewer-registry.md`, `.skill-registry.md`, skill claiming, tracker adapters | `reviewer-registry.sh`, `skill-registry.sh`, preflight |
| [`formats/location.md`](../../common/skills/_shared/formats/location.md) | finding locations, quotes, anchor states, fingerprints | `review-anchor.sh`, `review-accounting.sh` |
| [`formats/numbered-diff.md`](../../common/skills/_shared/formats/numbered-diff.md) | line-numbered diff reviewers copy numbers from | `review-diff.sh number` |
| [`formats/error-record.md`](../../common/skills/_shared/formats/error-record.md) | error records, numbered fixes, the closed `[auto]` catalogue | `review-error.sh` |
| [`formats/publish-payload.md`](../../common/skills/_shared/formats/publish-payload.md) | `payload.json`, hidden markers, guards, result lines | `gh-publish` |
| [`templates/context.md`](../../common/skills/_shared/templates/context.md) | `context.md` (Targets, Plan with `evidence`, Threads, Errors) | preflight, reviewers, `review-anchor.sh` |
| [`templates/reviewer-report.md`](../../common/skills/_shared/templates/reviewer-report.md) | reviewer report | `review-accounting.sh` |
| [`templates/proposed-review.md`](../../common/skills/_shared/templates/proposed-review.md) | consolidated review | `review-accounting.sh`, `review-anchor.sh` |
| [`templates/final-review.md`](../../common/skills/_shared/templates/final-review.md) | the review you confirmed | `gh-publish build`, `review-paths.sh finals`, `review-anchor.sh` |

Each format ends with a *machine-parsed grammar* table: that is the part scripts depend on. If you change one,
change its parser and tests in the same change (`tests/check-wiring.sh` cross-checks the key ones). The
maintainer-side material (script signatures and exit codes, library functions, test stubs) is in
[scripts.md](scripts.md) and [implementation-notes.md](implementation-notes.md).

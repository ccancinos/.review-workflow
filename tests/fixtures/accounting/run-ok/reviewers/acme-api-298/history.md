# Review — acme/api#298

- Status: completed

**Verdict: Request changes** — 1 Blocking · 1 Major · 1 Minor

## Findings at a glance

| # | Priority | Kind | File | start_line | line | side | Description | Label |
|---|---|---|---|---|---|---|---|---|
| 1 | Blocking | reinforcement | src/orders.ts | 58 | 60 | RIGHT | input saved before validation | issue (blocking) |
| 2 | Major | precedent | — | — | — | — | missing rollout note | issue (review body) |
| 3 | Minor | decision | src/cart.ts | — | 10 | RIGHT | naming | suggestion (non-blocking) |

## Review comments

### PR-level

#### [2] Major · — · missing rollout note
**Kind:** precedent

**Comment**
```
issue: add a rollout note

#### [9] Major · inside a fence, not a finding
```

### src/orders.ts

#### [1] Blocking · L58–L60 · input saved before validation
**Kind:** reinforcement

### src/cart.ts

#### [3] Minor · L10 · naming
**Kind:** decision

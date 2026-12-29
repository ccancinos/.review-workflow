# requirements review — set PROJ-142
- Status: completed
- Run: 2026-12-08T1030 · Heads: acme-api-298@abc1234, acme-web-87@def5678
## Coverage
- Evaluated: AC-1, AC-2 · Not evaluated: none
## Findings
### R1 · Major · src/orders.ts:58-60
- Target: acme-api-298
- Basis: ticket AC-2 — strength: strong
- Location: acme-api-298 · src/orders.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
- Fingerprint: fp-1a2b3c4d  (key: acme/api:src/orders.ts:createOrder:ac:PROJ-142#2)
- Comment: ```issue: total ignores discounts```
- Why: AC-2 requires discounts.
- Fix: apply discounts
### R2 · Question · PR-level
- Basis: judgment — strength: weak
- Comment: ```question: is the rollout flagged?```
- Why: not stated.
## Checked, no finding
- AC-1

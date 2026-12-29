# skills review — acme-api-298
- Status: completed
- Run: 2026-12-08T1030 · Heads: acme-api-298@abc1234 · Skills applied: typescript
## Coverage
- Evaluated: diff
## Findings
### S1 · Major · src/orders.ts:58-60
- Location: acme-api-298 · src/orders.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
- Basis: skill `typescript` "no any" — strength: strong
- Comment: ```issue: avoid any```
### S2 · Nit · src/orders.ts:12
- Location: acme-api-298 · src/orders.ts · RIGHT · 12 · line
  - Quote: const x = 1;
- Basis: judgment — strength: weak
- Comment:
  ```
  nitpick: rename
  ### S9 · Major · inside a fence, not a finding
  ```
### S3 · Minor · src/util.ts:3
- Basis: skill `typescript` "prefer const" — strength: moderate
## Checked, no finding
- error handling

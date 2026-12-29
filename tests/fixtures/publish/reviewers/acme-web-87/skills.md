# skills review — acme-web-87
- Status: completed
- Run: 2026-12-08T1030 · Heads: acme-web-87@aaaaaaa
## Coverage
- Evaluated: src/x.ts
## Findings
### S1 · Major · src/x.ts:58-60
- Target: acme-web-87
- Basis: skill `x` "totals" — strength: strong
- Location: acme-web-87 · src/x.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
- Comment: ```issue: the total is computed before the discount.```
- Why: wrong total
## Checked, no finding
- naming

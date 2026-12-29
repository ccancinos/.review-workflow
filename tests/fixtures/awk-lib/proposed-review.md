# Proposed review — PROJ-142 · run 2026-12-08T1030
Targets: acme-api-298 (review) · acme-web-87 (review) — see context.md
Reviewers: history ✓ · skills ✓ · requirements ✓ · sdd ✓ · integration ✓
Summary: 6 items · 3 discarded
## Reviewer status
- ⚠ FAILED integration — failed(timeout) · re-run: /review-rerun integration · NOT "no findings"
## Set — PROJ-142
#### 1 · systemic · Major · confidence: high
- fp: fp-36977d7f · Root cause: validation order · Covers: 3, 4
- Location: acme-api-298 · src/orders.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
  - Anchor: valid
- Also at: acme-web-87 · src/x.ts · RIGHT · 58 · line
  - Quote: useEffect(() => setTotal(sum(items)), [items]);
  - Anchor: valid
- Posting: per-PR comments
- Sources: skills@acme-web-87:S1, skill-react-19@acme-web-87:S1, requirements:R1
## Target — acme-api-298 (review)
What this PR does: creates orders.
#### 2 · finding · Blocking · confidence: high
- fp: fp-6ce174f3 (also: fp-1a2b3c4d)
- Location: acme-api-298 · src/orders.ts · RIGHT · 58-60 · line
  - Quote: const total = items.reduce(sum, 0);
  - Anchor: valid
- Comment: ```issue: avoid any``` 
- Sources: history@acme-api-298:H1, skills@acme-api-298:S1
#### 3 · finding · Major · confidence: medium
- fp: fp-aaaaaaaa
- Sources: history@acme-api-298:H2
#### 4 · finding · Minor · confidence: low
- fp: fp-bbbbbbbb
- Location: acme-api-298 · src/cart.ts · RIGHT · 10 · line
  - Quote: const name = 1;
  - Anchor: valid
- Sources: sdd:D1, history@acme-api-298:H3
## Target — acme-web-87 (review)
What this PR does: renders orders.
#### 5 · finding · Minor · confidence: low
- fp: fp-cccccccc
- Sources: skills@acme-web-87:S2
## Hidden — previously discarded by user
## Discarded
- skills@acme-api-298:S2 — not actionable · restore: `restore S2`
- skills@acme-api-298:S3 — not introduced by this PR (present at base)
- requirements:R2 — weakly supported judgment
## Accounting
Accounting: 12/12 findings cited or discarded · 0 unknown · review-accounting.sh

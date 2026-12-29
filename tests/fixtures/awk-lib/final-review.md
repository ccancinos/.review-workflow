# Final review — PROJ-142 · run 2026-12-08T1030
- status: confirmed 2026-12-08T11:02
- target: acme-web-87 · pr acme/web#87 · head aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa · role review · own no · publish enabled
- target: acme-api-298 · pr acme/api#298 · head bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb · role review · own no · publish enabled
- target: acme-web-branch-feat-x · branch · head cccccccccccccccccccccccccccccccccccccccc · publish never
## PR decisions
### acme-web-87 · REQUEST_CHANGES  (suggested REQUEST_CHANGES: 1 Blocking)
- Body:
  ```
  One blocking issue: see the line comment on src/x.ts.
  ```
### acme-api-298 · COMMENT
## Decisions
### 3 · fp-1a2b3c4d · publish-new · acme-web-87 · posting per-place
- Priority: Major · Sources: skills@acme-web-87:S1
- Location: acme-web-87 · src/x.ts · RIGHT · 61 · line
  - Quote: const total = items.reduce(sum, 0);
  - Anchor: corrected 58 → 61
  - Body:
    ```
    issue: the total is computed before the discount.
    ```
### 4 · fp-5e6f7a8b · reply · acme-web-87 · thread https://example.test/t/1 · in_reply_to 123456
- Body:
  ```
  Fixed in the latest commit, thanks.
  ```
### 5 · fp-9c0d1e2f · react-👍 · acme-web-87 · comment 123999
### 6 · fp-0a1b2c3d · discard · acme-web-87 · reason: not actionable
### 7 · fp-7a7a7a7a · publish-new · acme-api-298 · posting single
- Priority: Minor · Sources: skills@acme-api-298:S2
- Location: acme-api-298 · src/y.ts · RIGHT · 10-12 · line
  - Quote: const nm = 1;
  - Anchor: valid
  - Body:
    ```
    nit: rename for consistency.
    ```
## Amendments
## Publish results
## Errors

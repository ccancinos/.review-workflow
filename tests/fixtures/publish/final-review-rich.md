# Final review — PROJ-142 · run 2026-12-08T1030
- status: confirmed 2026-12-08T11:02
- target: acme-web-87 · pr acme/web#87 · head aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa · role review · own no · publish enabled
- target: acme-api-298 · pr acme/api#298 · head bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb · role review · own no · publish enabled
- target: acme-web-branch-feat-x · branch · head cccccccccccccccccccccccccccccccccccccccc · publish never
## PR decisions
### acme-web-87 · COMMENT
- Body:
  ```
  Two things to look at.
  Thanks for the quick turnaround.
  ```
### acme-api-298 · SKIP
## Decisions
### 1 · fp-11111111 · publish-new · acme-web-87 · posting single
- Location: acme-web-87 · src/a.ts · RIGHT · 20 · line
  - Quote: const a = 1;
  - Anchor: valid
  - Body:
    ```
    issue: first line.
    second line.
    ```
- Also at: acme-web-87 · src/a2.ts · RIGHT · 21 · line
  - Quote: const a2 = 1;
  - Anchor: valid
### 2 · fp-22222222 · publish-new · acme-web-87 · posting per-place
- Location: acme-web-87 · src/a.ts · RIGHT · 5 · line
  - Quote: const b = 1;
  - Anchor: valid
  - Body:
    ```
    issue: first place.
    ```
- Also at: acme-web-87 · src/b.ts · RIGHT · 7-8 · line
  - Quote: const c = 1;
  - Anchor: corrected 6 → 8
  - Body:
    ```
    issue: second place.
    ```
### 3 · fp-33333333 · question · acme-web-87 · posting single
- Location: acme-web-87 · src/a.ts · RIGHT · 20 · line
  - Quote: const d = 1;
  - Anchor: chosen 20, 30
  - Body:
    ```
    question: why twice?
    ```
- Also at: acme-web-87 · src/b.ts · RIGHT · 40 · line
  - Anchor: valid
### 4 · fp-44444444 · publish-new · acme-web-87 · posting single
- Location: acme-web-87 · src/z.ts · - · - · file
  - Anchor: n/a
  - Body:
    ```
    suggestion: split this module.
    ```
- Also at: acme-web-87 · src/y.ts · RIGHT · 3 · line
  - Anchor: valid
### 5 · fp-55555555 · publish-new · acme-web-87 · posting per-place
- Location: acme-web-87 · src/c.ts · RIGHT · 9 · line
  - Quote: const e = 1;
  - Anchor: valid
  - Body:
    ```
    issue: the line part.
    ```
- Also at: acme-web-87 · - · - · - · pr
  - Anchor: n/a
  - Body:
    ```
    the same pattern is used elsewhere in the PR.
    ```
### 6 · fp-66666666 · reply · acme-web-87 · thread https://example.test/t/6 · in_reply_to 555
- Body:
  ```
  Fixed in the latest commit, thanks.
  ```
### 7 · fp-77777777 · react-❤️ · acme-web-87 · comment 777
### 8 · fp-88888888 · react-👀 · acme-web-87 · comment 778
### 9 · fp-99999999 · discard · acme-web-87 · reason: not actionable
### 10 · fp-aaaaaaaa · defer · acme-web-87 · reason: later
### 11 · fp-bbbbbbbb · follow-up · acme-web-87 · reason: ticket
### 12 · fp-cccccccc · todo-local · acme-web-branch-feat-x · reason: local note
## Amendments
## Publish results
## Errors

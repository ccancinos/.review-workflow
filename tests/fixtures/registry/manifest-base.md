---
name: reviewer-integration
description: Cross-PR contract review (producer vs consumer)
id: integration
prefix: I
scope: set
default: on
needs-access: gh
uses-skills:
requires: diff,targets>=2
agent:
evidence: producer/consumer code at pinned SHAs across the set
---

# Fixture reviewer

---
id: pester-tests
name: Pester v5 test suite rules
paths:
  - "Tests/**/*.Tests.ps1"
  - "Tests/Support/**/*.ps1"
---

# Pester v5 test review rules

- Enforce Pester v5 discovery and execution scoping. Shared setup must live inside `BeforeDiscovery`,
  `BeforeAll`, or `BeforeEach`, never directly in `Describe` or `Context` bodies.
- Require offline isolation for unit tests so unmocked calls never reach live HTTP endpoints.
- Flag `It` blocks that lack real `Should` assertions or hide assertions inside conditional guards
  that can silently skip execution.
- Flag legacy `ArrayList` throttle fixtures where `Queue[long]` is expected unless explicitly testing
  legacy coercion.
- Flag non-help code comments (`#Requires` directives remain exempt).

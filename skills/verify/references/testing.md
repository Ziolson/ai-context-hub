# Testing — LLM Failure-Mode Checklist

Check new or modified tests for these high-frequency LLM testing traps:

## Real Verification vs. Test Theater
- Tests assert **observable behavior and concrete outputs**, not just `not null`, `no error thrown`, or private internal state.
- Tests actually fail if the production logic under test is broken (no tautological mocks that return the expected value directly).
- Never mock the system under test; avoid mocking third-party HTTP/DB libraries directly when a thin adapter fake or real test instance is practical.
- Bug fixes include a regression test that failed before the fix.

## Coverage & Isolation
- Meaningful branches are tested: happy path, boundary/empty inputs, and key error paths — not bloated tests for trivial getters or generated code.
- Each test is independent: no shared mutable global state, no dependence on test execution order, no real calls to live production external APIs.
- Test names state the scenario and expected behavior clearly (e.g., `should_<behavior>_when_<condition>` or matching the repo's existing convention).

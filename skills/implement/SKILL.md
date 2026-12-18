---
name: implement
description: >
  Autonomous edit-verify-fix execution loop for building features, fixing bugs,
  and refactoring across any language or platform. Use once the task goal is
  clear and you are ready to write code and iterate until all checks pass.
---
<!-- managed-by: ai-context-hub -->

# Implement (Autonomous Execution Loop)

Deliver working, verified changes with minimal diff and zero unnecessary human interrupts.

## 1. Orient Before Editing
1. Trace the real execution path end-to-end (search callers, read tests, inspect types/contracts).
2. Identify the **fastest targeted verification command** (single test target, compile/typecheck, linter) and the **full verification command** (plus any local app/smoke run command).
3. Apply the Decision Ladder (YAGNI → Reuse → Stdlib/Platform → Existing deps → Minimum diff).

## 2. Work in Vertical Slices
For multi-part features, break work into small end-to-end slices — each slice delivers observable behavior across the layers it needs, rather than writing all data structures first and tests last.

## 3. Inner Autonomous Loop (Per Slice / Bug)
Run this loop **without pausing for user approval between iterations**:

```text
1. Write or update a failing check/test for the target behavior (for bugs: reproduce first).
2. Run the targeted test and observe the real failure output (confirm it fails for the right reason).
3. Implement the minimum clean code to make it pass.
4. Run targeted tests + compiler/typecheck + linter.
5. If anything fails: read the full error, diagnose root cause, fix, and repeat steps 3–4 until green.
6. Refactor only obvious duplication/clarity issues in touched code, then re-run checks to confirm green.
```

### Choosing the Right Test Kind
- **Acceptance criteria & features**: Prefer **behavior-level tests** from the public boundary (integration, end-to-end, CLI/API invocation, or real smoke runs) over mock-heavy unit tests.
- **Algorithms, parsers, state machines, and pure transforms**: Prefer **property-based** or **differential tests** (invariants across generated inputs or comparison against a simple reference implementation).
- **Trivial one-liners / pure structural edits**: Skip standalone tests when there is no branching or external I/O.

## 4. When to Pause and Escalate
Stay autonomous *unless* one of these occurs:
- **Stuck after 2–3 distinct hypotheses**: Stop thrashing; report what you tried, what the errors show, and recommend the next step.
- **Unexpected blast radius**: The fix requires touching unrelated subsystems or breaking a public contract not agreed upon.
- **New dependency required**: Propose the package/library with rationale before adding it.
- **Destructive / irreversible action**: Dropping data/columns, force-pushing, or modifying production state.

## 5. Multi-Session State
If `docs/features/<slug>/progress.md` exists, check off completed slices and record non-obvious discoveries or the exact next action before finishing a turn.

## 6. Exit Condition
Implementation is done only when:
- Every slice's targeted checks pass,
- The full relevant suite (build, static/type checks, lint, tests, smoke check) passes,
- You run the `verify` skill (mandatory whenever the change exceeds 3 files, 100 diff lines, or touches auth/persistence/contracts/concurrency/security).

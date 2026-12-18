---
name: implement
description: >
  Autonomous edit-verify-fix execution loop for building features, fixing bugs,
  and refactoring. Use once the task goal is clear and you are ready to write
  code and iterate until all checks pass.
---

# Implement (Autonomous Execution Loop)

Deliver working, verified changes with minimal diff and zero unnecessary human interrupts.

## 1. Orient Before Editing
1. Trace the real execution path end-to-end (grep callers, read tests, check types/schemas).
2. Identify the **fastest targeted verification command** (single test file, typecheck, linter) and the **full verification command**.
3. Apply the Decision Ladder (YAGNI → Reuse → Stdlib/Platform → Existing deps → Minimum diff).

## 2. Work in Vertical Slices
For multi-part features, break work into small end-to-end slices (each slice delivers observable behavior across the layers it needs, rather than writing all models first and tests last).

## 3. Inner Autonomous Loop (Per Slice / Bug)
Run this loop **without pausing for user approval between iterations**:

```text
1. Write or update a failing check/test for the target behavior (for bugs: reproduce the bug first).
2. Run the targeted test and observe the real failure output (confirm it fails for the right reason).
3. Implement the minimum clean code to make it pass.
4. Run targeted tests + typecheck + lint.
5. If anything fails: read the full error, diagnose root cause, fix, and repeat steps 3–4 until green.
6. Refactor only obvious duplication/clarity issues in touched code, then re-run checks to confirm green.
```

> Skip writing a standalone test *only* for trivial one-liners or purely structural changes with no branching or external I/O.

## 4. When to Pause and Escalate
Stay autonomous *unless* one of these occurs:
- **Stuck after 2–3 distinct hypotheses**: Stop thrashing; report what you tried, what the errors show, and recommend the next step.
- **Unexpected blast radius**: The fix requires touching unrelated subsystems or breaking a public contract not agreed upon.
- **New dependency required**: Propose the package with rationale before installing.
- **Destructive / irreversible action**: Dropping data/columns, force-pushing, or modifying production state.

## 5. Multi-Session State
If `docs/features/<slug>/progress.md` exists, check off completed slices and record non-obvious discoveries or the exact next action before finishing a turn.

## 6. Exit Condition
Do not declare implementation complete until:
- Every slice's targeted checks pass,
- Full relevant suite (tests, typecheck, lint, build) passes,
- You hand off to the `verify` skill (for Medium/Large changes) or audit your diff directly (for Small changes).

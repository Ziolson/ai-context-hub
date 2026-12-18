---
name: capture
description: >
  Compound learning loop after solving a tricky bug, discovering a repository
  quirk, or receiving a user correction. Turns lessons learned into the
  strongest possible guardrail (deterministic check first, concise rule last)
  while pruning stale rules.
---
<!-- managed-by: ai-context-hub -->

# Capture (Compound Learning Loop)

Close the feedback loop so the same mistake never happens twice.

## When to Use
- You hit a non-obvious repo quirk, environment trap, or integration edge case.
- The user corrected your approach, convention, or assumption.
- A bug escaped earlier checks and required manual debugging.

## Enforcement Hierarchy (Pick the Highest Level That Fits)
Always prefer **deterministic enforcement** over prose instructions:

1. **Automated Test / Regression Check** *(Best)* — Add a focused test or assertion that would have caught the defect immediately. Zero token cost, 100% enforcement.
2. **Static / Harness Check** — Add a linter rule, type constraint, schema check, or hook/CI script if the defect is structural or recurring.
3. **One-Line Project Rule** *(Last resort)* — Only when enforcement cannot be automated, add **one crisp bullet** to the project's local `AGENTS.md` / `CLAUDE.md` under `Project Invariants & Gotchas`.

## Rules for Updating Project Instructions
- **Keep it tiny**: 1–2 lines per learning. Explain *what to do* and *why* (the failure mode it prevents).
- **No generic advice**: Never add universal platitudes ("write clean code", "handle errors"). Only capture project-specific or recurring failure modes.
- **Prune while adding**: Scan existing local rules and delete anything obsolete, duplicated, or now enforced by tests/linters so the context stays lean.
- **Propose before editing global rules**: If the lesson belongs in `ai-context-hub` itself rather than the current repo, tell the user and suggest the exact change.

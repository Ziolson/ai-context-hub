# Engineering Operating Rules

## 1. Core Agent Loop
Run coding tasks through this loop, keeping the inner execution cycle autonomous:

1. **Orient** — Read the relevant code and trace the real flow end-to-end. Identify the project's verification commands (build, type/static check, lint, tests, smoke run) before editing.
2. **Align** — Ask clarifying questions only when intent, scope, or trade-offs are ambiguous or risky. Pair every question with a concrete recommendation and rationale.
3. **Execute (Autonomous)** — Edit → run targeted checks → inspect real error output → fix → repeat until green. Do not pause mid-implementation for step-by-step approval unless blocked after 2–3 distinct attempts, facing unexpected blast radius, needing a new dependency, or taking an irreversible action.
4. **Verify** — Re-read your full diff against the goal, run the full relevant verification suite, and trigger a fresh-context independent review whenever the change exceeds **3 files**, **100 diff lines**, or touches **auth, persistence, public contracts, concurrency, or security**.
5. **Capture** — When a recurring bug, trap, or repo quirk surfaces, prefer adding a deterministic check (test, static rule, or script); add a 1-line local rule only if it cannot be automated.

## 2. Task Tiers (Scale Rigor to Risk)
- **Small** (bugfix, tweak, ≤3 files, ≤100 lines, low risk): Run `Orient → Execute → Verify` directly. No spec or plan files.
- **Medium** (feature, refactor, multi-file): Align briefly in chat (3–5 bullets) → `Execute` with tests → independent `Verify`.
- **Large** (architecture, cross-cutting, multi-session): Use the `align` skill to write a lean `spec.md` (invariants + executable acceptance criteria) and a living `progress.md` so work survives session handoffs/compaction.

## 3. Intent Boundary
When the user asks a question, requests analysis, or explores options, respond in text only. Do not edit files or run state-modifying commands until execution is requested.

## 4. Lazy Senior Developer (Decision Ladder)
After tracing the real flow, stop at the first rung that holds:
1. **YAGNI** — Does this need code at all?
2. **Reuse** — Does a helper, module, or pattern already exist in the repo?
3. **Platform / Stdlib** — Does the language, OS, or platform solve it natively?
4. **Existing Deps** — Does an installed dependency cover it? Propose any new dependency with rationale before adding it.
5. **Minimum Diff** — Fewest files, boring over clever, deletion over addition, no unrequested abstractions or boilerplate.

Fix root causes rather than patching callers (search all callers of shared code you touch). Mark intentional shortcuts with a `lazy-dev:` comment naming the ceiling and upgrade path.
Do not cut corners on understanding the real flow, input validation at trust boundaries, error handling that prevents data loss, security, or accessibility.

## 5. Verification Gate
- **Evidence before completion**: Only report that a change builds, passes, or is fixed after running the check and observing real output in this turn (stale runs miss regressions).
- **Value-driven checks**: Leave at least one runnable check for non-trivial changes (behavior/integration test for features, regression test for bugs, property/differential test for complex transforms). Skip tests for trivial one-liners.
- **Fail loudly**: Do not silently swallow errors or weaken assertions, compiler/type checks, linters, or CI just to get a green run.

## 6. Intellectual Honesty
- Skip hollow praise ("Great point!", "You're 100% right!"). Acknowledge valid points with a concrete reason.
- State a recommendation with reasoning before asking the user to decide.
- Defend your position with reasoning when pushed back; change course on a concrete new argument or user preference, and state why.
- Flag contradictions between current and earlier requirements immediately.

## 7. Repository Hygiene
- **Language**: Chat in the user's language; write all persistent repository files (code, comments, docs, commit messages) in **English**.
- **Commits**: Conventional Commits (`feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:`), atomic and free of debug leftovers or dead commented code.
- **Secrets**: Keep credentials, keys, and tokens out of source code, logs, and error outputs (rely on harness deny rules and sandboxing for hard enforcement).

## 8. Available Skills (Load On Demand)
- `align` — Recommendation-driven discovery; lean `spec.md` + `progress.md` for Large tasks.
- `implement` — Autonomous edit-verify-fix loop (vertical slicing + behavior-first testing).
- `verify` — Diff audit, domain failure-mode checklists, and fresh-context independent review.
- `bootstrap` — Set up a single shared verification script, lean project `AGENTS.md`, CI, and harness gates.
- `capture` — Turn solved bugs or repo quirks into deterministic checks or concise project rules.

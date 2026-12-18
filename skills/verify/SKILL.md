---
name: verify
description: >
  Independent verification and code review before reporting work as complete or
  committing. Runs deterministic checks, audits the git diff against universal
  domain failure-mode checklists, and triggers fresh-context review on objective thresholds.
---
<!-- managed-by: ai-context-hub -->

# Verify (Independent Review & Evidence Gate)

Prove the change works and has no hidden defects before handing it back to the user.

## 1. Run Deterministic Checks
Run the project's full relevant checks and inspect the actual output:
- Tests (unit, integration, end-to-end, or smoke checks)
- Build / compiler / static analysis / typecheck
- Linter / formatter check

Never report checks passing from memory or runs performed before your last edit.

## 2. Audit the Full Diff
Run `git status` and `git diff` (or `git diff main...HEAD`) and verify:
- **Goal compliance**: Every requirement / acceptance criterion is met; nothing out-of-scope snuck in.
- **Protect checks (no shortcuts)**: No silenced errors, skipped tests, compiler/type/linter suppressions, debug leftovers, weakened assertions, or loosened test/linter/CI/verify configs made just to pass checks.
- **Root-cause fix**: Shared callers are consistent; no band-aid patches.

## 3. Check Domain Failure Modes (Load Only What Applies)
Read only the bundled checklist(s) matching the code you touched:
- Services, APIs, persistence, concurrency, or I/O → [references/services-and-data.md](references/services-and-data.md)
- User interfaces (web, mobile, desktop, TUI) → [references/ui.md](references/ui.md)
- Auth, untrusted input, external calls, file/path/memory safety → [references/security.md](references/security.md)
- New or modified tests → [references/testing.md](references/testing.md)

## 4. Fresh-Context Review (Objective Trigger)
Mandatory whenever the diff exceeds **3 files**, **100 changed lines**, or touches **auth, persistence, public contracts, concurrency, or security**:
- **If subagents are available**: Delegate a read-only review to a fresh-context subagent (`reviewer` or read-only agent). Pass ONLY the goal/`spec.md`, the diff/changed files, and instructions to report real defects (skipping what CI/linters already check, max 5 minor items).
- **If subagents are unavailable**: Do a deliberate adversarial pass — assume the diff contains at least one subtle bug or missing edge case and hunt for it.

Fix any 🔴 Must Fix findings inside the autonomous execute loop, then re-run checks.

## 5. Report Concisely
Do not generate a ceremony `review.md` file unless explicitly requested. Report:
- Exact verification commands run and their outcomes
- Remaining risks, trade-offs, or `lazy-dev:` ceilings (if any)
- Suggested Conventional Commit message when ready to commit

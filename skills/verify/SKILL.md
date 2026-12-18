---
name: verify
description: >
  Independent verification and code review before reporting work as complete or
  committing. Runs deterministic checks, audits the git diff against domain
  failure-mode checklists, and triggers fresh-context review for non-trivial changes.
---

# Verify (Independent Review & Evidence Gate)

Prove the change actually works and has no hidden defects before handing it back to the user.

## 1. Run Deterministic Checks
Run the project's full relevant checks and inspect the actual output:
- Unit / integration tests
- Typecheck / compiler
- Linter / formatter check
- Build / smoke check (if applicable)

Never report "tests pass" from memory or prior runs before your last edit.

## 2. Audit the Full Diff
Run `git status` and `git diff` (or `git diff main...HEAD`) and verify:
- **Goal compliance**: Every requirement / acceptance criterion is met; nothing out-of-scope snuck in.
- **Protect checks (no shortcuts)**: No silenced errors, skipped tests, `any`/`@ts-ignore` hacks, debug logs, weakened assertions, or loosened linter/typecheck/CI/verify configs made just to pass checks.
- **Root-cause fix**: Shared callers are consistent; no band-aid patches.

## 3. Check Domain Failure Modes (Load Only What Applies)
Read only the bundled checklist(s) matching the files you touched:
- Backend / API / DB changes → [references/backend-api.md](references/backend-api.md)
- UI / Frontend changes → [references/frontend.md](references/frontend.md)
- Auth, inputs, uploads, external URLs, headers → [references/security.md](references/security.md)
- New or modified tests → [references/testing.md](references/testing.md)

## 4. Fresh-Context Review (Medium & Large Changes)
Reviewing your own code in the same context carries confirmation bias.
- **If subagents are available**: Delegate a read-only review to a fresh-context subagent (e.g., `reviewer` or `research` agent). Pass ONLY:
  1. The goal or `spec.md` path,
  2. The diff / list of changed files,
  3. Instruction to report real defects (correctness, edge cases, security, regressions) with file + line references and skip style nitpicks.
- **If subagents are unavailable**: Do a deliberate adversarial pass — assume the diff contains at least one subtle bug or missing edge case and look for it.

Fix any real findings (🔴 Must Fix) inside the autonomous execute loop, then re-run checks.

## 5. Report Concisely
Do **not** generate a ceremony `review.md` file unless explicitly requested. Report to the user:
- Exact verification commands run and their outcomes
- Remaining risks, trade-offs, or `lazy-dev:` ceilings (if any)
- Suggested Conventional Commit message when ready to commit

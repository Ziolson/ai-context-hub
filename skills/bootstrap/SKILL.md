---
name: bootstrap
description: >
  Initialize a new repository or retrofit an existing one with a fast,
  deterministic agent verification harness (test, lint, typecheck, build
  commands, local AGENTS.md project map, and optional quality hooks).
---

# Bootstrap (Project Harness Setup)

Give coding agents fast, deterministic feedback loops from day one. Works for both greenfield repos and existing repos missing a clear harness.

## 1. Detect Mode
- **Empty / New repo**: Run a short `align` pass first (product goal, MVP boundary, stack, DB, deployment) — every question with a concrete recommendation. Get confirmation before scaffolding.
- **Existing repo**: Inspect `package.json`, `Makefile`, `pyproject.toml`, `Cargo.toml`, `go.mod`, CI workflows, and existing docs to discover what already exists.

## 2. Ensure Fast Verification & Run Commands
Every project should expose predictable, single-command checks (via `package.json` scripts, `Makefile`, or `Taskfile`):
- `test` (plus a fast targeted unit test command if the full suite is slow)
- `lint` / `format`
- `typecheck` (for typed languages)
- `build` (if compiled/bundled)
- `dev` / smoke check (how an agent can actually run the app or hit an endpoint/UI to verify behavior end-to-end)

For greenfield repos, scaffold the minimal idiomatic project layout, `.gitignore`, `.env.example`, linter/formatter, and at least one real passing smoke test. Do not over-engineer folders or layers the project does not need yet.

## 3. Write a Lean Project-Local `AGENTS.md` (Under 60 Lines)
Create or update the project-specific section of `AGENTS.md` (or `CLAUDE.md`) with **only facts an agent cannot see by reading the code**:
- **Verification & run commands**: Exact commands to run targeted tests, full tests, lint, typecheck, build, and local smoke checks.
- **Hidden invariants & external constraints**: Facts invisible in source code (e.g., external legacy consumers, tenant scoping rules, env prerequisites, generated files not to edit by hand).

Do **not** write folder-structure descriptions, tech-stack summaries, or generic engineering textbooks — agents read the repo directly and prose maps quickly go stale.

## 4. Wire Deterministic Gates (Optional — Propose First)
If useful for the project, offer to configure:
- Local pre-commit / lint-staged checks or CI workflow running the same verification script as local checks.
- Tool harness: commit `.ai-hub-verify` (so Claude Code's `stop-verify.sh` hook validates changes before stopping) and review `.claude/settings.json` `permissions.deny` rules for irreversible project commands (e.g., deploy, publish, destructive DB scripts).

## 5. Verify Clean Run
Run the install, lint, typecheck, test, build, and smoke commands yourself and confirm every one passes cleanly before finishing.

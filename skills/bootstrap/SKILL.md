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

## 2. Ensure Fast Verification Commands
Every project should expose predictable, single-command checks (via `package.json` scripts, `Makefile`, or `Taskfile`):
- `test` (plus a fast targeted unit test command if the full suite is slow)
- `lint` / `format`
- `typecheck` (for typed languages)
- `build` (if compiled/bundled)

For greenfield repos, scaffold the minimal idiomatic project layout, `.gitignore`, `.env.example`, linter/formatter, and at least one real passing smoke test. Do not over-engineer folders or layers the project does not need yet.

## 3. Write a Lean Project-Local `AGENTS.md` (Under 60 Lines)
Create or update the project-specific section of `AGENTS.md` (or `CLAUDE.md`) with **only facts an agent cannot guess instantly**:
- **Verification commands**: Exact commands to run targeted tests, full tests, lint, typecheck, and build.
- **Architecture map**: 3–6 bullets pointing to key directories/entry points.
- **Project invariants & gotchas**: Non-obvious rules (e.g., tenant scoping, migration rules, env setup, generated files not to edit by hand).

Do **not** copy generic engineering textbooks into project `AGENTS.md`.

## 4. Wire Deterministic Gates (Optional — Propose First)
If useful for the project, offer to configure:
- Local pre-commit / lint-staged checks or CI workflow running the verification commands.
- Tool hooks: e.g., create `.ai-hub-verify` in repo root containing the single fast verification command (such as `npm run typecheck && npm test`) so Claude Code's `stop-verify.sh` hook automatically validates changes before stopping.

## 5. Verify Clean Run
Run the install, lint, typecheck, test, and build commands yourself and confirm every one passes cleanly before finishing.

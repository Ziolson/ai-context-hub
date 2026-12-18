---
name: bootstrap
description: >
  Initialize a new repository or retrofit an existing one with a fast,
  deterministic agent verification harness (shared verify script for local hook
  and CI, lean project AGENTS.md, and CODEOWNERS / deny gates) in any language.
---

# Bootstrap (Project Harness Setup)

Give coding agents fast, deterministic feedback loops from day one — regardless of language, framework, or deployment target.

## 1. Detect Mode
- **Empty / New repo**: Run a short `align` pass first (goal, MVP boundary, stack, target environment) — every question with a concrete recommendation. Get confirmation before scaffolding.
- **Existing repo**: Inspect build/project manifests (`Makefile`, `Taskfile`, `CMakeLists.txt`, `Cargo.toml`, `go.mod`, `pom.xml`/`build.gradle`, `Package.swift`, `pyproject.toml`, `package.json`, CI workflows) to discover existing commands.

## 2. Create One Shared Verification Script
Expose predictable single-command checks and unify them behind **one entry point** (e.g. `scripts/check.sh` or a build-tool target) covering:
- Build / compile / static or type checks
- Linter / formatter check
- Fast test suite (plus a targeted test command if the full suite is slow)
- Optional local smoke check (running the binary, CLI, server, or UI end-to-end)

Use that **exact same command** in both `.ai-hub-verify` (local Stop hook) and CI so local verification and CI never drift apart.

For greenfield repos, scaffold the minimal idiomatic layout, `.gitignore`, `.env.example` (if env vars are used), static checks, and at least one real passing smoke test.

## 3. Write a Lean Project-Local `AGENTS.md` (Under 60 Lines)
Record **only facts an agent cannot see by reading the code**:
- **Verification & run commands**: Exact commands for targeted tests, full check script, build, and local smoke run.
- **Hidden invariants & external constraints**: External callers/consumers, non-obvious protocol or data invariants, env prerequisites, or generated files not to edit by hand.

Do not write folder trees, tech-stack summaries, or generic coding guidelines — agents read the repo directly and prose descriptions quickly go stale.

## 4. Wire Deterministic Gates (Optional — Propose First)
Propose configuring:
- **CI workflow** running the same shared verification script on every PR, paired with branch protection on `main`.
- **`.github/CODEOWNERS`** (or VCS equivalent) protecting `.ai-hub-verify`, `.claude/`, CI workflows, and test/linter configs so check changes always require human review.
- **Claude harness**: commit `.ai-hub-verify` and add any project-specific irreversible commands (deploy, publish, destructive migrations) to `.claude/settings.json` `permissions.deny`.

## 5. Verify Clean Run
Run the shared verification script and smoke check yourself and confirm everything passes cleanly before finishing.

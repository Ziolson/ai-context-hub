---
name: bootstrap
description: >
  Initialize a new repository or retrofit an existing one with fast local
  verification, server-side CI/CODEOWNERS guardrails, lean project AGENTS.md,
  and optional Claude harness configs in any language or stack.
---
<!-- managed-by: ai-context-hub -->

# Bootstrap (Project Harness Setup)

Give coding agents fast, deterministic feedback loops from day one — regardless of language, framework, or deployment target.

## 1. Detect Mode
- **Empty / New repo**: Run a short `align` pass first (goal, MVP boundary, stack, target environment) — every question with a concrete recommendation. Get confirmation before scaffolding.
- **Existing repo**: Inspect build/project manifests (`Makefile`, `Taskfile`, `CMakeLists.txt`, `Cargo.toml`, `go.mod`, `pom.xml`/`build.gradle`, `Package.swift`, `pyproject.toml`, `package.json`, CI workflows) to discover existing commands.

## 2. Create Fast Local Check vs. Full CI Check
Expose predictable single-command entry points (e.g., `scripts/check.sh` or build-tool targets):
- **Fast incremental check (<60 s)** for `.ai-hub-verify`: static/type check, linter, and fast unit/smoke tests so compiled stacks (C++, Swift, Gradle, Rust) stay well inside the 120 s Stop hook timeout.
- **Full verification suite** for CI: full build, integration/end-to-end tests, and security/dependency checks.
- **Run / smoke command**: how an agent can launch or exercise the binary, CLI, server, or UI end-to-end.

For greenfield repos, scaffold the minimal idiomatic layout, `.gitignore`, `.env.example` (if env vars are used), static checks, and at least one real passing smoke test.

## 3. Write a Lean Project-Local `AGENTS.md` (Under 60 Lines)
Record **only facts an agent cannot see by reading the code**:
- **Verification & run commands**: Exact commands for targeted tests, fast check, full suite, build, and local smoke run.
- **Hidden invariants & external constraints**: External callers/consumers, non-obvious protocol or data invariants, env prerequisites, or generated files not to edit by hand.

Do not write folder trees, tech-stack summaries, or generic coding guidelines — agents read the repo directly and prose descriptions quickly go stale.

## 4. Set Up Universal Server-Side Guardrails (Standard for All Tools)
Local deny rules and Stop hooks exist only in Claude Code; for **Antigravity, Codex, and Cursor / Grok Build**, the server is the primary hard guardrail. Configure by default:
- **CI workflow** running the full verification suite as a required check on every PR, paired with **branch protection** on `main` (blocks direct pushes and unverified merges).
- **`.github/CODEOWNERS`** (or VCS equivalent) protecting `.ai-hub-verify`, `.ai-hub-protected`, `.claude/`, CI workflows, build manifests, and test/linter configs.

## 5. Optional Claude Code Local Harness (Human-Owned Step)
Because the Claude harness intentionally blocks agents from editing `.ai-hub-verify`, `.ai-hub-protected`, and `.claude/**` (and `stop-verify.sh` rejects control files added mid-session), **do not write or commit these files yourself** when hooks are active. Instead, draft their exact contents in chat and ask the user to save and commit them before the next session:
- `.ai-hub-verify` — pointing to the fast incremental check (<60 s).
- `.ai-hub-protected` *(optional)* — globs **strictly for pure check/linter/CI config files** (e.g., `.github/workflows/**`, `scripts/check.sh`, linter/test configs — do *not* list daily-edited build manifests like `CMakeLists.txt`, `Cargo.toml`, or `pom.xml`; protect those with `CODEOWNERS`).
- Any project-specific irreversible commands (deploy, publish, destructive migrations) to append to `.claude/settings.json` `permissions.deny`.

## 6. Verify Clean Run
Run the fast check, full suite (if local), and smoke check yourself and confirm everything passes cleanly before finishing.

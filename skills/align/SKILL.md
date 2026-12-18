---
name: align
description: >
  Fast, recommendation-driven discovery and scoping before coding. Use when
  requirements are ambiguous, trade-offs matter, or starting a Large
  multi-session feature that needs a lean spec.md and living progress.md.
---
<!-- managed-by: ai-context-hub -->

# Align (Discovery & Lean Scoping)

Clarify intent quickly without bureaucracy. Scale output to task size.

## 1. Read the Codebase First
Before asking a single question, inspect the relevant files, existing patterns, data models, and tests. Never ask the user facts you can verify from the repository.

## 2. Ask Only High-Leverage Questions
- Group questions into short thematic blocks (max 3–5 questions total).
- **Mandatory recommendation**: Every question MUST include a concrete recommended default with brief rationale so the user can reply "go with defaults" or override specific items.
- Focus on: user-visible behavior, edge cases, invariants, trade-offs, and explicit out-of-scope boundaries.

Example:
> **Auth mechanism**: Should this endpoint accept JWT bearer tokens or API keys?
> **Recommendation**: Reuse the existing `verifyJwt` middleware in `src/auth/` — it already handles tenant scoping and avoids introducing a second auth path.

## 3. Produce Output Scaled to Tier

### Medium Task (Single-Session Feature / Multi-File Change)
- Summarize the agreed scope in **3–5 bullets in chat** (goal, key files/slices, verification plan, out of scope).
- Do **not** create markdown spec files unless the user explicitly asks for them.
- Once confirmed, transition immediately to the `implement` skill.

### Large Task (Architectural / Cross-Cutting / Multi-Session)
Create a minimal feature folder `docs/features/<kebab-case-slug>/` using the bundled templates:
- `spec.md` — follow [references/spec.md](references/spec.md). Focus on **invariants** and **executable acceptance criteria**, not boilerplate prose.
- `progress.md` — follow [references/progress.md](references/progress.md). Living execution log so any fresh session or compacted context can resume immediately.
- `adr-<nnn>-<title>.md` (optional) — follow [references/adr.md](references/adr.md) only when locking in a hard-to-reverse architectural decision.

Present the draft, get explicit confirmation on the scope/invariants, then switch to `implement`.

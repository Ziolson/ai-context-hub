# AI Context Hub

Personal, lightweight agent harness and operating loop for AI-assisted coding (**Antigravity**, **Claude Code**, **Codex**, and **Cursor / Grok Build**).

Built around **context minimalism + autonomous verification loops** instead of heavy manual waterfall ceremonies.

---

## Core Loop

```text
Orient (read code + find verify commands)
  → Align (only if ambiguous/risky — questions always include recommendations)
  → Execute Loop (autonomous: edit → test/lint/typecheck → read error → fix → repeat)
  → Verify (diff audit + domain failure-mode checklists + fresh-context review)
  → Capture (turn recurring bugs/quirks into deterministic checks or 1-line rules)
```

Work scales to three tiers (**Small**, **Medium**, **Large**) — no spec/plan ceremony for routine fixes or single-session features.

---

## Repository Structure

```text
ai-context-hub/
├── core/
│   └── AGENTS.md                      # Always-on rules (<90 lines): loop, tiers, intent boundary, decision ladder, verification gate
├── skills/                            # Self-contained Agent Skills (portable, zero broken links)
│   ├── align/                         # Discovery with recommendations; lean spec/progress/ADR templates in references/
│   ├── implement/                     # Autonomous edit-verify-fix execution loop
│   ├── verify/                        # Diff audit, fresh-context review, LLM failure-mode checklists in references/
│   ├── bootstrap/                     # Set up project verification commands, lean local AGENTS.md, and hooks
│   └── capture/                       # Compound learning loop (test/lint first, 1-line rule last)
├── harness/
│   └── claude/
│       ├── agents/reviewer.md         # Fresh-context read-only reviewer subagent
│       ├── hooks/stop-verify.sh       # Opt-in Stop hook running .ai-hub-verify before Claude stops
│       └── settings.json              # Claude Code harness template (baseline permissions.deny + Stop hook)
├── scripts/
│   └── validate.sh                    # Automated validation suite (budgets, frontmatter, links, installer, hooks)
├── .ai-hub-verify                     # Dogfooding: this repo's own verification command
└── install.sh                         # Non-destructive, idempotent installer
```

---

## Usage

Run from your target project root (or pass `--target <dir>`):

```bash
# Install for a specific tool
/path/to/ai-context-hub/install.sh antigravity
/path/to/ai-context-hub/install.sh claude
/path/to/ai-context-hub/install.sh claude --with-hooks
/path/to/ai-context-hub/install.sh codex
/path/to/ai-context-hub/install.sh cursor

# Install Codex globally once for all projects (~/.codex/AGENTS.md + ~/.agents/skills/)
/path/to/ai-context-hub/install.sh codex --global

# Install all 4 tools at once (deduplicated via shared root AGENTS.md)
/path/to/ai-context-hub/install.sh all --with-hooks --target /path/to/project
```

### What Gets Installed

| Target | Installed Files | Behavior |
|--------|-----------------|----------|
| `antigravity` | `.agents/rules/ai-context-hub.md`, `.agents/skills/*` | Auto-discovered by Antigravity (skips `.agents/rules/ai-context-hub.md` if managed root `AGENTS.md` exists) |
| `claude` | `.claude/rules/ai-context-hub.md`, `.claude/skills/*`, `.claude/agents/reviewer.md`, starter `CLAUDE.md` (if absent) | Existing `CLAUDE.md` and `.claude/settings.json` are never overwritten |
| `codex` | Managed block in root `AGENTS.md`, `.agents/skills/*` | Updates only between `<!-- ai-context-hub:start/end -->` markers; preserves all project-specific content |
| `codex --global` | Managed block in `${CODEX_HOME:-$HOME/.codex}/AGENTS.md`, `$HOME/.agents/skills/*` | Machine-wide Codex setup without adding files to repositories |
| `cursor` | `.cursor/rules/ai-context-hub.mdc` (`alwaysApply: true`), `.cursor/skills/*` | Self-contained, zero broken `@` paths (skips `.mdc` if managed root `AGENTS.md` exists) |
| `all` | Root `AGENTS.md` + `CLAUDE.md` (`@AGENTS.md`) + `.agents/skills/*`, `.cursor/skills/*`, `.claude/skills/*`, `.claude/agents/reviewer.md` | Single shared `AGENTS.md` feeds Codex, Antigravity, Cursor / Grok Build (Agents Window + Terminal UI), and Claude Code with zero double-loading |

### Opt-In Claude Code Harness (`--with-hooks`)

When installed with `--with-hooks` (and `.claude/settings.json` does not already exist), the installer configures:
1. **Baseline `permissions.deny` rules** for secrets and irreversible actions (`.env`, `.env.local`, `git * --hard*`, `git checkout -- *`, `git restore *`, `git clean *`, `git stash drop *`, `gh pr merge *`, `gh api *merge*`).
2. **Deterministic `Stop` hook** — commit a `.ai-hub-verify` file to your project root containing its fast verification command(s), for example:

```bash
npm run typecheck && npm test
```

Whenever the repo has uncommitted edits, Claude Code's `Stop` hook runs `.ai-hub-verify` automatically and feeds any failure output back into the agent loop (guarded by `stop_hook_active` to prevent infinite loops). Projects without `.ai-hub-verify` are unaffected.

> **Security note:** The hook rejects symlinks and refuses to run if `.ai-hub-verify` itself is untracked or modified in the working tree (preventing an agent from weakening its own gate mid-session). Only enable `--with-hooks` in repositories/branches whose committed `.ai-hub-verify` you trust.

---

## Validate This Repository

```bash
./scripts/validate.sh
```
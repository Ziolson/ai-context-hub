# AI Context Hub

Personal, language- and cloud-agnostic agent harness and operating loop for AI-assisted engineering (**Antigravity**, **Claude Code**, **Codex**, and **Cursor / Grok Build**).

Built around **context minimalism + autonomous verification loops + deterministic guardrails** for any stack (TypeScript, Java, Swift, C++, Rust, Go, Python, mobile, CLI, or backend).

---

## Core Loop

```text
Orient (read code + find verify commands)
  → Align (only if ambiguous/risky — questions always include recommendations)
  → Execute Loop (autonomous: edit → build/test/lint → read error → fix → repeat)
  → Verify (diff audit + universal failure-mode checklists + fresh-context review on >3 files / >100 lines / high-risk areas)
  → Capture (turn recurring bugs/quirks into deterministic checks or 1-line rules)
```

Work scales to three tiers (**Small**, **Medium**, **Large**) — no spec/plan ceremony for routine fixes or single-session features.

---

## Repository Structure

```text
ai-context-hub/
├── core/
│   └── AGENTS.md                      # Always-on rules (<90 lines): loop, tiers, intent boundary, decision ladder, verification gate
├── skills/                            # Self-contained Agent Skills (portable, stack-agnostic, zero broken links)
│   ├── align/                         # Discovery with recommendations; lean spec/progress/ADR templates in references/
│   ├── implement/                     # Autonomous edit-verify-fix loop (behavior/E2E & property-based testing)
│   ├── verify/                        # Diff audit, fresh-context review, universal checklists (services-and-data, ui, security, testing)
│   ├── bootstrap/                     # Shared check script for local hook & CI, lean local AGENTS.md, CODEOWNERS
│   └── capture/                       # Compound learning loop (deterministic check first, 1-line rule last)
├── harness/
│   └── claude/
│       ├── agents/reviewer.md         # Fresh-context read-only reviewer subagent (disallowedTools + max 5 minor items)
│       ├── hooks/session-start.sh     # Records per-session base HEAD (worktree-safe) so committed edits are verified too
│       ├── hooks/stop-verify.sh       # Opt-in Stop hook running .ai-hub-verify (3-attempt retry loop + metrics log)
│       └── settings.json              # Claude Code harness template (baseline permissions.deny + SessionStart/Stop hooks)
├── scripts/
│   └── validate.sh                    # Automated validation suite (budgets, frontmatter, links, installer, hooks)
├── .ai-hub-verify                     # Dogfooding: this repo's own verification command
└── install.sh                         # Non-destructive, idempotent installer (safe v1 cleanup + settings.json merge)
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
| `claude` | `.claude/rules/ai-context-hub.md`, `.claude/skills/*`, `.claude/agents/reviewer.md`, starter `CLAUDE.md` (if absent) | Existing `CLAUDE.md` is never overwritten; `--with-hooks` merges into existing `.claude/settings.json` |
| `codex` | Managed block in root `AGENTS.md`, `.agents/skills/*` | Updates only between `<!-- ai-context-hub:start/end -->` markers; preserves all project-specific content |
| `codex --global` | Managed block in `${CODEX_HOME:-$HOME/.codex}/AGENTS.md`, `$HOME/.agents/skills/*` | Machine-wide Codex setup without adding files to repositories |
| `cursor` | `.cursor/rules/ai-context-hub.mdc` (`alwaysApply: true`), `.cursor/skills/*` | Self-contained, zero broken `@` paths (skips `.mdc` if managed root `AGENTS.md` exists) |
| `all` | Root `AGENTS.md` + `CLAUDE.md` (`@AGENTS.md`) + `.agents/skills/*`, `.cursor/skills/*`, `.claude/skills/*`, `.claude/agents/reviewer.md` | Single shared `AGENTS.md` feeds Codex, Antigravity, Cursor / Grok Build (Agents Window + Terminal UI), and Claude Code with zero double-loading |

### Opt-In Claude Code Harness (`--with-hooks`)

When installed with `--with-hooks`, the installer copies `.claude/hooks/session-start.sh` and `.claude/hooks/stop-verify.sh` and merges the baseline configuration into `.claude/settings.json` (preserving any existing settings):

1. **Baseline `permissions.deny` rules** for harness protection (`.ai-hub-verify`, `.claude/**`), secret env files (`**/.env`, `**/.env.local`, `**/.env.production*`, `**/.env.staging*`, `**/.env.development*`, `**/.env.secret*` — leaving `.env.example` readable), and irreversible git/PR commands (`git * --hard*`, `git checkout .`, `git checkout -- *`, `git checkout -f*`, `git restore *`, `git switch --discard-changes*`, `git clean *`, `git stash drop *`, `git branch -D *`, force pushes, pushes to `main`/`master`, `gh pr merge *`).
2. **Deterministic `SessionStart` + `Stop` verification loop** — commit a `.ai-hub-verify` file to your project root pointing to the same check script used in CI, for example:

```bash
./scripts/check.sh
```

Whenever the session introduced uncommitted edits **or new commits since `SessionStart`**, `stop-verify.sh` runs `.ai-hub-verify` automatically. On failure it feeds real error output back into the agent loop for up to **3 retry attempts** (`AI_HUB_MAX_VERIFY_ATTEMPTS`), resets the counter on a green run, logs outcomes to `<git-dir>/ai-hub/metrics.log`, and surfaces an explicit RED warning if retries are exhausted. Projects without `.ai-hub-verify` are unaffected.

> **Security boundaries:**
> - `stop-verify.sh` rejects symlinks and blocks if `.ai-hub-verify` was added or modified either in the working tree or in a commit made during the current session. Only enable `--with-hooks` in repositories/branches whose committed `.ai-hub-verify` you trust.
> - `Read` deny rules block the `Read` tool and simple commands like `cat .env`, but wildcards (`cat .env*`), `grep -r`, `source .env`, or test/build scripts can still access local files unless **OS-level sandboxing (`/sandbox`)** is enabled in your machine-local `~/.claude/settings.json`.
> - Protect `main` with VCS branch protection and `CODEOWNERS` on `.ai-hub-verify`, `.claude/`, CI workflows, and test/linter configs.

---

## Validate This Repository

```bash
./scripts/validate.sh
```
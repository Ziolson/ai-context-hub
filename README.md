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
├── skills/                            # Self-contained Agent Skills (portable, stack-agnostic, managed-by guarded)
│   ├── align/                         # Discovery with recommendations; lean spec/progress/ADR templates in references/
│   ├── implement/                     # Autonomous edit-verify-fix loop (behavior/E2E & property-based testing)
│   ├── verify/                        # Diff audit, fresh-context review, universal checklists (services-and-data, ui, security, testing)
│   ├── bootstrap/                     # Fast local check vs full CI, branch protection/CODEOWNERS, lean local AGENTS.md
│   └── capture/                       # Compound learning loop (deterministic check first, 1-line rule last)
├── harness/
│   └── claude/
│       ├── agents/reviewer.md         # Fresh-context read-only reviewer subagent (disallowedTools + max 5 minor items)
│       ├── hooks/session-start.sh     # Records per-session base HEAD (worktree-safe; preserved across compact/resume)
│       ├── hooks/stop-verify.sh       # Opt-in Stop hook: .ai-hub-protected + .ai-hub-verify + state cache + red-ack + metrics
│       └── settings.json              # Claude Code harness template (baseline permissions.deny + SessionStart/Stop hooks)
├── scripts/
│   └── validate.sh                    # Automated validation suite (budgets, frontmatter, links, installer, hooks)
├── .ai-hub-verify                     # Dogfooding: this repo's own verification command
└── install.sh                         # Non-destructive, idempotent installer (safe v1 cleanup, skill guards, settings.json merge)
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
| `claude` | `.claude/rules/ai-context-hub.md`, `.claude/skills/*`, `.claude/agents/reviewer.md`, starter `CLAUDE.md` (if absent) | Existing `CLAUDE.md` is preserved; `--with-hooks` merges into existing `.claude/settings.json` |
| `codex` | Managed block in root `AGENTS.md`, `.agents/skills/*` | Updates only between `<!-- ai-context-hub:start/end -->` markers; preserves all project-specific content |
| `codex --global` | Managed block in `${CODEX_HOME:-$HOME/.codex}/AGENTS.md`, `$HOME/.agents/skills/*` | Machine-wide Codex setup without adding files to repositories |
| `cursor` | `.cursor/rules/ai-context-hub.mdc` (`alwaysApply: true`), `.cursor/skills/*` | Self-contained, zero broken `@` paths (skips `.mdc` if managed root `AGENTS.md` exists) |
| `all` | Root `AGENTS.md` + `CLAUDE.md` (`@AGENTS.md`) + `.agents/skills/*`, `.cursor/skills/*`, `.claude/skills/*`, `.claude/agents/reviewer.md` | Single shared `AGENTS.md` feeds Codex, Antigravity, Cursor / Grok Build (Agents Window + Terminal UI), and Claude Code with zero double-loading |

> **User-authored skill safety:** Every hub skill carries `<!-- managed-by: ai-context-hub -->`. Re-running `install.sh` never overwrites an existing skill directory (even one named `verify` or `implement`) that lacks this marker.

---

## Guardrail Architecture (Universal vs. Claude Code Local)

1. **Universal Server-Side Gate (All 4 Tools — Primary Hard Guardrail):**
   - Local deny rules and Stop hooks exist only in Claude Code. For **Antigravity, Codex, and Cursor / Grok Build**, enforce quality and safety on the VCS server: **required CI running the full suite**, **branch protection on `main`** (the only complete defense against bare `git push` to `main`), and **`CODEOWNERS`** on `.ai-hub-verify`, `.ai-hub-protected`, `.claude/`, CI workflows, build manifests, and test/linter configs.

2. **Opt-In Claude Code Local Harness (`--with-hooks`):**
   - Copies `.claude/hooks/session-start.sh` and `.claude/hooks/stop-verify.sh` and merges baseline rules into `.claude/settings.json`:
   - **Baseline `permissions.deny`:** protects `.ai-hub-verify`, `.ai-hub-protected`, and `.claude/**`; blocks secret files (`**/.env`, `**/.env.local`, `**/.env.production*`, `**/.env.staging*`, `**/.env.development*`, `**/.env.secret*`, `**/*.pem`, `**/*.key`, `**/*.p12`, `**/*.pfx`, `**/*.jks`, `**/id_rsa*`, `**/id_ed25519*`, `**/*.tfvars`, `**/.npmrc`, `**/.pypirc`, `**/.netrc`, `**/kubeconfig*`, `**/*credentials*.{json,yaml,yml}`, `**/*secret*.{json,yaml,yml}` — while leaving `.env.example` and source code readable); and blocks destructive git/PR commands.
   - **Fast incremental `.ai-hub-verify` (<60 s):** commit a one-or-more-line command in `.ai-hub-verify` (e.g., `./scripts/check-fast.sh`) while CI runs the full slow suite. `stop-verify.sh` runs on uncommitted edits **and** commits since `SessionStart`, caches the last-green state fingerprint (so follow-up Q&A turns skip redundant rebuilds), allows up to **3 retry attempts** (`AI_HUB_MAX_VERIFY_ATTEMPTS`), and records `red-acknowledged` after retry exhaustion so subsequent conversational questions respect Intent Boundary while reminding you the tree is still RED. Outcomes are logged to `<git-dir>/ai-hub/metrics.log`.
   - **Optional `.ai-hub-protected`:** commit one glob per line for **pure check/linter/CI config files** (e.g. `.github/workflows/**`, `scripts/check.sh`, linter configs) to block accidental mid-session edits regardless of stack. Avoid listing daily-edited build manifests (`CMakeLists.txt`, `Cargo.toml`, `pom.xml`) — protect those via `CODEOWNERS`.
   - **Human-owned harness setup & intentional edits:** Because `--with-hooks` intentionally blocks agents from writing `.ai-hub-verify`, `.ai-hub-protected`, and `.claude/**`, let `bootstrap` draft their contents and save/commit them yourself before the next session. If you explicitly ask an agent to edit a file listed in `.ai-hub-protected`, `stop-verify.sh` warns once without telling the agent to revert your requested change, then hands back control so you can review the diff, commit it yourself, and start a fresh session.

> **Security boundaries:**
> - Both `.ai-hub-verify` and `.ai-hub-protected` are protected against symlinks, directories, gitignored untracked files, and working-tree or committed changes/deletions during the session. Only enable `--with-hooks` in repos/branches whose committed control files you trust.
> - `Read` deny rules block the `Read` tool and simple commands like `cat .env`, but wildcards (`cat .env*`), `grep -r`, `source .env`, or test/build scripts can still read local files unless **OS-level sandboxing (`/sandbox`)** is enabled in your machine-local `~/.claude/settings.json`.

---

## Validate This Repository

```bash
./scripts/validate.sh
```
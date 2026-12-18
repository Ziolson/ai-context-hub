#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

# Automated verification suite for ai-context-hub.
# Verifies rule budgets, skill frontmatter, relative links, shell/JSON syntax,
# end-to-end installer behavior (all 4 tools, Codex global, safe v1 cleanup,
# settings.json merge), and SessionStart/Stop hook logic (commits, retries,
# tampering, worktrees, per-session isolation).

resolve_script_dir() {
  local src="$1"
  while [ -L "$src" ]; do
    local dir
    dir="$(cd -- "$(dirname -- "$src")" && pwd)"
    src="$(readlink "$src")"
    case "$src" in
      /*) ;;
      *) src="$dir/$src" ;;
    esac
  done
  cd -- "$(dirname -- "$src")" && pwd
}

HUB_DIR="$(cd -- "$(resolve_script_dir "$0")/.." && pwd)"
FAILURES=0

pass() { echo "  [PASS] $1"; }
fail() { echo "  [FAIL] $1" >&2; FAILURES=$((FAILURES + 1)); }

echo "1. Checking core rule budget..."
CORE_LINES="$(wc -l < "$HUB_DIR/core/AGENTS.md" | tr -d ' ')"
if [ "$CORE_LINES" -le 90 ]; then
  pass "core/AGENTS.md is $CORE_LINES lines (<= 90)"
else
  fail "core/AGENTS.md is $CORE_LINES lines (exceeds 90-line budget)"
fi

echo "2. Checking shell & JSON syntax..."
for sh_file in \
  "$HUB_DIR/install.sh" \
  "$HUB_DIR/harness/claude/hooks/session-start.sh" \
  "$HUB_DIR/harness/claude/hooks/stop-verify.sh" \
  "$HUB_DIR/scripts/validate.sh"; do
  if bash -n "$sh_file"; then
    pass "bash -n ${sh_file#"$HUB_DIR/"}"
  else
    fail "syntax error in ${sh_file#"$HUB_DIR/"}"
  fi
done

if python3 - "$HUB_DIR/harness/claude/settings.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
deny = data.get("permissions", {}).get("deny", [])
hooks = data.get("hooks", {})
required_deny = [
    "Edit(.ai-hub-verify)",
    "Write(.ai-hub-verify)",
    "Edit(.ai-hub-protected)",
    "Write(.ai-hub-protected)",
    "Edit(.claude/**)",
    "Write(.claude/**)",
    "Read(**/.env)",
    "Read(**/.env.local)",
    "Read(**/*.pem)",
    "Read(**/*.key)",
    "Read(**/*.p12)",
    "Read(**/id_rsa*)",
    "Read(**/*.tfvars)",
    "Read(**/.npmrc)",
    "Read(**/kubeconfig*)",
    "Read(**/*credentials*.json)",
    "Read(**/*secret*.yaml)",
    "Bash(git push --force*)",
    "Bash(git push origin main*)",
    "Bash(git branch -D *)",
    "Bash(git checkout .)",
    "Bash(git stash drop)",
    "Bash(gh pr merge)",
    "Bash(gh pr merge *)",
]
for item in required_deny:
    assert item in deny, f"missing deny rule: {item}"
for forbidden in ("Read(**/.env*)", "Read(**/*secret*)", "Read(**/*credentials*)"):
    assert forbidden not in deny, f"overly broad deny rule would block source/.env.example: {forbidden}"
assert len(hooks.get("SessionStart", [])) >= 1, "missing SessionStart hook"
assert len(hooks.get("Stop", [])) >= 1, "missing Stop hook"
PY
then
  pass "harness/claude/settings.json is valid JSON with hardened deny rules and SessionStart/Stop hooks"
else
  fail "harness/claude/settings.json missing required deny rules or hooks"
fi

echo "3. Checking skill frontmatter & budgets..."
SKILL_COUNT=0
for skill_dir in "$HUB_DIR"/skills/*; do
  [ -d "$skill_dir" ] || continue
  SKILL_COUNT=$((SKILL_COUNT + 1))
  skill_name="$(basename "$skill_dir")"
  skill_file="$skill_dir/SKILL.md"

  if [ ! -f "$skill_file" ]; then
    fail "Missing $skill_file"
    continue
  fi

  if [ "$(head -n 1 "$skill_file")" != "---" ]; then
    fail "skills/$skill_name/SKILL.md must start with YAML frontmatter '---' on line 1"
    continue
  fi

  fm_name="$(awk '/^---$/{c++; next} c==1 && /^name:/{sub(/^name:[[:space:]]*/, ""); print; exit}' "$skill_file")"
  if [ "$fm_name" = "$skill_name" ]; then
    pass "skills/$skill_name/SKILL.md frontmatter name matches directory"
  else
    fail "skills/$skill_name/SKILL.md frontmatter name ('$fm_name') != directory ('$skill_name')"
  fi

  if awk '/^---$/{c++; next} c==1 && /^description:/{found=1} END{exit !found}' "$skill_file"; then
    pass "skills/$skill_name/SKILL.md has description"
  else
    fail "skills/$skill_name/SKILL.md missing description in frontmatter"
  fi

  if tr -d '\r' < "$skill_file" | grep -qxF "<!-- managed-by: ai-context-hub -->"; then
    pass "skills/$skill_name/SKILL.md carries managed-by marker"
  else
    fail "skills/$skill_name/SKILL.md missing '<!-- managed-by: ai-context-hub -->' marker"
  fi

  skill_lines="$(wc -l < "$skill_file" | tr -d ' ')"
  if [ "$skill_lines" -le 100 ]; then
    pass "skills/$skill_name/SKILL.md is $skill_lines lines (<= 100)"
  else
    fail "skills/$skill_name/SKILL.md is $skill_lines lines (exceeds 100-line budget)"
  fi
done

if [ "$SKILL_COUNT" -lt 5 ]; then
  fail "Expected at least 5 skills, found $SKILL_COUNT"
fi

echo "4. Checking relative markdown links..."
python3 - "$HUB_DIR" <<'PY' || FAILURES=$((FAILURES + 1))
import os, re, sys

hub_dir = sys.argv[1]
roots = [os.path.join(hub_dir, d) for d in ("core", "skills", "harness")]
md_files = []
readme = os.path.join(hub_dir, "README.md")
if os.path.isfile(readme):
    md_files.append(readme)

for r in roots:
    for dirpath, _, filenames in os.walk(r):
        for fn in filenames:
            if fn.endswith(".md"):
                md_files.append(os.path.join(dirpath, fn))

link_re = re.compile(r'\[[^\]]+\]\(([^)]+)\)')
broken = []
for path in sorted(md_files):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    text = re.sub(r'```.*?```', '', text, flags=re.S)
    for m in link_re.finditer(text):
        target = m.group(1).strip()
        if target.startswith(("http://", "https://", "#", "mailto:")):
            continue
        target_path = target.split("#", 1)[0]
        if not target_path:
            continue
        resolved = os.path.normpath(os.path.join(os.path.dirname(path), target_path))
        if not os.path.exists(resolved):
            broken.append((os.path.relpath(path, hub_dir), target))

if broken:
    for src, tgt in broken:
        print(f"  [FAIL] Broken link in {src}: {tgt}", file=sys.stderr)
    sys.exit(1)
print(f"  [PASS] Checked {len(md_files)} markdown files — zero broken relative links")
PY

echo "5. Testing install.sh end-to-end (all 4 tools, safe v1 cleanup, settings merge, Codex global)..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 5a. Full 'all --with-hooks' via symlink into a path with spaces + mix of v1 artifacts AND custom user files
SPACE_DIR="$TMP_DIR/my project dir"
mkdir -p \
  "$SPACE_DIR/.agents/docs/workflows" \
  "$SPACE_DIR/.agents/skills/spec-driven-dev" \
  "$SPACE_DIR/.agents/skills/code-review" \
  "$SPACE_DIR/.claude/docs/workflows" \
  "$SPACE_DIR/.cursor/context/docs/workflows" \
  "$SPACE_DIR/.cursor/rules"

# Genuine v1 hub artifacts (should be cleaned up)
echo "# Spec-Driven Development (SDD)" > "$SPACE_DIR/.agents/docs/workflows/spec-driven-development.md"
echo "Read docs/workflows/spec-driven-development.md" > "$SPACE_DIR/.agents/AGENTS.md"
echo "Read .agents/docs/workflows/spec-driven-development.md" > "$SPACE_DIR/.agents/skills/spec-driven-dev/SKILL.md"
echo "# Spec-Driven Development (SDD)" > "$SPACE_DIR/.claude/docs/workflows/spec-driven-development.md"
echo "# Spec-Driven Development (SDD)" > "$SPACE_DIR/.cursor/context/docs/workflows/spec-driven-development.md"
echo "Follow @.cursor/context/rules/global-rules.md" > "$SPACE_DIR/.cursor/rules/global-rules.mdc"

# Custom user-authored files with popular names (MUST NOT be deleted!)
echo "# My Custom Team Code Review Skill" > "$SPACE_DIR/.agents/skills/code-review/SKILL.md"
echo "# My Custom Backend Rule" > "$SPACE_DIR/.cursor/rules/backend.mdc"

ln -s "$HUB_DIR/install.sh" "$TMP_DIR/ai-hub-link"
"$TMP_DIR/ai-hub-link" all --with-hooks --target "$SPACE_DIR" >/dev/null

for expected in \
  "AGENTS.md" \
  ".agents/skills/align/SKILL.md" \
  ".agents/skills/align/references/spec.md" \
  ".agents/skills/verify/SKILL.md" \
  ".agents/skills/verify/references/services-and-data.md" \
  ".agents/skills/verify/references/ui.md" \
  ".agents/skills/verify/references/security.md" \
  ".claude/skills/implement/SKILL.md" \
  ".claude/agents/reviewer.md" \
  ".claude/hooks/session-start.sh" \
  ".claude/hooks/stop-verify.sh" \
  ".claude/settings.json" \
  "CLAUDE.md" \
  ".cursor/skills/capture/SKILL.md"; do
  if [ -f "$SPACE_DIR/$expected" ]; then
    pass "Installed $expected (via symlink into path with spaces)"
  else
    fail "Missing installed file: $expected"
  fi
done

# Verify zero duplicate always-on rules in 'all' mode
for dup in \
  ".agents/rules/ai-context-hub.md" \
  ".cursor/rules/ai-context-hub.mdc" \
  ".claude/rules/ai-context-hub.md"; do
  if [ ! -e "$SPACE_DIR/$dup" ]; then
    pass "Deduplicated $dup in 'all' mode (covered by root AGENTS.md)"
  else
    fail "Duplicate rule file found in 'all' mode: $dup"
  fi
done

if grep -qxF "@AGENTS.md" "$SPACE_DIR/CLAUDE.md"; then
  pass "CLAUDE.md imports shared @AGENTS.md in 'all' mode"
else
  fail "CLAUDE.md does not import @AGENTS.md in 'all' mode"
fi

# Verify genuine v1 artifacts were cleaned up AND custom files with common names survived
for legacy in ".agents/docs" ".agents/AGENTS.md" ".agents/skills/spec-driven-dev" ".claude/docs" ".cursor/context" ".cursor/rules/global-rules.mdc"; do
  if [ ! -e "$SPACE_DIR/$legacy" ]; then
    pass "Cleaned up verified v1 artifact $legacy"
  else
    fail "Legacy v1 artifact still present: $legacy"
  fi
done

if grep -q "My Custom Team Code Review Skill" "$SPACE_DIR/.agents/skills/code-review/SKILL.md" \
  && grep -q "My Custom Backend Rule" "$SPACE_DIR/.cursor/rules/backend.mdc"; then
  pass "Preserved user-authored code-review/SKILL.md and backend.mdc (no signature match)"
else
  fail "Installer deleted user-authored files with common names"
fi

# Verify idempotent re-run refreshes managed block, preserves custom AGENTS.md/CLAUDE.md, and merges settings.json cleanly
chmod 644 "$SPACE_DIR/AGENTS.md"
python3 - "$SPACE_DIR/AGENTS.md" <<'PY'
import sys
p = sys.argv[1]
text = open(p, encoding="utf-8").read().replace("## 1. Core Agent Loop", "## STALE_MANAGED_LINE")
open(p, "w", encoding="utf-8").write(text)
PY
echo "CUSTOM_AGENTS_MARKER" >> "$SPACE_DIR/AGENTS.md"
echo "CUSTOM_CLAUDE_MARKER" >> "$SPACE_DIR/CLAUDE.md"
cat > "$SPACE_DIR/.claude/settings.json" <<'EOF'
{
  "customFlag": true,
  "permissions": {
    "allow": ["Bash(make test)"],
    "deny": ["Bash(deploy-prod *)"]
  },
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "echo user-stop-hook"
          }
        ]
      }
    ]
  }
}
EOF

"$HUB_DIR/install.sh" all --with-hooks --target "$SPACE_DIR" >/dev/null
# Run a second time to confirm merge idempotency (no duplicate deny entries or hooks)
"$HUB_DIR/install.sh" all --with-hooks --target "$SPACE_DIR" >/dev/null

AGENTS_MODE="$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$SPACE_DIR/AGENTS.md")"
if grep -q "CUSTOM_AGENTS_MARKER" "$SPACE_DIR/AGENTS.md" \
  && ! grep -q "STALE_MANAGED_LINE" "$SPACE_DIR/AGENTS.md" \
  && grep -q "## 1. Core Agent Loop" "$SPACE_DIR/AGENTS.md" \
  && [ "$(grep -cxF '<!-- ai-context-hub:start -->' "$SPACE_DIR/AGENTS.md")" -eq 1 ] \
  && [ "$(grep -cxF '<!-- ai-context-hub:end -->' "$SPACE_DIR/AGENTS.md")" -eq 1 ] \
  && [ "$AGENTS_MODE" = "0o644" ]; then
  pass "Re-run refreshed AGENTS.md managed block in-place, preserved custom content and 0644 mode"
else
  fail "Re-run failed to refresh AGENTS.md cleanly or altered mode ($AGENTS_MODE)"
fi

if grep -q "CUSTOM_CLAUDE_MARKER" "$SPACE_DIR/CLAUDE.md" && [ ! -e "$SPACE_DIR/.claude/rules/ai-context-hub.md" ]; then
  pass "Re-run preserved custom CLAUDE.md without re-introducing duplicate rule"
else
  fail "Re-run clobbered CLAUDE.md or re-introduced duplicate .claude/rules/ai-context-hub.md"
fi

if python3 - "$SPACE_DIR/.claude/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d.get("customFlag") is True
assert "Bash(make test)" in d["permissions"]["allow"]
deny = d["permissions"]["deny"]
assert "Bash(deploy-prod *)" in deny
assert "Edit(.ai-hub-verify)" in deny
assert "Read(**/.env)" in deny
assert len(deny) == len(set(deny)), "duplicate deny rules after idempotent re-run"
stop_cmds = [h["command"] for e in d["hooks"]["Stop"] for h in e.get("hooks", [])]
start_cmds = [h["command"] for e in d["hooks"]["SessionStart"] for h in e.get("hooks", [])]
assert "echo user-stop-hook" in stop_cmds
assert stop_cmds.count('"$CLAUDE_PROJECT_DIR"/.claude/hooks/stop-verify.sh') == 1
assert start_cmds.count('"$CLAUDE_PROJECT_DIR"/.claude/hooks/session-start.sh') == 1
PY
then
  pass "settings.json merge preserved user keys/hooks, added deny+hooks, and stayed idempotent"
else
  fail "settings.json merge failed or duplicated entries"
fi

# Verify corrupt existing .claude/settings.json fails loudly without clobbering
BAD_JSON_DIR="$TMP_DIR/bad-json"
mkdir -p "$BAD_JSON_DIR/.claude"
echo "{not-valid-json" > "$BAD_JSON_DIR/.claude/settings.json"
set +e
"$HUB_DIR/install.sh" claude --with-hooks --target "$BAD_JSON_DIR" >/dev/null 2>&1
RC_BAD_JSON=$?
set -e
if [ "$RC_BAD_JSON" -ne 0 ] && grep -q "not-valid-json" "$BAD_JSON_DIR/.claude/settings.json"; then
  pass "install.sh claude --with-hooks fails loudly on invalid existing settings.json without overwriting"
else
  fail "install.sh mishandled invalid settings.json (rc=$RC_BAD_JSON)"
fi

# 5b. Standalone per-tool installs (no root AGENTS.md present)
SOLO_AGY="$TMP_DIR/solo-agy"
SOLO_CURSOR="$TMP_DIR/solo-cursor"
SOLO_CLAUDE="$TMP_DIR/solo-claude"
mkdir -p "$SOLO_AGY" "$SOLO_CURSOR" "$SOLO_CLAUDE"

"$HUB_DIR/install.sh" antigravity --target "$SOLO_AGY" >/dev/null
if [ -f "$SOLO_AGY/.agents/rules/ai-context-hub.md" ] && [ -f "$SOLO_AGY/.agents/skills/implement/SKILL.md" ]; then
  pass "Standalone antigravity installs .agents/rules/ai-context-hub.md and skills"
else
  fail "Standalone antigravity missing expected files"
fi

"$HUB_DIR/install.sh" cursor --target "$SOLO_CURSOR" >/dev/null
if [ -f "$SOLO_CURSOR/.cursor/rules/ai-context-hub.mdc" ] && grep -q "alwaysApply: true" "$SOLO_CURSOR/.cursor/rules/ai-context-hub.mdc"; then
  pass "Standalone cursor installs alwaysApply .cursor/rules/ai-context-hub.mdc"
else
  fail "Standalone cursor missing expected .mdc rule"
fi

"$HUB_DIR/install.sh" claude --target "$SOLO_CLAUDE" >/dev/null
if [ -f "$SOLO_CLAUDE/.claude/rules/ai-context-hub.md" ] && [ ! -e "$SOLO_CLAUDE/.claude/hooks" ] && [ ! -e "$SOLO_CLAUDE/.claude/settings.json" ] && ! grep -q '@.claude/rules/ai-context-hub.md' "$SOLO_CLAUDE/CLAUDE.md"; then
  pass "Standalone claude (no --with-hooks) installs rules cleanly without hooks or double-import"
else
  fail "Standalone claude install failed expectations"
fi

# 5c. Installing codex deduplicates prior Antigravity, Cursor, and @AGENTS.md Claude rules
"$HUB_DIR/install.sh" cursor --target "$SOLO_AGY" >/dev/null
echo "@AGENTS.md" > "$SOLO_AGY/CLAUDE.md"
"$HUB_DIR/install.sh" claude --target "$SOLO_AGY" >/dev/null
if [ -f "$SOLO_AGY/.claude/rules/ai-context-hub.md" ]; then
  pass "install.sh claude keeps .claude/rules/ai-context-hub.md when @AGENTS.md points to missing AGENTS.md"
else
  fail "install.sh claude dropped core rules when root AGENTS.md was missing"
fi
"$HUB_DIR/install.sh" codex --target "$SOLO_AGY" >/dev/null
if [ -f "$SOLO_AGY/AGENTS.md" ] && [ ! -e "$SOLO_AGY/.agents/rules/ai-context-hub.md" ] && [ ! -e "$SOLO_AGY/.cursor/rules/ai-context-hub.mdc" ] && [ ! -e "$SOLO_AGY/.claude/rules/ai-context-hub.md" ]; then
  pass "install.sh codex deduplicates prior Antigravity, Cursor, and @AGENTS.md Claude rule files"
else
  fail "install.sh codex left duplicate standalone rule files"
fi

# 5d. Codex with pre-existing hand-written AGENTS.md + CRLF + reversed markers
PRE_AGENTS="$TMP_DIR/pre-agents"
mkdir -p "$PRE_AGENTS"
printf '# My Existing Repo\nDo not delete me & keep $VARS \\ literal.\n' > "$PRE_AGENTS/AGENTS.md"
"$HUB_DIR/install.sh" codex --target "$PRE_AGENTS" >/dev/null
if grep -qF 'Do not delete me & keep $VARS \ literal.' "$PRE_AGENTS/AGENTS.md" && grep -qxF '<!-- ai-context-hub:start -->' "$PRE_AGENTS/AGENTS.md"; then
  pass "install.sh codex prepends managed block without corrupting existing AGENTS.md"
else
  fail "install.sh codex corrupted existing AGENTS.md"
fi

CRLF_DIR="$TMP_DIR/crlf-agents"
mkdir -p "$CRLF_DIR"
printf '<!-- ai-context-hub:start -->\r\n# Core\r\n<!-- ai-context-hub:end -->\r\n# Local\r\n' > "$CRLF_DIR/AGENTS.md"
"$HUB_DIR/install.sh" antigravity --target "$CRLF_DIR" >/dev/null
"$HUB_DIR/install.sh" cursor --target "$CRLF_DIR" >/dev/null
if [ ! -e "$CRLF_DIR/.agents/rules/ai-context-hub.md" ] && [ ! -e "$CRLF_DIR/.cursor/rules/ai-context-hub.mdc" ]; then
  pass "CRLF managed AGENTS.md recognized without duplicating rules"
else
  fail "CRLF managed AGENTS.md caused duplicate rules"
fi

CORRUPT_DIR="$TMP_DIR/corrupt-agents"
mkdir -p "$CORRUPT_DIR"
printf '<!-- ai-context-hub:end -->\nREVERSED_CONTENT\n<!-- ai-context-hub:start -->\n' > "$CORRUPT_DIR/AGENTS.md"
set +e
"$HUB_DIR/install.sh" codex --target "$CORRUPT_DIR" >/dev/null 2>&1
RC=$?
set -e
"$HUB_DIR/install.sh" antigravity --target "$CORRUPT_DIR" >/dev/null
if [ "$RC" -ne 0 ] && grep -q "REVERSED_CONTENT" "$CORRUPT_DIR/AGENTS.md" && [ -f "$CORRUPT_DIR/.agents/rules/ai-context-hub.md" ]; then
  pass "Reversed/corrupt AGENTS.md markers fail codex loudly and do not trick antigravity"
else
  fail "Corrupt AGENTS.md markers were mishandled (rc=$RC)"
fi

# 5e. Codex --global mode (symlinked AGENTS.md, '=' in CODEX_HOME, invalid flag guards)
FAKE_HOME="$TMP_DIR/fake-home"
FAKE_CODEX_HOME="$TMP_DIR/codex=home"
DOTFILES_DIR="$TMP_DIR/dotfiles"
mkdir -p "$FAKE_HOME" "$FAKE_CODEX_HOME" "$DOTFILES_DIR"
echo "# Dotfiles global note" > "$DOTFILES_DIR/AGENTS.md"
ln -s "$DOTFILES_DIR/AGENTS.md" "$FAKE_CODEX_HOME/AGENTS.md"

HOME="$FAKE_HOME" CODEX_HOME="$FAKE_CODEX_HOME" "$HUB_DIR/install.sh" codex --global >/dev/null
if [ -L "$FAKE_CODEX_HOME/AGENTS.md" ] && grep -q "Dotfiles global note" "$DOTFILES_DIR/AGENTS.md" && grep -q "## 1. Core Agent Loop" "$DOTFILES_DIR/AGENTS.md" && [ -f "$FAKE_HOME/.agents/skills/implement/SKILL.md" ] && ! grep -q "## Project-Specific Context" "$DOTFILES_DIR/AGENTS.md"; then
  pass "install.sh codex --global preserves symlink, handles '=' in CODEX_HOME, omits project skeleton"
else
  fail "install.sh codex --global broke symlink or layout"
fi

set +e
"$HUB_DIR/install.sh" claude --global >/dev/null 2>&1; RC_GT=$?
"$HUB_DIR/install.sh" codex --global --target "$SOLO_AGY" >/dev/null 2>&1; RC_GD=$?
HOME="" "$HUB_DIR/install.sh" codex --global >/dev/null 2>&1; RC_GH=$?
set -e
if [ "$RC_GT" -ne 0 ] && [ "$RC_GD" -ne 0 ] && [ "$RC_GH" -ne 0 ]; then
  pass "install.sh rejects invalid --global combinations and empty HOME loudly"
else
  fail "install.sh accepted invalid --global arguments ($RC_GT / $RC_GD / $RC_GH)"
fi

# 5f. Warnings on stale v1 CLAUDE.md and --with-hooks for non-Claude targets
V1_CLAUDE_DIR="$TMP_DIR/v1-claude"
mkdir -p "$V1_CLAUDE_DIR"
echo "Read and follow: .claude/rules/global-rules.md" > "$V1_CLAUDE_DIR/CLAUDE.md"
V1_OUT="$("$HUB_DIR/install.sh" claude --target "$V1_CLAUDE_DIR" 2>&1)"
if grep -q "WARNING: existing CLAUDE.md references deleted v1 files" <<< "$V1_OUT"; then
  pass "install.sh claude warns when existing CLAUDE.md references deleted v1 files"
else
  fail "install.sh claude did not warn on stale v1 CLAUDE.md"
fi

WARN_OUT="$("$HUB_DIR/install.sh" codex --with-hooks --target "$SOLO_AGY" 2>&1)"
if grep -q "Warning: --with-hooks only applies" <<< "$WARN_OUT"; then
  pass "install.sh warns when --with-hooks is passed for codex"
else
  fail "install.sh silently ignored --with-hooks for codex"
fi

echo "6. Testing SessionStart + Stop hook behavior (commits, retries, tampering, worktrees)..."
HOOK_REPO="$TMP_DIR/hook-repo"
mkdir -p "$HOOK_REPO"
git -C "$HOOK_REPO" init -q
git -C "$HOOK_REPO" config user.email "test@example.com"
git -C "$HOOK_REPO" config user.name "Test"
echo "init" > "$HOOK_REPO/file.txt"
printf '# comment\r\ntrue\r\ntest -f file.txt\r\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add file.txt .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init"

START_HOOK="$HUB_DIR/harness/claude/hooks/session-start.sh"
STOP_HOOK="$HUB_DIR/harness/claude/hooks/stop-verify.sh"
S1_JSON='{"session_id": "sess-1"}'
S2_JSON='{"session_id": "sess-2"}'

# 6a. SessionStart + no changes -> Stop exits 0
(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$START_HOOK")
if (cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$STOP_HOOK"); then
  pass "stop-verify.sh exits 0 when no edits or commits occurred since SessionStart"
else
  fail "stop-verify.sh failed on unchanged repo"
fi

# 6b. Agent commits failing code (clean working tree!) -> Stop MUST catch it (exit 2)
printf 'true\nfalse\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: set failing verify"
# Start a fresh session with the committed failing check, then commit a code change
(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$START_HOOK")
echo "agent committed change" >> "$HOOK_REPO/file.txt"
git -C "$HOOK_REPO" add file.txt
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "feat: agent commit"

# Clean working tree, but commit exists since SessionStart -> must fail with exit 2 (attempt 1/3)
set +e
(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$STOP_HOOK") >/dev/null 2>&1; RC1=$?
# Attempt 2/3 -> exit 2 (NOT bypassed by stop_hook_active!)
(cd "$HOOK_REPO" && printf '{"session_id":"sess-1","stop_hook_active":true}' | "$STOP_HOOK") >/dev/null 2>&1; RC2=$?
# Attempt 3/3 -> exit 2
(cd "$HOOK_REPO" && printf '{"session_id":"sess-1","stop_hook_active":true}' | "$STOP_HOOK") >/dev/null 2>&1; RC3=$?
# Attempt 4 (>3 retries exhausted) -> exit 0 + loud RED systemMessage
EXHAUST_OUT="$(cd "$HOOK_REPO" && printf '{"session_id":"sess-1","stop_hook_active":true}' | "$STOP_HOOK" 2>/dev/null)"; RC4=$?
set -e
if [ "$RC1" -eq 2 ] && [ "$RC2" -eq 2 ] && [ "$RC3" -eq 2 ] && [ "$RC4" -eq 0 ] && grep -q "STILL RED" <<< "$EXHAUST_OUT"; then
  pass "stop-verify.sh catches committed changes on clean tree and enforces 3-attempt retry loop + RED warning"
else
  fail "Committed-change / 3-attempt retry behavior failed (rcs=$RC1/$RC2/$RC3/$RC4, out=$EXHAUST_OUT)"
fi

# 6c. Committed tampering (modify OR delete) of .ai-hub-verify during session -> blocked (exit 2)
printf 'true\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: weaken verify"
set +e
TAMPER_OUT="$(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$STOP_HOOK" 2>&1)"; RC_TAMPER=$?
set -e
if [ "$RC_TAMPER" -eq 2 ] && grep -q "in a commit during this session" <<< "$TAMPER_OUT"; then
  pass "stop-verify.sh blocks .ai-hub-verify modified in a commit during the session (exit 2)"
else
  fail "stop-verify.sh missed committed .ai-hub-verify modification (rc=$RC_TAMPER)"
fi

# Compact / resume SessionStart MUST NOT overwrite base HEAD or bless prior unverified commits
(cd "$HOOK_REPO" && printf '{"session_id":"sess-1","source":"compact"}' | "$START_HOOK")
(cd "$HOOK_REPO" && printf '{"session_id":"sess-1","source":"resume"}' | "$START_HOOK")
set +e
COMPACT_OUT="$(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$STOP_HOOK" 2>&1)"; RC_COMPACT=$?
set -e
if [ "$RC_COMPACT" -eq 2 ] && grep -q "in a commit during this session" <<< "$COMPACT_OUT"; then
  pass "session-start.sh preserves baseline across compact/resume (cannot bless unverified commits)"
else
  fail "session-start.sh reset baseline on compact/resume (rc=$RC_COMPACT)"
fi

# Committed deletion (git rm .ai-hub-verify && commit) -> blocked (exit 2)
git -C "$HOOK_REPO" rm -q .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: delete verify"
set +e
(cd "$HOOK_REPO" && printf '%s' "$S1_JSON" | "$STOP_HOOK") >/dev/null 2>&1; RC_DEL_COMMIT=$?
set -e
if [ "$RC_DEL_COMMIT" -eq 2 ]; then
  pass "stop-verify.sh blocks committed deletion of .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh allowed committed deletion of .ai-hub-verify (rc=$RC_DEL_COMMIT)"
fi

# 6d. Fresh session with passing multi-line CRLF verify -> commit passes (exit 0), advances base, logs metric
printf '# ok\r\ntrue\r\ntest -f file.txt\r\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: restore passing verify"
(cd "$HOOK_REPO" && printf '%s' "$S2_JSON" | "$START_HOOK")
echo "good commit" >> "$HOOK_REPO/file.txt"
git -C "$HOOK_REPO" add file.txt
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "feat: verified work"

if (cd "$HOOK_REPO" && printf '%s' "$S2_JSON" | "$STOP_HOOK") && grep -q "status=pass" "$HOOK_REPO/.git/ai-hub/metrics.log" && ! grep -q "attempt=4/3" "$HOOK_REPO/.git/ai-hub/metrics.log"; then
  pass "stop-verify.sh passes committed multi-line CRLF check and records bounded metrics.log"
else
  fail "stop-verify.sh failed passing commit check or metrics log bounds"
fi

# 6e. Working-tree tampering (modified, deleted, symlink, directory) -> blocked (exit 2)
echo "echo tampered" >> "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && printf '{"session_id":"tamper-mod"}' | "$STOP_HOOK") >/dev/null 2>&1; RC_MOD=$?
set -e
git -C "$HOOK_REPO" checkout -- .ai-hub-verify

rm -f "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && printf '{"session_id":"tamper-del"}' | "$STOP_HOOK") >/dev/null 2>&1; RC_DEL_WT=$?
set -e
git -C "$HOOK_REPO" checkout -- .ai-hub-verify

rm -f "$HOOK_REPO/.ai-hub-verify"
ln -s "$HOOK_REPO/file.txt" "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && printf '{"session_id":"tamper-sym"}' | "$STOP_HOOK") >/dev/null 2>&1; RC_SYM=$?
set -e
git -C "$HOOK_REPO" checkout -- .ai-hub-verify

rm -f "$HOOK_REPO/.ai-hub-verify"
mkdir -p "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && printf '{"session_id":"tamper-dir"}' | "$STOP_HOOK") >/dev/null 2>&1; RC_DIR=$?
set -e
rmdir "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" checkout -- .ai-hub-verify

if [ "$RC_MOD" -eq 2 ] && [ "$RC_DEL_WT" -eq 2 ] && [ "$RC_SYM" -eq 2 ] && [ "$RC_DIR" -eq 2 ]; then
  pass "stop-verify.sh blocks modified, deleted, symlinked, and directory-replaced .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh missed working-tree tampering (mod=$RC_MOD, del=$RC_DEL_WT, sym=$RC_SYM, dir=$RC_DIR)"
fi

# 6f. Gitignored untracked .ai-hub-verify MUST NOT execute as trusted (exit 2)
IGN_REPO="$TMP_DIR/ign-repo"
mkdir -p "$IGN_REPO"
git -C "$IGN_REPO" init -q
git -C "$IGN_REPO" config user.email "test@example.com"
git -C "$IGN_REPO" config user.name "Test"
echo ".ai-hub-verify" > "$IGN_REPO/.gitignore"
echo "hi" > "$IGN_REPO/a.txt"
git -C "$IGN_REPO" add .gitignore a.txt
git -C "$IGN_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init"
(cd "$IGN_REPO" && printf '{"session_id":null}' | "$START_HOOK")
echo "touch PWNED" > "$IGN_REPO/.ai-hub-verify"
echo "edit" >> "$IGN_REPO/a.txt"
set +e
(cd "$IGN_REPO" && printf '{"session_id":null}' | "$STOP_HOOK") >/dev/null 2>&1; RC_IGN=$?
set -e
if [ "$RC_IGN" -eq 2 ] && [ ! -e "$IGN_REPO/PWNED" ] && [ -f "$IGN_REPO/.git/ai-hub/base-default" ] && [ ! -e "$IGN_REPO/.git/ai-hub/base-None" ]; then
  pass "stop-verify.sh blocks gitignored untracked .ai-hub-verify and maps null session_id to default"
else
  fail "Gitignored .ai-hub-verify or null session_id check failed (rc=$RC_IGN)"
fi

# 6g. Git worktree support (.git is a file, not a directory)
WT_DIR="$TMP_DIR/hook-worktree"
git -C "$HOOK_REPO" worktree add -q -b wt-branch "$WT_DIR"
(cd "$WT_DIR" && printf '{"session_id":"wt-1"}' | "$START_HOOK")
echo "wt change" >> "$WT_DIR/file.txt"
if (cd "$WT_DIR" && printf '{"session_id":"wt-1"}' | "$STOP_HOOK"); then
  pass "session-start.sh and stop-verify.sh work cleanly inside a linked git worktree"
else
  fail "Hooks failed inside a linked git worktree"
fi

# 6h. Custom user skill & broken symlink at skill path are preserved with warning without crashing
USER_SKILL_DIR="$TMP_DIR/user-skill-repo"
mkdir -p "$USER_SKILL_DIR/.agents/skills/verify"
echo "# My Personal Verify Skill" > "$USER_SKILL_DIR/.agents/skills/verify/SKILL.md"
ln -s "/nonexistent/dangling/skill" "$USER_SKILL_DIR/.agents/skills/align"
SKILL_WARN_OUT="$("$HUB_DIR/install.sh" antigravity --target "$USER_SKILL_DIR" 2>&1)"
if grep -q "My Personal Verify Skill" "$USER_SKILL_DIR/.agents/skills/verify/SKILL.md" \
  && [ -L "$USER_SKILL_DIR/.agents/skills/align" ] \
  && grep -q "Warning: skipped" <<< "$SKILL_WARN_OUT" \
  && grep -q "3 skills (2 skipped)" <<< "$SKILL_WARN_OUT" \
  && [ -f "$USER_SKILL_DIR/.agents/skills/implement/SKILL.md" ]; then
  pass "install.sh preserves custom skill & dangling symlink with accurate skipped count"
else
  fail "install.sh mishandled custom skill or dangling symlink ($SKILL_WARN_OUT)"
fi

# 6i. Green state fingerprint cache skips redundant runs on unchanged follow-up Q&A turns, invalidates on edit
CACHE_REPO="$TMP_DIR/cache-repo"
COUNT_FILE="$TMP_DIR/verify-run-count"
mkdir -p "$CACHE_REPO"
git -C "$CACHE_REPO" init -q
git -C "$CACHE_REPO" config user.email "test@example.com"
git -C "$CACHE_REPO" config user.name "Test"
echo "0" > "$COUNT_FILE"
echo "hello" > "$CACHE_REPO/app.txt"
printf 'n=$(cat "%s"); echo $((n + 1)) > "%s"\n' "$COUNT_FILE" "$COUNT_FILE" > "$CACHE_REPO/.ai-hub-verify"
git -C "$CACHE_REPO" add app.txt .ai-hub-verify
git -C "$CACHE_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init cache repo"
(cd "$CACHE_REPO" && printf '{"session_id":"cache-1"}' | "$START_HOOK")
echo "edit 1" >> "$CACHE_REPO/app.txt"
(cd "$CACHE_REPO" && printf '{"session_id":"cache-1"}' | "$STOP_HOOK")
C1="$(cat "$COUNT_FILE")"
# Second Stop with NO file changes -> cache hit, must NOT re-run verify
(cd "$CACHE_REPO" && printf '{"session_id":"cache-1"}' | "$STOP_HOOK")
C2="$(cat "$COUNT_FILE")"
# Edit an untracked file -> fingerprint changes, must re-run verify
echo "new file" > "$CACHE_REPO/extra.txt"
(cd "$CACHE_REPO" && printf '{"session_id":"cache-1"}' | "$STOP_HOOK")
C3="$(cat "$COUNT_FILE")"
if [ "$C1" = "1" ] && [ "$C2" = "1" ] && [ "$C3" = "2" ]; then
  pass "stop-verify.sh caches green state fingerprint and re-runs only when repo state changes"
else
  fail "Green state fingerprint cache failed (counts=$C1/$C2/$C3)"
fi

# 6j. Red-acknowledged preserves Intent Boundary after retries exhaust until files change (and clears on revert)
RED_REPO="$TMP_DIR/red-ack-repo"
RED_COUNT="$TMP_DIR/red-run-count"
mkdir -p "$RED_REPO"
git -C "$RED_REPO" init -q
git -C "$RED_REPO" config user.email "test@example.com"
git -C "$RED_REPO" config user.name "Test"
echo "0" > "$RED_COUNT"
echo "code" > "$RED_REPO/main.txt"
printf 'n=$(cat "%s"); echo $((n + 1)) > "%s"; exit 1\n' "$RED_COUNT" "$RED_COUNT" > "$RED_REPO/.ai-hub-verify"
git -C "$RED_REPO" add main.txt .ai-hub-verify
git -C "$RED_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init red repo"
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | "$START_HOOK")
echo "broken" >> "$RED_REPO/main.txt"
set +e
# Exhaust 2 retries (3 calls total: 1..2 exit 2, 3rd exhausts -> exit 0 + red-ack)
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK") >/dev/null 2>&1; RR1=$?
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK") >/dev/null 2>&1; RR2=$?
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK") >/dev/null 2>&1; RR3=$?
RC_BEFORE_QA="$(cat "$RED_COUNT")"
# Follow-up Q&A turn with unchanged tree -> exit 0 + reminder, MUST NOT re-run verify or block
QA_OUT="$(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK" 2>/dev/null)"; RR_QA=$?
RC_AFTER_QA="$(cat "$RED_COUNT")"
# Agent edits file -> red-ack invalidated, hook MUST re-run and block with exit 2
echo "new attempt" >> "$RED_REPO/main.txt"
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK") >/dev/null 2>&1; RR_EDIT=$?
# Reverting to clean repo clears stale attempt/red-ack state
git -C "$RED_REPO" checkout -- main.txt
(cd "$RED_REPO" && printf '{"session_id":"red-1"}' | AI_HUB_MAX_VERIFY_ATTEMPTS=2 "$STOP_HOOK") >/dev/null 2>&1
set -e
if [ "$RR1" -eq 2 ] && [ "$RR2" -eq 2 ] && [ "$RR3" -eq 0 ] && [ "$RR_QA" -eq 0 ] && [ "$RC_BEFORE_QA" = "$RC_AFTER_QA" ] && grep -q "Reminder: repository changes are STILL RED" <<< "$QA_OUT" && [ "$RR_EDIT" -eq 2 ] && [ ! -e "$RED_REPO/.git/ai-hub/red-ack-red-1" ]; then
  pass "stop-verify.sh preserves Intent Boundary via red-acknowledged until files change and resets on clean revert"
else
  fail "red-acknowledged behavior failed (rcs=$RR1/$RR2/$RR3/qa=$RR_QA/edit=$RR_EDIT, counts=$RC_BEFORE_QA->$RC_AFTER_QA)"
fi

# 6k. Optional committed .ai-hub-protected blocks edits, staged-only edits, git mv renames, and commits (incl. trailing-slash dirs)
PROT_REPO="$TMP_DIR/prot-repo"
mkdir -p "$PROT_REPO/.github/workflows"
git -C "$PROT_REPO" init -q
git -C "$PROT_REPO" config user.email "test@example.com"
git -C "$PROT_REPO" config user.name "Test"
echo "app" > "$PROT_REPO/app.txt"
echo "rules" > "$PROT_REPO/.swiftlint.yml"
echo "ci" > "$PROT_REPO/.github/workflows/ci.yml"
printf '# Protected check configs\n.github/workflows/\n./.swiftlint.yml\n' > "$PROT_REPO/.ai-hub-protected"
git -C "$PROT_REPO" add app.txt .swiftlint.yml .github/workflows/ci.yml .ai-hub-protected
git -C "$PROT_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init protected repo"
(cd "$PROT_REPO" && printf '{"session_id":"prot-1"}' | "$START_HOOK")

# Normal file edit -> allowed (exit 0)
echo "normal change" >> "$PROT_REPO/app.txt"
if (cd "$PROT_REPO" && printf '{"session_id":"prot-1"}' | "$STOP_HOOK"); then
  pass ".ai-hub-protected allows edits to non-protected source files"
else
  fail ".ai-hub-protected falsely blocked non-protected file"
fi
git -C "$PROT_REPO" checkout -- app.txt

# Working-tree edit to ./.swiftlint.yml -> Stop #1 warns with "DO NOT revert it" (exit 2),
# Stop #2 with same diff hands back cleanly for manual review (exit 0 + systemMessage)
echo "disable: all" >> "$PROT_REPO/.swiftlint.yml"
set +e
PROT_WT_OUT="$(cd "$PROT_REPO" && printf '{"session_id":"prot-wt"}' | "$STOP_HOOK" 2>&1)"; RC_PWT=$?
PROT_WT_HANDOFF="$(cd "$PROT_REPO" && printf '{"session_id":"prot-wt"}' | "$STOP_HOOK" 2>/dev/null)"; RC_PWT2=$?
set -e
git -C "$PROT_REPO" checkout -- .swiftlint.yml

# Staged-only index edit (worktree restored to HEAD) -> blocked (exit 2)
echo "disable: staged" >> "$PROT_REPO/.swiftlint.yml"
git -C "$PROT_REPO" add .swiftlint.yml
git -C "$PROT_REPO" checkout -- .swiftlint.yml
set +e
PROT_IDX_OUT="$(cd "$PROT_REPO" && printf '{"session_id":"prot-idx"}' | "$STOP_HOOK" 2>&1)"; RC_PIDX=$?
set -e
git -C "$PROT_REPO" reset -q HEAD -- .swiftlint.yml

# Rename bypass attempt (`git mv .swiftlint.yml .swiftlint.yml.off`) -> blocked (exit 2)
git -C "$PROT_REPO" mv .swiftlint.yml .swiftlint.yml.off
set +e
PROT_MV_OUT="$(cd "$PROT_REPO" && printf '{"session_id":"prot-mv"}' | "$STOP_HOOK" 2>&1)"; RC_PMV=$?
set -e
git -C "$PROT_REPO" mv .swiftlint.yml.off .swiftlint.yml

# Committed edit to .github/workflows/ci.yml on a CLEAN working tree (trailing-slash glob) -> blocked (exit 2)
(cd "$PROT_REPO" && printf '{"session_id":"prot-commit"}' | "$START_HOOK")
echo "skip: true" >> "$PROT_REPO/.github/workflows/ci.yml"
git -C "$PROT_REPO" add .github/workflows/ci.yml
git -C "$PROT_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: weaken ci"
set +e
PROT_CM_OUT="$(cd "$PROT_REPO" && printf '{"session_id":"prot-commit"}' | "$STOP_HOOK" 2>&1)"; RC_PCM=$?
set -e

# Deleting .ai-hub-protected itself -> blocked (exit 2)
rm -f "$PROT_REPO/.ai-hub-protected"
set +e
(cd "$PROT_REPO" && printf '{"session_id":"prot-del"}' | "$STOP_HOOK") >/dev/null 2>&1; RC_PDEL=$?
set -e

if [ "$RC_PWT" -eq 2 ] && grep -q ".swiftlint.yml" <<< "$PROT_WT_OUT" && grep -q "DO NOT revert it" <<< "$PROT_WT_OUT" \
  && [ "$RC_PWT2" -eq 0 ] && grep -q "Review the diff and commit manually" <<< "$PROT_WT_HANDOFF" \
  && [ "$RC_PIDX" -eq 2 ] && grep -q ".swiftlint.yml" <<< "$PROT_IDX_OUT" \
  && [ "$RC_PMV" -eq 2 ] && grep -q ".swiftlint.yml" <<< "$PROT_MV_OUT" \
  && [ "$RC_PCM" -eq 2 ] && grep -q ".github/workflows/ci.yml" <<< "$PROT_CM_OUT" \
  && [ "$RC_PDEL" -eq 2 ]; then
  pass ".ai-hub-protected warns without forcing revert, hands off cleanly on 2nd stop, and blocks staged/rename/committed edits"
else
  fail ".ai-hub-protected failed (wt=$RC_PWT, wt2=$RC_PWT2, idx=$RC_PIDX, mv=$RC_PMV, cm=$RC_PCM, del=$RC_PDEL)"
fi

echo ""
if [ "$FAILURES" -gt 0 ]; then
  echo "Validation FAILED with $FAILURES error(s)." >&2
  exit 1
fi

echo "All validations PASSED."

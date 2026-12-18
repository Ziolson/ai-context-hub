#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

# Automated verification suite for ai-context-hub.
# Verifies rule budgets, skill frontmatter, relative links, shell/JSON syntax,
# end-to-end installer behavior (all 4 tools, Codex global, deduplication,
# non-destructive re-runs), and hook logic.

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
for sh_file in "$HUB_DIR/install.sh" "$HUB_DIR/harness/claude/hooks/stop-verify.sh" "$HUB_DIR/scripts/validate.sh"; do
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
stop = data.get("hooks", {}).get("Stop", [])
assert "Read(.env)" in deny, "missing Read(.env) deny rule"
assert "Bash(gh pr merge *)" in deny, "missing gh pr merge deny rule"
assert len(stop) >= 1, "missing Stop hook"
PY
then
  pass "harness/claude/settings.json is valid JSON with baseline permissions.deny and Stop hook"
else
  fail "harness/claude/settings.json is invalid JSON or missing required deny/Stop entries"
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

echo "5. Testing install.sh end-to-end (all 4 tools, deduplication, Codex global, upgrades)..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 5a. Full 'all --with-hooks' via symlink into a path with spaces + legacy v1 cleanup
SPACE_DIR="$TMP_DIR/my project dir"
mkdir -p "$SPACE_DIR/.agents/docs" "$SPACE_DIR/.agents/skills/spec-driven-dev" "$SPACE_DIR/.claude/docs" "$SPACE_DIR/.cursor/context" "$SPACE_DIR/.cursor/rules"
touch "$SPACE_DIR/.agents/AGENTS.md" "$SPACE_DIR/.cursor/rules/global-rules.mdc"

ln -s "$HUB_DIR/install.sh" "$TMP_DIR/ai-hub-link"
"$TMP_DIR/ai-hub-link" all --with-hooks --target "$SPACE_DIR" >/dev/null

for expected in \
  "AGENTS.md" \
  ".agents/skills/align/SKILL.md" \
  ".agents/skills/align/references/spec.md" \
  ".agents/skills/verify/SKILL.md" \
  ".agents/skills/verify/references/security.md" \
  ".claude/skills/implement/SKILL.md" \
  ".claude/agents/reviewer.md" \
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

# Verify legacy v1 artifacts were cleaned up
for legacy in ".agents/docs" ".agents/AGENTS.md" ".agents/skills/spec-driven-dev" ".claude/docs" ".cursor/context" ".cursor/rules/global-rules.mdc"; do
  if [ ! -e "$SPACE_DIR/$legacy" ]; then
    pass "Cleaned up legacy $legacy"
  else
    fail "Legacy artifact still present: $legacy"
  fi
done

# Verify idempotent non-destructive re-run replaces stale managed content, preserves user content and file mode
chmod 644 "$SPACE_DIR/AGENTS.md"
python3 - "$SPACE_DIR/AGENTS.md" <<'PY'
import sys
p = sys.argv[1]
text = open(p, encoding="utf-8").read()
text = text.replace("## 1. Core Agent Loop", "## STALE_MANAGED_LINE")
open(p, "w", encoding="utf-8").write(text)
PY
echo "CUSTOM_AGENTS_MARKER" >> "$SPACE_DIR/AGENTS.md"
echo "CUSTOM_CLAUDE_MARKER" >> "$SPACE_DIR/CLAUDE.md"
echo '{"custom": true}' > "$SPACE_DIR/.claude/settings.json"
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

if grep -q '"custom": true' "$SPACE_DIR/.claude/settings.json"; then
  pass "Re-run preserved custom .claude/settings.json"
else
  fail "Re-run clobbered custom .claude/settings.json"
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

# 5c. Installing codex into a repo with existing Antigravity/Cursor/Claude(@AGENTS.md) rules deduplicates all three
"$HUB_DIR/install.sh" cursor --target "$SOLO_AGY" >/dev/null
echo "@AGENTS.md" > "$SOLO_AGY/CLAUDE.md"
"$HUB_DIR/install.sh" claude --target "$SOLO_AGY" >/dev/null
# Before codex runs, AGENTS.md is absent (unmanaged), so claude MUST keep .claude/rules/ai-context-hub.md
if [ -f "$SOLO_AGY/.claude/rules/ai-context-hub.md" ]; then
  pass "install.sh claude keeps .claude/rules/ai-context-hub.md when @AGENTS.md points to unmanaged/missing AGENTS.md"
else
  fail "install.sh claude dropped core rules when root AGENTS.md was unmanaged"
fi
"$HUB_DIR/install.sh" codex --target "$SOLO_AGY" >/dev/null
if [ -f "$SOLO_AGY/AGENTS.md" ] && [ ! -e "$SOLO_AGY/.agents/rules/ai-context-hub.md" ] && [ ! -e "$SOLO_AGY/.cursor/rules/ai-context-hub.mdc" ] && [ ! -e "$SOLO_AGY/.claude/rules/ai-context-hub.md" ]; then
  pass "install.sh codex deduplicates prior Antigravity, Cursor, and @AGENTS.md Claude rule files"
else
  fail "install.sh codex left duplicate standalone rule files"
fi

# 5d. Codex with pre-existing hand-written AGENTS.md (no markers) preserves content
PRE_AGENTS="$TMP_DIR/pre-agents"
mkdir -p "$PRE_AGENTS"
printf '# My Existing Repo\nDo not delete me & keep $VARS \\ literal.\n' > "$PRE_AGENTS/AGENTS.md"
"$HUB_DIR/install.sh" codex --target "$PRE_AGENTS" >/dev/null
if grep -qF 'Do not delete me & keep $VARS \ literal.' "$PRE_AGENTS/AGENTS.md" && grep -qxF '<!-- ai-context-hub:start -->' "$PRE_AGENTS/AGENTS.md"; then
  pass "install.sh codex prepends managed block without corrupting existing AGENTS.md"
else
  fail "install.sh codex corrupted existing AGENTS.md"
fi

# 5e. CRLF AGENTS.md is recognized as managed (no duplicate Antigravity/Cursor rules) and reversed markers are rejected
CRLF_DIR="$TMP_DIR/crlf-agents"
mkdir -p "$CRLF_DIR"
printf '<!-- ai-context-hub:start -->\r\n# Core\r\n<!-- ai-context-hub:end -->\r\n# Local\r\n' > "$CRLF_DIR/AGENTS.md"
"$HUB_DIR/install.sh" antigravity --target "$CRLF_DIR" >/dev/null
"$HUB_DIR/install.sh" cursor --target "$CRLF_DIR" >/dev/null
if [ ! -e "$CRLF_DIR/.agents/rules/ai-context-hub.md" ] && [ ! -e "$CRLF_DIR/.cursor/rules/ai-context-hub.mdc" ]; then
  pass "CRLF managed AGENTS.md is recognized by antigravity and cursor without duplicating rules"
else
  fail "CRLF managed AGENTS.md caused duplicate rules in antigravity or cursor"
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
  pass "Reversed/corrupt AGENTS.md markers fail codex loudly and do not trick antigravity into skipping rules"
else
  fail "Corrupt AGENTS.md markers were mishandled (rc=$RC)"
fi

# 5f. 'all' with pre-existing custom CLAUDE.md (no @AGENTS.md) keeps .claude/rules/ai-context-hub.md
CUSTOM_CLAUDE_DIR="$TMP_DIR/custom-claude-all"
mkdir -p "$CUSTOM_CLAUDE_DIR"
echo "# Existing custom Claude rules" > "$CUSTOM_CLAUDE_DIR/CLAUDE.md"
"$HUB_DIR/install.sh" all --target "$CUSTOM_CLAUDE_DIR" >/dev/null
if grep -q "Existing custom Claude rules" "$CUSTOM_CLAUDE_DIR/CLAUDE.md" && [ -f "$CUSTOM_CLAUDE_DIR/.claude/rules/ai-context-hub.md" ]; then
  pass "install.sh all preserves existing custom CLAUDE.md and installs .claude/rules/ai-context-hub.md"
else
  fail "install.sh all broke existing custom CLAUDE.md fallback"
fi

# 5g. Codex --global mode (isolated HOME, CODEX_HOME with '=', symlinked AGENTS.md) + error guards
FAKE_HOME="$TMP_DIR/fake-home"
FAKE_CODEX_HOME="$TMP_DIR/codex=home"
DOTFILES_DIR="$TMP_DIR/dotfiles"
mkdir -p "$FAKE_HOME" "$FAKE_CODEX_HOME" "$DOTFILES_DIR"
echo "# Dotfiles global note" > "$DOTFILES_DIR/AGENTS.md"
ln -s "$DOTFILES_DIR/AGENTS.md" "$FAKE_CODEX_HOME/AGENTS.md"

HOME="$FAKE_HOME" CODEX_HOME="$FAKE_CODEX_HOME" "$HUB_DIR/install.sh" codex --global >/dev/null
if [ -L "$FAKE_CODEX_HOME/AGENTS.md" ] && grep -q "Dotfiles global note" "$DOTFILES_DIR/AGENTS.md" && grep -q "## 1. Core Agent Loop" "$DOTFILES_DIR/AGENTS.md" && [ -f "$FAKE_HOME/.agents/skills/implement/SKILL.md" ] && ! grep -q "## Project-Specific Context" "$DOTFILES_DIR/AGENTS.md"; then
  pass "install.sh codex --global preserves symlink, handles '=' in CODEX_HOME, omits project skeleton, installs ~/.agents/skills/"
else
  fail "install.sh codex --global broke symlink or layout"
fi

HOME="$FAKE_HOME" CODEX_HOME="$FAKE_CODEX_HOME" "$HUB_DIR/install.sh" codex --global >/dev/null
if [ -L "$FAKE_CODEX_HOME/AGENTS.md" ] && grep -q "Dotfiles global note" "$DOTFILES_DIR/AGENTS.md" && [ "$(grep -cxF '<!-- ai-context-hub:start -->' "$DOTFILES_DIR/AGENTS.md")" -eq 1 ]; then
  pass "install.sh codex --global re-run is idempotent and keeps symlink intact"
else
  fail "install.sh codex --global re-run broke symlink or duplicated block"
fi

set +e
"$HUB_DIR/install.sh" claude --global >/dev/null 2>&1
RC_GLOBAL_TOOL=$?
"$HUB_DIR/install.sh" codex --global --target "$SOLO_AGY" >/dev/null 2>&1
RC_GLOBAL_TARGET=$?
HOME="" "$HUB_DIR/install.sh" codex --global >/dev/null 2>&1
RC_EMPTY_HOME=$?
set -e
if [ "$RC_GLOBAL_TOOL" -ne 0 ] && [ "$RC_GLOBAL_TARGET" -ne 0 ] && [ "$RC_EMPTY_HOME" -ne 0 ]; then
  pass "install.sh rejects invalid --global combinations and empty HOME loudly"
else
  fail "install.sh accepted invalid --global arguments ($RC_GLOBAL_TOOL / $RC_GLOBAL_TARGET / $RC_EMPTY_HOME)"
fi

# 5h. v1 CLAUDE.md upgrade warning & --with-hooks warning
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

echo "6. Testing stop-verify.sh hook behavior..."
HOOK_REPO="$TMP_DIR/hook-repo"
mkdir -p "$HOOK_REPO"
git -C "$HOOK_REPO" init -q
git -C "$HOOK_REPO" config user.email "test@example.com"
git -C "$HOOK_REPO" config user.name "Test"
echo "init" > "$HOOK_REPO/file.txt"
git -C "$HOOK_REPO" add file.txt
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: init"

HOOK="$HUB_DIR/harness/claude/hooks/stop-verify.sh"

# Clean repo -> exit 0
if (cd "$HOOK_REPO" && "$HOOK" < /dev/null); then
  pass "stop-verify.sh exits 0 on clean working tree"
else
  fail "stop-verify.sh failed on clean working tree"
fi

# Dirty repo without .ai-hub-verify -> exit 0
echo "change" >> "$HOOK_REPO/file.txt"
if (cd "$HOOK_REPO" && "$HOOK" < /dev/null); then
  pass "stop-verify.sh exits 0 when .ai-hub-verify is absent"
else
  fail "stop-verify.sh failed when .ai-hub-verify is absent"
fi

# Untracked .ai-hub-verify -> exit 2 (anti-tampering)
echo "true" > "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && "$HOOK" < /dev/null) >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -eq 2 ]; then
  pass "stop-verify.sh blocks untracked .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh returned $RC instead of 2 for untracked .ai-hub-verify"
fi

# Symlinked .ai-hub-verify -> exit 2
rm -f "$HOOK_REPO/.ai-hub-verify"
ln -s "$HOOK_REPO/file.txt" "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && "$HOOK" < /dev/null) >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -eq 2 ]; then
  pass "stop-verify.sh blocks symlinked .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh returned $RC instead of 2 for symlinked .ai-hub-verify"
fi
rm -f "$HOOK_REPO/.ai-hub-verify"

# Committed multi-line CRLF .ai-hub-verify (passing) -> exit 0
printf '# comment\r\ntrue\r\ntest -f file.txt\r\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: add passing verify"
echo "dirty1" >> "$HOOK_REPO/file.txt"
if (cd "$HOOK_REPO" && "$HOOK" < /dev/null); then
  pass "stop-verify.sh passes committed multi-line CRLF .ai-hub-verify"
else
  fail "stop-verify.sh failed on committed multi-line CRLF .ai-hub-verify"
fi

# Committed multi-line .ai-hub-verify where 2nd command fails -> exit 2 (no silent truncation)
printf 'true\nfalse\n' > "$HOOK_REPO/.ai-hub-verify"
git -C "$HOOK_REPO" add .ai-hub-verify
git -C "$HOOK_REPO" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify -m "chore: add failing verify"
echo "dirty2" >> "$HOOK_REPO/file.txt"
set +e
(cd "$HOOK_REPO" && "$HOOK" < /dev/null) >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -eq 2 ]; then
  pass "stop-verify.sh catches failure on 2nd line of multi-line .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh returned $RC instead of 2 on 2nd-line failure"
fi

# Failing .ai-hub-verify with >80KB JSON payload & stop_hook_active=true -> exit 0 (SIGPIPE regression test)
LARGE_JSON="$(python3 -c 'import json; print(json.dumps({"stop_hook_active": True, "last_assistant_message": "x" * 90000}, indent=2))')"
if (cd "$HOOK_REPO" && printf '%s' "$LARGE_JSON" | "$HOOK"); then
  pass "stop-verify.sh respects stop_hook_active on >80KB payload (no SIGPIPE bypass)"
else
  fail "stop-verify.sh failed loop guard on >80KB payload"
fi

# Modified committed .ai-hub-verify -> exit 2 (anti-tampering)
echo "true" > "$HOOK_REPO/.ai-hub-verify"
set +e
(cd "$HOOK_REPO" && "$HOOK" < /dev/null) >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -eq 2 ]; then
  pass "stop-verify.sh blocks modified .ai-hub-verify (exit 2)"
else
  fail "stop-verify.sh returned $RC instead of 2 for modified .ai-hub-verify"
fi

echo ""
if [ "$FAILURES" -gt 0 ]; then
  echo "Validation FAILED with $FAILURES error(s)." >&2
  exit 1
fi

echo "All validations PASSED."

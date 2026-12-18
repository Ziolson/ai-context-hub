#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

# Automated verification suite for ai-context-hub.
# Verifies rule budgets, skill frontmatter, relative links, shell/JSON syntax,
# end-to-end installer behavior (including non-destructive re-runs), and hook logic.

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

if python3 -m json.tool "$HUB_DIR/harness/claude/settings.json" >/dev/null 2>&1; then
  pass "harness/claude/settings.json is valid JSON"
else
  fail "harness/claude/settings.json is invalid JSON"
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

echo "5. Testing install.sh end-to-end (fresh, upgrade, spaces, symlink, no-hooks, non-destructive)..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Test target path containing spaces and symlink invocation
SPACE_DIR="$TMP_DIR/my project dir"
mkdir -p "$SPACE_DIR/.agents/docs" "$SPACE_DIR/.agents/skills/spec-driven-dev" "$SPACE_DIR/.claude/docs" "$SPACE_DIR/.cursor/context" "$SPACE_DIR/.cursor/rules"
touch "$SPACE_DIR/.agents/AGENTS.md" "$SPACE_DIR/.cursor/rules/global-rules.mdc"

ln -s "$HUB_DIR/install.sh" "$TMP_DIR/ai-hub-link"
"$TMP_DIR/ai-hub-link" all --with-hooks --target "$SPACE_DIR" >/dev/null

for expected in \
  ".agents/rules/ai-context-hub.md" \
  ".agents/skills/align/SKILL.md" \
  ".agents/skills/align/references/spec.md" \
  ".agents/skills/verify/SKILL.md" \
  ".agents/skills/verify/references/security.md" \
  ".claude/rules/ai-context-hub.md" \
  ".claude/skills/implement/SKILL.md" \
  ".claude/agents/reviewer.md" \
  ".claude/hooks/stop-verify.sh" \
  ".claude/settings.json" \
  "CLAUDE.md" \
  ".cursor/rules/ai-context-hub.mdc" \
  ".cursor/skills/capture/SKILL.md"; do
  if [ -f "$SPACE_DIR/$expected" ]; then
    pass "Installed $expected (via symlink into path with spaces)"
  else
    fail "Missing installed file: $expected"
  fi
done

# Starter CLAUDE.md must not double-import ai-context-hub.md
if grep -q '@.claude/rules/ai-context-hub.md' "$SPACE_DIR/CLAUDE.md"; then
  fail "Starter CLAUDE.md double-imports .claude/rules/ai-context-hub.md"
else
  pass "Starter CLAUDE.md avoids double-loading .claude/rules/ai-context-hub.md"
fi

# Verify legacy v1 artifacts were cleaned up
for legacy in ".agents/docs" ".agents/AGENTS.md" ".agents/skills/spec-driven-dev" ".claude/docs" ".cursor/context" ".cursor/rules/global-rules.mdc"; do
  if [ ! -e "$SPACE_DIR/$legacy" ]; then
    pass "Cleaned up legacy $legacy"
  else
    fail "Legacy artifact still present: $legacy"
  fi
done

# Verify non-destructive re-run preserves custom CLAUDE.md and .claude/settings.json
echo "CUSTOM_USER_MARKER" >> "$SPACE_DIR/CLAUDE.md"
echo '{"custom": true}' > "$SPACE_DIR/.claude/settings.json"
"$HUB_DIR/install.sh" all --with-hooks --target "$SPACE_DIR" >/dev/null

if grep -q "CUSTOM_USER_MARKER" "$SPACE_DIR/CLAUDE.md"; then
  pass "Re-run preserved custom CLAUDE.md"
else
  fail "Re-run clobbered custom CLAUDE.md"
fi

if grep -q '"custom": true' "$SPACE_DIR/.claude/settings.json"; then
  pass "Re-run preserved custom .claude/settings.json"
else
  fail "Re-run clobbered custom .claude/settings.json"
fi

# Verify Claude install without --with-hooks does not create hooks or settings.json
NOHOOKS_DIR="$TMP_DIR/claude-no-hooks"
mkdir -p "$NOHOOKS_DIR"
"$HUB_DIR/install.sh" claude --target "$NOHOOKS_DIR" >/dev/null
if [ ! -e "$NOHOOKS_DIR/.claude/hooks" ] && [ ! -e "$NOHOOKS_DIR/.claude/settings.json" ]; then
  pass "install.sh claude (without --with-hooks) skips hooks and settings.json"
else
  fail "install.sh claude unexpectedly installed hooks without --with-hooks"
fi

# Verify v1 CLAUDE.md upgrade prints warning
V1_CLAUDE_DIR="$TMP_DIR/v1-claude"
mkdir -p "$V1_CLAUDE_DIR"
echo "Read and follow: .claude/rules/global-rules.md" > "$V1_CLAUDE_DIR/CLAUDE.md"
V1_OUT="$("$HUB_DIR/install.sh" claude --target "$V1_CLAUDE_DIR" 2>&1)"
if grep -q "WARNING: existing CLAUDE.md references deleted v1 files" <<< "$V1_OUT"; then
  pass "install.sh claude warns when existing CLAUDE.md references deleted v1 files"
else
  fail "install.sh claude did not warn on stale v1 CLAUDE.md"
fi

# Verify --with-hooks warns when paired with cursor/antigravity
WARN_OUT="$("$HUB_DIR/install.sh" cursor --with-hooks --target "$NOHOOKS_DIR" 2>&1)"
if grep -q "Warning: --with-hooks only applies" <<< "$WARN_OUT"; then
  pass "install.sh warns when --with-hooks is passed for cursor"
else
  fail "install.sh silently ignored --with-hooks for cursor"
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

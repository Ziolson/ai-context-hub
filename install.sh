#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

# AI Context Hub v2 Installer
# Installs compact core rules, self-contained skills, and optional harness files
# into a target project without fragile path rewriting or overwriting project rules.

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

HUB_DIR="$(resolve_script_dir "$0")"
TARGET_DIR="$(pwd)"
TOOL=""
WITH_HOOKS=false

show_help() {
  cat <<EOF
Usage: $(basename "$0") <antigravity|claude|cursor|all> [options]

Targets:
  antigravity   Install core rule (.agents/rules/ai-context-hub.md) and skills (.agents/skills/)
  claude        Install core rule (.claude/rules/ai-context-hub.md), skills (.claude/skills/),
                reviewer subagent (.claude/agents/reviewer.md), and starter CLAUDE.md if absent
  cursor        Install core rule (.cursor/rules/ai-context-hub.mdc) and skills (.cursor/skills/)
  all           Install all of the above

Options:
  --with-hooks        Also install Claude Code Stop verification hook (.claude/hooks/ + settings.json if absent)
  --target <dir>      Target project directory (default: current directory)
  -h, --help          Show this help message

Examples:
  $HUB_DIR/install.sh claude --with-hooks
  $HUB_DIR/install.sh all --target /path/to/my-project
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    antigravity|claude|cursor|all)
      if [ -n "$TOOL" ]; then
        echo "Error: multiple targets specified ('$TOOL' and '$1')." >&2
        exit 1
      fi
      TOOL="$1"
      shift
      ;;
    --with-hooks)
      WITH_HOOKS=true
      shift
      ;;
    --target)
      if [ $# -lt 2 ]; then
        echo "Error: --target requires a directory path." >&2
        exit 1
      fi
      TARGET_DIR="$2"
      shift 2
      ;;
    -h|--help)
      show_help
      exit 0
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      show_help >&2
      exit 1
      ;;
  esac
done

if [ -z "$TOOL" ]; then
  show_help >&2
  exit 1
fi

if [ "$WITH_HOOKS" = true ] && [ "$TOOL" != "claude" ] && [ "$TOOL" != "all" ]; then
  echo "Warning: --with-hooks only applies to 'claude' or 'all' (ignored for '$TOOL')." >&2
fi

if [ ! -d "$TARGET_DIR" ]; then
  echo "Error: target directory does not exist: $TARGET_DIR" >&2
  exit 1
fi

TARGET_DIR="$(cd -- "$TARGET_DIR" && pwd)"

LEGACY_SKILLS=(
  "ai-context-hub"
  "code-review"
  "discovery"
  "implementation-plan"
  "project-bootstrap"
  "spec-driven-dev"
  "tdd-workflow"
)

copy_skills() {
  local dest_dir="$1"
  mkdir -p "$dest_dir"

  # Remove legacy v1 skills if upgrading an existing installation
  for legacy in "${LEGACY_SKILLS[@]}"; do
    rm -rf "$dest_dir/$legacy"
  done

  for skill_dir in "$HUB_DIR"/skills/*; do
    if [ -d "$skill_dir" ]; then
      local skill_name
      skill_name="$(basename "$skill_dir")"
      rm -rf "$dest_dir/$skill_name"
      cp -R "$skill_dir" "$dest_dir/$skill_name"
    fi
  done
}

install_antigravity() {
  echo "Installing Antigravity adapter into $TARGET_DIR/.agents/ ..."
  mkdir -p "$TARGET_DIR/.agents/rules"

  # Clean up legacy v1 layout
  rm -rf "$TARGET_DIR/.agents/docs" "$TARGET_DIR/.agents/rules/practices"
  rm -f "$TARGET_DIR/.agents/AGENTS.md" "$TARGET_DIR/.agents/rules/global-rules.md"

  cp "$HUB_DIR/core/AGENTS.md" "$TARGET_DIR/.agents/rules/ai-context-hub.md"
  copy_skills "$TARGET_DIR/.agents/skills"
  echo "  -> Installed .agents/rules/ai-context-hub.md and $(ls -1 "$HUB_DIR/skills" | wc -l | tr -d ' ') skills."
}

install_claude() {
  echo "Installing Claude Code adapter into $TARGET_DIR/.claude/ ..."
  mkdir -p "$TARGET_DIR/.claude/rules" "$TARGET_DIR/.claude/agents"

  # Clean up legacy v1 layout
  rm -rf "$TARGET_DIR/.claude/docs" "$TARGET_DIR/.claude/rules/practices"
  rm -f "$TARGET_DIR/.claude/rules/global-rules.md"

  cp "$HUB_DIR/core/AGENTS.md" "$TARGET_DIR/.claude/rules/ai-context-hub.md"
  copy_skills "$TARGET_DIR/.claude/skills"
  cp "$HUB_DIR/harness/claude/agents/reviewer.md" "$TARGET_DIR/.claude/agents/reviewer.md"

  # Create starter CLAUDE.md only if absent and not installing into the hub repo itself.
  # Core rules are auto-loaded via .claude/rules/ai-context-hub.md (do not @-import twice).
  if [ "$TARGET_DIR" = "$HUB_DIR" ]; then
    echo "  -> Skipped starter CLAUDE.md inside ai-context-hub repository."
  elif [ ! -f "$TARGET_DIR/CLAUDE.md" ]; then
    cat > "$TARGET_DIR/CLAUDE.md" <<'EOF'
# Project Context

<!-- Core operating rules are auto-loaded from .claude/rules/ai-context-hub.md -->

## Verification Commands
- Test: `<fill in>`
- Typecheck: `<fill in>`
- Lint: `<fill in>`
- Build: `<fill in>`

## Architecture Map
- `<key directory or entry point>`

## Project Invariants & Gotchas
- `<add only non-obvious rules that cannot be enforced by tests/linters>`
EOF
    echo "  -> Created starter CLAUDE.md (run the 'bootstrap' skill to fill in project commands)."
  else
    echo "  -> Preserved existing CLAUDE.md (Claude Code auto-loads .claude/rules/ai-context-hub.md)."
    if grep -qE '\.claude/(rules/global-rules\.md|rules/practices/|docs/)' "$TARGET_DIR/CLAUDE.md"; then
      echo "  -> WARNING: existing CLAUDE.md references deleted v1 files (.claude/rules/global-rules.md, .claude/rules/practices/, or .claude/docs/). Remove those stale references." >&2
    fi
  fi

  if [ "$WITH_HOOKS" = true ]; then
    mkdir -p "$TARGET_DIR/.claude/hooks"
    cp "$HUB_DIR/harness/claude/hooks/stop-verify.sh" "$TARGET_DIR/.claude/hooks/stop-verify.sh"
    chmod +x "$TARGET_DIR/.claude/hooks/stop-verify.sh"

    if [ ! -f "$TARGET_DIR/.claude/settings.json" ]; then
      cp "$HUB_DIR/harness/claude/settings.json" "$TARGET_DIR/.claude/settings.json"
      echo "  -> Installed .claude/hooks/stop-verify.sh and .claude/settings.json."
    else
      echo "  -> Installed .claude/hooks/stop-verify.sh (preserved existing .claude/settings.json; merge harness/claude/settings.json manually if needed)."
    fi
  fi

  echo "  -> Installed .claude/rules/ai-context-hub.md, reviewer subagent, and $(ls -1 "$HUB_DIR/skills" | wc -l | tr -d ' ') skills."
}

install_cursor() {
  echo "Installing Cursor adapter into $TARGET_DIR/.cursor/ ..."
  mkdir -p "$TARGET_DIR/.cursor/rules"

  # Clean up legacy v1 layout
  rm -rf "$TARGET_DIR/.cursor/context"
  for legacy_mdc in api-design backend code-review database frontend git-workflow global-rules implementation-plan project-bootstrap spec-driven-dev tdd-workflow; do
    rm -f "$TARGET_DIR/.cursor/rules/${legacy_mdc}.mdc"
  done

  # Inline compact core rules directly into an alwaysApply .mdc rule (zero broken @ paths)
  {
    cat <<'EOF'
---
description: Core engineering operating rules and autonomous agent loop
globs:
alwaysApply: true
---

EOF
    cat "$HUB_DIR/core/AGENTS.md"
  } > "$TARGET_DIR/.cursor/rules/ai-context-hub.mdc"

  copy_skills "$TARGET_DIR/.cursor/skills"
  echo "  -> Installed .cursor/rules/ai-context-hub.mdc and $(ls -1 "$HUB_DIR/skills" | wc -l | tr -d ' ') skills."
}

case "$TOOL" in
  antigravity) install_antigravity ;;
  claude)      install_claude ;;
  cursor)      install_cursor ;;
  all)
    install_antigravity
    install_claude
    install_cursor
    ;;
esac

echo "Done."

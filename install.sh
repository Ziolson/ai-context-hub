#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

# AI Context Hub v2 Installer
# Installs compact core rules, self-contained skills, and optional harness files
# for Antigravity, Claude Code, Codex, and Cursor (Grok Build) without fragile
# path rewriting, duplicate rule loading, or deleting user-authored files.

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
GLOBAL_MODE=false
TARGET_SET=false
ACTIVE_TMP=""

cleanup() {
  if [ -n "$ACTIVE_TMP" ]; then
    rm -f -- "$ACTIVE_TMP"
  fi
}
trap cleanup EXIT

START_MARKER="<!-- ai-context-hub:start -->"
END_MARKER="<!-- ai-context-hub:end -->"

show_help() {
  cat <<EOF
Usage: $(basename "$0") <antigravity|claude|codex|cursor|all> [options]

Targets:
  antigravity   Install rules and skills (.agents/skills/) for Antigravity
  claude        Install rules, skills (.claude/skills/), reviewer subagent, and starter CLAUDE.md
  codex         Install managed core block in root AGENTS.md and skills (.agents/skills/) for Codex
  cursor        Install rules and skills (.cursor/skills/) for Cursor / Grok Build
  all           Install all 4 tools using root AGENTS.md as the single shared rules file (zero duplication)

Options:
  --global            Install Codex globally into \${CODEX_HOME:-\$HOME/.codex}/AGENTS.md and \$HOME/.agents/skills/
                      (supported with 'codex' only; cannot be combined with --target)
  --with-hooks        Install Claude Code harness: SessionStart + Stop verification hooks and baseline
                      permissions.deny into .claude/settings.json (merges into existing settings.json)
  --target <dir>      Target project directory (default: current directory)
  -h, --help          Show this help message

Examples:
  $HUB_DIR/install.sh codex
  $HUB_DIR/install.sh codex --global
  $HUB_DIR/install.sh all --with-hooks --target /path/to/my-project
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    antigravity|claude|codex|cursor|all)
      if [ -n "$TOOL" ]; then
        echo "Error: multiple targets specified ('$TOOL' and '$1')." >&2
        exit 1
      fi
      TOOL="$1"
      shift
      ;;
    --global)
      GLOBAL_MODE=true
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
      TARGET_SET=true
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

if [ "$GLOBAL_MODE" = true ]; then
  if [ "$TOOL" != "codex" ]; then
    echo "Error: --global is currently supported only with 'codex' (got '$TOOL')." >&2
    exit 1
  fi
  if [ "$TARGET_SET" = true ]; then
    echo "Error: --global cannot be combined with --target." >&2
    exit 1
  fi
fi

if [ "$WITH_HOOKS" = true ] && [ "$TOOL" != "claude" ] && [ "$TOOL" != "all" ]; then
  echo "Warning: --with-hooks only applies to 'claude' or 'all' (ignored for '$TOOL')." >&2
fi

if [ "$GLOBAL_MODE" = false ]; then
  if [ ! -d "$TARGET_DIR" ]; then
    echo "Error: target directory does not exist: $TARGET_DIR" >&2
    exit 1
  fi
  TARGET_DIR="$(cd -- "$TARGET_DIR" && pwd)"
fi

LEGACY_SKILLS=(
  "ai-context-hub"
  "code-review"
  "discovery"
  "implementation-plan"
  "project-bootstrap"
  "spec-driven-dev"
  "tdd-workflow"
)

# Signature checks ensure v1 cleanup NEVER deletes a user's custom files sharing common names.
is_v1_skill_dir() {
  local dir="$1"
  local base
  base="$(basename -- "$dir")"
  if [ "$base" = "ai-context-hub" ]; then
    return 0
  fi
  [ -f "$dir/SKILL.md" ] && grep -qE '(\.agents/)?(docs/workflows/|rules/global-rules\.md)' "$dir/SKILL.md"
}

is_v1_cursor_rule() {
  local file="$1"
  [ -f "$file" ] && grep -qE '(@\.cursor/context/|@rules/|@docs/workflows/)' "$file"
}

is_v1_global_rule() {
  local file="$1"
  [ -f "$file" ] && grep -qE '(Spec-Driven Development \(SDD\)|docs/workflows/spec-driven-development\.md|\.agents/rules/global-rules\.md)' "$file"
}

SKILL_MARKER="<!-- managed-by: ai-context-hub -->"
LAST_COPIED_SKILLS=0
LAST_SKIPPED_SKILLS=0

is_managed_skill_dir() {
  local dir="$1"
  [ ! -L "$dir" ] && [ -d "$dir" ] && [ -f "$dir/SKILL.md" ] && [ ! -L "$dir/SKILL.md" ] || return 1
  MARKER="$SKILL_MARKER" awk '
    BEGIN { m = ENVIRON["MARKER"]; found = 0 }
    { line = $0; sub(/\r$/, "", line); if (line == m) { found = 1; exit 0 } }
    END { exit !found }
  ' < "$dir/SKILL.md"
}

copy_skills() {
  local dest_dir="$1"
  mkdir -p -- "$dest_dir"
  LAST_COPIED_SKILLS=0
  LAST_SKIPPED_SKILLS=0

  # Remove only verified legacy v1 skill directories; never touch user-authored skills
  for legacy in "${LEGACY_SKILLS[@]}"; do
    if [ ! -L "$dest_dir/$legacy" ] && [ -d "$dest_dir/$legacy" ] && is_v1_skill_dir "$dest_dir/$legacy"; then
      rm -rf -- "$dest_dir/$legacy"
    fi
  done

  for skill_dir in "$HUB_DIR"/skills/*; do
    if [ -d "$skill_dir" ]; then
      local skill_name
      skill_name="$(basename -- "$skill_dir")"
      if [ -e "$dest_dir/$skill_name" ] || [ -L "$dest_dir/$skill_name" ]; then
        if is_managed_skill_dir "$dest_dir/$skill_name"; then
          rm -rf -- "$dest_dir/$skill_name"
          cp -R -- "$skill_dir" "$dest_dir/$skill_name"
          LAST_COPIED_SKILLS=$((LAST_COPIED_SKILLS + 1))
        else
          LAST_SKIPPED_SKILLS=$((LAST_SKIPPED_SKILLS + 1))
          echo "  -> Warning: skipped '$dest_dir/$skill_name' (existing symlink or unmanaged skill without '$SKILL_MARKER'; remove old pre-marker hub skill if you want auto-updates)." >&2
        fi
      else
        cp -R -- "$skill_dir" "$dest_dir/$skill_name"
        LAST_COPIED_SKILLS=$((LAST_COPIED_SKILLS + 1))
      fi
    fi
  done
}

format_skill_summary() {
  if [ "$LAST_SKIPPED_SKILLS" -gt 0 ]; then
    printf '%s skills (%s skipped)' "$LAST_COPIED_SKILLS" "$LAST_SKIPPED_SKILLS"
  else
    printf '%s skills' "$LAST_COPIED_SKILLS"
  fi
}

# Inspect an AGENTS.md file for managed markers (CRLF-safe, stdin-fed to avoid awk operand hazards).
# Prints: "none", "valid", or "corrupt".
inspect_agents_markers() {
  local file="$1"
  if [ ! -f "$file" ]; then
    printf 'none\n'
    return 0
  fi

  START_MARKER="$START_MARKER" END_MARKER="$END_MARKER" awk '
    BEGIN { s = ENVIRON["START_MARKER"]; e = ENVIRON["END_MARKER"]; sc = 0; ec = 0; sl = 0; el = 0 }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line == s) { sc++; if (sl == 0) sl = NR }
      if (line == e) { ec++; if (el == 0) el = NR }
    }
    END {
      if (sc == 0 && ec == 0) print "none"
      else if (sc == 1 && ec == 1 && sl < el) print "valid"
      else print "corrupt"
    }
  ' < "$file"
}

has_managed_root_agents() {
  [ "$(inspect_agents_markers "$TARGET_DIR/AGENTS.md")" = "valid" ]
}

claude_imports_agents_md() {
  local claude_file="$1"
  [ -f "$claude_file" ] && tr -d '\r' < "$claude_file" | grep -qxE '[[:space:]]*@AGENTS\.md[[:space:]]*'
}

# Create or update a managed block inside an AGENTS.md file without overwriting
# user-authored content outside the markers, preserving permissions and symlinks.
sync_managed_agents_md() {
  local target_file="$1"
  local include_project_skeleton="$2" # "true" or "false"
  local core_file="$HUB_DIR/core/AGENTS.md"

  if [ ! -r "$core_file" ]; then
    echo "Error: cannot read core rules file: $core_file" >&2
    exit 1
  fi

  mkdir -p -- "$(dirname -- "$target_file")"

  if [ ! -f "$target_file" ] && [ ! -L "$target_file" ]; then
    {
      printf '%s\n' "$START_MARKER"
      cat -- "$core_file"
      printf '%s\n' "$END_MARKER"
      if [ "$include_project_skeleton" = "true" ]; then
        cat <<'EOF'

## Project-Specific Context

### Verification & Run Commands
- Fast local check (<60 s, for .ai-hub-verify): `<fill in>`
- Full CI suite: `<fill in>`
- Targeted test: `<fill in>`
- Build / Static Check: `<fill in>`
- Run / Smoke Check: `<fill in if applicable>`

### Hidden Invariants & External Constraints
- `<add only facts an agent cannot see by reading the code: external consumers, subtle gotchas, generated files>`
EOF
      fi
    } > "$target_file"
    return 0
  fi

  local marker_status
  marker_status="$(inspect_agents_markers "$target_file")"

  if [ "$marker_status" = "corrupt" ]; then
    echo "Error: corrupted or unmatched ai-context-hub markers in $target_file. Fix or remove '$START_MARKER' / '$END_MARKER' and re-run." >&2
    exit 1
  fi

  ACTIVE_TMP="$(mktemp)"

  if [ "$marker_status" = "valid" ]; then
    START_MARKER="$START_MARKER" END_MARKER="$END_MARKER" CORE_FILE="$core_file" awk '
      function emit_block(   cf, line, rc) {
        cf = ENVIRON["CORE_FILE"]
        print s
        while ((rc = (getline line < cf)) > 0) {
          print line
        }
        close(cf)
        if (rc < 0) {
          print "Error: failed reading " cf > "/dev/stderr"
          exit 1
        }
        print e
      }
      BEGIN { s = ENVIRON["START_MARKER"]; e = ENVIRON["END_MARKER"]; in_block = 0 }
      {
        clean = $0
        sub(/\r$/, "", clean)
        if (clean == s) {
          emit_block()
          in_block = 1
          next
        }
        if (in_block) {
          if (clean == e) in_block = 0
          next
        }
        print $0
      }
    ' < "$target_file" > "$ACTIVE_TMP"
  else
    # Existing AGENTS.md without markers: prepend managed block and preserve user content
    {
      printf '%s\n' "$START_MARKER"
      cat -- "$core_file"
      printf '%s\n\n' "$END_MARKER"
      cat -- "$target_file"
    } > "$ACTIVE_TMP"
  fi

  # Write through redirection rather than mv so existing file permissions and symlinks are preserved
  cat -- "$ACTIVE_TMP" > "$target_file"
  rm -f -- "$ACTIVE_TMP"
  ACTIVE_TMP=""
}

# Merge baseline permissions.deny and SessionStart/Stop hooks into an existing
# .claude/settings.json without removing or duplicating user settings.
merge_claude_settings() {
  local target_settings="$1"
  local template_settings="$HUB_DIR/harness/claude/settings.json"

  if [ ! -f "$target_settings" ]; then
    cp -- "$template_settings" "$target_settings"
    echo "  -> Installed .claude/settings.json (baseline permissions.deny + SessionStart/Stop hooks)."
    return 0
  fi

  if ! command -v python3 >/dev/null 2>&1; then
    echo "  -> Warning: python3 not found; preserved existing .claude/settings.json (merge $template_settings manually)." >&2
    return 0
  fi

  ACTIVE_TMP="$(mktemp)"
  python3 - "$target_settings" "$template_settings" "$ACTIVE_TMP" <<'PY'
import json, sys

target_path, template_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]

try:
    with open(target_path, encoding="utf-8") as f:
        existing = json.load(f)
except Exception as exc:
    print(f"Error: existing {target_path} is not valid JSON ({exc}). Fix it before running --with-hooks.", file=sys.stderr)
    sys.exit(1)

if not isinstance(existing, dict):
    print(f"Error: existing {target_path} must be a JSON object.", file=sys.stderr)
    sys.exit(1)

with open(template_path, encoding="utf-8") as f:
    template = json.load(f)

# 1. Merge permissions.deny (deduplicated, preserving user order)
perms = existing.setdefault("permissions", {})
if not isinstance(perms, dict):
    print(f"Error: 'permissions' in {target_path} must be a JSON object.", file=sys.stderr)
    sys.exit(1)

deny = perms.setdefault("deny", [])
if not isinstance(deny, list):
    print(f"Error: 'permissions.deny' in {target_path} must be a JSON array.", file=sys.stderr)
    sys.exit(1)

for rule in template.get("permissions", {}).get("deny", []):
    if rule not in deny:
        deny.append(rule)

# 2. Merge hooks by event (SessionStart, Stop), avoiding duplicate hook commands
hooks = existing.setdefault("hooks", {})
if not isinstance(hooks, dict):
    print(f"Error: 'hooks' in {target_path} must be a JSON object.", file=sys.stderr)
    sys.exit(1)

for event_name, tpl_entries in template.get("hooks", {}).items():
    ev_list = hooks.setdefault(event_name, [])
    if not isinstance(ev_list, list):
        print(f"Error: 'hooks.{event_name}' in {target_path} must be a JSON array.", file=sys.stderr)
        sys.exit(1)

    existing_cmds = set()
    for entry in ev_list:
        if isinstance(entry, dict):
            entry_hooks = entry.get("hooks")
            if isinstance(entry_hooks, list):
                for h in entry_hooks:
                    if isinstance(h, dict) and isinstance(h.get("command"), str):
                        existing_cmds.add(h["command"])

    for tpl_entry in tpl_entries:
        tpl_cmds = [
            h.get("command")
            for h in tpl_entry.get("hooks", [])
            if isinstance(h, dict) and isinstance(h.get("command"), str)
        ]
        if not any(cmd in existing_cmds for cmd in tpl_cmds):
            ev_list.append(tpl_entry)
            existing_cmds.update(tpl_cmds)

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(existing, f, indent=2)
    f.write("\n")
PY

  cat -- "$ACTIVE_TMP" > "$target_settings"
  rm -f -- "$ACTIVE_TMP"
  ACTIVE_TMP=""
  echo "  -> Merged baseline permissions.deny and SessionStart/Stop hooks into existing .claude/settings.json."
}

install_codex_global() {
  if [ -z "${HOME:-}" ]; then
    echo "Error: HOME environment variable is not set." >&2
    exit 1
  fi

  local raw_codex_home="${CODEX_HOME:-$HOME/.codex}"
  mkdir -p -- "$raw_codex_home"
  local codex_home
  codex_home="$(cd -- "$raw_codex_home" && pwd)"
  local skills_dir="$HOME/.agents/skills"

  echo "Installing Codex globally into $codex_home and $skills_dir ..."
  sync_managed_agents_md "$codex_home/AGENTS.md" "false"
  copy_skills "$skills_dir"
  echo "  -> Updated $codex_home/AGENTS.md and installed $(format_skill_summary) in $skills_dir."
}

install_codex() {
  if [ "$GLOBAL_MODE" = true ]; then
    install_codex_global
    return 0
  fi

  echo "Installing Codex adapter into $TARGET_DIR ..."
  if [ "$TARGET_DIR" = "$HUB_DIR" ]; then
    echo "  -> Skipped root AGENTS.md inside ai-context-hub repository."
  else
    sync_managed_agents_md "$TARGET_DIR/AGENTS.md" "true"
    echo "  -> Synced managed core block in AGENTS.md."

    # Remove standalone duplicate rules now covered by root AGENTS.md
    if [ -f "$TARGET_DIR/.agents/rules/ai-context-hub.md" ]; then
      rm -f -- "$TARGET_DIR/.agents/rules/ai-context-hub.md"
      echo "  -> Removed .agents/rules/ai-context-hub.md (root AGENTS.md now serves Antigravity & Codex without duplication)."
    fi
    if [ -f "$TARGET_DIR/.cursor/rules/ai-context-hub.mdc" ]; then
      rm -f -- "$TARGET_DIR/.cursor/rules/ai-context-hub.mdc"
      echo "  -> Removed .cursor/rules/ai-context-hub.mdc (root AGENTS.md now serves Cursor / Grok Build & Codex without duplication)."
    fi
    if [ -f "$TARGET_DIR/.claude/rules/ai-context-hub.md" ] && claude_imports_agents_md "$TARGET_DIR/CLAUDE.md"; then
      rm -f -- "$TARGET_DIR/.claude/rules/ai-context-hub.md"
      echo "  -> Removed .claude/rules/ai-context-hub.md (CLAUDE.md already imports shared @AGENTS.md)."
    fi
  fi

  copy_skills "$TARGET_DIR/.agents/skills"
  echo "  -> Installed $(format_skill_summary) in .agents/skills/."
}

install_antigravity() {
  echo "Installing Antigravity adapter into $TARGET_DIR/.agents/ ..."

  # Clean up verified legacy v1 files only
  if [ -f "$TARGET_DIR/.agents/docs/workflows/spec-driven-development.md" ]; then
    rm -rf -- "$TARGET_DIR/.agents/docs"
  fi
  if [ -d "$TARGET_DIR/.agents/rules/practices" ] && [ -f "$TARGET_DIR/.agents/rules/practices/api-design.md" ] && grep -q 'rules/global-rules\.md' "$TARGET_DIR/.agents/rules/practices/api-design.md"; then
    rm -rf -- "$TARGET_DIR/.agents/rules/practices"
  fi
  if is_v1_global_rule "$TARGET_DIR/.agents/AGENTS.md"; then
    rm -f -- "$TARGET_DIR/.agents/AGENTS.md"
  fi
  if is_v1_global_rule "$TARGET_DIR/.agents/rules/global-rules.md"; then
    rm -f -- "$TARGET_DIR/.agents/rules/global-rules.md"
  fi

  if has_managed_root_agents; then
    rm -f -- "$TARGET_DIR/.agents/rules/ai-context-hub.md"
    echo "  -> Using shared root AGENTS.md (skipped duplicate .agents/rules/ai-context-hub.md)."
  else
    mkdir -p -- "$TARGET_DIR/.agents/rules"
    cp -- "$HUB_DIR/core/AGENTS.md" "$TARGET_DIR/.agents/rules/ai-context-hub.md"
    echo "  -> Installed .agents/rules/ai-context-hub.md."
  fi

  copy_skills "$TARGET_DIR/.agents/skills"
  echo "  -> Installed $(format_skill_summary) in .agents/skills/."
}

install_claude() {
  echo "Installing Claude Code adapter into $TARGET_DIR/.claude/ ..."
  mkdir -p -- "$TARGET_DIR/.claude/agents"

  # Clean up verified legacy v1 files only
  if [ -f "$TARGET_DIR/.claude/docs/workflows/spec-driven-development.md" ]; then
    rm -rf -- "$TARGET_DIR/.claude/docs"
  fi
  if [ -d "$TARGET_DIR/.claude/rules/practices" ] && [ -f "$TARGET_DIR/.claude/rules/practices/api-design.md" ] && grep -q 'rules/global-rules\.md' "$TARGET_DIR/.claude/rules/practices/api-design.md"; then
    rm -rf -- "$TARGET_DIR/.claude/rules/practices"
  fi
  if is_v1_global_rule "$TARGET_DIR/.claude/rules/global-rules.md"; then
    rm -f -- "$TARGET_DIR/.claude/rules/global-rules.md"
  fi

  copy_skills "$TARGET_DIR/.claude/skills"
  cp -- "$HUB_DIR/harness/claude/agents/reviewer.md" "$TARGET_DIR/.claude/agents/reviewer.md"

  local uses_shared_agents=false

  if [ "$TARGET_DIR" = "$HUB_DIR" ]; then
    echo "  -> Skipped starter CLAUDE.md inside ai-context-hub repository."
  elif [ ! -f "$TARGET_DIR/CLAUDE.md" ]; then
    if has_managed_root_agents; then
      cat > "$TARGET_DIR/CLAUDE.md" <<'EOF'
<!-- Shared operating rules and project context live in AGENTS.md -->
@AGENTS.md
EOF
      uses_shared_agents=true
      echo "  -> Created CLAUDE.md importing shared @AGENTS.md."
    else
      cat > "$TARGET_DIR/CLAUDE.md" <<'EOF'
# Project Context

<!-- Core operating rules are auto-loaded from .claude/rules/ai-context-hub.md -->

## Verification & Run Commands
- Fast local check (<60 s, for .ai-hub-verify): `<fill in>`
- Full CI suite: `<fill in>`
- Targeted test: `<fill in>`
- Build / Static Check: `<fill in>`
- Run / Smoke Check: `<fill in if applicable>`

## Hidden Invariants & External Constraints
- `<add only facts an agent cannot see by reading the code: external consumers, subtle gotchas, generated files>`
EOF
      echo "  -> Created starter CLAUDE.md (run the 'bootstrap' skill to fill in project commands)."
    fi
  else
    if has_managed_root_agents && claude_imports_agents_md "$TARGET_DIR/CLAUDE.md"; then
      uses_shared_agents=true
      echo "  -> Preserved existing CLAUDE.md (imports shared managed @AGENTS.md)."
    else
      echo "  -> Preserved existing CLAUDE.md (Claude Code auto-loads .claude/rules/ai-context-hub.md)."
    fi
    if grep -qE '\.claude/(rules/global-rules\.md|rules/practices/|docs/)' "$TARGET_DIR/CLAUDE.md"; then
      echo "  -> WARNING: existing CLAUDE.md references deleted v1 files (.claude/rules/global-rules.md, .claude/rules/practices/, or .claude/docs/). Remove those stale references." >&2
    fi
  fi

  if [ "$uses_shared_agents" = true ]; then
    rm -f -- "$TARGET_DIR/.claude/rules/ai-context-hub.md"
  else
    mkdir -p -- "$TARGET_DIR/.claude/rules"
    cp -- "$HUB_DIR/core/AGENTS.md" "$TARGET_DIR/.claude/rules/ai-context-hub.md"
  fi

  if [ "$WITH_HOOKS" = true ]; then
    mkdir -p -- "$TARGET_DIR/.claude/hooks"
    cp -- "$HUB_DIR/harness/claude/hooks/session-start.sh" "$TARGET_DIR/.claude/hooks/session-start.sh"
    cp -- "$HUB_DIR/harness/claude/hooks/stop-verify.sh" "$TARGET_DIR/.claude/hooks/stop-verify.sh"
    chmod +x "$TARGET_DIR/.claude/hooks/session-start.sh" "$TARGET_DIR/.claude/hooks/stop-verify.sh"
    merge_claude_settings "$TARGET_DIR/.claude/settings.json"
  fi

  echo "  -> Installed Claude Code reviewer subagent and $(format_skill_summary)."
}

install_cursor() {
  echo "Installing Cursor / Grok Build adapter into $TARGET_DIR/.cursor/ ..."

  # Clean up verified legacy v1 files only (never remove custom user rules)
  if [ -f "$TARGET_DIR/.cursor/context/docs/workflows/spec-driven-development.md" ]; then
    rm -rf -- "$TARGET_DIR/.cursor/context"
  fi
  for legacy_mdc in api-design backend code-review database frontend git-workflow global-rules implementation-plan project-bootstrap spec-driven-dev tdd-workflow; do
    if is_v1_cursor_rule "$TARGET_DIR/.cursor/rules/${legacy_mdc}.mdc"; then
      rm -f -- "$TARGET_DIR/.cursor/rules/${legacy_mdc}.mdc"
    fi
  done

  if has_managed_root_agents; then
    rm -f -- "$TARGET_DIR/.cursor/rules/ai-context-hub.mdc"
    echo "  -> Using shared root AGENTS.md (skipped duplicate .cursor/rules/ai-context-hub.mdc)."
  else
    mkdir -p -- "$TARGET_DIR/.cursor/rules"
    # Inline compact core rules directly into an alwaysApply .mdc rule (zero broken @ paths)
    {
      cat <<'EOF'
---
description: Core engineering operating rules and autonomous agent loop
globs:
alwaysApply: true
---

EOF
      cat -- "$HUB_DIR/core/AGENTS.md"
    } > "$TARGET_DIR/.cursor/rules/ai-context-hub.mdc"
    echo "  -> Installed .cursor/rules/ai-context-hub.mdc."
  fi

  copy_skills "$TARGET_DIR/.cursor/skills"
  echo "  -> Installed $(format_skill_summary) in .cursor/skills/."
}

case "$TOOL" in
  antigravity) install_antigravity ;;
  claude)      install_claude ;;
  codex)       install_codex ;;
  cursor)      install_cursor ;;
  all)
    # Run codex first so root AGENTS.md acts as the single shared rules file
    # for Codex, Antigravity, Cursor/Grok Build, and Claude Code (@AGENTS.md).
    install_codex
    install_antigravity
    install_cursor
    install_claude
    ;;
esac

echo "Done."

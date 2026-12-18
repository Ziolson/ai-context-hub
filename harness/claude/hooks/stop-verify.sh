#!/usr/bin/env bash
# Deterministic verification Stop hook for Claude Code.
# When a repository commits `.ai-hub-verify` containing its verification
# command(s), this hook runs them whenever the session introduced uncommitted
# edits OR new commits since SessionStart, giving the agent up to MAX_ATTEMPTS
# (default: 3) retry loops before stopping with an explicit RED warning.

set -euo pipefail

INPUT=""
if [ ! -t 0 ]; then
  INPUT="$(cat || true)"
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi

extract_session_key() {
  local raw=""
  if command -v python3 >/dev/null 2>&1 && [ -n "$INPUT" ]; then
    raw="$(python3 -c 'import json, sys
try:
    d = json.loads(sys.stdin.read())
    val = d.get("session_id") if isinstance(d, dict) else ""
    print(val if isinstance(val, str) else "")
except Exception:
    pass
' <<< "$INPUT" 2>/dev/null || true)"
  fi
  if [ -z "$raw" ] && [ -n "$INPUT" ]; then
    raw="$(printf '%s' "$INPUT" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
  fi
  raw="$(printf '%s' "$raw" | tr -cd 'A-Za-z0-9._-')"
  if [ -z "$raw" ]; then
    printf 'default\n'
  else
    printf '%s\n' "$raw"
  fi
}

REPO_ROOT="$(git rev-parse --show-toplevel)"
GIT_DIR="$(git -C "$REPO_ROOT" rev-parse --absolute-git-dir)"
STATE_DIR="$GIT_DIR/ai-hub"
mkdir -p -- "$STATE_DIR"

SESSION_KEY="$(extract_session_key)"
BASE_FILE="$STATE_DIR/base-$SESSION_KEY"
ATTEMPTS_FILE="$STATE_DIR/attempts-$SESSION_KEY"
METRICS_LOG="$STATE_DIR/metrics.log"

MAX_ATTEMPTS="${AI_HUB_MAX_VERIFY_ATTEMPTS:-3}"
case "$MAX_ATTEMPTS" in
  ''|*[!0-9]*) MAX_ATTEMPTS=3 ;;
esac

log_metric() {
  local status="$1"
  local attempt="$2"
  local ts
  ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf 'unknown')"
  printf '%s status=%s attempt=%s/%s session=%s\n' "$ts" "$status" "$attempt" "$MAX_ATTEMPTS" "$SESSION_KEY" >> "$METRICS_LOG" 2>/dev/null || true
}

read_attempts() {
  local val="0"
  if [ -f "$ATTEMPTS_FILE" ]; then
    val="$(tr -cd '0-9' < "$ATTEMPTS_FILE" || true)"
  fi
  if [ -z "$val" ]; then
    printf '0\n'
  else
    printf '%s\n' "$val"
  fi
}

handle_failure() {
  local reason="$1"
  local detail="${2:-}"
  local attempts
  attempts="$(read_attempts)"
  attempts=$((attempts + 1))

  if [ "$attempts" -le "$MAX_ATTEMPTS" ]; then
    printf '%s\n' "$attempts" > "$ATTEMPTS_FILE"
    log_metric "fail" "$attempts"
    echo "$reason (attempt $attempts/$MAX_ATTEMPTS — fix the issue and try again)" >&2
    if [ -n "$detail" ]; then
      printf '%s\n' "$detail" >&2
    fi
    exit 2
  else
    # Reset counter for the next user turn, allow stop, and surface a loud RED warning
    printf '0\n' > "$ATTEMPTS_FILE"
    log_metric "exhausted" "$MAX_ATTEMPTS"
    local msg="WARNING: Verification is STILL RED after $MAX_ATTEMPTS retry attempts ($reason). Do not treat these changes as passing."
    echo "$msg" >&2
    if [ -n "$detail" ]; then
      printf '%s\n' "$detail" >&2
    fi
    printf '{"systemMessage": "%s"}\n' "$(printf '%s' "$msg" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    exit 0
  fi
}

# Detect changes: dirty working tree OR commits since SessionStart base HEAD
WORKTREE_DIRTY=false
if [ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]; then
  WORKTREE_DIRTY=true
fi

BASE_SHA=""
if [ -f "$BASE_FILE" ]; then
  BASE_SHA="$(tr -d '\r\n' < "$BASE_FILE" || true)"
fi

COMMITS_CHANGED=false
if [ "$BASE_SHA" = "__EMPTY_REPO__" ]; then
  if git -C "$REPO_ROOT" rev-parse --verify HEAD >/dev/null 2>&1; then
    COMMITS_CHANGED=true
  fi
elif [ -n "$BASE_SHA" ] && git -C "$REPO_ROOT" cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
  if [ -n "$(git -C "$REPO_ROOT" diff --name-only "$BASE_SHA" HEAD 2>/dev/null || true)" ]; then
    COMMITS_CHANGED=true
  fi
fi

if [ "$WORKTREE_DIRTY" = false ] && [ "$COMMITS_CHANGED" = false ]; then
  exit 0
fi

VERIFY_FILE="$REPO_ROOT/.ai-hub-verify"

# Check tampering BEFORE the opt-in absence check so deleting `.ai-hub-verify`
# (in working tree or via commit) or replacing it with a symlink/dir cannot bypass verification.
if [ -L "$VERIFY_FILE" ] || { [ -e "$VERIFY_FILE" ] && [ ! -f "$VERIFY_FILE" ]; }; then
  handle_failure "Verification blocked: .ai-hub-verify must be a regular file, not a symlink or directory"
fi

if [ -n "$(git -C "$REPO_ROOT" status --porcelain -- .ai-hub-verify)" ]; then
  handle_failure "Verification blocked: .ai-hub-verify is untracked, modified, or deleted in the working tree"
fi

if [ "$BASE_SHA" = "__EMPTY_REPO__" ]; then
  if git -C "$REPO_ROOT" ls-files --error-unmatch .ai-hub-verify >/dev/null 2>&1; then
    handle_failure "Verification blocked: .ai-hub-verify was added during this session; commit and start a fresh session to trust it"
  fi
elif [ -n "$BASE_SHA" ] && git -C "$REPO_ROOT" cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
  if [ -n "$(git -C "$REPO_ROOT" diff --name-only "$BASE_SHA" HEAD -- .ai-hub-verify 2>/dev/null || true)" ]; then
    handle_failure "Verification blocked: .ai-hub-verify was added, modified, or deleted in a commit during this session"
  fi
fi

# Opt-in per repository: no-op only if `.ai-hub-verify` genuinely does not exist (and was not deleted this session)
if [ ! -e "$VERIFY_FILE" ]; then
  exit 0
fi

# Refuse gitignored/untracked `.ai-hub-verify` files
if ! git -C "$REPO_ROOT" ls-files --error-unmatch .ai-hub-verify >/dev/null 2>&1; then
  handle_failure "Verification blocked: .ai-hub-verify must be tracked and committed in git"
fi

# Strip CRLF and filter comments/blank lines; execute all remaining lines strictly
VERIFY_SCRIPT="$(tr -d '\r' < "$VERIFY_FILE" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' || true)"
if [ -z "$VERIFY_SCRIPT" ]; then
  exit 0
fi

OUTPUT_FILE="$(mktemp)"
trap 'rm -f -- "$OUTPUT_FILE"' EXIT

if ! (cd -- "$REPO_ROOT" && bash -euo pipefail -c "$VERIFY_SCRIPT") >"$OUTPUT_FILE" 2>&1; then
  DETAIL="$(printf 'Command(s):\n%s\n--- Output (last 80 lines) ---\n%s' "$VERIFY_SCRIPT" "$(tail -n 80 "$OUTPUT_FILE")")"
  handle_failure "Verification failed for .ai-hub-verify" "$DETAIL"
fi

# Verification passed: reset retry counter and advance session base if working tree is clean
printf '0\n' > "$ATTEMPTS_FILE"
log_metric "pass" "0"
if [ "$WORKTREE_DIRTY" = false ] && HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse --verify HEAD 2>/dev/null)"; then
  printf '%s\n' "$HEAD_SHA" > "$BASE_FILE"
fi

exit 0

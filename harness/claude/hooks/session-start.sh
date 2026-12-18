#!/usr/bin/env bash
# SessionStart hook for Claude Code.
# Records the starting HEAD commit for the current session inside the git
# directory (worktree-safe) so stop-verify.sh catches both uncommitted edits
# and commits created by the agent during the session.
# Preserves existing base/attempt/cache state across `compact` and `resume` events.

set -euo pipefail

INPUT=""
if [ ! -t 0 ]; then
  INPUT="$(cat || true)"
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi

extract_json_string() {
  local key="$1"
  local raw=""
  if command -v python3 >/dev/null 2>&1 && [ -n "$INPUT" ]; then
    raw="$(python3 -c 'import json, sys
key = sys.argv[1]
try:
    d = json.loads(sys.stdin.read())
    val = d.get(key) if isinstance(d, dict) else ""
    print(val if isinstance(val, str) else "")
except Exception:
    pass
' "$key" <<< "$INPUT" 2>/dev/null || true)"
  fi
  if [ -z "$raw" ] && [ -n "$INPUT" ]; then
    raw="$(printf '%s' "$INPUT" | sed -n 's/.*"'"$key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
  fi
  printf '%s' "$raw"
}

REPO_ROOT="$(git rev-parse --show-toplevel)"
GIT_DIR="$(git -C "$REPO_ROOT" rev-parse --absolute-git-dir)"
STATE_DIR="$GIT_DIR/ai-hub"
mkdir -p -- "$STATE_DIR"

SESSION_KEY="$(extract_json_string "session_id" | tr -cd 'A-Za-z0-9._-')"
if [ -z "$SESSION_KEY" ]; then
  SESSION_KEY="default"
fi

SOURCE="$(extract_json_string "source")"
BASE_FILE="$STATE_DIR/base-$SESSION_KEY"
ATTEMPTS_FILE="$STATE_DIR/attempts-$SESSION_KEY"
LAST_GREEN_FILE="$STATE_DIR/last-green-$SESSION_KEY"
RED_ACK_FILE="$STATE_DIR/red-ack-$SESSION_KEY"
PROT_WARNED_FILE="$STATE_DIR/prot-warned-$SESSION_KEY"

# Never reset the session baseline, retry counter, or cache on compaction or resume
if { [ "$SOURCE" = "compact" ] || [ "$SOURCE" = "resume" ]; } && [ -f "$BASE_FILE" ]; then
  exit 0
fi

if HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse --verify HEAD 2>/dev/null)"; then
  printf '%s\n' "$HEAD_SHA" > "$BASE_FILE"
else
  printf '__EMPTY_REPO__\n' > "$BASE_FILE"
fi

printf '0\n' > "$ATTEMPTS_FILE"
rm -f -- "$LAST_GREEN_FILE" "$RED_ACK_FILE" "$PROT_WARNED_FILE"
exit 0

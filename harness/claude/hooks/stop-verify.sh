#!/usr/bin/env bash
# Deterministic verification Stop hook for Claude Code.
# When a repository commits a `.ai-hub-verify` file containing its verification
# command(s) (e.g. `npm run typecheck && npm test`), this hook runs them
# automatically whenever the working tree has changes and feeds any failure
# back into the agent loop.

set -euo pipefail

# Read hook JSON payload from stdin (if present) and guard against infinite loops.
# Avoid piping $INPUT to `grep -q` under `pipefail` (SIGPIPE on >64KB payloads).
INPUT=""
if [ ! -t 0 ]; then
  INPUT="$(cat || true)"
fi

if grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<< "$INPUT"; then
  exit 0
fi

# Only run inside a git repository with local changes.
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi

if [ -z "$(git status --porcelain)" ]; then
  exit 0
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
VERIFY_FILE="$REPO_ROOT/.ai-hub-verify"

# Refuse symlinked verify files to prevent indirection attacks.
if [ -L "$VERIFY_FILE" ]; then
  echo "Verification blocked: .ai-hub-verify must be a regular file, not a symlink." >&2
  exit 2
fi

# Opt-in per repository: no-op if `.ai-hub-verify` is not configured.
if [ ! -f "$VERIFY_FILE" ]; then
  exit 0
fi

# Prevent mid-session gate tampering: `.ai-hub-verify` must be tracked and unmodified.
if [ -n "$(git -C "$REPO_ROOT" status --porcelain -- .ai-hub-verify)" ]; then
  echo "Verification blocked: .ai-hub-verify is untracked or modified. Commit .ai-hub-verify before relying on automated Stop verification." >&2
  exit 2
fi

# Strip CRLF and filter comments/blank lines; execute all remaining lines strictly.
VERIFY_SCRIPT="$(tr -d '\r' < "$VERIFY_FILE" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' || true)"
if [ -z "$VERIFY_SCRIPT" ]; then
  exit 0
fi

OUTPUT_FILE="$(mktemp)"
trap 'rm -f "$OUTPUT_FILE"' EXIT

if ! (cd "$REPO_ROOT" && bash -euo pipefail -c "$VERIFY_SCRIPT") >"$OUTPUT_FILE" 2>&1; then
  echo "Verification failed for .ai-hub-verify:" >&2
  printf '%s\n' "$VERIFY_SCRIPT" >&2
  echo "--- Output (last 80 lines) ---" >&2
  tail -n 80 "$OUTPUT_FILE" >&2
  exit 2
fi

exit 0

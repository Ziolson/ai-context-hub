#!/usr/bin/env bash
# Deterministic verification Stop hook for Claude Code.
# - Verifies uncommitted edits AND commits created since SessionStart.
# - Caches the last-green repo state fingerprint so unchanged follow-up Q&A turns
#   do not re-run slow checks.
# - Records `red-acknowledged` after MAX_ATTEMPTS (default: 3) exhausted retries
#   so subsequent conversational questions respect Intent Boundary until files change.
# - Enforces optional committed `.ai-hub-protected` check/config file globs
#   (catching working-tree, staged-only, committed, and `git mv` rename edits).
# - Protects both `.ai-hub-verify` and `.ai-hub-protected` against mid-session tampering.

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

emit_system_message() {
  local msg="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json, sys; print(json.dumps({"systemMessage": sys.argv[1]}))' "$msg"
  else
    local flat
    flat="$(printf '%s' "$msg" | tr '\r\n\t' '   ' | sed 's/\\/\\\\/g; s/"/\\"/g')"
    printf '{"systemMessage": "%s"}\n' "$flat"
  fi
}

REPO_ROOT="$(git rev-parse --show-toplevel)"
GIT_DIR="$(git -C "$REPO_ROOT" rev-parse --absolute-git-dir)"
STATE_DIR="$GIT_DIR/ai-hub"
mkdir -p -- "$STATE_DIR"

SESSION_KEY="$(extract_session_key)"
BASE_FILE="$STATE_DIR/base-$SESSION_KEY"
ATTEMPTS_FILE="$STATE_DIR/attempts-$SESSION_KEY"
LAST_GREEN_FILE="$STATE_DIR/last-green-$SESSION_KEY"
RED_ACK_FILE="$STATE_DIR/red-ack-$SESSION_KEY"
PROT_WARNED_FILE="$STATE_DIR/prot-warned-$SESSION_KEY"
METRICS_LOG="$STATE_DIR/metrics.log"

MAX_ATTEMPTS="${AI_HUB_MAX_VERIFY_ATTEMPTS:-3}"
case "$MAX_ATTEMPTS" in
  ''|*[!0-9]*) MAX_ATTEMPTS=3 ;;
esac

BASE_SHA=""
FINGERPRINT=""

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

# Compute an exact fingerprint of repo state (BASE_SHA, HEAD, status, staged &
# unstaged diffs, untracked file contents, and control file lstat/content).
# Returns empty string when python3 is unavailable (disables caching safely
# rather than risking collision-prone cache hits or non-blocking exit 1).
compute_state_fingerprint() {
  if ! command -v python3 >/dev/null 2>&1; then
    return 0
  fi

  python3 - "$REPO_ROOT" "$BASE_SHA" <<'PY' 2>/dev/null || true
import hashlib, os, subprocess, sys

repo, base_sha = sys.argv[1], sys.argv[2]
h = hashlib.sha256()
h.update(b"BASE\0" + base_sha.encode("utf-8", "surrogateescape") + b"\0")

def git_out(*args):
    p = subprocess.run(["git", "-C", repo, *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return p.returncode, p.stdout

def hash_path(tag, rel_b, full):
    h.update(tag + b"\0" + rel_b + b"\0")
    try:
        st = os.lstat(full)
        h.update(f"{st.st_mode}:{st.st_size}".encode("ascii") + b"\0")
        if os.path.islink(full):
            h.update(b"L\0" + os.fsencode(os.readlink(full)) + b"\0")
        elif os.path.isfile(full):
            h.update(b"F\0")
            with open(full, "rb") as f:
                while True:
                    chunk = f.read(65536)
                    if not chunk:
                        break
                    h.update(chunk)
            h.update(b"\0")
        elif os.path.isdir(full):
            h.update(b"D\0")
        else:
            h.update(b"O\0")
    except OSError as exc:
        h.update(f"ERR:{exc.errno}\0".encode("ascii"))

rc, head = git_out("rev-parse", "--verify", "HEAD")
has_head = (rc == 0)
h.update(b"HEAD\0" + (head.strip() if has_head else b"__EMPTY__") + b"\0")

_, status = git_out("status", "--porcelain=v1", "-z", "-uall")
h.update(b"STATUS\0" + status + b"\0")

if has_head:
    _, diff_wt = git_out("diff", "--binary", "HEAD")
    _, diff_idx = git_out("diff", "--binary", "--cached", "HEAD")
    h.update(b"DIFF_WT\0" + diff_wt + b"\0DIFF_IDX\0" + diff_idx + b"\0")
else:
    _, d1 = git_out("diff", "--binary", "--cached")
    _, d2 = git_out("diff", "--binary")
    h.update(b"DIFF\0" + d1 + b"\0" + d2 + b"\0")

_, untracked = git_out("ls-files", "--others", "--exclude-standard", "-z")
for rel_b in sorted(p for p in untracked.split(b"\0") if p):
    hash_path(b"U", rel_b, os.path.join(repo, os.fsdecode(rel_b)))

# Always hash control files explicitly so even gitignored ones invalidate cache
for ctrl in (".ai-hub-verify", ".ai-hub-protected"):
    full = os.path.join(repo, ctrl)
    if os.path.lexists(full):
        hash_path(b"CTRL", ctrl.encode("ascii"), full)
    else:
        h.update(b"CTRL_ABSENT\0" + ctrl.encode("ascii") + b"\0")

print(h.hexdigest())
PY
}

handle_failure() {
  local reason="$1"
  local detail="${2:-}"
  local attempts
  attempts="$(read_attempts)"
  attempts=$((attempts + 1))

  rm -f -- "$LAST_GREEN_FILE"

  if [ "$attempts" -le "$MAX_ATTEMPTS" ]; then
    printf '%s\n' "$attempts" > "$ATTEMPTS_FILE"
    log_metric "fail" "$attempts"
    echo "$reason (attempt $attempts/$MAX_ATTEMPTS — fix the issue and try again)" >&2
    if [ -n "$detail" ]; then
      printf '%s\n' "$detail" >&2
    fi
    exit 2
  else
    # Reset counter, mark this fingerprint as red-acknowledged so pure Q&A turns
    # do not re-block until files change, and surface a loud RED warning.
    printf '0\n' > "$ATTEMPTS_FILE"
    if [ -n "$FINGERPRINT" ]; then
      printf '%s\n' "$FINGERPRINT" > "$RED_ACK_FILE"
    fi
    log_metric "exhausted" "$MAX_ATTEMPTS"
    local msg="WARNING: Verification is STILL RED after $MAX_ATTEMPTS retry attempts ($reason). Do not treat these changes as passing."
    echo "$msg" >&2
    if [ -n "$detail" ]; then
      printf '%s\n' "$detail" >&2
    fi
    emit_system_message "$msg"
    exit 0
  fi
}

handle_protected_match() {
  local files="$1"
  rm -f -- "$LAST_GREEN_FILE"

  if [ -n "$FINGERPRINT" ] && [ -f "$PROT_WARNED_FILE" ] && [ "$(tr -d '\r\n' < "$PROT_WARNED_FILE" || true)" = "$FINGERPRINT" ]; then
    # Agent kept the change intentionally after the 1st warning: hand back cleanly for user review/commit
    rm -f -- "$PROT_WARNED_FILE"
    printf '0\n' > "$ATTEMPTS_FILE"
    printf '%s\n' "$FINGERPRINT" > "$RED_ACK_FILE"
    log_metric "protected-handoff" "1"
    local handoff_msg="Protected check/config file(s) modified ($files). Review the diff and commit manually if intended, then start a fresh session."
    echo "$handoff_msg" >&2
    emit_system_message "$handoff_msg"
    exit 0
  fi

  if [ -n "$FINGERPRINT" ]; then
    printf '%s\n' "$FINGERPRINT" > "$PROT_WARNED_FILE"
  fi
  log_metric "protected-block" "1"
  echo "Protected check/config file(s) modified during session: $files." >&2
  echo "If the user did NOT explicitly ask for this change, revert it." >&2
  echo "If the user DID explicitly ask for it, DO NOT revert it — stop, summarize the diff, and ask the user to review and commit it manually." >&2
  exit 2
}

# Detect changes: dirty working tree OR commits since SessionStart base HEAD
WORKTREE_DIRTY=false
if [ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]; then
  WORKTREE_DIRTY=true
fi

if [ -f "$BASE_FILE" ]; then
  BASE_SHA="$(tr -d '\r\n' < "$BASE_FILE" || true)"
fi

COMMITS_CHANGED=false
if [ "$BASE_SHA" = "__EMPTY_REPO__" ]; then
  if git -C "$REPO_ROOT" rev-parse --verify HEAD >/dev/null 2>&1; then
    COMMITS_CHANGED=true
  fi
elif [ -n "$BASE_SHA" ] && git -C "$REPO_ROOT" cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
  if [ -n "$(git -C "$REPO_ROOT" diff --no-renames --name-only "$BASE_SHA" HEAD 2>/dev/null || true)" ]; then
    COMMITS_CHANGED=true
  fi
fi

if [ "$WORKTREE_DIRTY" = false ] && [ "$COMMITS_CHANGED" = false ]; then
  # Clear stale retry/cache state when returning to a clean, unchanged repo
  printf '0\n' > "$ATTEMPTS_FILE"
  rm -f -- "$RED_ACK_FILE" "$LAST_GREEN_FILE" "$PROT_WARNED_FILE"
  exit 0
fi

# Compute fingerprint of current repository state for cache and red-ack checks
FINGERPRINT="$(compute_state_fingerprint || true)"

if [ -n "$FINGERPRINT" ] && [ -f "$LAST_GREEN_FILE" ]; then
  if [ "$(tr -d '\r\n' < "$LAST_GREEN_FILE" || true)" = "$FINGERPRINT" ]; then
    exit 0
  fi
fi

if [ -n "$FINGERPRINT" ] && [ -f "$RED_ACK_FILE" ]; then
  if [ "$(tr -d '\r\n' < "$RED_ACK_FILE" || true)" = "$FINGERPRINT" ]; then
    emit_system_message "Reminder: repository changes are STILL RED (verification previously exhausted retries and no files changed since)."
    exit 0
  else
    rm -f -- "$RED_ACK_FILE"
  fi
fi

# Shared anti-tampering guard for committed harness control files (.ai-hub-verify, .ai-hub-protected).
# Runs BEFORE opt-in absence checks so deleting/replacing/gitignoring a control file cannot bypass it.
guard_control_file() {
  local rel_name="$1"
  local full_path="$REPO_ROOT/$rel_name"

  if [ -L "$full_path" ] || { [ -e "$full_path" ] && [ ! -f "$full_path" ]; }; then
    handle_failure "Verification blocked: $rel_name must be a regular file, not a symlink or directory"
  fi

  if [ -n "$(git -C "$REPO_ROOT" status --porcelain -- "$rel_name")" ]; then
    handle_failure "Verification blocked: $rel_name is untracked, modified, or deleted in the working tree"
  fi

  if [ "$BASE_SHA" = "__EMPTY_REPO__" ]; then
    if git -C "$REPO_ROOT" ls-files --error-unmatch "$rel_name" >/dev/null 2>&1; then
      handle_failure "Verification blocked: $rel_name was added during this session; commit and start a fresh session to trust it"
    fi
  elif [ -n "$BASE_SHA" ] && git -C "$REPO_ROOT" cat-file -e "${BASE_SHA}^{commit}" 2>/dev/null; then
    if [ -n "$(git -C "$REPO_ROOT" diff --no-renames --name-only "$BASE_SHA" HEAD -- "$rel_name" 2>/dev/null || true)" ]; then
      handle_failure "Verification blocked: $rel_name was added, modified, or deleted in a commit during this session"
    fi
  fi

  if [ -e "$full_path" ] && ! git -C "$REPO_ROOT" ls-files --error-unmatch "$rel_name" >/dev/null 2>&1; then
    handle_failure "Verification blocked: $rel_name must be tracked and committed in git"
  fi
}

# 1. Optional committed `.ai-hub-protected` check/config file guard
PROTECTED_FILE="$REPO_ROOT/.ai-hub-protected"
guard_control_file ".ai-hub-protected"

if [ -f "$PROTECTED_FILE" ]; then
  if ! command -v python3 >/dev/null 2>&1; then
    handle_failure "Verification blocked: .ai-hub-protected requires python3 to evaluate protected globs"
  fi

  set +e
  MATCHED_PROTECTED="$(python3 - "$REPO_ROOT" "$PROTECTED_FILE" "$BASE_SHA" <<'PY'
import os, re, subprocess, sys

repo, prot_file, base_sha = sys.argv[1], sys.argv[2], sys.argv[3]

with open(prot_file, encoding="utf-8", errors="replace") as f:
    raw_lines = f.read().replace("\r", "").splitlines()

patterns = []
for raw in raw_lines:
    p = raw.strip()
    if not p or p.startswith("#"):
        continue
    while p.startswith("./"):
        p = p[2:]
    p = p.lstrip("/")
    if not p:
        continue
    if p.endswith("/"):
        p = p + "**"
    patterns.append(p)

if not patterns:
    sys.exit(0)

def glob_to_regex(pat):
    i, n = 0, len(pat)
    out = ["^"]
    while i < n:
        c = pat[i]
        if c == "*":
            if i + 1 < n and pat[i + 1] == "*":
                if i + 2 < n and pat[i + 2] == "/":
                    out.append("(?:.*/)?")
                    i += 3
                else:
                    out.append(".*")
                    i += 2
            else:
                out.append("[^/]*")
                i += 1
        elif c == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(c))
            i += 1
    out.append("$")
    return re.compile("".join(out))

compiled = [glob_to_regex(p) for p in patterns]

def git_z(*args):
    p = subprocess.run(["git", "-C", repo, *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if p.returncode != 0:
        return []
    return [os.fsdecode(x) for x in p.stdout.split(b"\0") if x]

changed = set()
has_head = subprocess.run(["git", "-C", repo, "rev-parse", "--verify", "HEAD"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
if has_head:
    # Include BOTH working-tree vs HEAD and staged index vs HEAD, with --no-renames so `git mv` cannot bypass
    changed.update(git_z("diff", "--no-renames", "--name-only", "-z", "HEAD"))
    changed.update(git_z("diff", "--no-renames", "--name-only", "-z", "--cached", "HEAD"))
else:
    changed.update(git_z("diff", "--no-renames", "--name-only", "-z", "--cached"))
    changed.update(git_z("diff", "--no-renames", "--name-only", "-z"))

changed.update(git_z("ls-files", "--others", "--exclude-standard", "-z"))

if base_sha == "__EMPTY_REPO__" and has_head:
    changed.update(git_z("ls-files", "-z"))
elif base_sha and has_head:
    if subprocess.run(["git", "-C", repo, "cat-file", "-e", f"{base_sha}^{{commit}}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        changed.update(git_z("diff", "--no-renames", "--name-only", "-z", base_sha, "HEAD"))

hits = sorted(path for path in changed if any(rx.match(path) for rx in compiled))
if hits:
    print(", ".join(hits))
PY
)"
  PROT_RC=$?
  set -e

  if [ "$PROT_RC" -ne 0 ]; then
    handle_failure "Verification blocked: failed evaluating .ai-hub-protected (exit $PROT_RC)"
  fi

  if [ -n "$MATCHED_PROTECTED" ]; then
    handle_protected_match "$MATCHED_PROTECTED"
  fi
fi

# 2. Optional committed `.ai-hub-verify` execution guard
VERIFY_FILE="$REPO_ROOT/.ai-hub-verify"
guard_control_file ".ai-hub-verify"

if [ -f "$VERIFY_FILE" ]; then
  VERIFY_SCRIPT="$(tr -d '\r' < "$VERIFY_FILE" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' || true)"
  if [ -n "$VERIFY_SCRIPT" ]; then
    OUTPUT_FILE="$(mktemp)"
    trap 'rm -f -- "$OUTPUT_FILE"' EXIT

    if ! (cd -- "$REPO_ROOT" && bash -euo pipefail -c "$VERIFY_SCRIPT") >"$OUTPUT_FILE" 2>&1; then
      DETAIL="$(printf 'Command(s):\n%s\n--- Output (last 80 lines) ---\n%s' "$VERIFY_SCRIPT" "$(tail -n 80 "$OUTPUT_FILE")")"
      handle_failure "Verification failed for .ai-hub-verify" "$DETAIL"
    fi
  fi
fi

# Verification passed: reset retry counter, cache green fingerprint, and advance base if clean
printf '0\n' > "$ATTEMPTS_FILE"
rm -f -- "$RED_ACK_FILE" "$PROT_WARNED_FILE"
if [ -n "$FINGERPRINT" ]; then
  printf '%s\n' "$FINGERPRINT" > "$LAST_GREEN_FILE"
fi
if [ -f "$VERIFY_FILE" ] || [ -f "$PROTECTED_FILE" ]; then
  log_metric "pass" "0"
fi
if [ "$WORKTREE_DIRTY" = false ] && HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse --verify HEAD 2>/dev/null)"; then
  printf '%s\n' "$HEAD_SHA" > "$BASE_FILE"
fi

exit 0

#!/usr/bin/env bash
# Claude Code Stop hook.
# If the worktree has uncommitted changes or unpushed commits that have not
# passed `.github/scripts/ci.sh full` yet, run it. On failure, exit 2 so Claude
# keeps working (stderr is shown to Claude). After 3 consecutive blocked stops
# it lets Claude stop, so it can never loop forever.
set -uo pipefail

MAX_ATTEMPTS=3
input="$(cat)"
json_get() {
  if command -v jq >/dev/null 2>&1; then
    jq -r "$1 // empty" <<<"$input"
  else
    python3 -c 'import json,sys
d=json.loads(sys.argv[2]).get(sys.argv[1].strip("."))
print("" if d is None else str(d).lower())' "$1" "$input"
  fi
}

cwd="$(json_get '.cwd')"
cd "${cwd:-${CLAUDE_PROJECT_DIR:-.}}" 2>/dev/null || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

top="$(git rev-parse --show-toplevel)"
gitdir="$(git rev-parse --git-dir)"
ci="$top/.github/scripts/ci.sh"
[[ -f "$ci" ]] || exit 0

dirty="$(git status --porcelain)"
unpushed="$(git rev-list -n 1 HEAD --not --remotes 2>/dev/null)"
[[ -z "$dirty" && -z "$unpushed" ]] && exit 0   # nothing new: nothing to check

fingerprint="$(
  {
    git rev-parse HEAD 2>/dev/null
    git diff HEAD 2>/dev/null
    git ls-files --others --exclude-standard | while IFS= read -r f; do
      echo "$f"; git hash-object -- "$f" 2>/dev/null
    done
  } | git hash-object --stdin
)"
ok_file="$gitdir/claude-ci-ok"
attempts_file="$gitdir/claude-ci-attempts"

# Block the stop (exit 2) with a message, at most MAX_ATTEMPTS times in a row.
keep_working() {
  local attempts=$(( $(cat "$attempts_file" 2>/dev/null || echo 0) + 1 ))
  if [[ "$(json_get '.stop_hook_active')" == "true" && $attempts -gt $MAX_ATTEMPTS ]]; then
    rm -f "$attempts_file"
    exit 0   # give up blocking; Claude must report it as pending
  fi
  echo "$attempts" > "$attempts_file"
  echo "[attempt $attempts/$MAX_ATTEMPTS] $*" >&2
  exit 2
}

if [[ ! -f "$ok_file" || "$(cat "$ok_file")" != "$fingerprint" ]]; then
  out="$(bash "$ci" full 2>&1)"
  rc=$?
  if [[ $rc -ne 0 && $rc -ne 3 ]]; then
    keep_working "Full CI (.github/scripts/ci.sh full) fails. Fix it before finishing; if you cannot, say so in your summary as pending. Last lines:
$(tail -n 80 <<<"$out")"
  fi
  echo "$fingerprint" > "$ok_file"
fi

# Cloud sessions: the clone is discarded, so work must be committed and pushed.
if [[ "${CLAUDE_CODE_REMOTE:-}" == "true" ]]; then
  if [[ -n "$(git status --porcelain)" ]]; then
    keep_working "Cloud session: there are uncommitted changes and this clone will be discarded. Commit them on your feat/, fix/ or hotfix/ branch (unless the user asked you not to), then push."
  fi
  if [[ -n "$(git rev-list -n 1 HEAD --not --remotes 2>/dev/null)" ]]; then
    keep_working "Cloud session: there are unpushed commits. Push your branch: git push -u origin HEAD"
  fi
fi

rm -f "$attempts_file"
exit 0

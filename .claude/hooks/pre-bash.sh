#!/usr/bin/env bash
# Claude Code PreToolUse hook (matcher: Bash).
#  - Blocks force pushes and pushes to main or development.
#  - Blocks commits made on main or development.
#  - Runs `.github/scripts/ci.sh quick` before `git commit` and blocks the commit if it fails.
# Exit 2 blocks the tool call; stderr is shown to Claude.
# Known limits: the checks run on the working tree (not only the staged files) and
# in the hook's cwd, so `cd other && git commit` or `git -C other commit` is checked
# in the current directory.
set -uo pipefail

input="$(cat)"
json_get() {
  if command -v jq >/dev/null 2>&1; then
    jq -r "$1 // empty" <<<"$input"
  else
    python3 -c 'import json,sys
d=json.loads(sys.argv[2])
for k in sys.argv[1].strip(".").split("."):
    d=d.get(k) if isinstance(d,dict) else None
print("" if d is None else d)' "$1" "$input"
  fi
}

cmd="$(json_get '.tool_input.command')"
cwd="$(json_get '.cwd')"
[[ -n "$cwd" && -d "$cwd" ]] && cd "$cwd"
[[ -z "$cmd" ]] && exit 0

PROTECTED_RE='^(main|development)$'
GIT_PREFIX='(^|[;&|(]|\$\()[[:space:]]*(sudo[[:space:]]+)?git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+'

block() { echo "Blocked by .claude/hooks/pre-bash.sh: $*" >&2; exit 2; }
uses_git() { grep -Eq "${GIT_PREFIX}$1([[:space:]]|$)" <<<"$cmd"; }
current_branch() { git rev-parse --abbrev-ref HEAD 2>/dev/null || true; }

# ---------- git push ----------
if uses_git push; then
  push_args="$(sed -E "s/.*git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+push//" <<<"$cmd")"
  if grep -Eq '(^|[[:space:]])(-f|--force|--force-with-lease|--force-if-includes)([=[:space:]]|$)|[[:space:]]\+[^[:space:]]' <<<"$push_args"; then
    block "force push is not allowed. Push normally or ask the user."
  fi
  if grep -Eq '(^|[[:space:]:])(refs/heads/)?(main|development)([[:space:]]|$)' <<<"$push_args"; then
    block "pushing to main or development is not allowed; they only change through PRs."
  fi
  if [[ "$(current_branch)" =~ $PROTECTED_RE ]] && ! grep -Eq '[[:space:]](--tags|--delete|-d)([[:space:]]|$)' <<<"$push_args"; then
    block "you are on $(current_branch); push a feat/, fix/ or hotfix/ branch instead."
  fi
fi

# ---------- git commit ----------
if uses_git commit; then
  branch="$(current_branch)"
  # "HEAD" = no commits yet (first commit of a new repo) or detached HEAD: allowed.
  if [[ "$branch" =~ $PROTECTED_RE ]]; then
    block "do not commit on $branch. Create a feat/, fix/ or hotfix/ branch (a worktree when local)."
  fi
  if [[ "$branch" != HEAD && ! "$branch" =~ ^(feat|fix|hotfix)/ ]]; then
    block "branch '$branch' does not follow the naming rule. Rename it first: git branch -m feat/<topic> (or fix/, hotfix/)."
  fi
  top="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  ci="$top/.github/scripts/ci.sh"
  if [[ ! -f "$ci" ]]; then
    echo "pre-bash.sh: $ci not found; commit not checked. Run the bootstrap-repo skill." >&2
    exit 0
  fi
  out="$(bash "$ci" quick 2>&1)"
  rc=$?
  case $rc in
    0) exit 0 ;;
    3) echo "pre-bash.sh: no known stack; commit not checked." >&2; exit 0 ;;
    *) block "quick CI failed. Fix it, then commit again. Last lines:
$(tail -n 60 <<<"$out")" ;;
  esac
fi

exit 0

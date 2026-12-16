#!/usr/bin/env bash
# Single source of the CI checks, used by .github/workflows/ci.yml and by the
# Claude Code hooks in .claude/hooks/.
#
# Usage: ci.sh [install|quick|full]
#   install  install dependencies (CI only)
#   quick    lint, type checks and fast tests (before every commit)
#   full     everything in quick plus the full test suite and build (CI, end of task)
#
# Transcriptarr: backend/ (Python compile check) and frontend/ (npm ci + npm run build), as in ci.yml.
# Other stacks at the root (Go, Rust) are detected too.
# Exit codes: 0 ok, 1 a check failed, 2 bad usage, 3 no known stack.
set -uo pipefail

MODE="${1:-full}"
case "$MODE" in install|quick|full) ;; *) echo "usage: $0 [install|quick|full]" >&2; exit 2 ;; esac

cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

FAILED=()
DETECTED=()

run() {
  local name="$1"; shift
  [[ -n "${CI:-}" ]] && echo "::group::$name"
  echo "+ $*"
  "$@"
  local rc=$?
  [[ -n "${CI:-}" ]] && echo "::endgroup::"
  if [[ $rc -ne 0 ]]; then
    echo "FAILED: $name (exit $rc)" >&2
    FAILED+=("$name")
  fi
}

# pytest exits 5 when no test is collected or all are deselected: not an error here.
pytest_ok() { "$@"; local rc=$?; [[ $rc -eq 5 ]] && return 0; return $rc; }

# ---------- Backend (Python, backend/) ----------
# Mirrors ci.yml: no linter or test suite for the backend yet, only a compile check.
if [[ -d backend ]]; then
  DETECTED+=(python)
  if [[ $MODE != install ]]; then
    run py:compileall python3 -m compileall backend -q
  fi
fi

# ---------- Frontend (Node, frontend/) ----------
# Mirrors ci.yml: `npm run lint` has no ESLint config, so it is not run; `build` runs vue-tsc first.
if [[ -f frontend/package.json ]]; then
  DETECTED+=(node)
  if [[ $MODE == install ]]; then
    run node:install bash -c 'cd frontend && npm ci'
  else
    if [[ ! -d frontend/node_modules ]]; then run node:install bash -c 'cd frontend && npm ci'; fi
    run node:build bash -c 'cd frontend && npm run build'
  fi
fi

# ---------- Go ----------
if [[ -f go.mod ]]; then
  DETECTED+=(go)
  if [[ $MODE == install ]]; then
    run go:install go mod download
  else
    run go:gofmt bash -c 'out=$(gofmt -l .); [[ -z "$out" ]] || { echo "Not gofmt-ed:"; echo "$out"; exit 1; }'
    run go:vet go vet ./...
    if [[ -f .golangci.yml || -f .golangci.yaml || -f .golangci.toml ]]; then
      run go:golangci-lint golangci-lint run
    fi
    if [[ $MODE == quick ]]; then run go:test go test -short ./...
    else run go:test go test ./...; fi
    [[ $MODE == full ]] && run go:build go build ./...
  fi
fi

# ---------- Rust ----------
if [[ -f Cargo.toml ]]; then
  DETECTED+=(rust)
  if [[ $MODE == install ]]; then
    run rust:install cargo fetch
  else
    run rust:fmt cargo fmt --all -- --check
    run rust:clippy cargo clippy --all-targets -- -D warnings
    run rust:test cargo test
    [[ $MODE == full ]] && run rust:build cargo build --release
  fi
fi

# ---------- Result ----------
if [[ ${#DETECTED[@]} -eq 0 ]]; then
  echo "ci.sh: no known stack at the repo root (package.json, pyproject.toml, requirements.txt, go.mod, Cargo.toml)" >&2
  exit 3
fi
if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "ci.sh $MODE: FAILED: ${FAILED[*]}" >&2
  exit 1
fi
echo "ci.sh $MODE: ok (${DETECTED[*]})"

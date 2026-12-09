#!/usr/bin/env bash
# Cloud sessions start from a fresh clone: install what tests and lint need.
set -euo pipefail
[ "${CLAUDE_CODE_REMOTE:-}" = true ] || exit 0
cd "$CLAUDE_PROJECT_DIR"
npm ci --prefix frontend

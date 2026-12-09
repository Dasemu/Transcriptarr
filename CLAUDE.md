# CLAUDE.md

## Overview
Transcriptarr: AI-powered subtitle transcription service. FastAPI backend (Whisper/faster-whisper/stable-ts transcription, worker pool, SQLite/PostgreSQL/MariaDB) with a Vue 3 + TypeScript web UI.

## Commands
- Backend install: `pip install -r requirements.txt`
- Backend run (dev): `python backend/cli.py server --reload`
- Backend run (prod): `python backend/cli.py server --host 0.0.0.0 --port 8000 --workers 4`
- Backend quick check (no test suite exists yet): `python -m compileall backend -q`
- Frontend install: `cd frontend && npm install`
- Frontend dev: `cd frontend && npm run dev`
- Frontend build (also type-checks via vue-tsc): `cd frontend && npm run build`
- Frontend lint: `cd frontend && npm run lint` — script exists but no ESLint config file is checked in, so it currently errors; see LESSONS.md.

## Architecture
FastAPI backend under `backend/` (API routers in `backend/api`, core services in `backend/core`, scanning in `backend/scanning`, transcription in `backend/transcription`), Vue 3 SPA under `frontend/`. See `docs/ARCHITECTURE.md`, `docs/API.md`, `docs/CONFIGURATION.md`, `docs/FRONTEND.md`.

## Conventions
- Only `DATABASE_URL` is read from the environment (`backend/config.py`); all other settings live in the database and are managed via the Settings API/UI.
- Keep `.env.example` limited to variable names actually read from the environment.

## Workflow quirks
- No backend linter/formatter (ruff/black/flake8) and no automated test suite (pytest/vitest) are configured yet. Do not assume `npm run lint` passes — it has no config.
- Single `frontend/package.json` version field; there is no root `package.json`/`pyproject.toml`, so the version lives in the root `VERSION` file (listed in `.github/version-files`).


## Deployment
Not yet documented here; no deployment workflow exists in this repo.

## Gotchas
- `models/`, `transcriptarr.db`, and `.env` are gitignored — expected to be created at runtime, not committed.

## Git workflow

```
feat/* ─┐
fix/*  ─┴─► development ──(release PR)──► main
                            hotfix/* ───► main
```

- `main` holds released code; `development` is the integration branch and the default branch.
  Both are protected: no deletion, no force push, no direct commits. Changes land only through
  PRs with green CI.
- New work: branch from `development` as `feat/<topic>` or `fix/<topic>` and open the PR against
  `development`. This also applies to Claude Code worktrees and cloud sessions: never use
  `claude/*` or other prefixes, and never target `main` from a feature branch.
- Urgent production fix: branch from `main` as `hotfix/<topic>` and open the PR against `main`.
  CI merges `main` back into `development` afterwards.
- Release: PR from `development` to `main`, merged with a merge commit (no squash or rebase).
- Head branches are deleted automatically after the merge.
- CI (`.github/workflows/ci.yml`, job `ci`) runs lint, tests and build on every push to every
  branch and on every PR. It must pass before merging.
- Versioning is automatic (`.github/workflows/version.yml`), `X.Y.Z` starting at `1.0.0`:
  a merge into `development` bumps Z; `development` → `main` bumps Y and resets Z; `hotfix/*` →
  `main` bumps Z. Every bump on `main` is tagged `vX.Y.Z`. X is only bumped by hand, in a PR that
  edits the files listed in `.github/version-files`. Never change the version otherwise, and leave
  `version-bot` commits alone.

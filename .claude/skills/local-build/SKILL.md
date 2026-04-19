---
name: local-build
description: Runs local build to check compilation, asserts, and test coverage
user-invocable: true
---

# Script location and usage

```text
./scripts/local-build.sh              # test + coverage check + build + run in simulator
./scripts/local-build.sh --device      # build + install on connected USB device
./scripts/local-build.sh --deploy dev  # test + coverage check + build + TestFlight (dev)
./scripts/local-build.sh --deploy prod # test + coverage check + build + TestFlight (prod)
./scripts/local-build.sh --skip-tests  # build without tests/coverage
./scripts/local-build.sh --min-coverage 50  # override minimum coverage (default: 80)
./scripts/local-build.sh --clean       # clean stale DerivedData before building
./scripts/local-build.sh --clean-only  # just clean stale data, no build
./scripts/local-build.sh --skip-preflight  # skip preflight-doctor (NOT recommended)
```

# Preflight doctor (Step 0.5)

Every build runs `./scripts/preflight-doctor.sh` first — 14 checks derived from
30 days of session friction (wrong repo, Firebase project cache, DerivedData
lock, SPM mid-resolve, stale emulator lock, etc.). Refusals (exit 2) abort
the build. Auto-fixes are applied transparently. JSON report at
`/tmp/parentodo-preflight.json`. See `/skill preflight-doctor` for details.

- Take $ARGUMENTS and use above command appropriately.
- Always run `local-build.sh` via `run_in_background: true`. Then start a **Monitor** to poll progress every 10 seconds:
  ```
  Monitor(description="local-build progress", timeout_ms=600000, persistent=false,
    command='while kill -0 $(pgrep -f "local-build.sh" | head -1) 2>/dev/null; do tail -1 /tmp/parentodo-build.log 2>/dev/null | head -c 120; echo; sleep 10; done; echo "BUILD DONE (exit $(cat /tmp/parentodo-build-exit 2>/dev/null || echo ?))"')
  ```
- On failure, the script prints only the last 30 lines. Full log is at `/tmp/parentodo-build.log` — read specific sections with `tail` or `grep` instead of `cat` to avoid ingesting the entire log.
- Fix errors and re-run until build is clean.

# Firebase emulators

When running tests (i.e. without `--skip-tests`), the script **automatically starts Firebase emulators** (auth + firestore) before tests and stops them afterward. If emulators are already running (e.g. via `local-dev.sh`), the script reuses them without restarting. Emulator log: `/tmp/parentodo-emulators.log`.

# Stale DerivedData cleanup

Each git worktree creates a separate DerivedData folder. When a worktree is removed,
the DerivedData stays behind. Use `--clean` or `--clean-only` to remove orphaned caches.

Standalone cleanup script:
```text
./scripts/clean-derived-data.sh              # dry-run (show what would be deleted)
./scripts/clean-derived-data.sh --force      # actually delete stale data
./scripts/clean-derived-data.sh --archives 3 # also prune archives older than 3 days
./scripts/clean-derived-data.sh --all        # delete ALL Parentodo DerivedData (full reset)
```

# Deploy Firestore rules

Parentodo uses **named databases** (`parentodo-dev`, `parentodo-prod`), so
`firestore:rules` alone deploys only to the default database. Use the
database-specific target:

```text
firebase deploy --only firestore:parentodo-dev  --project parentodo-4e4c6
firebase deploy --only firestore:parentodo-prod --project parentodo-4e4c6
```


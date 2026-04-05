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
```

- Take $ARGUMENTS and use above command appropriately.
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

```text
firebase deploy --only firestore:rules --project parentodo-4e4c6
```


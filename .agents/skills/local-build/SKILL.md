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

Every build runs `./scripts/preflight-doctor.sh` first. Refusals (exit 2) abort
the build before any compile starts. Auto-safe fixes are applied and reported.
JSON report: `/tmp/parentodo-preflight.json`.

```text
./scripts/preflight-doctor.sh             # summary + JSON, auto-safe fixes
./scripts/preflight-doctor.sh --no-fix    # report only, never remediate
./scripts/preflight-doctor.sh --strict    # warnings become refusals
./scripts/preflight-doctor.sh --json-only # machine output only
make doctor        # same as the default run
make doctor-check  # --no-fix
```

Exit codes: `0` healthy, `1` auto-fix applied (proceed), `2` refused — do not
run `local-build.sh` or `xcodebuild`, `3` internal error.

## Checks

| # | ID | Severity | Auto-fix | Guards against |
|---|-----|----------|----------|----------------|
| 1 | `repo_identity` | refuse | — | wrong-repo edits |
| 2 | `worktree_consistency` | refuse | — | orphaned worktree |
| 3 | `branch` | warn | — | feature work on `main` |
| 4 | `firebase_project` | refuse | auto (`firebase use`) | deploy to a sibling project |
| 5 | `plist_present` | refuse | auto (copy from main in worktree) | missing gitignored plist in worktree |
| 6 | `xcodegen_fresh` | warn | auto (`xcodegen generate`) | stale generated plist |
| 7 | `dd_lock` | refuse | auto (isolated DD path) | concurrent build.db lock |
| 8 | `dd_usage` | warn | manual | 10 GB or less free on the DerivedData volume (`df`) |
| 9 | `spm_resolve` | refuse | — | Package.resolved corruption mid-build |
| 10 | `emulator_lock` | warn | auto (clear dead owner) | orphaned emulator lock |
| 11 | `stale_build` | warn | manual | fastlane/xcodebuild over 15 min |
| 12 | `keychain_hint` | info | — | Firebase Auth session surviving uninstall |
| 13 | `dsym_config` | warn | manual | `project.yml` without `dwarf-with-dsym` |
| 14 | `uncommitted_overlap` | warn | manual | parallel-session overwrite |

## When it refuses

1. Read the top of the summary; refusals print there.
2. Follow the `remediation` field per refusal: `auto` plus refused means the
   auto-fix failed and needs hand work; `manual` always needs hand work.
3. Re-run until it exits 0 or 1.
4. On a suspected false positive, re-run with `--no-fix` and read the JSON.

Never pass `--skip-preflight` without knowing which refusal you are bypassing.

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
./scripts/build/clean-derived-data.sh              # dry-run (show what would be deleted)
./scripts/build/clean-derived-data.sh --force      # actually delete stale data
./scripts/build/clean-derived-data.sh --archives 3 # also prune archives older than 3 days
./scripts/build/clean-derived-data.sh --all        # delete ALL Parentodo DerivedData (full reset)
```

# Deploy Firestore rules

Parentodo uses **named databases** (`parentodo-dev`, `parentodo-prod`), so
`firestore:rules` alone deploys only to the default database. Use the
database-specific target:

```text
firebase deploy --only firestore:parentodo-dev  --project parentodo-4e4c6
firebase deploy --only firestore:parentodo-prod --project parentodo-4e4c6
```


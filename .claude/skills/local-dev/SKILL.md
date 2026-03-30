---
name: local-dev
description: Starts Firebase emulators and runs the iOS app connected to them
user-invocable: true
---

# Script location and usage

```text
./scripts/local-dev.sh              # emulators + build + run in simulator
./scripts/local-dev.sh --skip-build # start emulators, install + launch existing build
./scripts/local-dev.sh --seed       # seed test data after emulators start
./scripts/local-dev.sh --emulators-only  # start emulators only
./scripts/local-dev.sh --stop       # stop running emulators
```

- Take $ARGUMENTS and use above command appropriately.
- Default: starts emulators, builds, and launches in simulator with --useEmulators flag.
- Emulator UI: http://127.0.0.1:4000
- Test credentials (with --seed): test@parentodo.dev / test1234
- Google/Apple OAuth do NOT work with emulators. Use email/password.
- Emulator data is ephemeral. Use --seed to recreate test data.

# simoff-build 독립 리뷰

# Independent review: simoff-build

## Verdict: APPROVE

Scope reviewed: `44e9dc34..HEAD` (4 commits: refactor `choose_simulator` into `sim-pool.sh`, shutdown-on-lease-end test, fix commit, docs commit). All findings below are verified against the diff and the running tests; nothing is taken from prior executors' claims.

## Requirements check

1. **Lease end shuts the slot simulator down via `sim-guard.sh shutdown <udid>`** — PASS.
   `cmd_release` calls `release_simulator` (`scripts/build/build-slot.sh:623`), which runs `bash "$SCRIPT_DIR/sim-guard.sh" shutdown "$udid"` (`scripts/build/sim-pool.sh:55`). The `run` path reaches it through all three traps (the three `trap` lines at the top of `scripts/build/build-slot.sh`: EXIT, INT, TERM all call `run_release`, which calls `cmd_release` in a subshell); the `release` path reaches it directly. `run_release` clears `RUN_SLOT` before releasing, so INT+EXIT double-firing releases once.
2. **In-use device kept booted with the required log** — PASS (code), PARTIAL (test coverage, finding F1).
   Live `xcodebuild` holding the UDID: `simulator_xcodebuild_pid` (`sim-pool.sh:30-33`) matches an `xcodebuild` word-token plus the UDID and prints `build-slot: kept <udid> booted: in use by <pid>` to stderr (`sim-pool.sh:49-51`). Another live lease holding the same device: `sim-pool.sh:41-48` scans `$STATE_DIR/slot-*/simulator`, skips its own slot, requires `slot_is_live`, and uses that lease's owner pid for the same message. The xcodebuild path is tested (`build-slot.test.js:619`); the other-live-lease path is not (F1).
3. **Shutdown failure does not change the wrapped command's exit code** — PASS.
   `release_simulator` always `return 0` (`sim-pool.sh` at c65d6be8, line 62); failure is logged with the sim-guard exit code and captured output (`sim-pool.sh:59`). The `run` path additionally wraps `cmd_release` in `( ... ) || true`. Test `a failing shutdown keeps the wrapped command exit code` (`build-slot.test.js:637`) asserts wrapped `exit 7` survives `FAKE_SIMCTL_SHUTDOWN_RC=1` and the `failed to shut down` log appears. sim-guard exit 7 ("not booted") is intentionally silent, which is correct for a lease that ended with the device already off.
4. **500-line scripts-sh budget, no baseline exception** — PASS.
   `build-slot.sh` is 477 lines (`scripts-sh` rule maxLines 500, glob `**/scripts/**/*.sh`); `sim-pool.sh` is 63 lines. `modularity-budgets.json` baseline contains no `.sh` entry. The extraction was necessary, not cosmetic: keeping `choose_simulator` inline would put `build-slot.sh` at ~502 lines. `node scripts/verify/check-modularity.js` exits 0.
5. **Tests cover the three cases with a fake xcrun simctl** — PASS with one gap (F1).
   The fixture's fake `xcrun` (`build-slot.test.js:49-64`) implements `simctl list` (booted lines from `FAKE_SIMCTL_BOOTED`) and `simctl shutdown` (appends `$3` to `FAKE_SIMCTL_LOG`, honors `FAKE_SIMCTL_SHUTDOWN_RC`). `sim-guard.sh` is copied into the fixture, so the real guard logic runs against the fake simctl. New tests: run-end shutdown (`:596`), release shutdown (`:608`), kept-while-in-use (`:619`), failure-preserves-exit (`:637`). Full file: 36/36 pass, exit 0.
6. **Docs match the code** — PASS.
   `docs/policies/operations/simulator-operating-rules.md` item 7 states lease end (`run` exit, `release`) shuts the slot simulator down and keeps an xcodebuild-in-use device with the exact `kept <udid> booted: in use by <pid>` message. `scripts/AGENTS.md` build-slot entry says the same. Both match the implementation.

## Skill-perspective check (remove-ai-slops, programming)

The `remove-ai-slops` and `programming` skill files are **not available** in this session's skill roots (only `bun/SKILL.md` exists), so loading was unavailable. I applied their documented criteria from the task prompt instead. Result: **no violation found.**

- No deletion-only or removal-verifying tests; no tautological tests; the four new tests assert machine-consumed behavior (shutdown log content written by the fake simctl, process exit code, slot directory state, stderr message), not prose or implementation constants.
- No unnecessary production parsing/normalization added: `choose_simulator` and `valid_udid` moved verbatim into `sim-pool.sh` (verified by diff), and `release_simulator` is new goal-required logic.
- No brittle prompt tests, no untyped escape hatches, no needless abstraction beyond the budget-forced split, which is coherent (simulator-pool helpers separated from slot leasing) and has exactly one consumer.

## Findings

### F1 — should-fix (MEDIUM): the "another live lease" branch of `release_simulator` is untested
`scripts/build/sim-pool.sh:41-48`. Requirement 2 explicitly states the kept-booted behavior applies to "another live lease holding that device", but the added tests exercise only the `ps`/xcodebuild path (`build-slot.test.js:619`). This branch is precisely the cross-lease regression scenario the fix exists to protect, and it is the fiddliest shell in the change (glob over `slot-*/simulator`, self-slot exclusion, `cat` comparison, liveness re-check). Evidence: grep of the test file shows no test seeds two slot dirs with the same UDID. Concrete fix: add a test that seeds a live slot-2 directory holding the same UDID (e.g. `acquire --simulator` twice is prevented, so pre-seed `slot-2/{owner,owner_parent,simulator}` with a live pid) and asserts releasing slot 1 logs `kept ... in use by <slot2-owner>` and writes no shutdown log. Not blocking: the branch is correct by inspection and fails safe (keeps booted rather than shutting down).

### F2 — nit: `simulator_xcodebuild_pid` can false-positive toward "kept booted"
`scripts/build/sim-pool.sh:30-33`. Any process whose command line contains the word `xcodebuild` and the UDID substring (e.g. a `grep`/`tail` over a log containing both) counts as "in use". This fails safe — the device stays booted, which the next `--stale` sweep can later reclaim — so no change is required for this goal.

### F3 — nit: INT/TERM trap paths are untested
`scripts/build/build-slot.sh:31-32`. Requirement 1 lists INT/TERM; the tests cover the EXIT path only. All three traps call the same `run_release`, so risk is low; sending a real signal to a spawned `run` in the harness would cover it if F1 is addressed anyway.

### F4 — nit: `sim-pool.sh` silently depends on sourcer state
`scripts/build/sim-pool.sh:41,47,55` use `STATE_DIR`, `slot_is_live`/`slot_field`, and `SCRIPT_DIR` defined by `build-slot.sh`. The header comment ("Sourced by it; not run directly") covers this; noting it only because a second future sourcer without those definitions would fail at runtime, not load time.

No CRITICAL or HIGH findings.

## Commands

```
$ node --test scripts/build/build-slot.test.js
... (36 tests)
✔ run shuts down the leased simulator when the lease ends (243.809166ms)
✔ release shuts down the leased simulator (253.015875ms)
✔ run keeps the simulator booted while a live xcodebuild uses it (189.704375ms)
✔ a failing shutdown keeps the wrapped command exit code (244.889917ms)
ℹ tests 36
ℹ pass 36
ℹ fail 0
ℹ duration_ms 12864.825083
EXIT=0

$ node scripts/verify/check-modularity.js
[modularity] every file is inside its domain budget
EXIT=0

$ wc -l scripts/build/build-slot.sh scripts/build/sim-pool.sh
 477 scripts/build/build-slot.sh
  63 scripts/build/sim-pool.sh
```

## Not reviewed

- Real-simulator behavior: per constraints I did not boot/shut down real simulators or run `build-slot.sh run/release` against the real state directory; the simctl/sim-guard interaction is verified only through the fixture's fake `xcrun`.
- End-to-end INT/TERM signal delivery to a live `run` (F3) and the other-live-lease branch at runtime (F1) were verified by code reading only.
- Concurrent multi-slot races (simultaneous acquire/release of the same UDID).
- Files outside the stated changed-file list; pre-existing behavior of `cmd_acquire`'s simulator selection except that it moved verbatim.

---

# Delta review: simoff-build fb03c796

## Verdict: APPROVE

Scope: delta range `c7156007..HEAD` (single commit `fb03c796`, `scripts/build/build-slot.test.js` only, +19/-2). Read-only review; nothing edited or committed. All claims below verified against the diff, the production scripts, and a fresh test run — nothing taken from the author's or prior reviewers' claims.

## Delta checks (as tasked)

1. **New test "release keeps a simulator another live lease holds" — PASS.**
   `build-slot.test.js:796-807`. It seeds two slot records via `writeSlot` (slot-1 offset 10, slot-2 offset 20) with the **same** `simulator: UDID` and live ownership (`owner: process.pid`, `owner_parent: process.ppid` — both alive for the duration, so `slot_is_live` in `sim-pool.sh:46` genuinely passes). It runs `release --slot 2` and asserts: exit 0; stderr matches `kept <UDID> booted: in use by <pid>` (the message produced only by the cross-lease branch, `sim-pool.sh:52`); the shutdown log file does **not** exist (the fake `xcrun simctl shutdown` is the only writer of `FAKE_SIMCTL_LOG`, so absence proves no shutdown call); `slot-1` still exists and `slot-2` is gone. The test is discriminating: if the cross-lease scan were dropped, `release_simulator` would fall through to `sim-guard.sh shutdown` and the log-existence assertion would fail; if release did nothing at all, the slot-2-removed assertion would fail.
2. **SIGTERM assertion in "status sees the slot leased while run holds it" — PASS.**
   `build-slot.test.js:669-694`. The test spawns a detached `run -- sh -c 'printf READY; sleep 300'`, waits for READY, confirms `status` reports `leased`, then sends `SIGTERM` to the child's **process group** (`process.kill(-child.pid, "SIGTERM")`), so both `bash` and the foreground `sleep` receive it; bash then runs its TERM trap (`scripts/build/build-slot.sh:32` → `run_release` → `release_simulator`). It asserts exit `code === 143` — the trap's explicit `exit 143`, not a signal kill (a signal death would surface as `code === null` in the `exit` event), which is itself evidence the trap executed — then asserts slot state `free` and that the fake simctl shutdown log contains exactly the UDID (`sim-guard.sh:227` → fake xcrun appends `$3` to `FAKE_SIMCTL_LOG`). The prior version of this test had no shutdown-log assertion; the delta adds real end-to-end proof the TERM path shuts the simulator down.
3. **Fake xcrun JSON/text split still supports existing acquire tests — PASS.**
   The changed line (`build-slot.test.js:120`) now emits `FAKE_SIMCTL_JSON` only when the arg list contains ` --json `. Every acquire auto-pick test (`build-slot.test.js:218,231,248,269,274,384,531-537`) reaches `choose_simulator`, which calls `xcrun simctl list devices available --json` (`sim-pool.sh:13`) — `--json` present, so JSON is served. sim-guard's text-mode consumers (`booted_count`/`booted_udids`, `sim-guard.sh:52,57`) call `simctl list devices` without `--json` and now correctly get the booted-lines format instead of the JSON they would wrongly have received before this change; `cmd_shutdown`'s non-stale path (`sim-guard.sh:227`) calls `simctl shutdown` directly and is unaffected.
4. **No production code changed — PASS.**
   `git diff --stat c7156007..HEAD` shows exactly one file, `scripts/build/build-slot.test.js`. `sim-pool.sh`, `build-slot.sh`, `sim-guard.sh`, docs: untouched in this delta. The fake-xcrun edit lives inside the test fixture, so it is test code, not production.

## Prior-finding closure

- **F1 (cross-lease keep branch untested) — CLOSED.** Check 1 above; the branch's fiddliest parts (glob scan, self-slot exclusion, UDID match, liveness re-check, owner-pid message) are all exercised.
- **F3 (INT/TERM traps untested) — PARTIALLY CLOSED.** TERM is now covered end-to-end (check 2). INT (`scripts/build/build-slot.sh:31`, `exit 130`) remains untested; it shares the identical `run_release` path with the now-covered EXIT and TERM traps, so residual risk is minimal.

## Test run

37 tests (was 36; +1 new), 37 pass, 0 fail, exit 0. Details in Commands. No real simulators touched: the suite runs entirely against the fixture's fake `xcrun`/`ps`/`lsof` on a temp PATH.

## Skill-perspective check (remove-ai-slops, programming)

The `remove-ai-slops` and `programming` skill files are **not available** in this session's skill roots (only `bun/SKILL.md` exists), so loading was unavailable. I applied their documented criteria from the task prompt instead. Result: **no violation found.**

- No deletion-only, removal-verifying, or tautological tests. Both new assertions are on machine-consumed state (stderr message, shutdown-log file existence/content, slot directory state, process exit code), not prose pinned for its own sake or implementation constants.
- The stderr match reuses the exact message format already asserted by the sibling xcodebuild-path test; it is the operator-visible contract of the kept branch, and the test remains discriminating even without it (log-absence + slot-2-removed).
- No needless production parsing/normalization/extraction: production code is untouched in this delta.
- No brittle prompt tests, no untyped escape hatches, no new abstraction.

## Findings

No CRITICAL, no HIGH, no should-fix. Two nits:

- **nit:** misleading assertion message in the new cross-lease test — `build-slot.test.js:665` asserts `fs.existsSync(slot-1)` (i.e. the record was **kept**) but the failure message reads `"the other lease record was removed"`. The assertion logic is correct; only the message is inverted, which would mislead a future debugger reading a failure. Not blocking.
- **nit:** `FAKE_SIMCTL_BOOTED: UDID` added to the TERM test's env (`build-slot.test.js:815`) is inert for the asserted path — sim-guard's `cmd_shutdown` (`sim-guard.sh:227`) shuts down without consulting boot state. Harmless realism; no action needed.
- Carried from the prior full review, unchanged production code: F2 (xcodebuild pid match can false-positive toward "kept booted", fails safe) and F4 (sim-pool.sh depends on sourcer state) remain accepted nits.

## Commands

```
$ cd /Volumes/Build/Worktrees/simoff-build && git diff --stat c7156007..HEAD
 scripts/build/build-slot.test.js | 21 +++++++++++++++++++--
 1 file changed, 19 insertions(+), 2 deletions(-)

$ node --test scripts/build/build-slot.test.js
...
✔ release keeps a simulator another live lease holds (93.544292ms)
✔ status sees the slot leased while run holds it (367.093667ms)
ℹ tests 37
ℹ pass 37
ℹ fail 0
ℹ duration_ms 12947.105291
EXIT=0
```

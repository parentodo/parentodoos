---
name: formal-anchor-replay
description: "Formally model anchor replay, recalculation and reactivation of Guide Todos (member birth edits, the recalculation op, restore and revert, create re-resolve) with TLA+. Skeleton stage: actions and cfgs only, no invariants yet."
---

# Formal Anchor Replay (skeleton)

Status 2026-11-23: build plan step 5 of the M-ANCHOR design (`/Volumes/Build/Work/lanes/design-manchor-v2.md`). `AnchorReplay.tla` has the state, the actions and the five cfgs. It has **no invariant**, so it proves nothing yet. No real code runs on any edge yet: no export, no Node replay, no Swift replay. The numbers below are the state space to plan invariants (step 7) and the graph export (step 10) against.

## Files

- `AnchorReplay.tla`: the model. It extends `ShiftCore.tla` (chain order and scope, shared with FuzzyDateScheduler), which lives in `.agents/skills/formal-date-scheduler/`. `check.sh` passes that folder to TLC with `-DTLA-Library`.
- `shift.cfg`, `recalc.cfg`, `shapes.cfg`, `codetoday.cfg`, `liveness.cfg`: the five passes of design section 5. `codetoday.cfg` is `recalc.cfg` with every fix flag FALSE.
- `check.sh [out-dir] [cfg ...]`: runs the cfgs and writes `summary.md` (distinct, generated, depth, seconds). Exit 0: every cfg finished its whole state space without an evaluation error. Exit 1: a cfg failed. Exit 2: toolchain missing.
- `coverage.txt`: for now only the two recalculation files the op phases come from. Step 15 widens it to design section 8.3.

## What the skeleton models

Calendar: day 0 = 2031-01-01. Day numbers cover 2030-01-01..2032-12-31, all with the non-leap month table. A month shift clamps once (DC-CLAMP). The action formulas are operational and copied from the code: `resolveWindow`, the `.nextTime` target, `addCalendarComponents` and `shiftInclusiveEnd` (functions/src/lifecycle-dates.js), the intents, pinned bridge, replay gate and today floor of `planChainShiftCommit` (functions/src/lifecycle-shift.js), and the op phases of functions/src/anchor-recalculation.js and functions/src/anchor-recalculation-writes.js. A TLC probe checked them against dates computed by hand. Example: R2 from 2031-01-20 resolves to 03-01..03-31, and 01-31 + 1 month is 02-28.

Todos t1 (s1, R1), t2 (s1, R2), t3 (s2, R3, school anchor 2031-03-01). Member m1 owns all three. Actions: ShiftSolo (relative, pinned), ShiftChain, EditBirth, EditBirthInterrupted, WriteTimestampOnly, WriteAnchorsRow, BackfillCivil, ArchiveMember, RestoreMember, SubscribeStale, RecalcGenerate, RecalcSeal, RecalcApplyFinalize, Complete, Revert, ArchiveTodo, RestoreTodo, Reanchor. Fix flags: SuccessorOnSupersede (AR-07), RecalcOnRestore (AR-08), ReanchorOnReactivate (AR-09), ReanchorOnCreate (AR-10), ConflictScopeAll (AR-11).

### Where the skeleton differs from design section 3 (step 7 decides whether each stays)

- No `cache` variable. SubscribeStale takes the device's cached civil date as a parameter (B1 or B2). This models a second device with a stale cache. A single cache would always equal the member, because EditBirth writes both.
- `reanchorDue` is `due` in `{none, reactivate, create}`, not a BOOLEAN, so Reanchor knows which fix flag applies (AR-09 or AR-10).
- An op is `[id, phase, fp, manifest]` with no `done` set: effect and finalizer are one step (RecalcApplyFinalize).
- A Todo carries `byCascade`. RestoreMember restores only the Todos that the member cascade archived. A Todo archived on its own stays archived.
- The day range reaches into 2030. A -1 month shift of a February window, and the `.nextTime` search that looks one month back, need it before the floor refuses the shift.
- ConflictScopeAll has no effect yet. Every Todo here has a schedule rule, so the rule-based-only Node check refuses the same steps. F7 needs a Todo without `schedule_rule` (step 7).
- `onGrid` is set from the operational `Resolve` until the AnchorTable lands (step 6).
- `liveness.cfg` uses `FairSpec` with no PROPERTY yet. Without ghosts and a step bound, shifts are bounded too (`MaxShifts = 2`, `MaxMemberWrites = 2`). Otherwise offsets grow without end.

## State counts (measured 2026-11-23 on the M4, tla2tools 2.19, 10 workers, at 4cd3da47 plus this folder)

| cfg | distinct | generated | depth | seconds |
|-----|----------|-----------|-------|---------|
| shift.cfg | 926,876 | 3,543,891 | 5 | 60 |
| recalc.cfg | 5,663,824 | 18,774,075 | 7 | 313 |
| shapes.cfg | 82,807 | 253,507 | 6 | 4 |
| codetoday.cfg | 5,403,855 | 18,380,587 | 7 | 241 |
| liveness.cfg | 20,760,352 | 166,659,442 | 28 | 977 |

The JVM is native arm64 (`os.arch = aarch64`; the "x86_64" in TLC's banner is TLC's own label). shift.cfg took 43 s, 60 s and 105 s in three runs. The M4 had a 15-minute load average near 17 during these runs, so the seconds are noisy upper bounds. The cause of the spread was not measured.

recalc.cfg and codetoday.cfg are over the 3-minute line of design section 5, so its cuts apply in step 7, in order: (1) a TLC VIEW without pre, preMember, preOps, last and steps; (2) EditBirthInterrupted only in a small cfg; (3) MaxSteps 5 for recalc.cfg. Action coverage (TLC `-coverage` on a copy with named disjuncts, MaxSteps 4): in recalc.cfg and codetoday.cfg each of the 18 actions makes new states. In shapes.cfg, Reanchor never fires: no action in that cfg queues a trigger (no Revert, RestoreTodo, RestoreMember or SubscribeStale). Step 7 must add one of them, or remove Reanchor from that cfg. liveness.cfg takes 16 minutes before any temporal property. If A12 makes it much slower, use the design's fallback: drop it, and let A5 carry F1 and N1.

## How to Run

```bash
.agents/skills/formal-anchor-replay/check.sh                      # all five cfgs, about 27 minutes
.agents/skills/formal-anchor-replay/check.sh /tmp/ar shift.cfg    # one cfg
```

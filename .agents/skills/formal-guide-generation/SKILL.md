---
name: formal-guide-generation
description: "M-GUIDE pass L: a TLA+ model of Guide schedule generation (tap, drain, create trigger, user writes, purge, unsubscribe, upgrade call, interrupt, resume and race) with one flag per decided fix. SKELETON: actions and cfgs only, no invariants yet. Use it to re-measure the state space after a model change."
---

# Formal Guide Generation (M-GUIDE pass L)

Status: **skeleton (plan step 9 of the M-GUIDE design v2)**. The model has state, actions, the six fix flags and the four cfgs. It has **no invariants**, no edge export and no replay, so it proves nothing about the code yet. It exists to measure the state space before invariants are written. Step 10 replaces the placeholder Table with the oracle's, step 11 adds the invariants and mutants, step 12 makes `codetoday.cfg` fail with named counterexamples, and step 13 adds the edge export.

## Files

- `GuideGeneration.tla`: the model.
- `GuideTable.tla`: the literal window table. **Placeholder**: worked by hand from the rule text (single clamp, a missing day 31 goes to the next 1st, inclusive end, a late portion is days 21 to the end of the month), not by the calendar oracle. The actions only look windows up here; no action computes a date.
- `create.cfg`, `resub.cfg`, `upgrade.cfg`: the decided rules, every flag TRUE.
- `codetoday.cfg`: every scenario of the three families, every flag FALSE, so each action does what the code does as the design read it.
- `check.sh`: runs TLC on the four cfgs and prints the size table below. `--edges` adds a second run per cfg that counts edges.
- `coverage.txt`: the FORMAL_SYNC list (the M-GUIDE-only files that exist today).

## Model

Days count from 2031-01-01 (day 0). Items: version 1 has i1 (RA), i2 (RB), i3 (RC). Version 2 has i1 (RA2), i3 (RC), i4 (RD): i2 is removed and i4 is new. Anchors: B (birth, 2031-01-20), S0 (school, 2031-03-01), S1 (school, 2032-03-01).

Windows at offset zero (from the placeholder Table):

| Anchor | i1 RA | i2 RB | i3 RC | RA2 (v2 i1) | RD (v2 i4) |
|---|---|---|---|---|---|
| B | 59..89 | 79..89 | 33..42 | 59..65 | 22..23 |
| S0 | 120..150 | 140..150 | 73..82 | 120..126 | 62..63 |

Scenarios (one family per cfg):

- create (MaxCreate = 6), device d1, the scenario's client (current or legacy): birth fresh (today 19), birth straddle (today 50: i3 and RD have ended, i1 and i2 have not), birth endsToday (today 42 = i3's end, so a DayPasses makes it end yesterday), school straddle (today 100: i3 and RD have ended).
- resub (MaxResub = 6): school, today 59. d1 taps S0. d2 taps S0 or S1 (a second device with another anchor).
- upgrade (MaxUpgrade = 5): a subscribed version-1 Guide with three Todos on B. Today 19 (fresh) or 50 (straddle). A third scenario has i2 done and i3 pinned.

The design's straddle wording ("after i1's end, inside i2's window, before i3") does not fit these placeholder windows. The scenarios above keep its purpose: some items have ended and some have not, and under S0 RD ends before today.

Actions: Tap(d, a), Drain(d), Sync(d), CreateTrigger(i), UserWrite(i, k), Purge(i), Unsubscribe, UpgradeCall, UpgradeInterrupted, UpgradeResume, UpgradeRacing(i, k), DayPasses (at most once). Each cfg family enables only the actions in the design's section 6 table. UserWrite kinds: create {complete, shift1d, pin1d}, resub {archive}, upgrade {complete, shift1d, shift1m, archive}. The design's "shiftRel ±" in upgrade is +1 day and +1 month here. UpgradeRacing kinds: {complete, shift1m, pin1d}. Purge has no archived Todo to act on in create, because create has no archive write.

Fix flags (TRUE = the decided rule, FALSE = the code today): Q11Filter (GR-03, GR-04), ResubRefuse (GR-05), UpgradeSkipsEnded (GR-06c), FinalizerRereads (GR-06a/b, LC-G2), InactiveSkip (GR-07), ReanchorOnCreate (GR-08b).

Ghosts: `pre` (the state before the last step), `last` (the step and its outcome), `steps`, `shown` (the item set of the last tap).

Not modelled yet: GR-10 (out of range; every anchor here is in range), GR-01 (anchors are constants), and the alerts that need M-SYNC's Q-H.

## Size (plan step 9 measurement, 2026-11-22)

Machine: imac (x86_64, 16 cores, macOS 26.7), TLC 2.19 (pinned jar sha256 936a2620...), Temurin Java 25. Seconds are wall time from `check.sh`, JVM start included. Edges: a second run with `VIEW EdgeView` (`<<scen, pre, last, sub, todo, op, cache, staged, today, alerts>>`, without `steps` and `shown`) and one worker, so breadth first keeps the shallowest copy of each edge; edges = distinct views minus initial states. This is the count the state-graph export writes after it drops the duplicates that `steps` causes.

| cfg | distinct states | generated | seconds | depth | edges | edge-run seconds |
|---|---|---|---|---|---|---|
| create | 87,382 | 202,004 | 7 | 7 | 69,894 | 16 |
| resub | 26,562 | 64,860 | 4 | 7 | 20,782 | 4 |
| upgrade | 573,923 | 1,355,581 | 13 | 6 | 523,183 | 63 |
| codetoday | 784,491 | 1,875,116 | 18 | 7 | 711,479 | 77 |

Every cfg is under the design's cut thresholds (3 minutes on the M4 and 2M edges per cfg) on the imac, which is the slower machine. So no section 6 cut is applied: MaxSteps stay 6, 6 and 5, and UserWrite in upgrade keeps all four kinds. A reachability probe (temporary invariants, not committed) confirmed these paths are reached: an ok drain, a straddle drain that skips an ended item, a legacy end shortened by the create trigger, DayPasses, anchor_mismatch in resub, purge, a racing upgrade, a resume, a create trigger on a hidden staged document, and under codetoday the F3 shape (a Todo written from S1 while the subscription keeps S0) and the F10 superseded call.

## How to run

```bash
.agents/skills/formal-guide-generation/check.sh            # all four cfgs; exit 0 when TLC explores each without an error
.agents/skills/formal-guide-generation/check.sh --edges    # also counts edges (about 3 more minutes on the imac)
```

The output directory defaults to the system temp folder; pass a path as the last argument to choose it. Exit 2 means the toolchain is missing or the jar is not the pinned 2.19: report that as blocked, never as green.

## Deliberate blind spots (design section 6)

More than one Guide or member; multi-page staging and finalize; the family-wide trigger path beyond one family; the guideCreate queue's retries and order (M-SYNC); an anchor change (M-ANCHOR); a client that ignores GR-03 (an old build).

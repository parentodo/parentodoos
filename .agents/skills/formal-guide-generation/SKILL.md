---
name: formal-guide-generation
description: "M-GUIDE pass L: a TLA+ model of Guide schedule generation (tap, drain, create trigger, user writes, purge, unsubscribe, upgrade call, interrupt, resume and race) with one flag per decided fix. SKELETON: actions and cfgs only, no invariants yet. Use it to re-measure the state space after a model change."
---

# Formal Guide Generation (M-GUIDE pass L)

Status: **skeleton (plan step 9 of the M-GUIDE design v2), round 2 (2026-11-23) after the independent review**. The model has state, actions, the six fix flags and the four cfgs. It has **no invariants**, no edge export and no replay, so it proves nothing about the code yet. It exists to measure the state space before invariants are written. Step 10 replaces the placeholder Table with the oracle's, step 11 adds the invariants and mutants, step 12 makes `codetoday.cfg` fail with named counterexamples, and step 13 adds the edge export.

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

Actions: Tap(d, a, b), Drain(d), Sync(d), CreateTrigger(i), UserWrite(i, k), Purge(i), Unsubscribe, UpgradeCall, UpgradeInterrupted, UpgradeResume, UpgradeRacing(i, k), DayPasses (at most once). Each cfg family enables only the actions in the design's section 6 table. UserWrite kinds: create {complete, shift1d, pin1d}, resub {archive}, upgrade {complete, shift1d, shift1m, archive}. The design's "shiftRel ±" in upgrade is +1 day and +1 month here. UpgradeRacing kinds: {complete, shift1m, pin1d}. Purge has no archived Todo to act on in create, because create has no archive write.

Todo record: window (s, e), status, prev, intent, rule (schedule_rule), ver (guide_version), hidden (a staged upgrade add with no Todo fields), ch (the create snapshot was hidden), pg (the document carries the upgrade's pending_generation), by, trig, rev, crev.

Round 2 decisions, each from the code (line numbers at the round 2 head):

- Bundle. Tap plans from the Guide JSON in the app bundle (KoreanTemplates.swift:202; guideCreatePayload TodoRepositoryGuides.swift:211). In the upgrade family Tap takes b ∈ {1, 2}: an old build has v1, an updated build has v2. create and resub use v1 only. The op carries b; Drain writes the items and rules of b; the count uses b.
- Drain version. Drain stamps the subscription's guide_version when the subscription exists, else the payload's 1 (TodoRepositoryGuidesOperation+Feature.swift:55-56, :69, :198; TodoRepositoryGuides+Feature.swift:109; payload 1 at TodoRepositoryGuides.swift:214, :237). So rule and version are separate fields: a v1-bundle Todo can carry version 2 (reached: i2 with RB and version 2), and a v2-bundle Todo version 1 (reached: i4 with RD and version 1). Round 1's "iOS stamps guide_version 1" was wrong.
- Count (shown). Code today counts every bundle item whose start is not before today and does not exclude existing Todos (GuideDetailView.swift:85-97 futureItemCount, saved at :210). With Q11Filter the decided GR-04 set stays (end >= today, minus the cached ids).
- Finalize. An upd entry merges the planner payload only: title, task_type, schedule_rule, sort_order, window, precision, guide_version, guide_hash (lifecycle.js:155-163, written at guide-upgrade-apply.js:326-333). Status and shift_intent are not in it, so a racing write keeps them: a completed Todo stays done and gets the v2 window; rel(1,0) keeps its intent with the offset-zero window; a pin keeps its intent with a moved window. A rem entry archives with previous_status = the Todo the plan read (:336-345).
- Resume. A resume is the same call retried with the same client operation id (guide-upgrade.js:97-100). The operation is already finalizing, so nothing is staged again (lifecycle-operations-store.js claimLifecycleOperationChunk). The call re-plans each Todo overlaid with its staged payload (:98-117), which has no status or intent. Per persisted target (:222-224): upd on a Todo still pending and unpinned gets the staged payload back (:118-141): the staged window with the current intent (F4b). upd on a done, archived or pinned Todo: the planner drops it (lifecycle.js:90-92) and :203 skips it, so nothing is written and its pending_generation stays (pg). upd on a purged document: the add loop (:147-148) re-adds the item under the same id, created whole (ch FALSE). rem: archived with previous_status = the current status (an archived Todo gets "archived"). A rem target whose document was purged makes the call throw guide_target_missing (:197-201) before any write, so the stage stays forever (ResumeBlocked). This throw is the code's in every cfg; the decided rules do not change it.
- iOS projection. A document with pending_generation is hidden while the subscription has no active_generation, and after finalize an upd payload has no status, so it stays hidden (TodoRepositoryMapping+Feature.swift:116-169; active operation from active_generation, TodoRepositoryTodoFetching.swift:116-124). ScreenVisible = Visible and not pg. So a Todo that a resume skipped (done during the interruption) disappears from the iOS list.
- Create trigger. It classifies the create snapshot (guide-window-end.js:54). An upgrade add is always created by staging, as a hidden document with no schedule_rule (:262-272), so the trigger sees notComponent even after the finalize merge (ch TRUE). Only a resume's re-add of a purged item is created whole.

Fix flags (TRUE = the decided rule, FALSE = the code today): Q11Filter (GR-03, GR-04), ResubRefuse (GR-05), UpgradeSkipsEnded (GR-06c), FinalizerRereads (GR-06a/b, LC-G2), InactiveSkip (GR-07), ReanchorOnCreate (GR-08b).

Ghosts: `pre` (the state before the last step), `last` (the step and its outcome), `steps`, `shown` (the item set of the last tap).

Deviations from the design text (round 1, completed in round 2):

- Table: 21 offsets per (anchor, rule), 315 rows, where design 4.1 has 6 offsets (about 90 rows). The extra rows add no state.
- Table edge: upgrade.cfg reaches m + d = 5, the table's edge, exactly. A larger MaxSteps without more rows would disable shifts silently through InTable; step 10 must generate the rows from the cfg bounds.
- Item version: decided by the code (see Drain version above), not by the design.

Modelling limits (round 2):

- UserWrite acts on any existing, not hidden document, also one that iOS hides (pg, or an unsubscribed subscription). That stands for a device whose listener has not delivered the staging write (offline). The interrupted-then-completed path (P2) needs it.
- A retry with a new client operation id is not modelled: it fails stale_subscription_updated_at unless the client re-read the subscription (guide-upgrade.js:97-101).
- ServerView still hides nothing for an unsubscribed subscription (iOS drops its Todos through inactiveSubscriptionIds); only the decided GR-04 count reads it.

Not modelled yet: GR-10 (out of range; every anchor here is in range), GR-01 (anchors are constants), and the alerts that need M-SYNC's Q-H.

## Size (round 2, 2026-11-23)

Machine: M4 (arm64, 10 cores, macOS 27.2.1), TLC 2.19 (pinned jar sha256 936a2620...), Homebrew OpenJDK 21.0.9. Same method as below.

| cfg | distinct states | generated | seconds | depth | edges | edge-run seconds |
|---|---|---|---|---|---|---|
| create | 87,382 | 202,004 | 6 | 7 | 69,894 | 14 |
| resub | 26,562 | 64,860 | 3 | 7 | 20,782 | 6 |
| upgrade | 752,574 | 1,850,371 | 33 | 6 | 691,727 | 178 |
| codetoday | 1,235,959 | 2,900,400 | 52 | 7 | 1,130,029 | 125 |

create and resub are unchanged, as they must be: no round 2 change reaches them with new values. upgrade grew by 178,651 states: the v2 bundle on Tap alone gives 581,683 (+7,760; measured with TapBundles = {1} in a scratch copy); the rest comes from the finalize and resume writes that keep status and intent, the pg marker, and the guide_target_missing branch. codetoday grew for the same reasons plus the count without the cache exclusion. Every cfg is under the cut thresholds (3 minutes on the M4 and 2M edges), so no section 6 cut is applied.

Round 2 reachability probes (temporary invariants in a scratch copy, upgrade scenarios with every flag FALSE; each violated, so the state is reached): racing complete leaves a done Todo with the v2 rule and version; racing shift1m leaves rel(1,0) with the offset-zero window; racing pin1d leaves a pin with a moved window; a resume leaves a pending rel Todo off its Table window (F4b); a resume leaves pg on a Todo done during the interruption; a resume archives a done rem Todo with prev done; guide_target_missing; a resume re-adds a purged upd item created whole; a drain Todo with version 2; a v1 rule (RB) with version 2; a v2 rule (RD) with version 1; a create trigger that saw a hidden snapshot on a now-visible Todo. These hold (no violation): after racing complete the Todo is not pending; a resume never makes a done or archived Todo pending; racing shift1m keeps intent rel; UpgradeCall and UpgradeResume never change a visible Todo's intent, and change its status only to archived.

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

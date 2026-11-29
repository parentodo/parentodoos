---
name: formal-scheduler
description: "Formally verify RescheduleCoordinator invariants (quiescent consistency, no duplicate notifications, promoted individual reservation, aborted-reconcile ordering) using TLA+ model checking."
---

# Formal Scheduler Verification

Use this skill whenever changes are made to `RescheduleCoordinator`, `SlotAllocator`, `PromotedTodoScheduler`, or notification scheduling logic, or when validating an Ultimateinterview Build Contract involving notification state transitions before implementation.

## What is Verified

The TLA+ model checks all interleavings of:
- Todo lifecycle: `pending` -> `done` -> `deleted`
- Track promotion: Track 2 (Briefing) -> Track 1 (Individual Promoted)
- Reconciliation and slot allocation: Re-scheduling after mutations
- **Aborted reconciliation** (session-generation change): removals complete first, then the add loop stops after an arbitrary subset, leaving `rescheduleNeeded = TRUE`

### Core Invariants Proven:
1. **QuiescentInactiveConsistency**: Once reschedule settles, no completed or deleted Todo has scheduled notifications.
2. **QuiescentPromotedHasIndividual**: Once reschedule settles, every active promoted Todo has an individual notification request reserved.
3. **NoDuplicatePromotedNotifications**: A promoted Todo NEVER has both individual and briefing notifications simultaneously (no ghost duplicates). Checked in every reachable state, including partially applied reconciles — this is what pins the "removals strictly precede additions" ordering contract in `reconcileSerially`.
4. **MaxSlotsInvariant**: Total active notifications never exceed the iOS 64-slot hard ceiling.
5. **QuiescentExactMatch**: When settle is declared, the live set equals the desired set exactly. An aborted reconcile may leave a strict subset applied, but only while unsettled.

## Verified Code & Commit Sync

- **Covered Files**:
  - `parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Scheduling.swift`
  - `parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Reconciliation.swift`
  - `parentodo-ios/Parentodo/Sources/Models/PromotedTodoScheduler.swift`
  - `parentodo-ios/Parentodo/Sources/Models/SlotAllocator.swift`
- **Fingerprint**: the `fingerprint` line in `coverage.txt` is the hash of the covered files and the model when the model was last checked (FORMAL_SYNC). Its value is that of `6c271eb`, and the model lags since (`scripts/verify/formal-sync-baseline.json`): re-run the check before claiming verification.

## How to Run

```bash
.agents/skills/formal-scheduler/check.sh
```

- **Exit 0**: All invariants hold across all 261 explored state combinations.
- **Exit 1**: An invariant is violated. `/tmp/formal-scheduler-out/report.md` carries the shortest counterexample trace; full TLC output is in `/tmp/formal-scheduler-out/tlc.log`.
- **Exit 2**: Toolchain missing (`tla2tools.jar` or Java). Report as blocked — do not claim verification.

The script runs TLC directly and is fully self-contained. It requires no external pstack/statechart tooling.

## Modelling Boundaries (do not over-claim)

This model proves ordering/lifecycle invariants. It intentionally abstracts away:

- **Delivered notifications**: the abort path also calls `removeAllDeliveredNotifications()`; only pending requests are modelled.
- **Trigger dates**: `Date`/`cadence`/`triggerDateComponents(now:)` filtering is not modelled — a descriptor that is dropped as past-dated is invisible here.
- **Slot pressure**: with 2 Todos against `MaxSlots = 64`, `MaxSlotsInvariant` is non-binding. `SlotAllocator` truncation under real 64-slot pressure is covered by its unit tests, not this model. Raise `Todos` in the `.cfg` to make it bite.
- **In-flight identifier removal**: the single-identifier remove on abort is folded into the generic removal step.

## Maintenance and Updates

If the notification lifecycle changes:
1. Update `RescheduleCoordinator.tla` to reflect the new state transitions or properties.
2. Confirm that the model fails on a broken implementation (Able to fail) — mutate the spec in a scratch copy under `/tmp`, never edit the checked-in spec to prove it can fail.
3. Run `.agents/skills/formal-scheduler/check.sh`, update the state count above, `git add`, and write the value of `node scripts/verify/check-formal-sync.js --fingerprint formal-scheduler` into the fingerprint line of `coverage.txt`.

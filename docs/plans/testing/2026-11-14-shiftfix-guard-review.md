# Code Review — shiftfix-guard (anchor-replayed shift guard)

- Reviewed head: `efaea6a9` (branch `shiftfix-guard`), base `dev/build` `df4ed579`, 2 commits:
  - `6a165962` fix(schedule): judge the shift guard on the anchor-replayed window
  - `efaea6a9` test(schedule): pin the guard against the anchor replay
- Changed files (2, +63/−1):
  - `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift`
  - `parentodo-ios/ParentodoTests/ScheduleEditShiftPastWindowTests.swift`
- Reviewer: independent (omo-native-code-reviewer, read-only; no commits made)
- Date: 2026-11-14

## What the diff does

All four `ScheduleEditViewModel` call sites that compute shift rows for the
past-window guard (`executeShift` modes `.withChain` / `.soloRelative` /
`.soloPinned`, plus `validateGuideIntervalSelection`) now pass
`store.scheduleAnchorDates(for: store.todos)` into
`ScheduleShiftService.shiftWithChain` / `shiftSolo`. After the shiftfix-api
merge, the service derives the written window from anchor baseline + offset
(`shiftWindowFromAnchor`, `DataModelSchedulePolicy.swift:272`) when an anchor is
supplied, and falls back to step arithmetic otherwise. The guard previously saw
only the fallback window, so it could refuse a shift the server allows (late
February +1 month: step end 03-28 vs replay end 03-31) or allow one it refuses.

## Findings

### CRITICAL

None.

### HIGH

None.

### MEDIUM

None.

### LOW

1. **The new pin test does not assert the replayed window value**
   (`ScheduleEditShiftPastWindowTests.swift:118-173`). It asserts the guard did
   not refuse (`vm.errorMessage != invalidTargetMessage`) and that the
   transaction path was reached (`repo.chainShiftTransactionCalled`), plus
   `anchors.count == 1`. It does not assert the written end equals `2026-03-31`
   (or that `store.todos` received the replayed window). A future regression in
   the replay that still lands on-or-after today would pass this test. The
   load-bearing assertions do correctly distinguish fixed vs broken
   (demonstrated below), so this is a strengthening suggestion, not a defect
   for this goal.
2. **Weak negative assertion** (`ScheduleEditShiftPastWindowTests.swift:172`):
   `vm.errorMessage != invalidTargetMessage` would also pass if some unrelated
   post-guard error were set. Again, `chainShiftTransactionCalled` carries the
   real pin; consider asserting `vm.isDismissed` and the committed window once
   the mock returns a result.

No deletion-only tests, no renamed/removed tests (diff is purely additive on
the test file; `check-split-equivalence` concern not triggered).

## Skill-perspective check

`remove-ai-slops` and `programming` skills were **not available** in this
environment (the skill root contains only the `bun` skill; loading via JS eval
cell was also unavailable to this child). I applied their documented criteria
from the task prompt instead:

- Tests: no deletion-only tests, no tests that merely verify a requested
  removal, no tautological tests (the new test demonstrably fails when the fix
  commit is reverted — see evidence), and it does not merely mirror
  implementation constants (it exercises the ViewModel guard and repository
  transaction path end-to-end with seeded domain data).
- Production code: the diff adds only argument plumbing of an existing typed
  dictionary (`[String: Date]`); no new parsing, normalization, validation, or
  abstraction was introduced. No untyped escape hatches.

**No violations of either skill perspective.**

## Verification performed (independent, not taken from executor claims)

1. **Call-site audit** — `grep shiftWithChain|shiftSolo` over `Sources/`: 4 VM
   call sites (`ScheduleEditViewModel+Execution.swift:114,122,131,251`) now all
   pass `anchorDates` (lines 118/127/136/256); the store layer
   (`FamilyDataStoreScheduleShift.swift:32-39,97-105`) already passed anchors
   at base (`git show dev/build:` confirms zero `anchorDates` in the VM file at
   base). No production call site was missed; the `[:]` defaults keep any
   un-migrated caller on the old fallback.
2. **No behavior change without anchors / for non-guide todos** —
   `shiftWindowFromAnchor` returns `nil` when `anchorDates[todo.id]` or
   `scheduleRule` is missing and `applyShiftWindow` then falls back to
   `addOffset` step arithmetic (`DataModelSchedulePolicy.swift:212-226`, and the `== todo.windowStart` comparison in `replaysStoredWindow` of the same file);
   `.pinned` solo shifts ignore anchors entirely; non-guide todos exit early
   (`guard target.guideId != nil` / `guard let guideId`) before any window
   math. The store's `missingAnchorTodoIds` precondition still refuses
   guide todos whose anchor cannot resolve.
3. **The test genuinely pins the fix — verified by executing both states:**
   - Head state: `xcodebuild test -only-testing:ParentodoTests/ScheduleEditShiftPastWindowTests`
     (iPhone 18 Pro simulator, worktree DerivedData) → xcresult
     `Test-Parentodo-2026.11.14_01-57-15--0800`: **tests 4, failed 0**.
   - With `6a165962` reverse-applied (`git show 6a165962 | git apply -R`),
     same command → xcresult `Test-Parentodo-2026.11.14_01-59-58--0800`:
     **tests 4, failed 1**; the failing test is
     `ScheduleEditShiftPastWindowTests.monthPortionGuardUsesAnchorReplay()`
     with failure detail `chainShiftTransactionCalled → false` (the step-
     arithmetic window 03-28 < today 03-29 made the guard refuse). The
     worktree was restored afterward: `git status` clean at `efaea6a9`.
   - Arithmetic cross-check against `ScheduleShiftReplay.baselineWindow` +
     `ScheduleResolver.resolveMonthPortion` (late = 21st–last day): anchor
     birth 2026-02-15 → baseline 02-21..02-28; replay +1 month → 03-21..03-31;
     step arithmetic → 03-28. With `now` pinned to 2026-03-29 the scenario
     discriminates exactly as the fix requires.
4. **Test quality per repo rules** — no sleeps or timing waits; deterministic
   (`fixedNow`, seeded members/todos, `ProcessWideStateSerialized`,
   `@MainActor`); file is 175/400 lines; the test is appended to the existing
   thematically identical suite (not a new suite), so the "new suite → new
   file" rule is not violated; no existing test names touched.

## Scope and regression risk

Scope is exactly the two files described; no drive-by changes. Regression risk
is low: the service parameters are additive with defaults, and behavior changes
only when an anchor resolves for the shifted row — which is precisely the case
where the server replays from baseline.

## Verdict

Verdict: APPROVE

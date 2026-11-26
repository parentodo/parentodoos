# Code Review — C1 two-child Custom Todo emulator suite

- Reviewer: omo-native-code-reviewer (st_01a1d7e4)
- Branch/worktree: `cov-c1` at /Volumes/Build/Worktrees/cov-c1, diff `git diff dev/build..HEAD`
- File under review: `parentodo-ios/ParentodoTests/Integration/CustomTodoTwoChildEmulatorTests.swift`
- Date: 2026-11-14

## Scope verification (diff audited, not trusted)

- `git log dev/build..HEAD` = exactly one commit, `e1f318d test(custom-todo): prove two-child creation replay and independent completion`, adding only the 352-line test file (`git show --stat` confirms).
- The two-dot diff also shows "deletions" (pre-commit hook, emulator lease guard, AGENTS.md rules). These are **not** deletions by this branch: `git merge-base dev/build HEAD` = `670d041`, and those files/rules were added to `dev/build` after the branch point. The branch's own change is test-only. No scope violation.
- The prior Mock evidence (`NewEditPersistenceTests.saveBatchesMultipleChildren`, `CustomTodoCreationSubjectPersistenceTests`) is untouched (`git diff 670d041..HEAD` on both files is empty). No coverage weakened.
- No production/app code changed, therefore no test-only backdoor was introduced. The test wires the real product path: `NewEditViewModel(store:)` → `validateAndSave()` → `FamilyDataStore.createCustomTodos` (real validator incl. `validateCustomTodoSubjectMembers` against real loaded members) → `TodoRepository.createCustomTodos` (real enqueue, no `operationEnqueueOverride`, real `operationActorUIDProvider` from emulator Auth) → auto-drain → `drainCustomTodoCreate` (Functions resolver via real `TodoLifecycleAPIClientRepository`) → acknowledgement transaction → Store listener. No override hooks are set anywhere in the test.

## Criteria check (plan section 5, items 1–3 + encoder rule)

1. **Two acknowledged server Todos, distinct deterministic IDs, per-child `subject_member_id`, identical title/window/precision, `subject_kind=member`, no Guide ownership** — covered by `assertTwoChildTodos` (L243–278), which maps each child to `CustomTodoDocumentBuilder.todoId(operationId:subjectMemberId:)`, requires `todos.count == 2` and exact key-set equality, and asserts per-child subject id, shared title/window/precision, `subject_kind=member`, pending status, and NSNull for all seven Guide-ownership fields. Run twice (first write L112–119, after replay L177–186).
2. **Replay leaves the same two IDs; Store authoritative Todos match** — `verifyReplay` (L154–205) decodes the acknowledged operation doc through the real codec `TodoRepository.operationFromDocument`, re-queues it via the real `enqueue`, waits for server-visible `queued` state, then drives the real `drainOperations`, then re-asserts exactly two server Todos with the same IDs/fields and waits for the Store's authoritative set to equal the same two IDs. Deterministic (manual drain after server-visible state; no race dependence).
3. **Completing one child leaves the other pending with `occurred_on` untouched** — `verifyIndependentCompletion` (L207–238): completes child A via real `store.toggleTodo`, asserts server `status=done` + `occurred_on`, child B still `pending`, `occurrenceState(B)` unchanged before/after, `completed_at`/`completed_by` NSNull on B.
4. **selection/today/first_weekday from the real encoder, never hand-assembled** — the payload under assertion is decoded from the queued operation written by the real save path (`operation.customTodoCreatePayload`); `assertEncodedRequest` checks `selection.kind == .today`, `CivilDatePolicy.isCanonical(today)`, `firstWeekday ∈ 1...7`; the acknowledgement doc's `today`/`first_weekday` are checked against that payload (L138–140). Nothing is hand-assembled. The replay additionally round-trips the payload through the real decoder.

## Assertions audited for false-pass potential

- The `validateAndSave() == .success` result is **not** treated as storage proof — all storage claims are asserted against server documents read with `source: .server` and against the Store's listener-fed `authoritativeTodos`. This directly answers the plan's critique of the Mock evidence.
- `waitUntil` (L286–295) is a bounded poll (30 s, 25 ms interval) on observable state (store contents, server doc fields); no fixed sleeps, no timing luck.
- First-write Store check requires both expected IDs present **with `updatedAt != nil`** (server-stamped), then asserts the authoritative set equals exactly the two IDs — an optimistic-only or partial projection cannot satisfy it.
- Store assertion in step 3 is meaningful only because `toggleTodo` requires the todo in `store.todos` and committed (`requireCommittedCustomTodo`), so a non-committed projection would make the toggle a no-op and the server `done` assertion would time out — the test cannot pass on an uncommitted todo.

## Skill-perspective check

Both skills were loaded and applied this session: `remove-ai-slops` (5.1.69 plugin copy) and `programming` (loaded; its junk-class/authoring-gate criteria applied to the new test).

- **Authoring gate**: contract = persisted two-child custom-todo semantics on the real drain path (goal C1); credible regression = wrong document count, wrong subject mapping, non-idempotent replay, cross-child completion bleed, encoder bypass; existing coverage cannot catch these (that is the plan's documented gap; Mock tests assert call arguments only). Gate passes.
- **remove-ai-slops category 9**: no deletion-only tests, no removal-verification tests, no source greps, no mock echoes, no copied inventories. Every `#expect` in the file is falsifiable by a production mutation of the drain/encoder path.
- **programming lens**: no prompt tests, no untyped escape hatch beyond `[String: Any]` which is the genuine Firestore boundary representation, no needless abstraction (every private helper has ≥2 call sites), no validation/parsing added to production code (none changed).
- One accepted non-mirror note: the expected-ID oracle reuses the production `CustomTodoDocumentBuilder.todoId`. This is the correct choice, not an implementation mirror to reject — the formula is a documented cross-implementation contract shared with `functions/src/custom-todos.js` (client and server must derive the same ID for receipt authorization), and an independent hardcoded hash would be brittle. The distinctness and per-child mapping claims are still real assertions because they are derived from two different member IDs.

## Findings

### CRITICAL
None.

### HIGH
None.

### MEDIUM
1. **Time-locked `occurredOn` constant** — `CustomTodoTwoChildEmulatorTests.swift:208`: `let occurredOn = "2026-11-14"` pins the completion date to the day the plan was written. The client toggle path only validates canonical form (`TodoRepositoryClientLifecycle.transitionFields`, `CivilDatePolicy.isCanonical`), so the suite keeps passing on later dates today — but the assertion then verifies pass-through of an arbitrary past date unrelated to the todo's `.today` window, and it will silently start contradicting any future validation that ties `occurred_on` to the window. Fix (concrete): `let occurredOn = try #require(payload.today)` — the real encoder's canonical today, which both strengthens the assertion (completion recorded against the encoder's today) and removes the time lock. This is should-fix, not blocking: nothing fails today and the contract being tested is pass-through.

### LOW
2. **Near-tautological guard** — `CustomTodoTwoChildEmulatorTests.swift:235`: `#expect(secondOccurrenceBefore != occurredOn)` compares the sentinel `"absent"` (or a stored date) against the literal at L214; it can only fail in the pathological case where child B already carries that exact date. Harmless as a guard, but with fix (1) applied it should read "the untouched child's occurred state is unchanged **and** not the completion date", which the preceding line L234 already covers. Keep or drop; do not let it read as a substantive check.
3. **Weak ack-payload presence check** — `CustomTodoTwoChildEmulatorTests.swift:138`: `#expect(encodedPayload["selection"] != nil)` only asserts presence. The stronger check exists indirectly (the replay decodes the ack payload through the real codec and the replayed documents are asserted against it), so this is cosmetic; asserting the decoded ack `selection?.kind == .today` at that point would make the echo check self-contained.
4. **Residual plan scope, not a defect of this diff** — plan section 5 item 4 (extend the UI flow fixture to two children, assert one row per child name and one row per Member filter) is not covered by this file and was not part of this lane's four criteria. It must stay tracked in the plan/handoff so C1 is not considered fully closed by this suite alone.

## Files and product paths examined

- `parentodo-ios/ParentodoTests/Integration/CustomTodoTwoChildEmulatorTests.swift` (full read, line-audited)
- Product path: `NewEditViewModel.swift`, `NewEditViewModel+Saving.swift`, `NewEditViewModel+SubjectSelection.swift`; `FamilyDataStore.swift`, `FamilyDataStore+Listeners.swift`, `FamilyDataStore+Session.swift`, `FamilyDataStore+TodoToggle.swift`, `FamilyDataStoreCustomTodoCreation.swift`; `TodoRepository.swift`, `TodoRepositoryCustomTodoCreation.swift`, `TodoMutationQueueRepository.swift`, `TodoRepositoryOperationTransactions.swift` (drain + receipt window), `TodoMutationOperationCodec.swift`, `TodoUpdateMutationValidator.swift`, `TodoRepositoryClientLifecycle.swift`; `TodoMutationOperation+Persistence.swift` (operation, payload, `TodoDateSelection`), `CustomTodoDocument.swift` (builder + plan values), `DataModelSchedulePolicy.swift` (`CivilDatePolicy`)
- Fixtures/infra: `AuthenticatedFamilyFixture.swift`, `EmulatorSetup.swift`, `FamilyRepository.createFamily` usage, `UserRepository.useEmulators`/`firestoreDB` wiring, suite-init pattern cross-checked against `CustomTodoDrainQueueProgressionTests.swift`
- Overlap check: `CustomTodoDrainQueueProgressionTests.swift` (covers rejection/queue progression and receipt-window shortcut with synthetic operations — disjoint contract from this suite)
- Functions side: `functions/src` grep for `occurred_on` validation (none found; only `adapter-core.js` maps it)
- Plan: `docs/plans/testing/partial-user-flow-coverage-handoff-2026-11-14.md` section 5

## Not reviewed

- The suite was **not executed** (instruction: lane holds the build slot and emulator offset; no xcodebuild/emulator run). Compile-correctness is inferred from symbol-by-symbol verification against current sources (`TodoRepository(lifecycleAPI:serverMutationAPI:)` init, `SaveValidation` equatability, `TodoDateSelection.kind`, `CustomTodoDocumentBuilder.todoId`, `store.resetSession`, `toggleTodo(_:occurredOn:) -> Task?` + `await completion.value`), not from a build. All symbols were found with matching signatures.
- UI-pass behavior (plan item 4), Functions emulator JavaScript internals beyond the `occurred_on` grep, and the dev/build-side hook/lease changes visible in the two-dot diff (out of this branch's change set).
- No evidence artifacts were supplied with the task; every claim above was re-derived from source and git, not from executor reports.

## Verdict summary

- codeQualityStatus: **WATCH** (one MEDIUM should-fix, no correctness failure today)
- recommendation: **APPROVE** (no CRITICAL/HIGH findings; the MEDIUM item is a robustness improvement to an otherwise faithful, falsifiable, real-path suite)
- blockers: none

Verdict: APPROVE

---

## Addendum — follow-up commit b5491e4 (HEAD on cov-c1)

Reviewed `git diff e1f318d..b5491e4` against the sources at HEAD.

**MEDIUM (time-locked occurredOn, L214):** The fix as intended — `let occurredOn = try #require(payload.today)` — is semantically correct: `payload.today` is `String?`, `#require` unwraps it (payload.selection is non-nil here, so `payload.isValid` already guarantees a canonical today), and it removes the date constant in favor of the real encoder value. **However, the commit does not compile.** `payload` is a local of `twoChildSaveReplaysAndCompletesIndependently` (L28); `verifyIndependentCompletion(context:operationId:expectedIds:)` (L199-203) does not take a payload parameter, and the call site (L44-47) passes none — yet L214 now references `payload.today`. Cannot find 'payload' in scope. HIGH blocker; the follow-up was clearly not built or even syntax-checked.

Fix: add `payload: TodoCustomTodoCreatePayload` to `verifyIndependentCompletion`'s signature (after `expectedIds`) and pass `payload: payload` at the L44 call site.

**LOW 3 (weak ack echo, L138):** Resolved cleanly. `encodedSelection?["kind"] as? String == payload.selection?.kind.rawValue` compares the Firestore-stored encoder output (`jsonValues` writes `kind` as the rawValue string) against the decoded payload — a real, falsifiable field-level assertion, in scope (`payload` is a parameter of `verifyFirstWrite`). No vacuous-pass concern in this test since selection is always non-nil.

**Re-checked after the fix:** L235's guard `secondOccurrenceBefore != occurredOn` remains sane (fresh pending todos have no `occurred_on` → "absent" sentinel). No other files changed. Skill-perspective check unchanged: no new junk tests; the two edits stay at the real boundary.

- codeQualityStatus: BLOCK (compile failure)
- recommendation: REQUEST_CHANGES
- blockers: 1 HIGH — undefined `payload` in `verifyIndependentCompletion` at CustomTodoTwoChildEmulatorTests.swift:208 (missing parameter + call-site argument, per fix above).

Verdict: REQUEST_CHANGES

---

## Addendum — follow-up commit 97bea95 (HEAD on cov-c1)

Reviewed `git diff b5491e4..97bea95` (call-site + signature scope fix only) and re-checked every `payload` reference at HEAD.

**HIGH blocker from b5491e4: resolved.** `verifyIndependentCompletion` now declares `payload: TodoCustomTodoCreatePayload` (L203) and the call site passes it (L47); L217 (`let occurredOn = try #require(payload.today)`) is now in scope. All four payload parameters line up (assertEncodedRequest, verifyFirstWrite, verifyReplay, verifyIndependentCompletion), and the parameter ordering (before `expectedIds`) matches the call site. No symbol changes beyond the two-line threading; diff vs e1f318d remains test-file-only.

**No new issue introduced.** The threaded value is the same single decoded payload used for the first-write and replay assertions, so the completion day asserted at L217/L232–235 is now exactly the encoder's canonical today — one source of truth, no second constant. L235's guard remains sound (fresh pending todos have no occurred_on). No junk-test, no boundary change; skill-perspective check unchanged.

**Standing limitations unchanged:** suite still not executed (lane holds the build slot; symbols verified against current sources instead); MEDIUM is now fixed, LOW 1 (near-tautological L235 guard) and LOW 2 remain cosmetic, plan item 4 (UI rows/filter) remains tracked outside this lane.

- codeQualityStatus: CLEAR
- recommendation: APPROVE
- blockers: none

---

## Addendum — follow-up commit c434dee (HEAD on cov-c1)

Reviewed `git show c434dee` and re-verified the claimed race against `TodoOperationDrainState.swift` and `TodoMutationQueueRepository.swift`.

**Race diagnosis confirmed.** `beginOperationDrain` (TodoOperationDrainState.swift:13-20) returns false when `operationDrainFamilies` already contains the family, and `drainOperations` early-returns on that guard (TodoMutationQueueRepository.swift:138). The failed merged-tree run is consistent with this: the test's explicit replay `drainOperations` can run while the first drain still holds the family, so that call becomes a pending-registration no-op instead of draining the re-queued operation. Production has a safety net (`finishOperationDrain` → `scheduleOperationDrainRetry`, 1s..16s backoff), so this is a test-determinism gap, not a product bug — but relying on retry scheduling inside a test is timing luck, and the fix removes it.

**Fix 1 (settle wait) — sound.** `verifyReplay` now waits until `!operationDrainFamilies.contains(familyId)` before re-enqueuing. Ordering is right: the first acknowledgement (server-committed by the drain's ack transaction) is already awaited before this point, so the settle wait only covers the drain loop's tail. Reading internal repo state via @testable is legitimate test observation, not a backdoor. One nit: the predicate checks the family key only, not the `"familyId\u{0}pending-drain"` key — in this suite's flow no pending key can exist at that point (only one drain is ever in flight before the replay), so it is airtight here, but a future second replay in the same test would need the pending key too.

**Fix 2 (60s ack waits) — sound.** Tolerance for cold Functions emulator startup; bounded polls, not sleeps. Both call sites pass 60s explicitly.

**Fix 3 (diagnostics + rejected fail-fast) — sound and an improvement.** The rewritten `waitForAcknowledgement` reports `last_state`/`last_error_code` on timeout and throws immediately on `rejected` with the error code, which converts a silent 60s hang into a fast, diagnosable failure. The `NSNull` last_error_code case correctly degrades to "none" (rejected operations require an error code per `isValidForPersistence`, so this path is mostly theoretical). The fail-fast on rejected does not weaken the suite: `rejected` can never satisfy an `acknowledged` assertion, so it is a pure latency win.

**Scope:** test-file only, no production changes, no new symbols. The suite remains unexecuted at this commit — this fix responds to a real failure from the previous run, and the next merged-tree run is the acceptance gate for it. No finding levels change (MEDIUM already fixed at 97bea95; LOW items remain cosmetic).

- codeQualityStatus: CLEAR
- recommendation: APPROVE
- blockers: none (execution evidence pending on the next merged-tree run, as planned)

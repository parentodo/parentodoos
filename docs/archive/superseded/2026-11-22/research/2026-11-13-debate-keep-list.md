> 보관됨 (2026-11-22): Custom window 계산을 클라이언트로 옮기자는 제안은 채택하지 않음(서버 `resolveCustomTodoWindow` 유지, 소유자 결정 Q-01). 현재 기준: [[policies/domain/schedule-shift-rules]]

# KEEP 판정 반박 검토 (2026-11-13)

기준 커밋: `61157cd`. `attackkeeps` 워크트리는 `dev/build` 61157cd에서 분기했다.
전제: 동작 보존 리팩터. 이 문서는 설계 검토이며 프로덕션 코드, Rules, 배포를 바꾸지 않았다.
throughput checkpoint: n/a, read-only investigation. 쓰기는 에뮬레이터 probe fixture뿐이다.

## 목표

가족 앱의 평범한 기능은 클라이언트가 Firestore 로컬 트랜잭션으로 직접 쓰는 편이 낫다는 전제를 검증한다. 서버에 남길 이유는 두 가지뿐이다. 클라이언트에 맡기면 안 되는 불변식이 있거나, Rules로 표현할 수 없거나. 이 문서는 KEEP 일곱 건을 반대 방향에서 공격한다. 클라이언트가 안전하게 쓸 수 있는 경로가 있는데 설계가 찾지 못한 경우, 작은 재구성이 더 싼 경우, 제시된 이유가 사실과 다른 경우를 찾는다.

## 판정 요약

| callable | 설계의 KEEP 이유 | 내 판정 | 증거 | 비용 |
|---|---|---|---|---|
| `createFamilyInvite` | 전역 short code 유일성은 가족을 가로지르는 쿼리와 전역 색인 쓰기가 필요하고 Rules가 검증할 수 없다 | MOVE IS POSSIBLE | 클라이언트 트랜잭션이 invite와 `inviteShortCodes`를 함께 쓰고 Rules가 `!exists` + `getAfter`로 연결을 증명한다. 중복 코드는 거부되고 5/5 경쟁에서 승자 1건 | Rules +37줄, 클라이언트 +50줄, 서버 68줄 삭제. 만료는 6~8일 범위로 근사 |
| `lookupFamilyInvite` | 토큰 조회는 collection-group 읽기이고 20회/10분 쿼터를 Rules로 표현할 수 없다 | KEEP STANDS | collection-group 부분은 링크에 familyId를 넣으면 direct `get`이 된다. 쿼터는 실제 차단 요인이다 | 6자리 코드 100만 개를 열린 색인 읽기로 대입할 수 있다. Rules는 요청 횟수를 셀 수 없다 |
| `acceptJoinFamily` | invite 문서 경로를 아는 쓰기는 invite 갱신 하나뿐이라 family/user/member 쓰기가 초대 소비를 증명할 수 없다 | KEEP STANDS | 현재 Rules에 가족 참여 쓰기 경로가 없다. `validUserBootstrapUpdate`는 `member_id == auth.uid`와 새 가족을 요구하고, `validUserOrdinaryUpdate`는 `family_id`를 고정한다 | 트리거 재구성은 서버 로직을 그대로 두고 참여를 비동기로 만든다. 더 싸지 않다 |
| `restoreMember` | `restoreTodos: true`는 chunked lifecycle operation으로 Todo를 복원한다. 유일한 호출자는 항상 true다 | KEEP STANDS | 호출자 `SettingView+Rows.swift:19`가 true만 넘긴다. true 경로는 `members.js:119-214`의 청크 복원이다. false 경로는 죽은 코드다 | 트리거 재구성은 같은 서버 캐스케이드를 비동기로 재사용한다. 더 싸지 않다 |
| `upgradeGuide` | 최상위 `guides` 읽기, `lifecycleOperations` 쓰기, Todo 페이로드 계산이 필요하다 | KEEP STANDS (이유 정정) | 최상위 guide 읽기는 Rules +5줄, 버전 증가는 +10줄로 표현된다. 그러나 기존 Todo의 갱신·제거 계획(`lifecycle.js:85-171`)은 클라이언트에 없고, 발행 트리거가 같은 계획을 계속 쓴다 | 계획 복제 약 90줄과 이중 구현 유지비가 callable 래퍼 133줄 삭제보다 크다 |
| `resolveCustomTodoWindow` | 영수증이 Todo 생성 Rules가 받는 유일한 창 증명이다 | MOVE IS POSSIBLE | 실제 Rules는 생성 후 창을 영수증 없이 바꾸게 한다. baseline에서 창 갱신 200. 영수증 검사를 지운 probe에서 생성 200, 역순 창은 403 | Rules -8줄, 클라이언트 +10줄, callable과 요청 약 60줄 삭제 |
| `commitChainShift` | 체인 범위를 쿼리와 정렬로 고르는데 Rules는 쿼리할 수 없다 | KEEP STANDS (이유 정정) | 클라이언트는 이미 같은 Todo 배열을 읽어 계획을 계산한다(`ScheduleShiftService.swift:78-119`). 일정 필드 갱신은 Rules +14줄로 표현된다. 막는 것은 쓰기 집합이 체인 범위와 같다는 증명이다 | 쓰기는 표현되지만 범위 불변식은 Rules로 증명할 수 없다. 수정 클라이언트가 일부 Todo만 옮길 수 있다 |

## 1. `createFamilyInvite`: MOVE IS POSSIBLE

서버는 `functions/src/invites.js:13-68`에서 토큰과 6자리 코드를 만들고, invite 문서, 전역 색인, collection-group 충돌 검사를 한 트랜잭션에 묶는다. Rules는 두 경로를 모두 막는다(`parentodo-ios/firestore.rules:1439-1443`).

설계의 이유 중 "전역 색인 쓰기를 Rules가 검증할 수 없다"는 사실과 다르다. 색인 문서 생성 규칙은 다음을 확인할 수 있다.

- `!exists(/inviteShortCodes/{code})`로 선점 여부를 본다.
- `existsAfter(family/{family_id}/invites/{invite_token})`로 같은 트랜잭션의 invite를 요구한다.
- `getAfter(...).short_code == code`, `created_by == request.auth.uid`, `used == false`로 연결을 고정한다.

collection-group 충돌 검사도 필요 없다. 서버가 만든 모든 invite는 색인을 함께 쓰므로 색인이 유일성의 단일 출처가 된다.

증거는 `docs/research/probes/2026-11-13-keep-list/`의 에뮬레이터 실행이다.

```text
baseline (실제 Rules)
PASS client invite and index create -> 403
PASS second family claims the same short code -> 403
PASS index points at a missing invite -> 403

probe (Rules +37줄)
PASS client invite and index create -> 200
PASS second family claims the same short code -> 403
PASS index points at a missing invite -> 403
RACE totals: winners=5 rounds=5 expected=5
```

경쟁 시험은 서로 다른 두 가족이 같은 새 코드를 동시에 주장하는 커밋을 5회 돌린 결과다. 매회 정확히 한 건만 200이었다. `used == false`와 `created_by` 조건이 다른 가족의 invite를 가리키는 색인 쓰기를 막는다.

비용은 Rules 두 블록 37줄, 클라이언트의 토큰·코드 생성과 403 재시도 약 50줄, 서버 68줄 삭제다. 만료 시각은 클라이언트가 `request.time + 7일`을 계산할 수 없어 Rules가 6~8일 범위로 근사해야 한다. 서버 시각과 기기 시계의 차이가 그 범위에 들어온다. 이 편차는 남는다.

probe 규칙은 `isActiveParent`만 썼다. 서버의 `assertTransactionAuthority`는 actor Member의 `user_id` 연결과 역할도 본다. 실제 규칙에는 기존 `activeParentMemberWriter`를 한 줄 더해야 한다. 이 한 줄은 probe하지 않았지만 같은 파일에서 이미 쓰는 표현이다.

## 2. `lookupFamilyInvite`: KEEP STANDS

설계의 첫 문장은 절반만 맞다. 토큰 조회가 `collectionGroup("invites")`인 것은 사실이다(`invites.js:107`). 그러나 공유 링크는 이미 토큰과 short code를 함께 담는다(`SettingViewModel.swift:198-199`). 여기에 familyId를 넣으면 `get(family/{familyId}/invites/{token})`으로 바뀐다. 컬렉션 그룹 읽기는 피할 수 있다.

남는 차단 요인은 쿼터다. `index-invites.js:79-81`은 토큰 조회와 코드 조회 모두 전에 `consumeInviteLookupQuota`를 부른다. 10분에 20회다(`invites.js:82-98`). 색인 읽기를 클라이언트에 열면 6자리 코드 공간 100만 개를 대입할 수 있다. Rules는 요청 횟수를 셀 수 없다. 코드 길이를 늘리면 쿼터 없이도 안전해지지만, 그것은 데이터 형식과 UI를 바꾸는 일이지 동작 보존 재구성이 아니다.

따라서 callable은 남는다. 이유는 collection-group 읽기가 아니라 short code 대입 방어다.

## 3. `acceptJoinFamily`: KEEP STANDS

현재 Rules에는 가족에 합류하는 클라이언트 쓰기 경로가 없다.

- `validUserBootstrapUpdate`(`firestore.rules:1166`)는 사용자 문서가 비어 있고 `member_id == request.auth.uid`이며, 같은 트랜잭션의 가족이 `user_ids == [uid]`, `created_by == uid`일 때만 `family_id`를 쓴다(`validBootstrapFamilyAfter`, 같은 파일 1088).
- `validUserOrdinaryUpdate`는 `family_id`와 `member_id`를 이전 값으로 고정한다.
- `validFamilySafeUpdate`는 `updated_at`만 바꾼다.

그래서 기존 가족에 초대 없이 들어가는 경로는 지금 없다. 설계의 참조 방향 논증도 맞다. family, user, member 쓰기의 경로에는 invite id가 없고 데이터 형식에도 그 필드가 없다.

재구성 후보는 invite 갱신만 클라이언트가 하고 나머지를 트리거가 처리하는 방식이다. Rules는 invite 갱신에서 `used`, `used_by`, 만료, 가족 상태를 검사할 수 있다. 그러나 트리거는 같은 서버 로직을 그대로 쓰고, 합류는 비동기로 바뀐다. callable보다 싸지 않다.

`acceptJoinFamily`는 남긴다.

## 4. `restoreMember`: KEEP STANDS

호출자는 하나다. `SettingView+Rows.swift:19`가 `restoreTodos: true`를 넘긴다. 저장소 시그니처는 `FamilyDataStoreLifecycleGuideMember.swift:50-60`에 있다. `restoreTodos: false` 분기(`members.js:72-114`)는 죽은 코드다.

true 분기는 `members.js:119-214`에서 `lifecycleOperations`를 만들고 청크마다 Todo를 되돌린 뒤 member를 복원한다. Rules는 이 컬렉션을 `write: if false`로 막는다(`firestore.rules:1419-1423`). 재개 가능성과 청크 경계는 Rules로 표현할 수 없다.

`archived_at`이 null로 바뀌는 것을 보는 트리거로 옮길 수는 있다. 하지만 그 트리거는 같은 서버 캐스케이드를 호출하고, 복원 완료 시점이 비동기로 바뀐다. callable을 유지하는 것보다 싸지 않다.

남긴다. false 분기는 별도 정리로 삭제하는 것이 맞다.

## 5. `upgradeGuide`: KEEP STANDS (이유 정정)

설계의 세 이유를 따로 본다.

1. 최상위 `guides` 읽기는 Rules에 5줄을 더하면 된다. probe에서 `PASS top-level guides read -> 200`이다. 차단 요인이 아니다.
2. `lifecycleOperations`와 `pending_generation`은 청크 적용을 위한 장치다. 한 트랜잭션으로 바꾸면 필요 없다.
3. "Todo 페이로드를 서버가 계산한다"는 절반만 맞다. 구독 생성 경로는 이미 클라이언트가 `ScheduleResolver.resolve`로 같은 창을 계산한다(`TodoRepositoryGuides.swift:192-250`). probe에서 버전 증가와 새 버전 Todo 생성을 한 커밋으로 넣어 둘 다 200을 받았다.

```text
PASS guide subscription version bump -> 200
PASS guide Todo create with subscription version 2 -> 200
```

그러나 업그레이드의 본체는 새 항목 생성만이 아니다. 기존 Todo의 창을 새 스케줄 규칙으로 다시 계산하고, 사라진 항목을 아카이브하는 계획이 `functions/src/lifecycle.js:85-171`에 있다. 클라이언트에는 이 계획이 없다. 복제하면 약 90줄이 늘고, 같은 계획을 쓰는 발행 트리거(`index-notifications.js:148`)와 이중 구현을 유지해야 한다. `upgradeGuide` callable 래퍼는 133줄이고, 공유 apply 348줄은 트리거 때문에 남는다.

따라서 KEEP은 유지된다. 이유는 "Rules가 표현할 수 없다"가 아니라 "클라이언트 계획 복제와 이중 구현이 callable 래퍼보다 비싸다"이다.

## 6. `resolveCustomTodoWindow`: MOVE IS POSSIBLE

설계는 `customTodoReceipts`의 영수증이 Todo 생성 Rules가 받는 유일한 창 증명이라고 한다. 생성 시점에는 맞다. `validCustomTodoCreate`는 영수증의 창과 Todo의 창이 정확히 같을 때만 허용한다(`firestore.rules:658-674`).

그러나 그 증명은 생성 직후 사라진다. `validTodoDetailsUpdate`의 custom Todo 분기는 활성 부모가 `window_start`, `window_end`, `precision`, `shift_intent`, `due_at`을 영수증 없이 바꾸게 한다(`firestore.rules:676-694`). 실제 Rules에서 확인했다.

```text
baseline
PASS custom Todo create with receipt -> 200
PASS custom Todo create without receipt -> 403
PASS custom Todo update window without receipt -> 200
```

즉 영수증은 "생성 시점의 창이 서버 해석 결과"라는 주장만 남기고, 창의 정합성은 이미 클라이언트 쓰기에 맡겨져 있다. 영수증 검사를 지운 probe Rules에서는 영수증 없는 생성이 200이고, 뒤집힌 창은 여전히 403이다.

```text
probe
PASS custom Todo create without receipt -> 200
PASS custom Todo create with inverted window -> 403
```

클라이언트는 같은 해석기를 이미 갖고 있다. `DateSelection.resolve`(`DateSelection.swift:68-110`)가 칩을 같은 창으로 바꾸고, 큐 재개 시 오래된 anchor를 다시 고정하는 로직도 클라이언트에 있다(`TodoRepositoryOperationTransactions.swift`의 `stabilizedCustomTodoPayload`).

비용은 Rules 8줄 삭제, 클라이언트 약 10줄, callable과 요청 경로 약 60줄 삭제다. 생성 규칙은 `validCustomTodoFields`와 `activeSubjectMember`를 그대로 두므로 새 쓰기 표면이 늘지 않는다. 옮긴다.

## 7. `commitChainShift`: KEEP STANDS (이유 정정)

설계의 이유 "체인 범위를 고르려면 쿼리와 정렬이 필요하고 Rules는 쿼리할 수 없다"는 차단 요인이 아니다. 클라이언트는 가족 Todo를 이미 읽고 있고(읽기 허용), 같은 계획을 이미 계산한다. `ScheduleShiftService.shiftWithChain`(`ScheduleShiftService.swift:78-119`)와 낙관 갱신(`FamilyDataStoreScheduleShift.swift:29-40`)이 그 경로다.

일정 필드 쓰기도 표현된다. probe Rules에 14줄 분기를 더하자 클라이언트의 guide Todo 일정 갱신이 200이었다. 실제 Rules에서는 403이다.

```text
PASS guide Todo schedule update -> 200   (probe Rules)
PASS guide Todo schedule update -> 403   (실제 Rules, baseline)
```

진짜 차단 요인은 체인 범위다. 서버는 `selectShiftScope`와 `scopedRevisions`로 쓰기 집합이 범위와 정확히 같고, 각 새 창이 이전 창에 같은 offset을 적용한 결과인지 확인한다(`chain-shift.js`, `lifecycle-shift.js:180-230`). Rules는 여러 문서를 가로질러 이 두 조건을 증명할 수 없다. 수정 클라이언트가 guide Todo 하나만 옮기면 체인이 깨진다. 이 무결성이 owner가 말하는 시프트 가치의 본체다.

따라서 KEEP은 유지된다. 이유는 쿼리가 아니라 범위 불변식이다.

## 재현

probe 디렉터리는 `docs/research/probes/2026-11-13-keep-list/`다. 생성된 `*.firestore.rules`는 gitignore 대상이고 `generate-probe-rules.js`가 실제 Rules에서 만든다.

```bash
node docs/research/probes/2026-11-13-keep-list/generate-probe-rules.js
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-keep-list/firebase.baseline.json \
  --only auth,firestore \
  "node docs/research/probes/2026-11-13-keep-list/rules-probe.js baseline"
```

probe 모드는 에뮬레이터를 따로 띄우고 실행한다. 포트는 프로젝트 offset 50을 썼다. Firestore 8130, Auth 9150이다.

```bash
firebase emulators:start --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-keep-list/firebase.probe.json \
  --only auth,firestore
FIRESTORE_EMULATOR_HOST=127.0.0.1:8130 \
FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9150 \
  node docs/research/probes/2026-11-13-keep-list/rules-probe.js probe
```

## 확인하지 않은 것

- `/how` 스킬의 병렬 조사는 건너뛰었다. 이 task는 서브에이전트를 금지한다.
- iOS 빌드와 앱 실행은 하지 않았다. 증거는 Rules 에뮬레이터 실행뿐이다.
- `createFamilyInvite` probe는 `isActiveParent`를 썼다. `activeParentMemberWriter`를 더한 규칙은 probe하지 않았다.
- 만료 시각의 6~8일 근사는 기기 시계 오차를 허용한다. 서버 시각과 정확히 같게 만드는 방법은 확인하지 않았다.
- `upgradeGuide`의 클라이언트 계획 복제는 작성하지 않았다. 쓰기 경로만 probe했다.
- 프로덕션 Rules, Functions, 앱은 배포하거나 수정하지 않았다.

## 결론

일곱 중 두 개를 옮긴다. `createFamilyInvite`와 `resolveCustomTodoWindow`다. 나머지 다섯은 남긴다. `lookupFamilyInvite`는 쿼터, `acceptJoinFamily`는 초대 소비 증명, `restoreMember`는 청크 복원, `upgradeGuide`는 클라이언트에 없는 갱신·제거 계획, `commitChainShift`는 체인 범위 불변식 때문이다. `upgradeGuide`와 `commitChainShift`의 KEEP 이유는 설계 문서와 다르게 적어야 한다.

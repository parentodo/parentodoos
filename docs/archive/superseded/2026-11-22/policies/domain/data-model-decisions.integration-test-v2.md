> 보관됨 (2026-11-22): 일정 규칙 카탈로그와 [[adr/0002-civil-guide-anchor-on-subscription]]으로 대체(재계산 감시 필드는 `birth_civil_date`만). Firestore 계약은 [[policies/domain/firestore-data-model-contract]]. 현재 기준: [[policies/domain/schedule-shift-rules]]

# 데이터 모델 구현 참조: Integration Test v2

> 코드 정적 확인: 2026-11-02, `53bec87`. 이 문서는 기존 v2 결정과 완료 목록을 현재 계약으로 승격하지 않는다. 2026-06-01의 Integration Test 우선 설계 원문은 [보관 문서](../../../2026-11-02/policies/domain/data-model-decisions.integration-test-v2.md)에 있다.

## 확인한 구현

- Guide 생성 transaction은 subscription이 이미 있으면 문서를 새로 만들지 않는다. 해지된 subscription이면 `subscription_id`를 유지한 채 `unsubscribed_at`만 null로 되돌리고, 요청된 Todo 중 없는 문서만 생성한다(H7b 재구독). 근거: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuidesOperation+Feature.swift`, `applyGuideSubscription`, `writeMissingGuideTodos`, `firestore.rules`의 `validGuideSubscriptionResubscribe`.
- 네트워크 복구 신호 이후 `FirestoreSyncRecoveryPolicy`는 2초 지연 후 `enableNetwork()`를 시도하고 오류를 무시한다. 전송 시작이나 성공에 5초 상한을 보장하지 않는다. 근거: `parentodo-ios/Parentodo/Sources/App/FirestoreSyncRecoveryPolicy.swift`.
- Member의 기준일 정보는 `FamilyMemberInfo.anchors`에 있다. 서버의 변경 감시 필드는 `birth_date`, `is_born`, `anchors`다. 근거: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift`, `functions/src/lifecycle.js`.
- 연쇄 이동에서 기존 `ShiftIntent`가 없거나 `unchanged`이면 상대 이동을 기록하고, `relativeOffset`은 누적하며, `pinned`는 이동된 날짜를 가진 `pinned`로 유지한다. 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`, `shiftChainIntent`.

## 확인 범위

위 항목은 지정한 코드 경로의 정적 확인이다. 재구독 복구는 emulator integration test(`TodoRepositoryGuideCreationIntegrationTests`)로 확인했다. 전체 lifecycle, Guide 업그레이드, 동기화 성공, 인증과 Rules는 검증하지 않았다. 과거 완료 체크리스트는 현재 기능 보장이 아니다. 현재 데이터 경계의 나머지 설명은 [[policies/domain/firestore-data-model-contract]]를 참조하되 별도 검증이 필요하다.

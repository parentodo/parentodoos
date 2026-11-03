# FamilyDataStore

**Kind:** Service
**Source:** parentodo-ios/Parentodo/Sources/Models/FamilyDataStore.swift, FamilyDataStore+Listeners.swift

2026-11-02 `53bec87`의 앱 `Sources`에서 `migrateTaskTypesIfNeeded`를 찾지 못했다. 실제 백필의 유무와 범위 및 나머지 리스너 설명은 전수 검증하지 않았다. [이전 원문](../archive/superseded/2026-11-02/architecture/FamilyDataStore.md)은 역사 기록이다.

## Responsibility

가족 전체 데이터의 단일 진실 공급원이다. Firestore 실시간 리스너로 `todos`와 mutation `operations`를 수신하고, 멤버·Guide 정보를 보관하며, `TimeCategory`별 그룹핑과 완료 통계를 계산한다. 가족/사용자 컨텍스트가 바뀌는 비동기 로드에서는 generation 검사를 사용해 이전 세션의 listener 결과가 현재 상태를 덮어쓰지 못하게 한다. `@Environment`로 앱 전역에 공유된다.

## Key relationships

- [[architecture/FamilyRepository]]
- [[architecture/TodoRepository]]
- [[architecture/HomeViewModel]]

## Notes

- `todos` didSet에서 `recompute()`가 호출되어 `groupedTodos`·`completedCount`·`totalCount`가 동기적으로 갱신된다. SwiftUI observer는 하나의 일관된 상태만 본다.
- `todosListenerHandle`과 `mutationOperationsListenerHandle`은 `ListenerHandle?` 타입으로, `@ObservationIgnored nonisolated(unsafe)`로 선언된다. `deinit`에서 두 핸들의 `.cancel()`을 호출해 gRPC 채널과 예약된 operation delivery를 해제한다. 미해제 시 테스트 300초 timeout이 발생한다.
- `beginFamilyContextLoad`는 세션을 reset하고 generation을 증가시킨다. 각 Todo/operation listener callback은 Family ID·사용자 ID·generation이 현재 컨텍스트와 일치할 때만 반영된다.
- `applyOptimistic`은 변경된 todos를 단일 `todos = next` 할당으로 적용한다. N번의 didSet 대신 한 번만 fired된다.
- `subjectMembers`는 active parent/child/extended Member를 모두 포함한다. `createCustomTodos`는 SubjectKind와 Member 조합을 검증하고, `createExtendedMember`는 확장 Member를 만든 뒤 메모리 `members`에 즉시 반영한다.

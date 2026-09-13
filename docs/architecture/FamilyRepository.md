# FamilyRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift

## Responsibility

가족 생성(`createFamily`), 가족 참여 요청(`joinFamily`), 초대 코드 생성/조회를 담당한다. 가족 생성과 초대 생성은 클라이언트 Firestore write로 처리하지만, 프로덕션 가족 참여는 Cloud Function `acceptJoinFamily` callable을 호출해 서버 트랜잭션으로 처리한다. 로컬 에뮬레이터/테스트에서는 동일 계약을 검증하기 위해 `joinFamilyDirectlyForTesting` 경로가 직접 Firestore write를 수행한다.

## Key relationships

- [[policies/domain/family-invite-flow]]
- [[architecture/FamilyMember]]
- [[architecture/AppState]]

## Notes

- `createFamily`는 Family, 최초 Parent Member, 선택한 Child Member, `users/{uid}` 링크를 하나의 Firestore batch로 기록한다. 최초 Parent 문서 ID는 인증 UID와 동일한 `members/{uid}`이며, Rules는 Family·Parent·User의 상호 참조 after-state가 모두 일치할 때만 신규 Family 생성을 허용한다.
- `joinFamily`는 일반 앱 실행 시 `FamilyDeletionLifecycleRepository.callAcceptJoinFamily`를 통해 `functions/index.js`의 `acceptJoinFamily` callable을 호출한다. callable은 인증 uid와 요청 `userId` 일치를 검증한 뒤 `functions/src/firestore-adapter.js`의 `acceptJoinFamily` 트랜잭션에서 Family/User/Member/invite를 원자적으로 갱신한다.
- 테스트 경로 `joinFamilyDirectlyForTesting`은 초대 유효성 검사(`validateJoinPreconditions`)를 batch write 전에 수행한다. invite와 user 문서를 동시에 읽어 만료·사용 여부·이미 가족 소속 여부를 검증한다.
- `lookupInvite`는 `token` 필드로 먼저 조회하고 실패하면 `short_code` 6자리로 fallback한다. token 필드 추가 이전 생성된 초대 코드 하위 호환을 위한 처리다.
- 초대 코드는 6자리 숫자로 최대 5회 충돌 재시도 후 fallback한다.
- `FamilyRepositoryProtocol`은 Foundation 전용 타입만 노출한다. Firebase 타입이 프로토콜 시그니처에 노출되지 않는다.

# FamilyRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift, FamilyInviteRepository.swift, FamilyMembershipRepository.swift

## Responsibility

가족 생성(`createFamily`), 가족 참여 요청(`joinFamily`), 초대 생성/조회, Member 보관/복원을 담당한다. 가족 생성은 클라이언트 Firestore batch로 처리하지만, 초대 생성·조회, 가족 참여, Member 보관/복원은 Cloud Function callable을 통해 서버 경계에서 처리한다.

## Key relationships

- [[policies/domain/family-invite-flow]]
- [[architecture/FamilyMember]]
- [[architecture/AppState]]

## Notes

- `createFamily`는 Family, 최초 Parent Member, 선택한 Child Member, `users/{uid}` 링크를 하나의 Firestore batch로 기록한다. 최초 Parent 문서 ID는 인증 UID와 동일한 `members/{uid}`이며, Rules는 Family·Parent·User의 상호 참조 after-state가 모두 일치할 때만 신규 Family 생성을 허용한다.
- `createInvite`는 `createFamilyInvite` callable을 호출한다. 서버 트랜잭션이 `family/{familyId}/invites/{token}`과 top-level `inviteShortCodes/{shortCode}` 예약 문서를 함께 생성하고, 7일 만료를 설정한다. 토큰/6자리 코드는 충돌 시 최대 32회 재시도하며 fallback 코드를 만들지 않는다.
- `lookupInvite`와 `lookupInviteByShortCode`는 모두 `lookupFamilyInvite` callable을 호출한다. 클라이언트가 invite 문서를 직접 읽지 않으며, 토큰 조회는 `invites` collection-group의 `token` 필드를 사용하고 6자리 조회는 `inviteShortCodes/{shortCode}` 예약 문서로 실제 Invite를 찾는다.
- `lookupFamilyInvite`는 인증을 요구하고, 프로덕션에서는 App Check도 요구한다. UID별 조회 한도는 10분 창당 20회이며, callable은 사용된 Invite를 미존재로, 만료된 Invite를 만료 전제조건 오류로 반환한다. iOS repository helper는 두 조회 실패를 `nil`로 투영한다.
- `joinFamily`는 `acceptJoinFamily` callable을 호출한다. callable은 인증 uid와 요청 `userId` 일치를 검증한 뒤 Family/User/Member/Invite를 서버 트랜잭션에서 원자적으로 갱신한다. 로컬 에뮬레이터 테스트도 callable HTTP 경계를 사용한다.
- `archiveMember`와 `restoreMember`는 각각 callable을 호출한다. Member의 archive/delete 계열 필드는 일반 클라이언트가 직접 갱신할 수 없으며, `archiveMember`는 Parent Member를 보관하지 않고 이미 보관된 요청을 멱등적으로 재생한다.
- `FamilyRepositoryProtocol`은 Foundation 전용 타입만 노출한다. Firebase 타입이 프로토콜 시그니처에 노출되지 않는다.

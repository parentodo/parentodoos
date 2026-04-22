# FamilyRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift

## Responsibility

가족 생성(`createFamily`), 가족 참여(`joinFamily`), 초대 코드 생성/조회를 담당한다. 모든 쓰기는 `WriteBatch`로 원자적으로 실행된다.

## Key relationships

- [[family-invite-flow]]
- [[architecture/FamilyMember]]
- [[architecture/AppState]]

## Notes

- `joinFamily`는 초대 유효성 검사(`validateJoinPreconditions`)를 batch write 전에 수행한다. invite와 user 문서를 동시에 읽어 만료·사용 여부·이미 가족 소속 여부를 검증한다.
- `lookupInvite`는 `token` 필드로 먼저 조회하고 실패하면 `short_code` 6자리로 fallback한다. token 필드 추가 이전 생성된 초대 코드 하위 호환을 위한 처리다.
- 초대 코드는 6자리 숫자로 최대 5회 충돌 재시도 후 fallback한다.
- `FamilyRepositoryProtocol`은 Foundation 전용 타입만 노출한다. Firebase 타입이 프로토콜 시그니처에 노출되지 않는다.

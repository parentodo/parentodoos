# FamilyMember

**Kind:** Model
**Source:** parentodo-ios/Parentodo/Sources/Models/FamilyDataStore.swift

## Responsibility

Firebase import 없이 가족 구성원 정보를 표현하는 Foundation 전용 값 타입(`FamilyMemberInfo`)이다. `role`("parent"/"child"), 성별, 생년월일, `isBorn` 등을 담는다. Firestore 문서는 `FamilyRepository`가 읽고 이 타입으로 변환해 `FamilyDataStore`에 주입한다.

## Key relationships

- [[policies/domain/family-invite-flow]]
- [[architecture/FamilyRepository]]
- [[architecture/FamilyDataStore]]

## Notes

- `avatarStyle` computed property가 role + gender에 따라 `.mama`, `.papa`, `.toddlerBoy`, `.toddlerGirl`, `.baby` 중 하나를 반환한다.
- Models 레이어 규칙에 따라 Firebase import가 금지된다. Firestore 매핑은 `TodoRepository.fetchMembers`에서 수행한다.
- `FamilyDataStore.membersById`는 O(1) 조회를 위해 `[String: FamilyMemberInfo]` 딕셔너리를 제공한다.

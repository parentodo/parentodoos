# FamilyMember

**Kind:** Model
**Source:** parentodo-ios/Parentodo/Sources/Models/FamilyDataStore.swift

2026-11-02 `53bec87`에서 Member 역할과 필드만 정적으로 확인했다. Firestore 변환 책임과 나머지 설명은 추가 확인이 필요하다. [이전 원문](../archive/superseded/2026-11-02/architecture/FamilyMember.md)은 역사 기록이다.

## Responsibility

Firebase import 없이 가족 구성원 정보를 표현하는 Foundation 전용 값 타입(`FamilyMemberInfo`)이다. raw `role`, 성별, 생년월일, `isBorn`, `anchors` 등을 담는다. `MemberRole`은 `parent`, `child`, `extended`를 정의한다. 근거: `parentodo-ios/Parentodo/Sources/Models/FamilyDataStore.swift`, `DataModelPolicy.swift`.

## Key relationships

- [[policies/domain/family-invite-flow]]
- [[architecture/FamilyRepository]]
- [[architecture/FamilyDataStore]]

## Notes

- `avatarStyle` computed property가 role + gender에 따라 `.mama`, `.papa`, `.toddlerBoy`, `.toddlerGirl`, `.baby` 중 하나를 반환한다.
- Models 레이어 규칙에 따라 Firebase import가 금지된다. Firestore 매핑은 `TodoRepository.fetchMembers`에서 수행한다.
- `FamilyDataStore.membersById`는 O(1) 조회를 위해 `[String: FamilyMemberInfo]` 딕셔너리를 제공한다.

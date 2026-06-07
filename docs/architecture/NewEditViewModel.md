# NewEditViewModel

**Kind:** ViewModel
**Source:** parentodo-ios/Parentodo/Sources/ViewModels/NewEditViewModel.swift

## Responsibility

새 커스텀 할일 생성 화면의 상태를 관리한다. 제목, 선택된 Guide, Fuzzy Date 칩, Subject 선택(`family`/`undetermined`/`member`)과 Member 선택 상태를 추적하고, `FamilyDataStore.createCustomTodos`를 호출해 Firestore에 저장한다. 확장 Member 라벨 입력은 `FamilyDataStore.createExtendedMember`로 먼저 생성·선택해야 저장할 수 있다.

## Key relationships

- [[architecture/FamilyDataStore]]
- [[architecture/Todo]]
- [[architecture/Guide]]

## Notes

- `@Environment` 주입을 사용하지 않는다. `init(store: FamilyDataStore)`으로 직접 주입받는다.
- `resolvedWindow`는 `DateSelection.resolve`를 통해 칩 선택을 `ResolvedWindow`(windowStart/windowEnd/precision/dueAt)로 변환한다.
- `subjectPickerOptions`는 Family/Undetermined 옵션과 `store.subjectMembers`(active parent/child/extended Member)를 합쳐 Subject 선택지를 만든다.
- `guideDisplayItems`는 `store.activeGuides`와 `store.availableGuides`를 조인해 뷰에 표시할 Guide 목록을 만든다.
- `monthChips`는 선택된 Guide의 마지막 `windowEnd`를 기준으로 동적으로 생성된다.

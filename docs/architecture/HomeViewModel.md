# HomeViewModel

**Kind:** ViewModel
**Source:** parentodo-ios/Parentodo/Sources/ViewModels/HomeViewModel.swift

## Responsibility

`HomeView` 전용 UI 상태(비reschedule TimeCategory 목록 등)만 담는 얇은 래퍼다. 데이터 접근은 모두 `@Environment`로 주입된 `FamilyDataStore`에 위임한다.

## Key relationships

- [[policies/architecture/software-architecture]]
- [[architecture/FamilyDataStore]]
- [[architecture/TodoRepository]]

## Notes

- 파일 자체가 15줄로 매우 작다. 실질적인 상태와 데이터는 `FamilyDataStore`가 담당한다.
- `nonRescheduleCategories`는 `TimeCategory.allCases`에서 `.reschedule`을 제외한 정적 목록으로, HomeView의 탭 렌더링에 사용된다.
- ViewModels 레이어 규칙에 따라 SwiftUI/UIKit/Firebase import가 금지된다.

# Parentodo i18n 구현 ADR

날짜: 2026-06-04
상태: 구현 승인
원천 계획: `.omx/plans/handoff-i18n-implementation-plan.md`

## 결정

Parentodo의 i18n은 저장소와 Xcode를 기준으로 운영한다.

- 원천/개발 언어: `en`.
- 최초 출시 로케일: `en`, `ko`, `ja`.
- 앱 크롬 문자열: `parentodo-ios/Parentodo/Resources/Localizable.xcstrings`를 단일 런타임 소스로 둔다.
- 디자인 핸드오프: Figma는 동일한 의미 기반 localization key를 표시·검토·미리보기 용도로 사용한다. Figma는 런타임 문자열의 원천이 아니다.
- TMS: EN/KO/JA 기반이 안정화된 뒤 Lokalise/Phrase/Crowdin 같은 도구 도입을 재검토한다.
- Guide 콘텐츠: 앱 크롬 키가 아니라 Guide JSON의 다국어 표시 메타데이터로 로컬라이즈한다.

## 현재 문자열 인벤토리

이번 구현에서 확인한 주요 사용자 노출 문자열 표면은 다음과 같다.

| 표면 | 대표 파일 | 마이그레이션 규칙 |
| --- | --- | --- |
| 앱 크롬·내비게이션 | `Views/Main/MainTabView.swift`, `Views/Splash/StartView.swift`, `Views/Auth/*`, `Views/Setting/SettingView.swift` | 의미 기반 키를 String Catalog에 둔다. |
| 핵심 Todo UI | `Views/Main/HomeView.swift`, `HomeCompletionUndoToast.swift`, `ScheduleEditSheet.swift`, `TodoExpansionPanelView.swift` | 라벨, 빈 상태, 토스트, 액션, 접근성 문구를 카탈로그화한다. |
| Guide 탐색·선택 | `Views/Contents/ContentsView.swift`, `Views/Onboarding/TodoSetSelectionView.swift` | 앱 크롬은 String Catalog, Guide 제목/설명/항목은 Guide 표시 필드를 사용한다. |
| 동적 Model/ViewModel 문자열 | `Models/WindowDisplayFormatter.swift`, `ViewModels/ScheduleEditViewModel.swift`, `Models/TodoStatus.swift`, 알림 설명자 | 로케일 인식 helper와 날짜·숫자 포매터를 사용한다. |
| 알림·액션 | `App/NotificationDelegate.swift`, `Models/NotificationDescriptor.swift` | 액션/카테고리 표시 문구만 String Catalog로 옮기고 식별자는 로컬라이즈하지 않는다. |
| 번들 Guide JSON | `Resources/guides/*.json` | 선택 필드 `localized_title`, `localized_subtitle`, `items[].localized_title`를 표시 전용으로 추가한다. 안정 ID·규칙·버전은 로케일 독립으로 유지한다. |

2026-06-04 기준 가장 큰 SwiftUI 사용자 문자열 묶음은 `SettingView`, `HomeView`, `ContentsView`, `ScheduleEditSheet`, `ActivityFeedView`, 인증/온보딩 화면이었다. 첫 구현 범위는 고빈도 핵심 경로를 로컬라이즈하고, 나머지 화면을 안전하게 이전할 수 있는 helper와 테스트 기반을 만든다.

## Guide 콘텐츠 규칙

Guide의 localized 표시 필드는 **표시 전용 메타데이터**다. 번역만 바뀐 경우 Guide 버전 상승, Todo 마이그레이션, 중요 업그레이드 활동을 기본적으로 만들지 않는다.

Guide 표시 텍스트 fallback 순서(`LocalizedTextResolver.localeCandidates(for:)` 기준):

1. 언어-스크립트-지역 식별자, 예: `zh-Hant-TW`.
2. 언어-지역 식별자, 예: `ja-JP`, `ko-KR`.
3. 언어-스크립트 식별자, 예: `zh-Hant`.
4. 언어 식별자, 예: `ja`, `ko`.
5. 영어 원천값, `en`.
6. 레거시 단일 문자열 필드(`title`, `subtitle`, `items[].title`).

## Todo 제목 규칙

`todo.title`은 감사·오프라인·히스토리용 영속 스냅샷이다. UI가 localized Guide-derived 제목을 보여줄 수 있는 경우는 Todo에 신뢰 가능한 Guide 출처(`guideId` + `sourceGuideItemId`)가 있고, 저장 제목이 원천 Guide 항목 제목과 여전히 일치하는 경우뿐이다. 저장 제목이 이미 번역문처럼 보이거나 사용자 정의 여부가 애매하면 항상 저장된 스냅샷을 그대로 보여준다.

## 키 네이밍

의미 기반 키는 Figma와 코드 소유권에 맞춘 점(`.`) 네임스페이스를 사용한다.

- `app.*`: 전역 앱/공통 액션.
- `tab.*`: 탭 바 라벨.
- `home.*`: 홈/Todo 화면.
- `auth.*`, `onboarding.*`, `settings.*`, `activity.*`, `content.*`, `schedule.*`, `notification.*`: 기능별 문구.
- `time.category.*`: 시간 버킷/상태 기간.

## 검증 기대값

- 로케일 fallback helper 단위 테스트.
- Guide localized 표시 fallback 테스트와 번들 Guide의 `en`/`ko`/`ja` 표시 맵 검증.
- Todo localized 제목 안전성 테스트.
- Guide 번역 전용 변경이 업그레이드 식별자·마이그레이션·활동을 바꾸지 않는 회귀 테스트.
- String Catalog의 `en`/`ko`/`ja` 항목 및 placeholder 일관성 검증.
- 마이그레이션 후 iOS 시뮬레이터 빌드.

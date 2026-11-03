# 온보딩 UI 개선 계획

상태는 미완료 계획이다. [2026-09-13 진단과 계획 원문](../../archive/superseded/2026-11-02/plans/design/onboarding-ui-improvement-plan.md)은 당시의 관찰과 제안을 보존한다. 원문의 진단을 현재 구현이나 QA 결과로 간주하지 않는다.

## 소스에서 확인한 부분

- `parentodo-ios/Parentodo/Sources/Views/Onboarding/ChildCountView.swift`는 1명, 2명, 쌍둥이, 3명 이상을 제공한다. 3명 이상을 선택하면 3~9명 stepper가 나타난다. 선택 전 다음 버튼은 비활성화된다.
- 같은 화면은 `AppStrings.localized`와 의미 기반 키를 사용한다. `ChildProfileView.swift`에도 현지화 키가 있다. 온보딩의 모든 문구와 번역이 완성됐다는 증거는 아니다.
- 선택된 자녀 수 카드에는 선택 상태 접근성 값과 trait가 제공된다. 이것만으로 VoiceOver 사용성이나 다른 화면의 접근성 검증을 대신할 수 없다.

## 남은 작업

1. 원문의 화면별 진단을 현재 구현과 다시 대조하고 남은 문제를 기록한다.
2. `en`, `ko`, `ja`의 문구와 실제 화면을 확인하고 누락된 번역 및 잘림을 수정한다.
3. VoiceOver, Dynamic Type, 색상 대비, Reduce Motion과 다양한 화면 크기를 수동 검증한다.
4. 초대, 자녀 프로필, Guide 선택과 오류 복구의 전체 흐름을 확인한다.
5. 원문의 수용 기준에 대해 실행 환경, 결과와 증거를 기록한 뒤 완료 여부를 판단한다.

구현된 선택지나 문자열 키의 존재만으로 전체 개선 또는 QA를 완료했다고 표시하지 않는다. 원문의 Guide 선택, 사진, 초대 및 CTA 결정은 현재 코드와 제품 담당자의 확인이 필요하다.

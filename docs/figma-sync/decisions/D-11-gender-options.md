## D-11 성별 선택지

- 대상: 1:4076 자녀 프로필의 3분할 세그먼트(男の子 / 不明 / 女の子).
- 모호한 점: 앱의 `Child.Gender` 에는 남/여 두 값만 있다. 不明 을 추가하면 저장 모델과 Firestore 필드가 바뀐다.
- 결정: 세그먼트 UI 는 Figma 형태로 만들되 항목은 기존 두 값만 둔다.
- 근거: 선택지 추가는 데이터 모델 변경이고, 이번 작업 범위는 화면 동기화다.
- 상태 (2026-11-15): 코드와 불일치. `Child.Gender` 는 이미 세 값(男の子 / 指定なし / 女の子, `parentodo-ios/Parentodo/Sources/Models/HardcodedData.swift:13-16`)이고, `ChildProfileView+Sections.swift:72` 가 `allCases` 를 그린다. 이 결정을 따르면 저장된 값이 사라지므로 [[design-system-spec]] 6.9 는 세 칸을 명세한다. 위 결정 본문은 기록으로 남긴다.

## D-14 가이드 상세 히어로 이미지

- 대상: 1:4182 등 상세 프레임 상단의 375x255 히어로.
- 모호한 점: Guide 데이터에 이미지 필드가 없다. 앱에 있는 12개 `todoset_*` 자산과 가이드를 잇는 규칙이 Figma 에 없다.
- 결정: 이번 범위에서는 히어로를 넣지 않는다. 제목/본문/버튼만 Figma 값을 따른다.
- 근거: 가이드 id → 자산 매핑은 콘텐츠 결정이고, 잘못 매핑하면 엉뚱한 사진이 노출된다.
- 상태 (2026-11-15): 코드와 불일치. Guide 상세에는 이미 255pt 히어로 `GuideHeroImage`(`parentodo-ios/Parentodo/Sources/Views/Shared/GuideTodoTitlePreview.swift:122`)가 있고, guideId 키워드로 `todoset_*` 자산을 고른다. 지금 있는 히어로는 남기고 restyle 한다([[design-system-spec]] 6.11.1). 위 결정 본문은 기록으로 남긴다.
- v1 보류 (2026-12-03): v1에서는 Guide 화면을 만들지 않는다. 이 결정은 삭제하지 않고 Guide 재부착 때 다시 연다.

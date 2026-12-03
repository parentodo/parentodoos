## D-37 Guide 기능 v1 보류

- 대상: v1 Figma 화면 범위와 Guide 관련 기존 결정 D-14, D-15, D-19, D-22.
- 결정 (2026-12-02): v1 Figma는 기본 모드(stock mod) 화면만 다루고 Guide 화면은 만들지 않는다. 기존 Guide 화면은 v1에서 삭제하고 Figma에도 남기지 않는다.
- 포함: 기본 모드의 Home(빈 상태 안내 문구 포함), Contents 목록, New/Edit, Settings(Guide 섹션 제외), 온보딩(아이 프로필에서 종료), 알림과 필터의 비-Guide 부분.
- 제외: 온보딩 Guide 선택, Contents의 Guide 상세·아이 선택·배정, Settings Guide 섹션, Guides 탭, Guide 업그레이드·종료 알림.
- 기존 결정: D-14, D-15, D-19, D-22는 `v1 보류`로 표시하고 삭제하지 않는다. 재부착할 때 다시 연다.
- 유지: Guide 엔진, 번들 JSON, 서버 콜러블, Firestore 스키마와 Rules는 v1에도 남는다. 화면과 진입점만 없앤다.
- 재부착: 새 Guide 화면은 `GuideService` 위에서 별도 디자인 사이클로 만든다. `FamilyDataStore.guideAvailability`를 `.offered`로 바꾸고 anchor pass를 다시 켠다.
- 위치: 이 결정은 Figma 파일 밖의 레포 기록이다. Figma 파일 자체는 이 저장소에 없다.

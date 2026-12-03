## D-37 Guide 기능 v1 보류

- 대상: v1 Figma 화면 범위와 Guide 관련 기존 결정 D-14, D-15, D-19.
- 모호한 점: Figma 계획에는 Guide 화면이 있지만 v1은 Custom Todo만으로 출시하고 Guide 화면을 뺀다. 기존 Guide 결정을 유지할지 삭제할지 정해지지 않았다.
- 결정 (2026-12-02): v1 Figma는 기본 모드(stock mod) 화면만 다루고 Guide 화면은 만들지 않는다. 기존 Guide 화면은 v1에서 삭제하고 Figma에도 남기지 않는다.
- 근거: v1에서 Guide를 다시 붙일 때 화면을 새로 만들 수 있도록 엔진, 데이터, 서버, Rules는 남기고 화면만 뺀다.
- 포함: 기본 모드의 Home(빈 상태 안내 문구 포함), New/Edit, Settings(Guide 섹션 제외), 온보딩(아이 프로필에서 종료), 알림과 필터의 비-Guide 부분.
- 제외: 온보딩 Guide 선택, Guides 탭(Contents 목록), Contents의 Guide 상세·아이 선택·배정, Settings Guide 섹션, Guide 업그레이드·종료 알림.
- 기존 결정: D-14, D-15, D-19는 `v1 보류`로 표시하고 삭제하지 않는다. D-22(Activity 제거)는 구현된 결정으로 유지하고, 재부착 때 Activity 노출을 다시 검토한다.
- 유지: Guide 엔진, 번들 JSON, 서버 콜러블, Firestore 스키마와 Rules는 v1에도 남는다. 화면과 진입점만 없앤다.
- 재부착: 새 Guide 화면은 `GuideService` 위에서 별도 디자인 사이클로 만든다. `Session`이 `FamilyDataStore`에 넘기는 `guideAvailability` 값을 `.offered`로 바꾸고 anchor pass(`GATE_ANCHOR_REPLAY_PASS=on`)를 다시 켠다.
- 위치: 이 결정은 Figma 파일 밖의 레포 기록이다. Figma 파일 자체는 이 저장소에 없다.

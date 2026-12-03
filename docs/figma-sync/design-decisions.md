# Figma 동기화 자체 결정 기록 (best guess)

Figma 가 정의하지 않았거나, 정의했지만 그대로 적용할 수 없는 지점의 결정을 기록한다.
형식: **결정 ID / 대상 프레임 / 모호한 점 / 결정 / 근거**.

측정 기준: Figma 파일 `kl944gKRmxe30KATkLOQKy`, Screens 캔버스 `1:3873`, 2026-11-05 조회.

결정 본문은 `decisions/` 아래에 파일 하나당 하나씩 있다. 이 문서는 인덱스다. 새 결정은 다음 빈 번호로 새 파일을 만들고 아래 표에 한 줄을 더한다. 번호는 재사용하지 않는다(D-27).

| ID | 제목 | 상태 | 요약 | 파일 |
|----|------|------|------|------|
| D-01 | 주요 버튼의 전경색 | 채택 | 캡슐 버튼 배경 `#FFAAAA` 유지, 라벨은 `#242424` | [D-01-primary-button-foreground.md](decisions/D-01-primary-button-foreground.md) |
| D-02 | 다크 모드 | 대체됨 (D-21) | 다크 모드에서 기존 다크·고대비 토큰 유지 | [D-02-dark-mode.md](decisions/D-02-dark-mode.md) |
| D-03 | Zen Maru Gothic 900 | 채택 | weight 900 은 Bold(700)로 매핑, 폰트 추가 없음 | [D-03-zen-maru-gothic-900.md](decisions/D-03-zen-maru-gothic-900.md) |
| D-04 | 기준 스크린샷의 출처 | 채택 | 기준은 Figma REST API 현재 노드, 스크린샷은 커밋하지 않음 | [D-04-reference-screenshot-source.md](decisions/D-04-reference-screenshot-source.md) |
| D-05 | 램프에 없는 화면 색 | 채택 | 화면에 쓰인 색을 의미 토큰 기준으로, 램프는 문서로 | [D-05-off-ramp-screen-colors.md](decisions/D-05-off-ramp-screen-colors.md) |
| D-06 | 폰트 적용 경로 | 채택 | `Font.zenMaru` 계열을 단일 폰트 경로로, `DSFont` 정정 | [D-06-font-path.md](decisions/D-06-font-path.md) |
| D-07 | 파괴적 텍스트 색 | 채택 | 파괴적 텍스트는 red 600 `#C5031A`, 채움은 Figma 값 | [D-07-destructive-text-color.md](decisions/D-07-destructive-text-color.md) |
| D-08 | 보조 텍스트 색 | 채택 | 보조 텍스트를 grey 900 `#666666` 으로 올림 | [D-08-secondary-text-color.md](decisions/D-08-secondary-text-color.md) |
| D-09 | 부모 이름 입력 필드 | 채택 | 부모 이름 필드를 Figma 스트로크 행으로 유지 | [D-09-parent-name-field.md](decisions/D-09-parent-name-field.md) |
| D-10 | 선택 상태 표시 | 채택 | 선택 카드에 2pt 선택 링 표시 | [D-10-selection-state.md](decisions/D-10-selection-state.md) |
| D-11 | 성별 선택지 | 코드와 불일치 (2026-11-15) | 세그먼트 UI 는 Figma 형태, 항목은 기존 두 값 | [D-11-gender-options.md](decisions/D-11-gender-options.md) |
| D-12 | 출생/출산예정 컨트롤 | 채택 | 출생·출산예정 컨트롤 유지, 세그먼트 스타일 재사용 | [D-12-birth-due-date-control.md](decisions/D-12-birth-due-date-control.md) |
| D-13 | 부모 프로필 변형 | 채택 | 부모 프로필 화면은 이번 범위에서 만들지 않음 | [D-13-parent-profile-variants.md](decisions/D-13-parent-profile-variants.md) |
| D-14 | 가이드 상세 히어로 이미지 | v1 보류 (2026-12-03) | 가이드 히어로 이미지는 이번 범위에서 제외 | [D-14-guide-hero-image.md](decisions/D-14-guide-hero-image.md) |
| D-15 | 콘텐츠 화면의 가이드 개수 | v1 보류 (2026-12-03) | 카드 디자인은 Figma, 개수는 데이터에 맡김 | [D-15-content-guide-count.md](decisions/D-15-content-guide-count.md) |
| D-16 | 출시 시점 | 채택 | 개편 완료와 게이트 통과 전까지 TestFlight 업로드 안 함 | [D-16-release-timing.md](decisions/D-16-release-timing.md) |
| D-17 | 온보딩 단계 표시 제거 | 채택 | 단계 표시 제거, 뒤로 가기는 원형 버튼으로 대체 | [D-17-onboarding-step-indicator.md](decisions/D-17-onboarding-step-indicator.md) |
| D-18 | 탭바 다크 모드 | 대체됨 (D-21) | 탭바 색을 trait 클로저로 넘겨 다크 모드 대응 | [D-18-tabbar-dark-mode.md](decisions/D-18-tabbar-dark-mode.md) |
| D-19 | 가이드 타일 아이콘 글리프 누락 | v1 보류 (2026-12-03) | 가이드 타일 글리프 누락, 원인 미확정으로 보류 | [D-19-guide-tile-icon-glyph.md](decisions/D-19-guide-tile-icon-glyph.md) |
| D-20 | 릴리스 영수증은 만들지 않는다 | 채택 | 릴리스 영수증을 만들지 않고 외부 파이프라인에 맡김 | [D-20-no-release-receipt.md](decisions/D-20-no-release-receipt.md) |
| D-21 | 다크 모드 제거 | 채택 | `UIUserInterfaceStyle = Light` 로 앱 전체 라이트 고정 | [D-21-remove-dark-mode.md](decisions/D-21-remove-dark-mode.md) |
| D-22 | Activity 탭과 activity 데이터 제거 | v1 보류 (2026-12-03) | Activity 탭과 activity 데이터, 서버 경로 제거 | [D-22-remove-activity-tab.md](decisions/D-22-remove-activity-tab.md) |
| D-23 | 로그인 화면: 전면 히어로 + 하단 시트 | 채택 | 로그인에 전면 히어로와 하단 시트 적용 | [D-23-login-hero-bottom-sheet.md](decisions/D-23-login-hero-bottom-sheet.md) |
| D-24 | 증가 대비(Increased Contrast) 로그인 표면 미지원 (보류) | 보류 | 증가 대비 로그인 표면은 토큰 작업으로 분리해 보류 | [D-24-increased-contrast-login.md](decisions/D-24-increased-contrast-login.md) |
| D-25 | 비활성 주 행동 버튼의 대비 | 채택 | 비활성 주 행동 캡슐은 회색 채움과 `#666666` 라벨 | [D-25-disabled-primary-action-contrast.md](decisions/D-25-disabled-primary-action-contrast.md) |
| D-26 | 로그인 제공자 버튼의 글꼴 일치 | 채택 | Apple 네이티브 버튼 유지, Google 라벨만 시스템 폰트 | [D-26-login-provider-button-font.md](decisions/D-26-login-provider-button-font.md) |
| D-27 | 결정 로그를 결정별 파일로 분리 | 채택 | 결정 하나를 파일 하나로, `design-decisions.md` 는 인덱스 | [D-27-split-decision-log.md](decisions/D-27-split-decision-log.md) |
| D-28 | 펠트 가장자리 구현 | 채택 | 펠트 가장자리를 캐시한 9-slice 타일 공용 효과로 그림 | [D-28-felt-edge.md](decisions/D-28-felt-edge.md) |
| D-29 | 연분홍·완료 캡슐 라벨 대비 | 채택 | 강조 라벨 `#C5031A`, 완료 캡슐 라벨 `#242424` | [D-29-accent-label-contrast.md](decisions/D-29-accent-label-contrast.md) |
| D-30 | 선택된 세그먼트·칩의 라벨 색 | 채택 | 선택 칸·칩 라벨 `#242424`, D-01 확장 | [D-30-selected-control-label.md](decisions/D-30-selected-control-label.md) |
| D-31 | 헤더 아이콘 선 색 | 채택 | 헤더 아이콘 선 `#9E9E9E` → `#666666` | [D-31-header-icon-stroke.md](decisions/D-31-header-icon-stroke.md) |
| D-32 | 아이콘만 있는 탭바 | 채택 | 보이는 탭 라벨 제거, 접근성 라벨 유지 | [D-32-icon-only-tab-bar.md](decisions/D-32-icon-only-tab-bar.md) |
| D-33 | 태그 글자 색 | 채택 | 태그 글자 `#616161` (5.59:1) | [D-33-tag-text-color.md](decisions/D-33-tag-text-color.md) |
| D-34 | 입력 행 테두리 대비 | 채택 | `#F7F7F7` 펠트 테두리 유지, 라벨·플레이스홀더 필수, 1.4.11 차이 기록 | [D-34-input-outline-contrast.md](decisions/D-34-input-outline-contrast.md) |
| D-35 | 누름 상태 강조 라벨의 대비 | 채택 | 누름 상태 `#C5031A` 4.36:1 허용 (일시 상태) | [D-35-pressed-accent-label.md](decisions/D-35-pressed-accent-label.md) |
| D-36 | 시스템 탭바로 되돌림 | 채택 | 메인 탭바는 시스템 `TabView` 탭바(Liquid Glass), 라벨 표시, D-32 대체 | [D-36-system-tab-bar.md](decisions/D-36-system-tab-bar.md) |
| D-37 | Guide 기능 v1 보류 | 채택 | v1 Figma는 기본 모드 화면만, Guide 화면은 삭제 | [D-37-guide-parked-v1.md](decisions/D-37-guide-parked-v1.md) |

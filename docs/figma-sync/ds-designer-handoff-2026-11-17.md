# 디자인 시스템 인계: 디자이너용 현재 상태 (2026-11-17)

AI 에이전트가 2026-11-15~17 에 세 대의 Mac(M4 오케스트레이터, imac, opti)에서 iOS 디자인 시스템(DS)을 만들었다. 이 문서는 디자이너가 Figma 의 공식 DS 를 앱에 적용하고 에이전트 작업을 덮어쓸 때 필요한 사실을 모은다. 디자이너가 에이전트나 개발자와 함께 작업한다고 가정한다.

- 기준 코드: `dev/build` `dda4ddd0` (2026-11-17).
- 시간: git 커밋 시각은 미국 태평양 시간(UTC-8)이다. 오너 발언 시각은 UTC 로 적었다. 같은 일의 날짜가 하루 다르게 보일 수 있다.
- (미검증) 표시: 다른 머신의 보고서나 세션 기록에서 온 내용 중 이 저장소에서 직접 확인하지 못한 것.
- 관련 문서: [[design-system-spec]], [[design-decisions]], [[design-tokens]], [[baseline-2026-11-15]], [[login-redesign]].

## 0. 세 줄 요약

1. 값의 원천은 `tokens/tokens.json` 하나다. 에이전트가 Figma 에서 손으로 옮겨 적었다. Figma Variables 와 동기화되지 않는다.
2. 값을 바꾸면 생성기를 돌리고, 에이전트 값을 고정한 테스트 기대값을 같은 변경에서 고친다. 테스트는 지우지 않는다.
3. §4.1 표의 판정 항목(D-xx, L-xx, N-xx, F-xx)과 §4.3 질문(Q-xx)에 ID 로 답하면 다음 작업자가 바로 반영할 수 있다.

## 1. 기준 (에이전트가 본 Figma)

| 항목 | 값 |
|---|---|
| 파일 | `kl944gKRmxe30KATkLOQKy` ("Screen Design") |
| 버전 | `2377867579818191507`, lastModified `2026-07-19T11:16:58Z` |
| 캔버스 | Screens `1:3873`, Components `48:4483` (Color `53:5610`, Font `53:5611`) |
| 컴포넌트 시트 | Screens 캔버스의 `Frame 204` (`376:6407`). 에이전트가 "가장 새 정리본"으로 추정했다 |
| 읽은 날 | 2026-11-05 (토큰 추출), 2026-11-15 (명세용 재조회) |

- 2026-11-15 에 Figma API 가 429(요청 한도, 약 3.3일 대기)를 돌려주었다. 그 뒤 일부 값은 기준 PNG(`docs/figma-screenshot/`, gitignore, 2026-03-23 보내기)를 재서 얻었다. 6개 프레임은 최신 여부를 다시 확인하지 못했다.
- 색 값은 Figma Variables 나 Styles 가 아니다. Components 캔버스의 색 견본 노드와 그 위 hex 글자에서 읽었다([[design-tokens]]).
- `tokens/tokens.json` 의 값은 사람이 손으로 입력했다(`749c1d7c`, 뒤 커밋 `f88bf207`, `704353bd`). Figma 에서 `tokens.json` 으로 값을 옮기는 스크립트는 없다.
- 고대비(Increase Contrast) 값(`highLight`)은 Figma 출처가 없다. 예전 앱 색에서 가져왔다.
- 디자이너가 2026-07-19 뒤에 파일을 바꿨다면, 이 문서와 [[design-system-spec]] 의 모든 값은 옛 버전 기준이다.

### 디자이너에게 필요한 것

1. 공식 DS 의 Figma 파일 키, 페이지·노드 ID, 버전(또는 날짜).
2. Figma Variables(또는 Styles)를 쓰는지. 쓰면 Variables 를 `tokens.json` 으로 옮기는 스크립트를 만들 수 있다. 안 쓰면 지금처럼 손으로 옮긴다.
3. 펠트(털실 붓 가장자리) 효과를 유지하는지(D-28). 예/아니오.
4. 탭바: 시스템 Liquid Glass 탭바(지금, D-36)를 유지하는지, Figma 커스텀 탭바(374x80, 아이콘만)로 돌아가는지.
5. 다크 모드: 지금 앱은 라이트 고정이다(D-21). 다크 프레임이 있는지.
6. 고대비 값: 디자이너가 정의하는지, 에이전트 값을 유지하는지.
7. 글꼴: Zen Maru Gothic 유지 여부, 굵기 900 글꼴 파일을 줄 수 있는지(D-03).
8. §4.1 표의 각 항목 판정.

## 2. 덮어쓰기 경로 (값이 화면에 닿는 순서)

1. `tokens/tokens.json`: 유일한 값 원천. 자체 스키마다(머리말에 "DTCG" 라고 적혀 있지만 DTCG 형식이 아니다).
2. `node scripts/tools/generate-tokens.js`: Swift 파일 3개를 쓴다. `--check` 는 차이가 있으면 1로 끝난다.
3. 생성 파일 (손으로 고치지 않는다):
   - `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSColor.swift` (`DSColor`, `DSShadow`)
   - `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSFont.swift` (`DSFont`)
   - `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSDimension.swift` (`DSRadius`, `DSSpacing`, `DSControlHeight`, `DSFeltWidth`)
   - preflight `check_tokens_fresh` (`scripts/verify/preflight/checks.sh`)는 차이를 찾으면 자동으로 다시 생성한다. 손으로 고친 생성 파일은 말없이 덮어써진다.
4. `parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSTokenGaps.swift`: `tokens.json` 에 이름이 없는 명세 값(컨트롤 높이, 글리프 크기, 선 두께, 컴포넌트 폭, 불투명도). 디자이너가 이름을 주면 `tokens.json` 으로 옮기고 이 파일의 줄을 지운다.
5. 컴포넌트: `parentodo-ios/Parentodo/Sources/DesignSystem/Components/` (파일 35개, 화면용 `struct DS…: View` 25개). 역할 이름만 읽는다. 모든 채움·테두리·그림자는 `.dsSurface(_:)` 하나를 거친다(`DSSurface.swift`, `DSSurface+Paint.swift`).
6. 화면: `parentodo-ios/Parentodo/Sources/Views/`. DSColor 를 42개 파일, DSSpacing 을 50개 파일, `.dsText` 를 40개 파일에서 쓴다.

손으로 쓴 토큰 보조 파일: `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/OnboardingTokens.swift` (`OnboardingLayout` 의 327 폭, 44 터치 영역 등), `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/ScaledFont.swift` (`Font.zenMaru`).

### 생성기 규칙

- hex 는 `#RRGGBB`.
- `ink.*`, `icon.*`, `stroke.*` 토큰은 `highLight` 값이 꼭 있어야 한다.
- 별칭은 별칭을 가리킬 수 없다.
- 다크 값은 생성되지만 앱이 라이트 고정이라 쓰이지 않는다(D-21). 고대비 값은 쓰인다.

### 역할 이름 (`tokens/tokens.json` 기준)

색 (light / 고대비):

| 그룹 | 역할 |
|---|---|
| 글자 `ink` | `ink.heading` #616161 / #242424, `ink.body` #7D6E6A / #503F36, `ink.secondary` #666666 / #404040, `ink.onPrimary` #242424 / #000000, `ink.onSuccess` #242424, `ink.accent` #C5031A / #92020C, `ink.hero` #503F36 / #221109, `ink.input` #333333, `ink.onPhoto` #7D6E6A |
| 아이콘 | `icon.primary` #FFAAAA / #C5031A |
| 채움 `fill` | `fill.primary` #FFAAAA / #FF9C9C, `.hover` #FF8B8B, `.pressed` #F36969, `.disabled` #E3E3E3; `fill.primarySoft` #FFC8C8; `fill.muted` #F7F7F7 / #E9E9E9; `fill.mutedWarm` #F5F1EF (`.hover` #E8E4E2, `.pressed` #DCD8D6); `fill.success` #80DC61 / #4FA832; `fill.cream` #F8F6EC; `fill.tag` #FFF0EE / #FFE6E3; `fill.avatarPlaceholder` #FFDEDB; `fill.toggleOff` #DCDCDC; `fill.controlDisabled` #FFE6E7 |
| 표면 | `surface.page` #FFFFFF (고대비도 #FFFFFF), `surface.hero` #F2EDE8 |
| 선 `stroke` | `stroke.divider` #F5F4ED / #9E9E9E, `stroke.control` #F7F7F7 / #9E9E9E, `stroke.focus` #FFAAAA, `stroke.checkOff` #DFDADA / #9E9E9E, `stroke.photo` #FFFFFF, `stroke.selection` #FF8484 / #C5031A |
| 옛 이름 (별칭) | `surface.*.default.color`, `interactive.*`, `content.*`, `border.*`, `feedback.*`. 위 역할의 별칭이다. 앱 코드는 쓰지 않고 테스트만 쓴다. `feedback.warning` #AB5D00, `feedback.info` #A64E8E 는 Figma 역할 없이 hex 를 가진다. 지울 후보 |

글꼴 (`DSFont`, 모두 Zen Maru Gothic, 크기 / 굵기 / 줄 높이 배수):

- `displayValue` 48/900/1.6, `displayBrand` 40/700/1.2, `displayBrandLarge` 44/700/1.2
- `titlePage` 20/700/1.2, `titleSection` 20/700/1.6, `titleDetail` 24/700/1.4, `titleCard` 18/700/1.2
- `body` 16/700/1.6, `bodySmall` 14/700/1.6, `caption` 12/700/1.6, `captionTag` 12/700/1.45
- 명세 전 이름(`headingMd`, `headingSm`, `labelLg`, `labelMd`, `labelSm`)도 생성되지만 `DSTextRole` 이 노출하지 않는다.
- 번들 글꼴은 Regular, Medium, Bold 뿐이다. 900 은 Bold 로 그려진다(D-03).

치수: `DSRadius` 16개(controlSm 8 … surface 36), `DSSpacing`(space2 … space36, componentPadding, gap), `DSControlHeight`(tag 16, chip 24, iconButton 32, field 52, row 60, actionBar 108, header 92, tabBar 80 등), `DSFeltWidth`(tag 3 … dialog 34).

그림자 (`DSShadow`): `card`, `contentCard`, `dialog`, `tabBar`, `floatingButton`. blur 는 Figma 값 그대로 저장하고 SwiftUI 에서는 반으로 쓴다.

## 3. 변경 유형별로 깨지는 것

| 변경 | 깨지는 것 | 할 일 |
|---|---|---|
| 값만 바꿈 (같은 이름, 새 hex·크기·그림자) | `DesignTokenRoleEquivalenceTests` (역할마다 light·고대비 hex 35개 고정), `DSPaletteDecisionTests`, `DSSurfaceTests`, `DSControlDecisionTests`, `DSChromeDecisionTests`, `DSControlSurfaceTests`, 경우에 따라 `DSTextMetricsTests`. dialog 그림자·`DSFeltWidth.dialog`·`space36`·`captionTag` 를 바꾸면 `scripts/tools/generate-tokens.test.js` | 생성기 실행, 생성 파일 3개 커밋, 고정 기대값 갱신 |
| 역할 이름 바꿈·추가·삭제 | 컴파일 오류: 약 42개 화면 파일, `DSText.swift`(`DSTextRole`, `DSInk`), DSSurface 레시피, `DSButtonPalette.swift`, `DSTokenGaps.swift`, `FeltPrewarm.swift`. 테스트: `DesignSystemTokenCoverageTests`(옛 별칭 이름 44개), 역할 대응 테스트 | 새 `ink/icon/stroke` 토큰에는 `highLight` 필수. `DSTokenGaps.swift` 에 같은 이름이 있으면 "invalid redeclaration" 으로 빌드가 멈춘다. 그 줄을 지운다 |
| 크기·폭·반경 바꿈 | `DSMetricTests`(DSTokenGaps 값 44개 고정), `DSButtonLayoutTests`, `DSChromeLayoutTests`, `DSComponentRenderTests`(카탈로그 견본 크기 ±2px) | 기대값과 카탈로그 `DSNodeSize` 갱신. 펠트 미리 굽기 크기 확인 |
| 새 컴포넌트 | `scripts/verify/check-ds-catalog.sh`(견본 필수), `DSCatalog.Component` switch 컴파일, SwiftLint `ds_component_*` 규칙 4개 | 카탈로그 견본 추가. 칠하기는 DSSurface 레시피로 |
| 컴포넌트 삭제·이름 변경 | `check-ds-catalog.sh`, `scripts/verify/check-doc-source-paths.sh`(문서가 인용한 Swift 경로가 없으면 실패) | 견본 삭제, 문서 경로 갱신 |
| 펠트 제거 | 펠트 테스트 묶음(`FeltTileTests`, `FeltSurfaceRenderTests`, `FeltSurfaceScrollPerfTests` 등), `scripts/build/render-suites.txt`, DSSurface 펠트 케이스 | 가장 작은 변경은 `DSFelt` 기본값을 `.off` 로(`DSSurface.swift`). 펠트 층을 지우면 테스트 파일 삭제라 독립 리뷰 영수증이 필요하다 |
| 새 글꼴 | `DSFontConfig+SwiftUI.swift`(PostScript 이름), `parentodo-ios/Parentodo/Resources/Info.plist`(UIAppFonts), `parentodo-ios/Parentodo/Resources/Fonts/`, `DesignSystemTokenCoverageTests`("Zen Maru Gothic"), `DSTextMetricsTests` | 글꼴 파일 추가, 이름 매핑 |

테스트 파일 위치: `parentodo-ios/ParentodoTests/` (렌더·픽셀 테스트는 `parentodo-ios/ParentodoTests/RenderTests/`).

### 빌드 단계 가드

- SwiftLint 가 `--strict` 로 Xcode 빌드 단계에서 돈다(`parentodo-ios/.swiftlint.yml`, `parentodo-ios/project.yml`). 경고도 빌드를 실패시킨다.
  - `ds_component_raw_value`: Components 안에서 숫자 리터럴 금지. 값은 토큰이나 `DSTokenGaps` 이름이어야 한다.
  - `ds_component_raw_color`: Components 안에서 `Color(` 와 시스템 색 금지.
  - `ds_component_raw_font`: 글꼴은 `DSText.swift` 만 정한다.
  - `ds_component_raw_surface`: `.background`, `.shadow(`, `.cornerRadius(` 는 DSSurface 만 쓴다.
  - `no_raw_hex_color_in_views`: 화면에서 hex·RGB 색 금지(`FeltDollViews.swift` 예외).
  - `DSFont.swift` 나 `DSDimension.swift` 가 500줄을 넘으면 `file_length` 가 실패한다. `DSColor.swift` 처럼 제외 목록에 넣는다.
- 저장소 안에 기준 스냅샷 이미지는 없다. 렌더 테스트는 코드 안의 hex·크기 표로 값을 고정한다.

### 절차 규칙

- DS 코드 머지에는 독립 리뷰 APPROVE 영수증이 필요하다(루트 `CLAUDE.md`, `scripts/review/review-receipt.sh`).
- 테스트를 지우거나, 이름을 바꾸거나, 끄면 안 된다. 기대값만 새 값으로 고친다. 테스트 파일 삭제가 꼭 필요하면 독립 영수증이 필요하다.
- 작업은 `dev/build` 에서 분기한 worktree 에서 한다.

## 4. 디자이너가 판정할 항목

결정 주체 표기:

- **오너**: 제품 오너가 직접 지시하거나 선택했다(인용과 날짜).
- **에이전트**: 오케스트레이터 세션("상위 세션")이나 레인 세션이 정했다. D-28..D-35 의 "승인: 상위 세션" 은 에이전트 세션의 승인이다. **오너 승인이 아니다.**
- **이전 기록**: D-01..D-27(2026-11-05~06). 결정 문서에 승인자 기록이 없다. D-22 만 "제품 오너가 결정" 이라고 적혀 있다.

### 4.1 Figma 이탈 전체 표

- 종류: 결정(D 문서), 레인(화면 작업 중 판단), Figma 없음(에이전트가 설계), 앱에 없음(Figma 에만 있음).
- 출처: D 행은 결정 문서, L·N·F 행은 세션 기록과 레인 보고서다. "(HEAD 확인)" 표시만 이 저장소 코드로 확인했다. "(미검증)" 은 다른 머신 보고서에만 있는 내용이다.
- D-02, D-18 은 D-21 로 대체됐다. D-04, D-06, D-13(F-01), D-15, D-16, D-20, D-27 은 절차·범위 결정이라 화면 차이가 없다.

| ID | 종류 | 앱 | Figma | 결정 주체 | 상태 |
|---|---|---|---|---|---|
| D-01 | 결정 | 분홍 캡슐 #FFAAAA 위 글자 #242424 | 흰 글자(1.81:1) | 이전 기록 | 적용 |
| D-03 | 결정 | 굵기 900 을 Bold 700 으로 그림 | 900 (40/44/48pt 노드 17개) | 이전 기록 | 적용 |
| D-05 | 결정 | 램프가 아니라 화면 색을 역할 기준으로 씀 | 해석 차이 | 이전 기록 | 적용 |
| D-07 | 결정 | 위험 글자 #C5031A | #FF7171 | 이전 기록 | 적용 |
| D-08 | 결정 | 보조 글자 #666666 | #9E9E9E·#C4C4C4 | 이전 기록 | 적용 |
| D-09 | 결정 | 아이 수 화면에 부모 이름 칸 유지(앱 전용) | `1:4059` 에 없음 | 이전 기록 | 적용 |
| D-10 | 결정 | 선택한 아이 수 카드에 2pt 링 | 선택 상태 정의 없음 | 이전 기록 | 적용 |
| D-11 | 결정 | 성별 3개 값, 라벨 指定なし. 결정 본문은 코드와 어긋남 | 라벨 不明 | 이전 기록 | 코드 우선 |
| D-12 | 결정 | 출생/출산예정 전환 유지(앱 전용) | 없음 | 이전 기록 | 적용 |
| D-14 | 결정 | Guide 상세 히어로 이미지, 크림→흰 그라데이션. 결정 본문은 "히어로 없음" | 그라데이션 미확인 | 이전 기록 | 코드 우선 |
| D-17 | 결정 | 아이 수·프로필·Guide 선택에서 단계 표시 제거, 32pt 원형 뒤로 버튼. 초대 화면(`InvitePromptView`, `InviteCodeEntryView`)은 아직 진행 막대가 있는 `OnboardingHeader` 를 씀(HEAD 확인) | 단계 표시 없음 | 이전 기록 | 초대 화면 미판정(Q-10) |
| D-19 | 결정 | Guide 아이콘이 SF Symbol 글리프. "?" 상자는 필터 화면에만 남음 (미검증) | 사진 썸네일 | 이전 기록 | 보류 |
| D-21 | 결정 | 라이트 고정, 다크 없음 | 라이트만 | 이전 기록 | 적용 |
| D-22 | 결정 | Activity 탭 제거, 4탭 | 4탭 | 오너(결정 문서에 기록) | 적용 |
| D-23 | 결정 | 로그인 화면 전체(히어로 + 크림 시트, Apple 먼저). 전부 에이전트 설계([[login-redesign]]) | 프레임 없음 | 이전 기록 | 적용 |
| D-24 | 결정 | 로그인 입력 칸·Google 버튼 채움 `surface.page` 의 고대비 값이 #FFFFFF 라 고대비에서 바뀌지 않음. 테두리(`ink.secondary`, `62c936b4`)만 진해짐(HEAD 확인) | 고대비 정의 없음 | 이전 기록 | **아직 열림(보류)** |
| D-25 | 결정 | 비활성 분홍 캡슐 = #E3E3E3 채움 + #666666 글자, 모든 비활성 액션(`f88bf207`) | 30% 불투명 | 이전 기록 | 적용 |
| D-26 | 결정 | Google 라벨 시스템 글꼴 19 medium, Apple 네이티브 버튼 | Zen Maru | 이전 기록 | 적용 |
| D-28 | 결정 | 모든 DS 표면에 펠트 가장자리(9-slice 타일 캐시, 실행 시 미리 굽기). Oi! 만 PNG 로 맞춤, Witch house·Shoegaze 는 첫 추정. 글자에는 펠트 없음 | 붓 획(Oi!, Witch house, Shoegaze) | 에이전트 | 적용, 실기기 스크롤 미측정 |
| D-29 | 결정 | 연분홍·회색 캡슐 강조 글자 #C5031A, 초록 캡슐 글자 #242424 | #E64042·#FF7171, 흰 글자 | 에이전트 | 적용 |
| D-30 | 결정 | 선택된 세그먼트·칩 글자 #242424 | 흰 글자 | 에이전트 | 적용 |
| D-31 | 결정 | 헤더 아이콘 선 #666666 | #9E9E9E | 에이전트 | 적용 |
| D-32 | 결정 | 아이콘만 있는 커스텀 탭바. D-36 으로 대체(인덱스는 아직 "채택") | 커스텀 탭바 | 에이전트 | 대체됨 |
| D-33 | 결정 | 태그 글자 #616161 | #7D6E6A | 에이전트 | 적용 |
| D-34 | 결정 | 입력 테두리 #F7F7F7 4pt 유지(1.07:1, WCAG 1.4.11 미달), 모든 입력에 보이는 라벨 | 같은 값 | 에이전트 | 수용한 차이 |
| D-35 | 결정 | 눌림 상태 #C5031A on #DCD8D6 (4.36:1) 허용 | 같은 값 | 에이전트 | 수용한 차이 |
| D-36 | 결정 | 메인 탭바 = 시스템 `TabView`(Liquid Glass), 라벨+아이콘, 루트 대화상자 동안 숨김. `DSTabBar` 는 남아 있지만 앱에서 안 씀 | 커스텀 374x80 흰 탭바, 아이콘만 | **오너**: "revert the tab bar style to glass liquid" (2026-11-16 23:15 UTC) | 적용 |
| L-01 | 레인 | 시작 제목을 안전 영역 아래 80pt 에 둠(667pt 화면에서 인형을 가리지 않게) | 위에서 160pt | 에이전트 | 적용 (미검증) |
| L-02 | 레인 | 로그인 입력 칸과 Google 버튼이 같은 3:1 `ink.secondary` 1pt 테두리(HEAD 확인) | 프레임 없음 | 에이전트 | 적용 |
| L-03 | 레인 | 토큰이 없어 하드코딩: 흰 시작 글자, 로그인 시트 그림자 `.black.opacity(0.06)`, 72pt 헤더 여백, 8pt 스플래시 선 | 해당 토큰 없음 | 에이전트 | 토큰 필요 |
| L-04 | 레인 | 시작 화면 글자가 7~11pt 낮음(Zen Maru 줄 상자 1.448 vs 1.2) | 줄 높이 1.2 | 에이전트 | 열림 (미검증) |
| L-05 | 레인 | 온보딩 위 여백 = 안전 영역 + 16 | 812 프레임 위에서 60 | 에이전트 | 적용 (미검증) |
| L-06 | 레인 | `DSActionBar` 아래 여백 `max(36 - inset, 8)`(HEAD 확인) | 화면 끝에서 36 | 에이전트 | 적용 |
| L-07 | 레인 | 버튼 2개 대화상자에서 라벨이 줄바꿈되면 290 카드 안에서 세로로 쌓음. 그 밖의 경우는 300 카드·252 버튼. 스크림 32%(HEAD 확인) | 스크림 32% 는 PNG 측정값, 쌓기 정의 없음 | 에이전트 | 적용 |
| L-08 | 레인 | 튜토리얼 뒤로 버튼이 분홍. DS 규칙(회색 뒤로 + 분홍 다음)과 어긋남 | 분홍(16~20) | 에이전트 | Q-03 (미검증) |
| L-09 | 레인 | 탭바 강조색 `ink.accent` #C5031A(HEAD 확인). 분홍 글자는 1.8:1 | 분홍 | 에이전트 | Q-01 |
| L-10 | 레인 | Guide 카드에 사진 대신 `todoset_*` 이미지나 글리프 | 사진 | 에이전트 | 적용 (미검증) |
| L-11 | 레인 | 3명 이상 카드가 2명 이미지를 다시 씀 | 별도 이미지 | 에이전트 | 열림 (미검증) |
| L-12 | 레인 | Home 섹션 카드 최대 341pt 를 없애고 전체 폭(여백 17pt) | 341pt 카드 | 에이전트(오너의 Duo 폭 지시 뒤) | 적용 (미검증) |
| L-13 | 레인 | Status 에 `DSNavigationHeader` 를 쓰지 않음(32pt 위 여백 때문) | 92pt 헤더 | 에이전트 | Q-04 |
| L-14 | 레인 | 옛 1pt #E3E3E3 테두리 19개를 `stroke.control` #F7F7F7 로 바꿈(거의 안 보임) |  | 에이전트 | 적용 (미검증) |
| L-15 | 레인 | 문구는 용어집(Todo/Guide)을 따름 | 옛 문구(やること 등) | 에이전트(기준선 §5.1) | 적용 |
| L-16 | 레인 | Home 광고 배너를 62pt / r16 으로 모양만 바꿈 |  | 에이전트(기준선 §5.1) | 적용 |
| L-17 | 레인 | iPhone Duo: 시트 내용을 각 쪽 안전 영역만큼 밀어냄. 옆 막대 폭 11.5pt 는 측정값, Apple 출처 없음 | 프레임 없음 | **오너** 선택 "2" (2026-11-17) | 적용 |
| N-01 | Figma 없음 | 로그인 화면 전체, ATT 안내 화면(D-23..D-26) | 프레임 없음 | 에이전트 | 적용 |
| N-02 | Figma 없음 | 일정 편집 시트: 취소 보조 + 확인 주 버튼, `fill.tag` 미리보기 카드, `DSListRow(.setting)` 행과 44pt 회색 아이콘 버튼, 날짜 선택 행, 맞춤 높이. 지연된 Todo 의 "나중" 화살표는 켜 둠 | 프레임 없음 | **오너가 위임**: "Edit Schedule 은 피그마 스크린샷에는 없어. 디자인 시스템 참고하고 … 다른 화면하고 일관성을 가지는 look and feel 로 고쳐줘" (2026-11-17 06:00 UTC). 세부는 에이전트 | 적용, Q-06 |
| N-03 | Figma 없음 | 빈 상태(`DSEmptyState`, 명세 6.17), 토스트(`DSToast`, 6.18) | 정의 없음 | 에이전트 | 적용 |
| N-04 | Figma 없음 | 입력 오류 상태(#C5031A 2pt), 포커스 상태 | 정의 없음 | 에이전트 | 적용 |
| N-05 | Figma 없음 | 시트 크롬(위 반경 36, 손잡이 숨김, 명세 6.12) | 시트 프레임 없음 | 에이전트 | 적용 |
| N-06 | Figma 없음 | 초대 화면, 초대 코드 입력, 참여 대화상자 | 프레임 없음 | 에이전트 | 적용 |
| N-07 | Figma 없음 | 완료 날짜 시트, 보관 시트, 설정의 생일 시트, 멤버 보관 행 | 프레임 없음 | 에이전트 | 적용 |
| N-08 | Figma 없음 | 대부분의 작은 대화상자·알림(45개 표면 목록, [[baseline-2026-11-15]] 부록) | 대부분 프레임 없음 | 에이전트 | 적용 |
| N-09 | Figma 없음 | Status 퍼센트 반올림(정확할 때만 100%·0%), Family 행 `person.2` 타일, 보관 0개일 때도 시트 열림 | 정의 없음 | 에이전트(타일은 오너 선택) | Q-05 |
| F-01 | 앱에 없음 | 부모 프로필 화면(D-13) | `1:4088`, `1:4104`, `1:4120` | 이전 기록 | 범위 밖 |
| F-02 | 앱에 없음 | 사진 등록 행, 유료 플랜 행, 축하 화면 | 있음 | 에이전트(범위 규칙) | 범위 밖 |
| F-03 | 앱에 없음 | 펼침 패널의 復元/削除, 선택 모드 하단 375x108 바 | 있음 | 에이전트(기준선 §5.1) | 범위 밖 |
| F-04 | 앱에 없음 | 떠 있는 291pt 필터 패널, 일정 2선택 대화상자 | 있음 | 에이전트(기준선 §5.1) | 범위 밖 |
| F-05 | 앱에 없음 | 한 화면짜리 Guide 상세 타임라인 | 있음 | 에이전트(기준선 §5.1) | 범위 밖 |
| F-06 | 앱에 없음 | 버리기·연결 갱신·프로필 삭제 대화상자, 온보딩 날짜 확인 모달 | 있음 | 에이전트(범위 규칙) | 범위 밖 |
| F-07 | 앱에 없음 | Status Member 행에서 여는 Member별 목록. 앱에서는 보관 행만 탭 가능 | 30_main_f, 31_main_g | 오너("보관 행만 탭 가능") | 범위 밖 |
| F-08 | 앱에 없음 | 앱 화면이 정해지지 않은 프레임 | 32_iphone13mini, 33_frame141, 34~36 frame156~158, 39_frame161, 40_count, 41_group46, 42_frame159, 43_component1 | — | 미대응 |

### 4.2 오너가 직접 정한 것 (바꾸려면 오너와 상의)

| 날짜(UTC) | 주제 | 오너 결정 |
|---|---|---|
| 2026-11-16 01:13 | 범위 | 스크린샷과 Figma 토큰을 작은 대화상자, 시트, Status 탭까지 모든 UI 에 적용 |
| 2026-11-16 20:08 | Duo 레이아웃 | "Ship, fix next" |
| 2026-11-16 23:15 | 탭바 | "revert the tab bar style to glass liquid" → D-36 |
| 2026-11-17 00:52 | Duo 폭 | "rightmost column can be just tab bar. the problem was that todo item's width didn't fill up the space." |
| 2026-11-17 06:29 | Status 멤버 진행 막대 | Figma 처럼 막대 제거 |
| 2026-11-17 06:29 | 보관한 Todo 값 | 개수만 표시 |
| 2026-11-17 06:29 | Family 행 | 가족 아이콘 타일 |
| 2026-11-17 06:50 | Status 링 | "링 없애줘. 피그마가 기준이야." (코드에서 링 없음 확인) |
| 2026-11-17 07:12 | Status 여백 | Figma 유지, Status 위쪽만 고침 |
| 2026-11-17 07:24 | "This Week" | 달력 주(기기의 첫 요일 기준) |
| 2026-11-17 07:24 | 행 아바타, '›' | 둘 다 Figma 대로 |
| 2026-11-17 07:28 | Status 행 탭 | 보관 행만 탭 가능 |
| 2026-11-17 07:35 | 밤 작업 규칙 | "결정해야 할 일이 생기면 가장 변경이 적으면서 피그마를 기준으로 결정을 내리고 테스트 플라이트까지 푸시해." |
| 2026-11-17 09:07 무렵 | Duo 시트 | 선택지 2: 내용은 각 쪽 안전 영역을 따르고 배경만 끝까지 |
| 상시 | 원칙 | "피그마가 기준이야." Figma 에 있는 화면은 Figma 를 따르고 앱 전용 추가물은 지운다 |

### 4.3 오너에게 아직 답을 받지 못한 질문 (Q-xx)

| ID | 질문 |
|---|---|
| Q-01 | 탭바 강조색: 빨강 #C5031A(지금) 또는 분홍 |
| Q-02 | `DSTabBar` 컴포넌트를 지울지 |
| Q-03 | 튜토리얼 뒤로 버튼: 분홍(지금) 또는 회색 |
| Q-04 | Status 에 `DSNavigationHeader` 를 쓸지 |
| Q-05 | 보관 개수가 0 일 때 보관 행을 탭 가능하게 둘지 |
| Q-06 | 일정 편집: 지연된 Todo 의 "나중" 화살표를 켜 둘지, 비활성 확인 버튼 모양(회색 펠트) |
| Q-07 | 아이 수 화면이 1명을 미리 선택함(버그로 보임) |
| Q-08 | 멤버 보관·복원에 확인 대화상자가 없음 |
| Q-09 | Home 이 저장된 기간 순서를 읽지 않음 |
| Q-10 | D-17 단계 표시 제거를 초대 화면에도 적용할지 |
| Q-11 | 일본어 앱 이름을 「父母手帳」 로 할지 |

## 5. 덮어쓸 때 같이 고칠 문서

같은 변경에서 고치지 않으면 가드나 뒤에 오는 에이전트가 옛 명세로 되돌린다. 에이전트는 [[design-system-spec]] 을 "단일 명세" 로 읽는다.

| 문서·파일 | 고칠 것 |
|---|---|
| [[design-system-spec]] | §3~§6 값, §8 결정 요약(D-36 없음), 머리말 우선순위("D-01..D-35") |
| `docs/figma-sync/decisions/` (D 파일) | 디자이너 판정으로 바뀐 결정은 새 D 번호로 대체 기록(번호 재사용 금지, D-27). 옛 파일은 지우지 않고 "대체됨" 표시 |
| [[design-decisions]] | 인덱스 상태 갱신. 지금도 D-32 가 D-36 으로 대체됐는데 "채택" 으로 남아 있다 |
| [[design-tokens]] | 새 Figma 버전의 원값으로 교체 |
| 고정 기대값 테스트 | §3 표의 테스트. 기대값만 고친다 |
| `tokens/tokens.json` + 생성 파일 3개 | 함께 커밋 |

이미 낡은 문서 (현재 상태로 읽지 않는다):

- `docs/figma-sync/README.md` 의 "현재 상태 요약" 표: DS 작업 전 상태(`#7A1F5C` CTA, 커스텀 탭바 미적용 등).
- [[design-gap-map]]: DS 작업 전 코드 기준. 탭바 크기(374x82 `#FFF7F6`)도 틀림. 실제 Figma 는 374x80 흰색.
- [[design-system-spec]] §9 코드 매핑: 이전 전(`30ef68b7` 무렵) 조사. `Color.onboarding*` 와 "DSButton 호출 0" 은 지금 사실이 아니다.
- [[baseline-2026-11-15]]: 레인 작업 전 캡처. 앱 값 칸 대부분이 지금과 다르다. PNG↔프레임 대응표와 Figma 전용 목록은 아직 쓸모 있다.
- [[login-redesign]]: 의도는 유효. 토큰 이름(`onboardingHeroInk`, `onboardingCream`)은 바뀌었다.
- ArchitectureRules 의 주석 중 "`ds export --target ios`" 로 토큰을 만든다는 설명: 쓰지 않는 도구다.

## 6. 무시해도 되는 것

- 옛 레인 브랜치: `design/ds-felt-adopt`, `design/lane0-shared`, `design/screen-b`, `design/screen-c`, `design/screen-f`, imac 의 `ds-tokens`, opti 의 `design/ds-strings-2`. 내용은 모두 다른 해시로 `dev/build` 에 들어갔다(`integrate/ds-final` 이 재배치). 세 Mac 모두 같다. 지워도 된다.
- `parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/VERSION` ("0.1.0"): 아무 스크립트·테스트도 읽지 않는 죽은 파일.
- 앱이 쓰지 않는 컴포넌트: `DSTabBar`(D-36), `DSToast`·`.dsToast`, `DSAvatarStack`. 카탈로그에만 있다.
- 옛 별칭 색 이름(`interactive.*` 등): 테스트만 쓴다.
- 펠트를 없애기로 하면 `Felt*` 소스와 펠트 테스트 묶음.
- `parentodo-ios/Parentodo.xcodeproj/xcshareddata/`: 생성되는 추적 안 된 폴더. 모든 worktree 에 보인다.
- `scripts/release/figma-compare.sh`: DS 작업 전의 AXe 기반 비교. 출력 폴더도 없다.

## 7. 현재 상태

### 7.1 화면별 DS 적용

DS 로 옮긴 화면 (경로는 `parentodo-ios/Parentodo/Sources/Views/` 아래):

| 화면 | 파일 | Figma |
|---|---|---|
| 스플래시, 시작 | `Splash/SplashView.swift`, `Splash/StartView.swift` | 02_splash, 01_start |
| 로그인, ATT | `Auth/LoginView.swift`, `Auth/LoginSheet.swift`, `Auth/LoginSubViews.swift`, `Auth/ATTPromptView.swift` | 없음 |
| 아이 수, 아이 프로필 | `Onboarding/ChildCountView.swift`, `Onboarding/ChildProfileView.swift` | 03, 04~09 |
| 초대, 참여 대화상자 | `Onboarding/InvitePromptView.swift`, `Onboarding/InviteCodeEntryView.swift`, `Onboarding/OnboardingFlowView.swift` | 없음 |
| Guide 선택·미리보기·배정 | `Onboarding/TodoSetSelectionView.swift`, `Shared/GuideTodoTitlePreview.swift`, `Contents/GuideAssignmentView.swift`, `Contents/GuideChildSelectionView.swift` | 10~14 |
| Guides 탭 | `Contents/ContentsView.swift` | 15 |
| 튜토리얼 | `Tutorial/TutorialView.swift` | 16~20 |
| Home 목록·선택 모드·펼침 패널·빈 상태·대화상자·토스트 | `Main/HomeView.swift`, `Main/HomeViewComponents.swift`, `Main/TodoExpansionPanelView.swift`, `Main/HomeView+Alerts.swift`, `Shared/RootDialogHost.swift`, `Main/HomeCompletionUndoToast.swift` | 25~29 (30·31 은 F-07) |
| 완료 날짜 시트, 보관 시트, 일정 편집 | `Main/TodoCompletionDateSheet.swift`, `Main/ArchivedTodosView.swift`, `Main/ScheduleEditSheet.swift` | 없음 |
| 새 Todo / 편집 | `NewEdit/NewEditView.swift` | 24 |
| 필터 | `Filter/FilterView.swift` | 37~38 |
| Status | `Status/StatusView.swift` | 23 |
| 설정, 설정 대화상자 | `Setting/SettingSections.swift`, `Setting/SettingPresentationModifiers.swift` | 21~22 |
| 탭바 | `Main/MainTabView.swift` | 시스템 탭바(D-36), Figma 와 다름 |

DS 밖이거나 일부만:

- 시스템 알림: Home 변경 오류(시트 아래에서도 떠야 해서 일부러), 보관 오류, 새·편집 저장 오류, Guide 저장 확인·오류(UI 테스트가 `app.alerts` 로 찾음).
- 시스템 글꼴: 로그인 시트 Google 라벨(D-26), 공용 컴포넌트의 `GuideGlyphIcon`, 디버그 알림 화면.
- `.dsText` 대신 `.font(.zenMaru(...))` 를 쓰는 곳 13개(온보딩 공용, 시작, 공용 컴포넌트): 줄 높이와 글자색 역할을 건너뛴다.
- 옛 공용 컴포넌트가 남아 있음: `parentodo-ios/Parentodo/Sources/Views/Shared/SharedComponents.swift` 의 `BottomActionButton`, `DualBottomButtons`, `SectionHeader`, `AvatarImageView`, `GuideGlyphIcon`. 옛 행 `parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift`.
- `parentodo-ios/Parentodo/Sources/Views/Shared/FeltDollViews.swift`: 일러스트 전용 RGB 색. 린트 예외.
- 원시 숫자·투명도·손으로 그린 표면이 여러 화면에 남아 있다(비표준 간격 약 20개). `DSNavigationHeader` 는 Status, Contents 에만 있다.
- 쓰는 곳 없는 화면: `parentodo-ios/Parentodo/Sources/Views/Setting/SortSettingsView.swift`.

### 7.2 열린 결함과 미룬 일

출처: 세션 기록과 레인 보고서. 이 저장소 코드로 다시 확인하지 않았다.

| 영역 | 내용 |
|---|---|
| 펠트 | 실기기 스크롤 성능 미측정. Intel 시뮬레이터 디버그 빌드에서 16.7ms 넘는 프레임 약 16% 증가 (미검증). 콜드 실행 때 평면 표면이 나중에 펠트로 바뀜(마지막 타일 최대 1.6초). 숨은 버그 3개: RTL+x 그림자, x 오프셋·양수 spread, 1pt 미만 노드 |
| 탭바 | 대화상자 아래 탭바 숨김을 확인하는 자동 테스트 없음 |
| Duo | 닫힌 세로 상태만 확인. 안쪽 화면, Split View, 왼쪽 막대 미확인. 밀려 들어간 설정 화면은 옛 여백 |
| Status | 보관 값이 다른 값보다 약 19pt 왼쪽에서 끝남('›' 때문). 구독하지 않은 Guide 의 Todo 가 합계에 들어가지만 Guide 행은 없음. Figma 대비 간격 39 vs 41.5, 제목 51 vs 53.5 |
| 컴포넌트 | `DSListRow` 부제 칸 없음. 외곽선 하단 버튼 없음. 섹션 헤더 추가 원에 비활성 모양 없음. `DSTextField` 흰 채움·보안 입력 변형 없음 |
| 빠진 토큰 | 흰 히어로 글자, 8pt 선, 시트 그림자, 72pt 헤더 여백, 진행 트랙 역할, 컨트롤 반경 역할(12pt 버튼이 `thumbL`, 8pt 가 `tagLarge` 를 빌려 씀) |
| 문구 | 일본어 `store.guide.error.*` 에 ガイド 누락, 일부 문자열에 やること 잔존, Guide 갱신 대화상자 제목과 본문이 같음 (미검증) |
| 테스트 | `LayoutMarginInvariantTests` 가 부하에서 시간 초과(원인 미분리) (미검증) |
| 명세 | 6.12, 6.13 이 하단 바 여백·쌓기 변경을 반영하지 않음 |

### 7.3 확인하지 못한 것

- 펠트 스크롤 성능: 실제 iPhone 에서 측정한 적 없음.
- iPhone Duo 안쪽 화면, Split View.
- 44pt 터치 영역: 모양으로만 측정, 실제 탭 미확인.
- 키보드와 하단 바, 토스트 타이밍(실기기 동작).
- imac `integrate/ds-final` 의 통합 탭 확인(tap-through)과 변이 테스트 2 는 실행되지 않았다 (미검증: 뒤 커밋이 다뤘는지).
- 일부 레인의 UI 흐름 테스트(Status, 설정, 튜토리얼, 로그인·ATT)는 opti 에서 돌지 않았고 imac 에서 돌았다는 기록도 없다 (미검증).

## 8. 앱과 Figma 비교 방법

### 8.1 캡처 테스트

- 위치: `parentodo-ios/ParentodoTests/RenderTests/`.
- 묶음: `DesignCaptureRenderTests`, `HomeDesignCaptureRenderTests`, `HomeDialogCaptureRenderTests`, `GuideDesignCaptureRenderTests`, `StatusDesignCaptureRenderTests`, `SettingDesignCaptureRenderTests`, `OnboardingScreenCaptureTests`, `BottomBarCaptureTests`, `ScheduleEditSheetCaptureTests`. 컴포넌트 견본은 `DSComponentRenderTests`, 펠트는 `FeltSurfaceRenderTests`, `FeltSurfaceVariantRenderTests`.
- 렌더 조건: iPhone 12 크기 390x844 @3x, 라이트, 일본어 문자열. Status 는 430x932 도 그린다.
- 출력: 테스트 프로세스에 `DS_CAPTURE_OUT` 이 있을 때만 `$DS_CAPTURE_OUT/<name>.png` 를 쓴다. xcodebuild 에는 `TEST_RUNNER_DS_CAPTURE_OUT=<dir>` 로 넘긴다(xcodebuild 가 `TEST_RUNNER_` 접두사를 떼고 테스트에 넘긴다).
- (미검증) `scripts/build/xcodebuild-test.sh` 는 복사한 `.xctestrun` 으로 테스트한다. 이 경로에서 `TEST_RUNNER_DS_CAPTURE_OUT` 이 테스트 프로세스까지 가는지 확인하지 않았다. 출력 폴더가 비면 이 부분을 먼저 본다.
- 예:

```
scripts/build/xcodebuild-test.sh build -derivedDataPath <dd> -destination 'platform=iOS Simulator,id=<iPhone 12 udid>'
TEST_RUNNER_DS_CAPTURE_OUT=<출력 폴더> scripts/build/xcodebuild-test.sh test -derivedDataPath <dd> \
  -destination 'platform=iOS Simulator,id=<udid>' \
  -only-testing:ParentodoTests/HomeDesignCaptureRenderTests -only-testing:ParentodoTests/GuideDesignCaptureRenderTests
```

- `scripts/local-build.sh` 도 이 묶음을 돌리지만, 입력이 그대로면 `scripts/build/render-suites.txt` 규칙으로 건너뛴다. `--no-skip` 이나 `PARENTODO_RENDER_NO_SKIP=1` 로 강제한다. 단 `FeltSurfaceScrollPerfTests` 는 소유자 결정(2026-11-22)으로 기본 꺼져 있고 `PARENTODO_FELT_SCROLL=1` 로만 켠다(`--no-skip` 만으로는 켜지지 않는다).
- 캡처 PNG 와 Figma PNG 를 자동으로 짝짓는 스크립트는 없다. 눈으로 비교한다. 일부 캡처 이름은 Figma PNG 번호를 그대로 쓴다(예: `10_onboarding03`, `15_contents`).

### 8.2 DS 카탈로그

- `parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSCatalog.swift` (+ `DSCatalog+Controls.swift`, `DSCatalog+Surfaces.swift`, `DSCatalog+Chrome.swift`). DEBUG 전용.
- 컴포넌트 19종의 모든 변형을 한 시트에 그린다. Xcode #Preview 로 보거나 `DSComponentRenderTests` 로 PNG 를 뽑는다. 디자이너의 컴포넌트 시트와 나란히 놓고 보기 좋다.

### 8.3 측정 도구

- `tools/ds-measure/`: `measure.sh`(PNG 픽셀 측정, probe 64개), `pxprobe.swift`, `figma_nodes.py`, `figma-values.sh`, `fetch.sh`, `felt-compare.sh`. Figma REST 노드 덤프와 기준 PNG 를 읽는다.

### 8.4 머신에만 있는 캡처 (git 에 없음)

| 머신 | 경로 | 내용 |
|---|---|---|
| M4 | `/Volumes/Build/Work/ds-captures/` | integrate, duo-layout, duo-width, status-ds, schedule-ds 의 전·후 캡처(약 737장). 폴더 있음 확인 |
| opti | `~/ds-captures/` (99M) | screens-A, D, F, G, H, schedule-ds(결정 표 README), strings-3, toast-oneline (미검증) |
| imac | `~/ds-captures/` (386M) | baseline, tokens, components, felt, felt-adopt, screens-B·C·D·E, status-ds, status-ds-2 등. screens-F 는 빈 폴더, lane0-shared 와 screens-B 는 "전" 만 있음 (미검증) |
| imac | `~/ds-figma-cache/` (20M) | Figma REST 덤프(`figma/1_3873.json`, `figma/48_4483.json`, `version.txt`)와 @2x 프레임 렌더. M4 에는 없음 (미검증) |
| M4, imac, opti | 각 Mac 의 메인 체크아웃 `docs/figma-screenshot/` | Figma 기준 PNG 43장(gitignore). M4 메인 체크아웃에 있음 확인. imac·opti 는 (미검증) |
| imac, opti | `~/ds-status.md`, `~/design-common.md`, `~/lane-*.md` | 레인 기록과 지시서 (미검증) |
| imac / opti | `~/IMG_1867.PNG` / `~/IMG_1868.PNG` | 오너의 TestFlight 화면 캡처(Status, 일정 편집) (미검증) |

## 9. 다른 머신 상태

### opti (Intel Mac) (미검증: 원격 보고서 요약. 보고서를 쓸 때 기록 읽기 하나가 끝나지 않았다)

- 돌린 레인: ds-strings 1~3(현지화), 명세 수정(spec-fix), Lane A(시작·로그인·ATT), Lane D(튜토리얼), Lane F(Home 대화상자), Lane G(설정), Lane H(Status 첫 판), 토스트 한 줄, 일정 편집 1~2, 시트 안전 영역 밀기.
- 모두 M4 `dev/build` 에 들어갔다. `9fa1cd7b` 는 다른 커밋(`fixup(main): install the root dialog host over Lane E's DSTabBar`)으로 대체됐다.
- 커밋하지 않은 DS 변경 없음. worktree 에는 추적 안 된 `xcshareddata/` 만 있다.
- 잃은 것: 지워진 `/private/tmp/wt-*` worktree 안의 레인 체크리스트(`.audit/ds-screen-*.todo.md`)와 Lane A 캡처 스크립트. Lane D 캡처 하네스는 `~/ds-captures/screens-D/` 에 사본이 있다.
- opti 의 iOS 17.5 시뮬레이터에서는 렌더 묶음이 충돌해서 imac 으로 넘겼다.

### imac (Intel MacBook Pro) (미검증: 원격 보고서 요약)

- 돌린 레인: ds-baseline, ds-spec, ds-felt, ds-tokens, ds-components, lane0-shared + Lane B(온보딩), Lane C(Guide), Lane E(Home, 탭바), felt-adopt, integrate, status-ds 1~2, 탭바 UI 테스트.
- 모두 `dev/build` 에 들어갔다. 예외: `integrate/ds-final` 의 `97851edf`(`wip:`, "Not for merge"). 강제 종료 전에 저장한 통합 체크리스트, 실행하지 않은 패치 2개, 실행하지 않은 탭 확인 UI 테스트다. 임시 작업물이라 가져올 필요 없다. 이 커밋은 imac 에만 있다.
- 잃은 것: `/tmp/wt-ds-*` worktree 의 `.audit/` 레인 보고서(Lane E 보고서, 컴포넌트 설계, 펠트 종합 등).
- 독립 리뷰 보고서(`~/review-ds-tokens.md` 등)는 모두 REQUEST_CHANGES 였고, 중간 등급 항목은 뒤에 고쳤다.

> **경고:** imac 의 `~/parentodo-wt/smoke-test` 는 `dev/build` 를 체크아웃했지만 인덱스가 옛 상태(2026-11-14)다. 스테이징된 변경(파일 434개, +5,646 / −35,330)이 DS 컴포넌트 전체, `Felt*`, D-28..D-36, 명세를 지운다. **그 worktree 에서 커밋하면 DS 전체가 되돌아간다.** 2026-11-17 에 `hc exec` 의 읽기 전용 `git status` 로 확인했다(스테이징 파일 434개). 오너 확인 뒤 `git reset --hard` 하거나 worktree 를 지운다. 에이전트는 손대지 않았다.

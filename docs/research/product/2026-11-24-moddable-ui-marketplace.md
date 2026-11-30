# 모딩 가능한 Parentodo: 아키텍처 조사와 변경안 (arena 종합본)
작성일 2026-11-24. 대상 코드 dev/build baa5bb11. 조회한 웹 자료의 날짜는 모두 2026-11-24 이다.
바탕: candidate-2(fable). 접목: candidate-1(opus), candidate-3(sonnet), candidate-4(haiku). 접목한 항목에는 [접목 c1] 같은 표시를 붙였다. 종합 메모는 SYNTHESIS.txt.
검증: 이 문서가 기대는 Apple 문장 27개를 2026-11-24 에 다시 받아 원문에 있음을 확인했다(App Review Guidelines "Last Updated: October 16, 2026").
표기: "조회" = 이 세션에서 원문을 직접 받아 읽음. UNVERIFIED = 원문을 받지 못했거나 본문을 확인하지 못해 기억·추론에 기댄 내용.

## 오너 결정 (2026-11-24)

- 개방 범위: 사용자 마켓까지(번들 → 우리가 올린 원격 모드 → 사용자 제출). 누적 약 10~14주 추정 + 법률 검토. 배치 슬롯(T2)과 JS 플러그인(T3)은 이번 범위 밖.
- 기능 확장(pi 식): 범위 축소를 수용. 기능 확장 수요는 App Intents·Shortcuts 로 받는다. 모드는 외형·디자인 언어·(나중의) 배치만.
- Figma 규칙: Figma 는 기본 모드(펠트)와 공통 화면 구조의 기준이다. 다른 모드는 모드 API 계약과 적합성 테스트로 판정한다. 정책 문서 3개 수정은 별도 작업이며 독립 리뷰 영수증이 필요하다.
- 화면 배치·흐름(L4): 오너가 "조사하고 보고서만 갱신" 을 지시했다(2026-11-24). 범위 결정은 아직이다. 12장.
- 아직 열린 결정: 10장의 결정 2(돈), 3(제출 개방 폭), 4(선택 단위), 6(다크), 7(탭바), 8(말로 만드는 디자인), 9(글꼴), 10(기본 모드 지위), 11(기본 모드 대비), 12(공급), 13(용어), 14(Apple 문의 시점).
- 이 문서는 연구 문서다. 제품 동작 계약이 아니다. 근거 산출물(후보 4개, 판정, 종합 메모)은 /Volumes/Build/Work/arena-moddable-ui/ 에 있다.

## 1. 요약

- 모드는 코드가 아니라 서명된 데이터로 시작한다. 계층은 T0 토큰, T1 디자인 언어(표면·모션·크롬 문법), T2 선언형 배치, T3 샌드박스 스크립트, T4 네이티브 코드다. T0~T2 를 만들고, T3 는 Apple 과 사전 확인한 뒤 결정하고, T4 는 영구 금지한다.
- "아무도 안 만든 범주"는 절반만 맞다. Obsidian 모바일(플러그인·테마 디렉터리)과 Telegram 클라우드 테마가 이미 iOS 에 있다. 비어 있는 자리는 "네이티브 SwiftUI 생활 앱에서, 디자인 언어 자체를 사용자가 올리고 고르는 마켓"이다. 이 자리를 노린다.
- 우리 코드는 이미 절반쯤 준비돼 있다. 값의 원천이 tokens/tokens.json 하나이고, 모든 칠이 .dsSurface(_:) 하나를 지나고, 펠트 끄기 스위치(DSFelt)가 있다. 현재 펠트 디자인을 "기본 모드 1번"으로 강등시키는 것이 핵심 리팩터링이다.
- 색·치수 호출부 약 400곳은 고치지 않는다. 생성기(scripts/tools/generate-tokens.js)가 내보내는 static let 을 "활성 테마 조회"로 바꾼다. 호출부 이름은 그대로다. 손으로 고칠 곳은 치수를 static let 에 담아 둔 14곳(DSSurface 레시피 12개 등)이다.
- 모드는 Models, Store, Repositories, 알림 문구, Siri 문구, 인증, 네트워크에 닿을 길이 없다. 일정 이동 무결성은 구조로 지킨다(모듈 import 검사 + 고정된 행동 목록).
- 나쁜 모드는 설치 단계에서 걸러진다(대비 4.5:1, 고대비 값 필수, 터치 영역 44pt, 크기 한도). 통과한 모드도 "15초 안에 유지 확인, 없으면 되돌림"과 실행 실패 2회 자동 복귀로 막는다.
- 마켓은 3단계로 연다. 번들 모드(위험 0) → 우리가 올린 원격 모드(낮음) → 사용자 제출(1.2 조정 의무, 3.2.2(i) 해석 위험). 유료화는 IAP 로만 한다.
- 가장 큰 Apple 위험은 두 줄이다. 2.5.2 의 "기능을 바꾸는 코드 다운로드 금지"와 3.2.2(i) 의 "App Store 같은 플러그인 진열 금지". T0~T2 는 "창작자 콘텐츠"(1.2.1)로 설명 가능한 범위에 둔다.
- Phase 0 은 4~6일짜리다(추정). 첫날은 화면 하나만 두 번째 테마로 그리는 스파이크다 [접목 c4]. 그다음 번들 JSON 두 개(펠트, 플레인)를 디버그 화면에서 바꾸고, 기존 테스트가 그대로 통과하며, 대비 미달 모드가 거부되는 것을 보인다.
- 함정 하나를 먼저 풀어야 한다 [접목 c1]: 지금의 기본 디자인(펠트) 자체가 대비 기준을 다 넘지 못한다. scripts/tools/token-contrast-baseline.json 에 미달 쌍 28개(라이트 10, 다크 14, 고대비 4)가 래칫으로 남아 있다. 검증기를 엄격하게 만들면 기본 모드를 복사한 모드도 거부된다. 결정 11.
- pi 식 "기능을 통째로 붙이는 확장"은 iOS 에서 가장 어렵다. 4.7.2 가 네이티브 API 노출을 막고 2.5.2 가 기능을 바꾸는 코드 다운로드를 막는다. 기능 확장 수요는 먼저 App Intents·Shortcuts(이미 App/ 에 AppIntent 4개와 AppShortcutsProvider 1개가 있다)로 받고, 스크립트 계층(T3)은 Apple 사전 문의 뒤에만 연다 [접목 c4].
- 천장은 정직하게 말한다: 사용자는 앱에 든 페인터를 "조합하고 조절"한다. 완전히 새로운 렌더링 방식은 앱 업데이트로만 들어온다.
- 가장 큰 제품 위험은 기술이 아니라 공급과 수요다. 갤러리가 비어 있으면 아무도 안 쓴다. 처음 10~20개 모드는 우리가 에이전트로 만든다(결정 12) [접목 c3]. 번들 디자인 언어를 낸 뒤 채택률 관문을 둔다.
- "Figma 가 기준" 규칙은 "Figma 는 기본 모드와 화면 구조의 기준"으로 좁힌다. 다른 모드의 생김새는 모드 API 계약과 적합성 테스트가 기준이 된다.

## 2. 전제 검증

- 결론: "모딩 가능한 모바일 앱"은 새 범주가 아니다. "네이티브 UI 를 가진 일상 앱에서 디자인 언어를 마켓으로 사고파는 것"은 조회한 범위에서 선례를 찾지 못했다(찾지 못했다는 것이지 없다는 증명은 아니다).
- 가장 가까운 선례 1: Obsidian 모바일 (조회)
  - 커뮤니티 플러그인과 테마 디렉터리를 운영한다. 원문: "The `manifest.json` in your repo will only be used to figure out the latest version. Actual files are fetched from your GitHub releases." (https://github.com/obsidianmd/obsidian-releases README).
  - 모바일에서도 플러그인이 돈다. 모바일 개발 문서가 iOS 웹뷰 검사 방법을 안내하고, 제약을 이렇게 적는다: "The Node.js API, and the Electron API aren't available on mobile devices." (obsidian-developer-docs, Mobile development).
  - 모드 생태계가 된 이유(추론): 앱 전체가 웹 기술이라 플러그인(JS)과 테마(CSS)가 데스크톱과 같은 파일로 돈다. 디렉터리가 무료이고 결제가 없다는 것은 UNVERIFIED.
  - 우리와 다른 점: 웹뷰 앱이다. 네이티브 SwiftUI 앱에는 "CSS 로 아무 데나 덮어쓰기"가 없다. 그리고 플러그인이 보관함 데이터 전체를 읽을 수 있다고 기억한다(UNVERIFIED, 보안 문서 조회 실패). 아이 데이터가 있는 우리에게는 그대로 가져올 수 없는 모델이다.
- 선례 1 보강 [접목 c1]: obsidian.md/mobile 원문 "Even better, community plugins are just a few taps away to supercharge your workflow." iPhone 에서도 커뮤니티 플러그인이 돈다. Restricted Mode 가 기본으로 켜져 있고 끄면 제3자 코드가 돈다는 것은 c1·c3 이 요약으로만 읽었다: UNVERIFIED.
- 선례 1-1 [접목 c3·c4]: Scriptable(scriptable.app, "Automate iOS with JavaScript")은 App Store 에 있는 앱이 사용자가 쓴 JavaScript 를 돌리는 사례다. 엔진이 JavaScriptCore 라는 것은 UNVERIFIED. 개인 자동화이고 마켓이 아니다.
- 선례 2: Telegram 클라우드 테마 (조회, https://core.telegram.org/themes)
  - 색 토큰 파일을 만들어 링크로 공유한다. "Each theme has a t.me/addtheme link which people can use to switch to your theme." 그리고 "Your theme gets updated automatically for all its users".
  - iOS 는 강조색과 배경만 고르는 편집기다. 색만 바뀌므로 "디자인 언어"까지는 못 간다. 조회한 문서에 결제·창작자 보상 언급이 없다. 그래서 마켓이 되지 않았다는 것은 추론이다.
- 선례 3: Herdr (조회, https://herdr.dev, /guide, /mobile)
  - 데스크톱 앱은 실제로 크게 바뀐다. 사이트 수치: "312 layouts 576 mods 533 people". 원리: "Herdr keeps its layout, sidebar, tabs, keys and themes as plain files in ~/.config/herdr-app . An AGENTS.md in there explains them to your agent. You say what you want and your agent writes it."
  - 모드는 mods/ 아래 JS 파일이고, 사용자가 아니라 에이전트가 쓴다. "Your agent clones the tab bar and edits the copy. Herdr's own stays untouched."
  - iPhone 앱 소개 페이지에는 모드·레이아웃 교체 언급이 없다. 키 바 구성만 바꿀 수 있다고 적혀 있다. 즉 Herdr 도 모딩을 휴대폰으로 가져오지 않았다(페이지에 없다는 사실에서 추론).
  - 우리에게 주는 통찰: Herdr 의 혁신은 "모드 API"보다 "평문 파일 + 에이전트용 설명서 + 말로 요청"이다. 이 부분은 데이터 모드로 옮길 수 있다(10번 결정 8).
- 선례 4: pi 코딩 에이전트 (조회, badlogic/pi-mono docs/extensions.md, themes.md, packages.md)
  - 확장은 TypeScript 모듈이고 권한 제한이 없다. "Extensions run with your full system permissions and can execute arbitrary code. Only install from sources you trust." 데스크톱 CLI 라서 가능한 신뢰 모델이다. App Store 앱은 이 모델을 쓸 수 없다.
- 그 밖의 모바일 선례 (모두 UNVERIFIED, 원문 미조회)
  - Minecraft Bedrock 마켓플레이스: 모바일에서 스킨·텍스처·애드온을 유료로 판다. "데이터 팩 + 제한된 스크립트 API + 자체 화폐" 구조로 기억한다. 게임이라는 점이 다르다.
  - Roblox: 창작자 수익 페이지는 조회했다(DevEx 로 Robux 를 현금화). 구조 세부는 미확인.
  - WeChat/Alipay 미니프로그램: 4.7 의 원형. 본문 조회 실패.
  - Android 런처(Nova, Lawnchair 아이콘 팩), KWGT, iOS 의 Widgy·Widgetsmith·Scriptable: 위젯·홈 화면 한정 커스터마이즈. 조회 실패 또는 목차만 받음.
  - Discord 모바일 테마, Notion·Things 류 생활 앱: 제3자 디자인 언어 마켓을 가진 사례를 알지 못한다.
- 왜 생활 앱에 모드 생태계가 안 생겼나 (추론)
  - 2.5.2 때문에 "코드 모드"가 막혀 있고, 데이터 모드만으로는 색 바꾸기에서 멈춘다. 중간 계층(디자인 언어를 데이터로 표현)을 설계한 곳이 드물다.
  - 접근성·브랜드·지원 비용 때문에 회사가 원하지 않는다.
  - 사용 시간이 짧은 앱은 꾸밀 동기가 약하다. 이것은 우리에게도 해당하는 시장 위험이다(11번 참고).

## 3. 선행 사례 아키텍처

- Herdr 데스크톱 (조회)
  - 메커니즘: ~/.config/herdr-app 아래 settings.json, keys.json, layouts/*.json, mods/*/main.js, themes/. AGENTS.md 가 에이전트에게 바꿀 수 있는 것을 설명한다.
  - 확장 범위: 레이아웃, 사이드바, 탭, 키, 테마, 기능(모드가 알림 전송 같은 기능을 붙임).
  - 격리: 조회한 페이지에 샌드박스 설명이 없다. 가이드는 "에이전트가 모든 파일을 먼저 읽는다"를 안전장치로 든다. 격리 수준은 UNVERIFIED.
  - 배포: herdr.dev/mods/<작성자>/<이름> 주소를 에이전트에게 주면 에이전트가 읽고 붙인다. 갤러리 페이지 본문은 받지 못했다.
  - 가져올 것: 기본 UI 도 같은 파일 형식으로 만든다(기본 탭바를 복제해 고침). 평문 형식. 에이전트용 설명서.
  - 버릴 것: JS 모드를 그대로 실행하는 신뢰 모델.
- pi 코딩 에이전트 (조회)
  - 메커니즘: 확장은 export default function(pi: ExtensionAPI). pi.on(이벤트), pi.registerTool, pi.registerCommand, ctx.ui.custom 으로 TUI 컴포넌트까지 그린다. 테마는 색 토큰 JSON. 패키지는 확장·스킬·테마를 npm/git 한 단위로 묶는다.
  - 격리: 없음(위 인용). 프로젝트 로컬 확장은 "프로젝트 신뢰" 뒤에만 로드한다.
  - 가져올 것 1: 실패 격리. "If a configured package fails to install at startup, for example because npm cannot reach the registry, Pi warns about it, skips that package's resources, and keeps running."
  - 가져올 것 2: 대비 하한을 엔진이 지킨다. system 테마는 "Body text keeps at least a 4.5:1 WCAG contrast ratio on the background and every panel." 우리는 같은 하한을 쓰되, 값을 몰래 바꾸지 않고 거부한다(7번).
  - 가져올 것 2-1: 엄격한 스키마. "Theme objects are strict: only documented top-level fields and color tokens are accepted." [접목 c1]
  - 가져올 것 3: 버전 고정 설치(npm:@x/y@1.0.0). 모드도 버전을 고정해 설치하고 사용자가 올릴 때만 바뀐다. Telegram 식 자동 갱신은 심사 뒤 바꿔치기 위험이 있어 쓰지 않는다.
  - 버릴 것: 전체 권한 코드.
- Figma 플러그인 (조회, https://developers.figma.com/docs/plugins/how-plugins-run/)
  - 메커니즘: 플러그인 코드는 메인 스레드의 샌드박스에서 돈다. "The sandbox is a minimal JavaScript environment and does not expose browser APIs".
  - 능력 분리: "The main thread can access the Figma "scene" (the hierarchy of layers that make up a Figma document) but not the browser APIs. Conversely, the iframe can access the browser APIs, but not the Figma scene. The main thread and the iframe can communicate with each other through message passing". 문서 접근과 네트워크·UI 를 서로 다른 칸에 두고 메시지로만 잇는다. 매니페스트에 없는 도메인 접근은 막는다.
  - 확장 범위: 문서(레이어 트리) 읽기·쓰기와 자체 UI 창. 배포: Figma 커뮤니티(세부 미조회).
  - 가져올 것: T3 를 만든다면 이 분리를 쓴다. 데이터를 보는 칸에는 네트워크가 없고, 네트워크가 있는 칸에는 데이터가 없다. 우리는 더 좁게 "네트워크 칸 없음"으로 간다.
  - 버릴 것: iframe 안의 임의 HTML/JS UI. 우리 화면은 네이티브 컴포넌트로만 그린다.
- VS Code (기여 지점 문서 조회, 확장 호스트 본문은 미확인)
  - 메커니즘: package.json 의 contributes 로 선언한다. 색 테마는 contributes.themes 에 라벨, uiTheme(vs-dark 등), JSON 경로를 적는다. 테마는 코드가 없는 순수 데이터다.
  - 격리: 확장이 별도 프로세스(확장 호스트)에서 돈다는 것은 UNVERIFIED(페이지 본문 추출 실패).
  - 배포: 마켓플레이스(세부 미조회).
  - 가져올 것: "선언형 기여"와 "코드 확장"을 같은 매니페스트의 다른 칸으로 나눈다. 테마에 light/dark 종류를 선언하게 해 앱 나머지가 따라간다.
  - 버릴 것: 임의 코드 확장.
- Raycast 확장 (조회, https://developers.raycast.com/information/security)
  - 검수: "All extensions are open source so the current source code can be inspected at all times. Before an extension gets merged into the public repository , members from Raycast and the community collaboratively review extensions, and follow our store guidelines". 그 뒤 CI 가 매니페스트를 검증한다. App Store 밖에서 배포된다.
  - 메커니즘·격리: 확장이 무엇으로 어떻게 격리되어 도는지는 이 세션에서 읽은 부분에 없다(미조회).
  - 확장 범위: 명령, 목록·폼 UI(API 목차 기준).
  - 가져올 것: 제출 = 공개 저장소 PR + 자동 검증 + 사람 승인. Phase 3 초기에 그대로 쓸 수 있는 가장 싼 검수 방식이다.
  - 버릴 것: 소스 공개를 조건으로 한 코드 확장. 우리는 코드가 없다.
- Shopify 테마 앱 확장 (조회, shopify.dev theme-app-extensions)
  - 메커니즘: 테마가 자리를 정하고, 앱이 그 자리에 들어갈 블록을 낸다. 상인은 테마 편집기에서 블록을 넣고 뺀다. 버전 관리와 CDN 자산 호스팅을 플랫폼이 한다.
  - 가져올 것: "디자인 언어(테마)"와 "기능 블록"을 다른 축으로 둔다. T1 과 T2/T3 가 서로를 모르고 슬롯 계약으로만 만난다.
- Telegram 테마 (조회)
  - 메커니즘: 플랫폼별 색 토큰 파일. 온라인 편집기 또는 앱 안 편집기로 만든다.
  - 확장 범위: 색과 채팅 배경. 격리: 데이터뿐이라 필요 없음. 배포: t.me/addtheme 링크, 저장하면 모든 사용자에게 갱신.
  - 가져올 것: 링크 하나로 적용, 앱 안 편집기. 버릴 것: 자동 갱신.
- Obsidian (일부 조회)
  - 메커니즘: 플러그인은 JS, 테마는 CSS 변수. 모바일에서는 Node·Electron API 가 없다.
  - 확장 범위: 앱 거의 전부(추론). 격리: 미조회.
  - 배포: 디렉터리는 JSON 목록(community-plugins.json)이고 실제 파일은 GitHub 릴리스에서 받는다. 제출하면 Obsidian 이 소스를 보고 검수한다.
  - 가져올 것: 목록과 파일 저장을 분리한 싼 배포. 버릴 것: 임의 CSS·JS.
- React Native OTA: CodePush, Expo Update (조회)
  - CodePush README 는 DPLA 의 해석형 코드 조항을 근거로 JS 번들 갱신이 허용된다고 주장한다. Expo 는 한계를 이렇게 적는다: "This usually means changes to your app's behavior need to be reviewed."
  - 뜻: "해석형 코드 다운로드"는 버그 수정 수준에서 업계가 쓰고 있다. 기능을 바꾸는 순간 심사 대상이라는 것도 업계가 인정한다. T3 의 여지와 한계가 함께 여기 있다.
- Apple Mini Apps Partner Program (조회): 4번 참고. 호스트 앱이 매니페스트, Declared Age Range API, Advanced Commerce API 를 갖추면 미니앱 IAP 의 85% 를 받는다.
- 서버 주도 UI (Airbnb Ghost Platform, Lyft, DoorDash), Lynx, Home Assistant 카드, Material You, KWGT (모두 UNVERIFIED, 조회 실패)
  - 기억하는 공통 구조: 서버가 "섹션 + 컴포넌트 종류 + 데이터" JSON 을 보내고, 앱은 미리 들어 있는 네이티브 컴포넌트로 그린다. 새 컴포넌트는 앱 업데이트가 필요하다.
  - T2 는 이 구조를 따른다. 근거가 미확인이므로 T2 설계는 Phase 4 시작 전에 원문을 다시 조회해 확인한다.
- Apple 자체: 아이콘 틴트 (조회, DPLA 7.7): 사용자가 아이콘·위젯의 색과 투명도를 바꾸는 것을 개발자가 동의하도록 계약에 넣었다. Apple 도 "사용자가 고르는 겉모습"을 시스템 수준에서 인정한다는 정황이다.

## 4. iOS·App Store 제약

출처 약어: [ASRG] = https://developer.apple.com/app-store/review/guidelines/ (페이지 표기 "Last Updated: October 16, 2026"), [DPLA] = https://developer.apple.com/support/terms/apple-developer-program-license-agreement/. 모두 2026-11-24 조회.

- 다운로드한 코드로 기능을 바꾸면 안 된다
  - 원문 [ASRG 2.5.2]: "2.5.2 Apps should be self-contained in their bundles, and may not read or write data outside the designated container area, nor may they download, install, or execute code which introduces or changes features or functionality of the app, including other apps."
  - 원문 [DPLA 3.3.1(B)]: "B. Executable Code Except as set forth in the next paragraph, an Application may not download or install executable code. Interpreted code may be downloaded to an Application but only so long as such code: (a) does not change the primary purpose of the Application by providing features or functionality that are inconsistent with the intended and advertised purpose of the Application (b) does not bypass signing, sandbox, or other security features of the OS; and (c) for Applications distributed on the App Store, does not create a store or storefront for other Applications."
  - 해석: 해석형 코드는 세 조건(주목적 불변, 보안 우회 없음, 다른 앱의 스토어 아님) 아래 받을 수 있다. 그러나 2.5.2 는 "기능을 들이거나 바꾸는" 코드를 금지한다. 두 문장 사이의 틈이 T3 의 위험이다.
  - T0~T2 는 실행 코드가 아니라 앱 안의 네이티브 렌더러가 읽는 설정 데이터다. 이 구분이 Apple 에게 통하는지는 Apple 문장으로 확인하지 못했다. 색 테마 다운로드(Telegram)가 App Store 에 있다는 사실이 정황 증거다. 배치 스키마(T2)는 서버 주도 UI 가 널리 쓰인다는 UNVERIFIED 정황뿐이다.
- 번들 밖 소프트웨어를 제공할 수 있는 경우 (4.7)
  - 원문 [ASRG 4.7]: "Apps may offer certain software that is not embedded in the binary, specifically HTML5 and JavaScript mini apps and mini games, streaming games, chatbots, and plug-ins." 그리고 "You are responsible for all such software offered in your app, including ensuring that such software complies with these Guidelines and all applicable laws."
  - 원문 [ASRG 4.7.1]: "4.7.1 Software offered in apps under this rule must: follow all privacy guidelines, including but not limited to the rules set forth in Guideline 5.1 concerning collection, use, and sharing of data, and sensitive data (such as health and personal data from kids); include a method for filtering objectionable material, a mechanism to report content and timely responses to concerns, and the ability to block abusive users; and follow Guideline 3.1 in order to offer digital goods or services to end users."
  - 원문: "4.7.2 Your app may not extend or expose native platform APIs or technologies to the software without prior permission from Apple."
  - 원문: "4.7.3 Your app may not share data or privacy permissions to any individual software offered in your app without explicit user consent in each instance."
  - 원문: "4.7.4 You must provide an index of software and metadata available in your app. It must include universal links that lead to all of the software offered in your app."
  - 원문: "4.7.5 Your app must provide a way for users to identify software that exceeds the app’s age rating, and use an age restriction mechanism based on verified or declared age to limit access by underage users."
  - 해석: 4.7 은 "plug-ins"를 명시한다. T3 를 만들면 이 조항이 통로다. 대가는 다섯 가지다: 모든 모드에 대한 우리 책임, 신고·차단·필터, 네이티브 API 비노출(4.7.2), 모드별 데이터 동의(4.7.3), 유니버설 링크가 달린 목록(4.7.4), 연령 표시(4.7.5).
  - 4.7.2 때문에 T3 스크립트에 알림, 캘린더, 위치, Siri 같은 네이티브 API 를 열어 줄 수 없다. "모드가 기능을 통째로 붙인다"는 pi 식 확장은 iOS 에서 이 줄에 걸린다.
- 마켓 화면 자체의 위험
  - 원문 [ASRG 3.2.2 Unacceptable]: "(i) Creating an interface for displaying third-party apps, extensions, or plug-ins similar to the App Store or as a general-interest collection."
  - 해석: "App Store 와 비슷하게" 또는 "일반 관심사 모음으로" 제3자 플러그인을 진열하면 거부 사유다. 우리 마켓은 Parentodo 전용 모드만 다루므로 "일반 관심사 모음"은 아니다. "App Store 와 비슷하게"는 심사자 판단이다. 화면 이름과 구성을 "디자인 갤러리"로 잡고 앱 본 기능(Todo)의 하위 설정으로 둔다. 이것은 오너가 알고 받아들여야 하는 위험이다(10번 결정 1).
- 창작자 콘텐츠로 설명할 수 있는 범위
  - 원문 [ASRG 1.2.1]: "These experiences must not change the core features and functionality of the native app—rather, they add content to those structured experiences. These experiences are not native “apps” coded by developers—they are content within the app itself and are treated as user-generated content by App Review."
  - 원문 [ASRG 1.2.1]: "The App Store supports apps offering such user-generated content so long as they follow all Guidelines, including Guideline 1.2 for moderating user-generated content and Guideline 3.1.1 for payments and in-app purchases."
  - 원문 [ASRG 1.2.1(a)]: "(a) Creator apps must provide a way for users to identify content that exceeds the app’s age rating, and use an age restriction mechanism based on verified or declared age to limit access by underage users."
  - 해석: 모드가 앱의 핵심 기능을 바꾸지 않고 정해진 틀 안의 콘텐츠로 남으면 사용자 제작 콘텐츠로 심사된다. T0~T2 를 이 정의 안에 두는 것이 설계 목표다. T3 는 이 정의를 벗어난다. 1.2.1 에 기대면 (a) 의 의무도 따라온다. Phase 3 부터 모드에 연령 등급 표시가 필요하다. 모드는 색·모양이라 등급 초과 콘텐츠는 이미지 자산과 이름에서만 나온다. 가장 싼 길은 "앱 등급을 넘는 모드는 게시하지 않는다"를 검수 규칙으로 두는 것인데, 그것만으로 (a) 를 충족하는지는 UNVERIFIED 다.
- 사용자 제작 콘텐츠 의무
  - 원문 [ASRG 1.2]: "To prevent abuse, such apps must include: A method for filtering objectionable material from being posted to the app A mechanism to report offensive content and timely responses to concerns The ability to block abusive users from the service Published contact information so users can easily reach you"
  - 해석: 사용자 제출을 여는 순간(Phase 3) 필터, 신고, 차단, 연락처 네 가지가 필수다. 모드 이름·설명·이미지 자산이 모두 대상이다.
- 결제
  - 원문 [ASRG 3.1.1]: "3.1.1 In-App Purchase: If you want to unlock features or functionality within your app, (by way of example: subscriptions, in-game currencies, game levels, access to premium content, or unlocking a full version), you must use in-app purchase."
  - 원문 [ASRG 3.1.1]: "Apps may use in-app purchase currencies to enable customers to “tip” the developer or digital content providers in the app."
  - 원문 [ASRG 3.1.1(a)]: "These entitlements are not required for developers to include buttons, external links, or other calls to action in their United States storefront apps."
  - 원문 [DPLA Attachment 2, 2.4]: "An In-App Purchase item must either already exist in Your Application waiting to be unlocked, be streamed to Your Application after the In-App Purchase API transaction has been completed, or be downloaded to Your Application solely as data after such transaction has been completed."
  - 원문 [DPLA 3.3.1(C)]: "C. Additional Features or Functionality Without Apple’s prior written approval or as permitted under Section 3.3.9(A) (In-App Purchase API) , an Application may not provide, unlock or enable additional features or functionality through distribution mechanisms other than the App Store, Custom App Distribution or TestFlight."
  - 해석: 유료 모드는 IAP 다. 창작자 팁도 IAP 화폐로 한다. 미국 스토어프런트에서는 앱 안에 외부 결제 링크를 둘 수 있다(위 3.1.1(a) 문장). 그 링크로 산 모드를 앱에서 푸는 것이 3.3.1(C) 와 어떻게 맞물리는지는 원문만으로 판단하지 못했다. UNVERIFIED 로 두고 유료화 전에 확인한다.
  - IAP 로 산 항목은 "데이터로만" 내려받을 수 있다(위 2.4). T0~T2 는 이 조건에 맞는다. T3 스크립트를 IAP 로 파는 것은 "추가 실행 코드" 문구와 충돌할 수 있다.
  - 수수료 [https://developer.apple.com/app-store/small-business-program/]: "It features a reduced commission rate of 15% on paid apps and Apple In-App Purchases". 직전 연도 수익 100만 달러 이하가 조건이다.
  - Mini Apps Partner Program [https://developer.apple.com/programs/mini-apps-partner/]: "Participating apps are required to support certain App Store technologies, including the Declared Age Range API and the Advanced Commerce API in order to provide a safe and seamless experience for customers. As a result, program members earn 85% of qualifying In-App Purchase sales within qualifying mini apps". 정의: "Mini apps are software packages, scripts, or game content that are added after app installation and executed on the device, provided such code is written in HTML5 or JavaScript, or another language approved by Apple. All such code must comply with Section 3.3.1(B) of the Apple Developer Program License Agreement." 우리와 통제 관계가 없는 제작자의 미니앱이어야 "qualifying"이다. T3 유료화의 장기 경로 후보다.
- 모드별 상품과 연령 장치 [접목 c1]
  - Advanced Commerce API (https://developer.apple.com/documentation/advancedcommerceapi): "Support Apple In-App Purchases through the App Store for exceptionally large catalogs of custom one-time purchases, subscriptions, and subscriptions with optional add-ons." 그리고 "you host and manage your own catalog of SKUs and add product details dynamically at runtime." 모드마다 App Store Connect 상품을 손으로 만들 필요가 없어진다. 자격 조건은 UNVERIFIED.
  - Declared Age Range (https://developer.apple.com/documentation/declaredagerange): "Use the Declared Age Range API to request that people share their age range with your app." 1.2.1(a) 와 4.7.5 의 연령 장치 후보다.
- 갤러리 규칙에 넣을 조항 [접목 c3]
  - 4.1: "You cannot use another developer's icon, brand, or product name in your app's icon or name, without approval from the developer." 다른 브랜드를 흉내 낸 모드(로고, 이름)는 검수에서 막는다. "Material", "Liquid Glass" 를 모드 제목에 쓰는 것도 상표 검토 대상이다.
  - 4.2.6: "Apps created from a commercialized template or app generation service will be rejected unless they are submitted directly by the provider of the app's content." 모드는 항상 우리 단일 바이너리 안에서만 돈다. 창작자가 자기 앱을 내는 구조가 아니다.
  - Mini Apps Partner Program 적격: 미니앱이 "not directly or indirectly controlled by you" 여야 한다. 우리가 만든 모드는 85% 대상이 아니다.
- 숨은 기능 금지와 심사 메모
  - 원문 [ASRG 2.5.19]: "2.5.19 Don’t include any hidden, dormant, or undocumented features in your app; your app’s functionality should be clear to end users and App Review."
  - 원문 [ASRG 2.3.1]: "2.3.1 (a) All new features, functionality, and product changes must be described with specificity in the Notes for Review section of App Store Connect (generic descriptions will be rejected) and accessible for review."
  - 해석: 모드 시스템을 심사 메모에 구체적으로 적는다. 심사자가 볼 수 있게 번들 모드와 갤러리를 로그인 없이 열어 둔다. 원격 플래그로 심사 뒤에 기능을 켜는 방식은 쓰지 않는다.
- 홈 화면 대체 금지
  - 원문 [ASRG 2.5.8]: "2.5.8 Apps that create alternate desktop/home screen environments will be rejected."
  - 해석: 우리 모드는 앱 내부만 바꾼다. 해당 없음. 위젯은 저장소에 없다(WidgetKit, ActivityKit import 0건, rg 로 확인).
- 아이 데이터
  - 원문 [ASRG 5.1.4]: "Moreover, apps in the Kids Category or those that collect, transmit, or have the capability to share personal information (such as name, address, email, location, photos, videos, drawings, the ability to chat, other personal data, or persistent identifiers used in combination with any of the above) from a minor must include a privacy policy and must comply with all applicable children’s privacy statutes."
  - 원문 [ASRG 5.1.2]: "You must clearly disclose where personal data will be shared with third parties, including with third-party AI, and obtain explicit permission before doing so."
  - 해석: 모드가 아이 이름·생일을 제3자에게 넘길 통로가 생기면 COPPA·GDPR 문제이자 5.1.2 위반이다. T0~T2 에는 네트워크가 없으므로 통로가 없다. COPPA 원문(FTC)은 조회 실패, 법률 해석은 UNVERIFIED.
- 런타임 한계
  - JavaScriptCore 는 공개 프레임워크다 [https://developer.apple.com/documentation/javascriptcore]: "Evaluate JavaScript programs from within an app, and support JavaScript scripting of your app." 사용 자체는 허용된다.
  - JIT: Apple 은 JIT 를 대체 브라우저 엔진 자격을 받은 개발자에게 주는 기술로 적는다. [https://developer.apple.com/support/alternative-browser-engines/]: "These technologies include just-in-time compilation, multiprocess support, and more." 그리고 [https://developer.apple.com/documentation/browserenginekit/protecting-code-compiled-just-in-time]: "The system uses hardware memory management to enforce that a page of memory allocated by your process is either writable, or executable, but not simultaneously both (W^X)."
  - 일반 앱의 JSContext 가 JIT 없이 인터프리터로만 돈다는 것과 그 성능 수치는 UNVERIFIED(이를 직접 말하는 Apple 문장을 받지 못함). WASM 인터프리터 내장도 같은 조항(3.3.1(B))으로 판단될 것이라는 점도 추론이다.
  - WKWebView 로 화면 전체를 그리는 길은 4.2("repackaged website" 이상이어야 함)와 우리 네이티브 품질 목표에 맞지 않는다.
- 앱 아이콘, Liquid Glass, 셰이더 [접목 c1]
  - 앱 아이콘은 setAlternateIconName 으로 Info.plist 의 CFBundleAlternateIcons 에 미리 넣은 것만 고를 수 있다. 모드는 앱 아이콘을 만들 수 없다.
  - glassEffect(_:in:) 는 iOS 26.0 부터다. 우리 바닥은 iOS 17.0 이라 glass 페인터는 대체 재질이 필요하다.
  - MTLDevice.makeLibrary(source:) 로 실행 중 셰이더 컴파일은 기술로 된다. 셰이더 소스는 코드라서 2.5.2 위험이다. 모드에는 열지 않는다.
- 정직한 표시: 어느 Apple 문장도 "내려받은 테마·배치 데이터는 2.5.2 밖이다"라고 말하지 않는다. 이 문서의 T0~T2 배치는 우리 해석이다. 3.2.2(i) 도 문장이 아니라 심사자가 판단한다.
- 배포 대상: project.yml deploymentTarget iOS "17.0". iOS 17 에 있는 것만 가정한다(@Entry 는 이미 코드에서 쓰는 중, CryptoKit, UITraitDefinition). Liquid Glass 전용 API 는 가용성 분기 뒤에 둔다.

## 5. 모드 계층 모델

모든 계층 공통으로 절대 닿지 못하는 것
- 일정 이동: Models/(ScheduleResolver, CustomTodoWindowShift, DataModelSchedulePolicy 등), Store/FamilyDataStore, RescheduleCoordinator. 모드는 window_start/window_end 를 읽지도 쓰지도 않는다. 화면에는 ViewModel 이 만든 표시 문자열만 간다.
- 가족·아이 데이터 원본: Member 의 이름, 생일, 사진. T0·T1 은 데이터를 전혀 보지 않는다. T2 는 "필드 이름"만 참조하고 값은 앱이 그린다.
- 네트워크: 모드는 URL 을 가질 수 없다. 자산은 패키지 안의 파일뿐이다.
- 알림 문구, Siri 대화문, AppShortcuts 문구(NotificationText, SiriDialog, ParentodoAppShortcuts).
- 인증, 가족 초대, 계정 삭제, 권한 요청, 결제, 모드 관리 화면 자체. 이 화면들은 항상 기본 모드의 안전 팔레트로 그린다(피싱 화면 방지).
- 접근성 라벨·식별자·특성. 컴포넌트가 소유한다. 모드는 바꿀 수 없다. XCUITest 식별자가 모든 모드에서 같다.
- 고정 구조 화면 [접목 c3]: 일정 이동(shift) 확인, 삭제, 동의, 결제 화면은 어떤 모드에서도 구조가 같다. 색과 반경만 적용된다. 모드가 확인 버튼을 숨기거나 순서를 바꿀 수 없다. 테스트로 고정한다(6번).
- 기능 확장은 이 계층들 밖이다. 사용자가 "기능을 붙이고" 싶으면 App Intents·Shortcuts 가 지금 쓸 수 있는 공식 길이다(App/ParentodoAppShortcuts.swift, CaptureFuzzyTodoIntent.swift, OpenParentodoIntent.swift 등). 앱이 의도(intent)만 내놓고 조합은 OS 가 한다. 코드를 받지 않는다 [접목 c4].

T0 토큰 모드 ("스킨")
- 형식: mod.json + tokens.json. tokens.json 은 지금의 tokens/tokens.json 과 같은 구조(color: token/light/dark/highLight/alias, font, dimension, shadow)다.
- 바꿀 수 있는 것: 역할 색(ink.*, fill.*, surface.*, stroke.*, icon.*), 글꼴 역할의 크기·굵기·줄 높이(허용 글꼴 목록 안에서), 반경, 간격 밀도, 그림자, 라이트/다크 선언.
- 한도: 색은 대비 검사를 통과해야 한다. 본문 글자 크기 12~22pt, 간격 배율 0.75~1.5, 반경 0~40. 범위를 넘으면 잘라서 적용하고 경고를 남긴다.
- 검수: 자동 검증만으로 충분하다. 사람이 볼 것은 이름·설명뿐이다.
- 서명: 필수(원격 배포 시). 본인이 기기에서 만든 것은 서명 없이 본인 기기에서만 쓴다.

T1 디자인 언어 모드 ("문법")
- 형식: T0 + language.json. 표면 역할(sectionCard, contentCard, memberCard, filterPanel, tabBar, dialog, 버튼 변형 9종 × 상태 3종)마다 "칠하는 방법"을 고른다.
- 칠하는 방법은 앱에 들어 있는 네이티브 페인터의 이름과 매개변수다. 초기 페인터: felt(붓 종류, 폭), flat, outline(선 폭, 점선), soft(안팎 그림자 한 쌍, 뉴모피즘), glass(시스템 머티리얼 종류, 틴트), pixel(계단 모서리 크기).
- 그 밖에 바꿀 수 있는 것: 눌림 반응(크기, 명도, 지속 시간), 전환 곡선(이름 있는 곡선 목록에서), 햅틱(시스템 종류 중 선택), 아이콘 묶음(SF Symbol 이름 대응표 또는 패키지 안 벡터), 탭바 종류(system 또는 custom), 체크 표시 모양, 구분선 방식.
- 이 계층이 오너가 말한 "머티리얼·스큐어모피즘·리퀴드 글래스 같은 틀 자체"다. 틀 = 페인터 조합 + 토큰 + 모션 규칙이다.
- 한계(정직하게): 앱에 없는 페인터는 모드가 만들 수 없다. 새 페인터는 앱 업데이트로만 들어온다. 그래서 페인터 추가 요청을 받는 공개 창구가 생태계의 일부가 된다.
- 닿지 못하는 것: 셰이더 소스(다운로드한 Metal 코드는 실행 코드다), 임의 도형 코드, 레이아웃.
- 검수: 자동 검증 + 적합성 렌더(7번) + 이미지 자산의 사람 검수.

T2 배치 모드 ("구성")
- 형식: T1 + layouts/<slot>.json. 슬롯은 앱이 정한 자리다: todoRow, homeSection, guideCard, homeHeader, emptyState, statusSummary.
- 문법: stack(가로·세로), spacer, text(field), avatar, check, dateBadge, tag, divider, 그리고 조건 표시(isCompleted, isOverdue 같은 미리 정의된 불리언만).
- 행동: 고정 목록에서만 고른다. complete, expand, openScheduleEdit, openEdit, archive, toggleSelect. 지금 TodoItemRowFigma 가 받는 클로저(onComplete, onExpand, onScheduleEdit, onEdit, onArchive, onToggleSelect)와 1:1 이다. 모든 쓰기는 지금처럼 ViewModel → FamilyDataStore 의 intent 메서드를 지난다.
- 필수 노드: todoRow 에는 title, 완료 행동, 날짜 표시가 반드시 있어야 한다. 검증기가 없으면 거부한다. 정보를 숨겨 사용자를 속이는 배치를 막는다.
- 닿지 못하는 것: 입력 폼(NewEdit, ScheduleEdit 시트, 온보딩), 자유 문자열(라벨은 앱의 현지화 키 목록에서만), 식 계산, 반복문, 타이머.
- 한도: 슬롯당 노드 64개, 깊이 8.
- 검수: 자동 검증 + 모든 Dynamic Type 크기에서의 렌더 검사 + 사람 승인.

T3 스크립트 모드 ("플러그인") — 보류, 결정 필요
- 형식: JavaScriptCore 인터프리터에서 도는 순수 함수. 입력은 익명화된 표시 모델, 출력은 T2 문법의 뷰 트리 또는 숫자·문자열.
- 가능해지는 것: 계산이 있는 카드(통계, 연속 기록 시각화), 조건이 복잡한 배치, 사용자 맞춤 요약.
- 영구 금지: 네트워크, 파일, 네이티브 API(4.7.2), 알림 예약, Todo 쓰기(행동은 여전히 고정 목록), 아이 이름·생일·사진 원본.
- 조건: 4.7 전체 준수, 실행 시간 한도(호출당 50ms, 초과 시 중단하고 기본 카드 표시), 메모리 한도, 모드별 데이터 동의 화면(4.7.3).
- 위험: 2.5.2 와의 긴장, 3.2.2(i), IAP 판매 가능 여부. Apple 에 사전 문의 없이 만들지 않는다.

T4 네이티브 코드 — 영구 금지
- 근거: 2.5.2, DPLA 3.3.1(B) 첫 문장, 코드 서명. 논의 대상이 아니다.

## 6. 우리 코드 변경안

현재 상태 (이 세션에서 저장소를 읽어 확인)
- 값의 흐름: tokens/tokens.json → scripts/tools/generate-tokens.js → DesignSystem/Tokens/DSColor.swift, DSFont.swift, DSDimension.swift (생성 파일) → Components → Views.
- DSColor 원시 역할은 UIColor 동적 공급자다: public static let inkBody = Color(uiColor: UIColor { trait in ... }). 다크, 고대비, 라이트 세 값을 trait 로 고른다. 고대비 분기가 이미 있다.
- 생성기 규칙: ink/icon/stroke 토큰은 highLight 가 없으면 생성이 실패한다. 별칭은 별칭을 가리킬 수 없다. hex 는 #RRGGBB 만.
- 칠: DSSurface 레시피(sectionCard, contentCard, memberCard, filterPanel 등)를 .dsSurface(_:) 가 그린다. DSSurface+Paint.swift 의 DSSurfaceModifier 가 유일한 칠 지점이고, @Environment(\.dsFelt) 로 펠트를 켜고 끈다. dsSurfaceProbe 로 테스트가 어떤 레시피가 그려졌는지 읽는다.
- 글자: .dsText(role, ink:) 하나. DSTextRole 11종, DSInk 10종. Dynamic Type 곡선은 DSTextRole.textStyle 이 정한다.
- 버튼: DSButtonPalette.paint(variant, state) 순수 함수.
- Views 65개 파일의 실측: DSColor 참조 102곳(42파일), DSSpacing 263곳(50파일), DSRadius 20곳, .dsText 114곳(40파일), .dsSurface 13곳(11파일). 숫자 리터럴 레이아웃 4곳 이상(첫 인자만 잡는 정규식이라 하한값), spacing: 숫자 36곳, 직접 글꼴 21곳, 직접 배경·그림자·도형 61곳. FeltDollViews.swift 는 직접 색 15곳(RGB 리터럴과 Color.pink, Color.white 포함, 린트 예외).
- 뜻: 색·간격·글자는 이미 역할 이름을 지난다. 화면이 직접 그리는 배경·도형 61곳과 .dsSurface 를 안 쓰는 화면이 모드가 닿지 않는 구멍이다.
- 제약 두 개: D-21(라이트 고정), D-36(메인 탭바는 시스템 TabView, 오너 지시. DSTabBar 는 남아 있지만 앱이 안 씀).
- SwiftLint 가 Components 안의 숫자·색·글꼴·배경 리터럴을 막는다(ds_component_raw_value, _raw_color, _raw_font, _raw_surface). Views 는 hex 색만 막는다(no_raw_hex_color_in_views).
- 테스트: DesignTokenRoleEquivalenceTests(역할별 hex 35개 고정), DSMetricTests(치수 44개 고정), DSComponentRenderTests(카탈로그 견본 크기 ±2px), 펠트 묶음, DSCatalog(견본 목록, DEBUG 전용).

변경 1: 호출부를 건드리지 않는 테마 간접층 (생성기 한 곳 수정)
- 문제: static let 은 실행 중에 바뀌지 않는다.
- 방법: generate-tokens.js 가 값 대신 "활성 테마 조회"를 내보낸다. 이름은 그대로라 Views 400여 곳과 Components 는 변경이 없다.
  - 색: public static let inkBody = Color(uiColor: UIColor { trait in DSThemeStore.palette.color(.inkBody, trait: trait) })
  - 치수: public static var card: CGFloat { DSThemeStore.metrics.radius(.card) }
  - 글꼴: public static var body: DSFontConfig { DSThemeStore.type.config(.body) }
- 함정 1, 굳어 버리는 값: 색은 UIColor 공급자가 그릴 때마다 풀리므로 괜찮다. 치수는 다르다. static let 에 담긴 치수는 처음 읽을 때 한 번 정해지고 .id 를 바꿔도 다시 읽히지 않는다. rg 로 센 결과 DSSurface.swift 의 static let 레시피 12개(page, sectionCard, contentCard, memberCard, group, filterPanel, divider, scrim, header, tabBar, dialog, tag), Edge.controlOutline, OnboardingLayout.controlMinHeight 가 대상이다. 이 14곳은 static var(계산 프로퍼티)로 손으로 바꾼다. 같은 실수를 막도록 "DS 치수를 static let 에 담지 않는다" SwiftLint 규칙을 같은 변경에 넣는다.
- 펠트 타일 캐시 자체는 안전하다. FeltTileKey 가 채움색, 반경, 붓 폭(픽셀)을 값으로 담으므로 테마가 바뀌면 키가 달라진다.
- 단 미리 굽기는 안전하지 않다 [접목 c1]. FeltPrewarm.swift 의 Run 키는 (scale, contrast) 뿐이다. 테마가 바뀌어도 같은 Run 으로 보고 다시 굽지 않는다. 그러면 새 테마의 첫 화면에서 메인 스레드 캐시 미스와 평면 자리표시가 보인다. Run 에 테마 id(revision)를 넣는다. Phase 0 항목이다.
- 함정 2, 동시성: 프로젝트는 SWIFT_VERSION 6.0 이다. UIColor 공급자와 static var 는 격리 밖에서 불리고, 펠트는 Task.detached 로 메인 밖에서 굽는다. [Arch] 가 @unchecked Sendable 과 nonisolated(unsafe) 를 막는다. 그래서 DSThemeStore 를 @MainActor 로 둘 수 없다. 불변 Sendable 스냅숏을 잠금으로 감싼다(OSAllocatedUnfairLock, iOS 16 이상). 읽기는 어디서나, 쓰기는 App/ 의 한 곳에서만 한다.
- 다시 그리기: 테마를 바꾸면 RootView 에 .id(theme.revision) 을 바꿔 뷰 트리를 다시 만든다. 전환은 설정 화면에서만 일어나므로 내비게이션 초기화는 감수한다.
- 더 나은 후보(검증 필요): iOS 17 의 UITraitDefinition 으로 테마 개정 번호를 커스텀 trait 에 실으면 UIColor 공급자가 자동으로 다시 풀린다. SwiftUI Color(uiColor:) 가 커스텀 trait 변화에 반응하는지는 UNVERIFIED 이고 Phase 0 의 실험 항목이다. 안 되면 .id 방식으로 간다.
- 새 타입 (Sources/DesignSystem/Theme/)
  - enum DSColorRole: String, CaseIterable, Sendable { case inkHeading, inkBody, inkSecondary, fillPrimary, surfacePage, strokeControl /* 생성 */ }
  - struct DSColorTriple: Equatable, Sendable { let light: DSRGB; let dark: DSRGB; let highContrast: DSRGB }
  - struct DSPalette: Sendable { func color(_ role: DSColorRole, trait: UITraitCollection) -> UIColor }
  - struct DSMetrics: Sendable { func radius(_ r: DSRadiusRole) -> CGFloat; func spacing(_ s: DSSpacingStep) -> CGFloat }
  - struct DSTypeScale: Sendable { func config(_ role: DSTextRole) -> DSFontConfig }
  - struct DSTheme: Sendable, Identifiable { let id: ModID; let revision: Int; let palette: DSPalette; let metrics: DSMetrics; let type: DSTypeScale; let language: DSSurfaceLanguage; let scheme: DSSchemeSupport }
  - enum DSThemeStore { private static let state = OSAllocatedUnfairLock(initialState: DSTheme.fallback); static var current: DSTheme { state.withLock { $0 } }; @MainActor static func activate(_ theme: DSTheme) }
- DSTheme 에는 공개 init 이 없다. ValidatedMod 에서만 만들 수 있다(변경 4). "검증 안 된 테마가 화면에 닿는 상태"를 타입으로 없앤다.
- DSThemeStore 는 표시 상태만 가진다. AGENTS.md 의 "DesignSystem 에 화면별 비즈니스 상태를 넣지 않는다"와 충돌하지 않는다. 활성화 호출은 App/(ParentodoApp, RootView)에서만 한다.

변경 2: DSSurface 를 "역할"과 "칠"로 나눈다
- 지금은 DSSurface.sectionCard 가 모양·색·펠트 폭·그림자를 한 값에 담는다. 이것을 화면이 말하는 역할과 테마가 정하는 칠로 가른다.
  - enum DSSurfaceRole: String, CaseIterable, Sendable { case page, sectionCard, contentCard, memberCard, group, filterPanel, divider, scrim, header, tabBar, dialog, tag /* DSSurface.swift 의 static let 레시피 12개 그대로 */ }
  - enum DSPainter: Equatable, Sendable { case felt(brush: FeltSurface.Brush, width: CGFloat), flat, outline(width: CGFloat), soft(depth: CGFloat), glass(tint: DSColorRole?), pixel(step: CGFloat) }
  - struct DSSurfaceSpec: Equatable, Sendable { let shape: DSSurface.Shape; let fill: DSColorRole?; let painter: DSPainter; let shadow: DSShadowRole? }
  - struct DSSurfaceLanguage: Sendable { func spec(for role: DSSurfaceRole) -> DSSurfaceSpec; func buttonPaint(_ v: DSButton.Variant, _ s: DSControlState) -> DSButtonPaint }
- 매개변수가 있는 레시피 12개(childCount, avatar, actionBar, backCircle, addCircle, toggleTrack, thumbnail, checkCircle, optionChip, segmentCell, field, capsule)는 "컨트롤 역할 + 상태"로 같은 표에 올린다. 상태 조합이 많으므로 Phase 1 에서 한다.
- 호출부 .dsSurface(.sectionCard) 는 그대로 둔다. DSSurface 의 static 레시피가 역할을 감싸는 얇은 값이 된다.
- DSSurfaceModifier 는 지금 if felt == .on 분기를 switch painter 로 바꾼다. DSFelt 환경값은 사라지고 "flat 페인터를 쓰는 테마"가 그 자리를 대신한다. 비교 캡처용 .dsFelt(.off) 호출부는 같은 변경에서 옮기고 지운다.
- DSButtonPalette.paint 는 기본 테마의 표가 되고, 테마가 덮어쓸 수 있는 DSSurfaceLanguage.buttonPaint 로 올라간다. D-29, D-35, D-25, D-01 결정은 기본 모드의 값으로 남는다.
- glass 페인터는 iOS 26 이상에서 시스템 유리 효과, 그 아래에서는 Material 로 떨어진다. 투명도 줄이기 설정이 켜지면 flat 으로 그린다.

변경 3: Views 의 구멍을 래칫으로 줄인다
- 새 SwiftLint 규칙 세 개를 Views 에 건다: view_raw_surface(.background/.shadow/RoundedRectangle 직접 사용), view_raw_font(.font( 직접 사용), view_raw_spacing(spacing: 숫자).
- 시작 기준선은 파일별 실측으로 잡는다 [접목 c4]: .opacity 숫자 9곳(Splash/StartView 2, Auth/LoginSheet 1, Shared/GuideTodoTitlePreview 2, Shared/SharedComponents 1, Shared/FeltDollViews 2, Setting/DebugNotificationsView 1), .frame 숫자 4곳, .font(.x) 21곳, .foregroundStyle(.semantic) 7곳. 좁은 정규식의 하한값이다.
- 지금 있는 위반(61, 21, 36)은 scripts/verify/arch-ratchet-baseline.json 과 같은 방식의 기준선에 파일별 개수로 적고, 줄어드는 방향으로만 바뀌게 한다. 저장소가 이미 쓰는 방식이다.
- FeltDollViews.swift 의 직접 색 15곳은 삽화다. 삽화는 테마 대상이 아니라고 문서에 적고 예외로 남긴다.
- 메인 탭바: MainTabView 가 theme.language.chrome.tabBar 를 읽어 system(TabView 그대로) 또는 custom(DSTabBar)을 고른다. 기본 모드는 D-36 대로 system 이다.
- D-21: 테마가 scheme(light, dark, both)을 선언하고 RootView 가 preferredColorScheme 을 건다. 기본 모드는 light 고정 그대로다. 생성기가 이미 dark 값을 내보내므로 형식 변경은 없다.

변경 4: Mods 모듈 (Sources/Mods/, Foundation + CryptoKit 만 import)
  - struct ModID: Hashable, Sendable, Codable { let rawValue: String }          // "parentodo.felt", "u_ab12.pastel-night"
  - struct ModAPIVersion: Comparable, Sendable, Codable { let major: Int; let minor: Int }
  - enum ModTier: Int, Codable, Sendable { case tokens = 0, language = 1, layout = 2 }
  - struct ModManifest: Codable, Sendable { let id: ModID; let version: String; let api: ModAPIVersion; let tier: ModTier; let name: [String: String]; let author: String; let scheme: String; let contentHash: String }
  - struct ModPackage: Sendable { let manifest: ModManifest; let files: [String: Data] }              // 디스크·네트워크에서 온 그대로
  - struct ModSignature: Sendable { let keyID: String; let ed25519: Data }
  - enum ModRejection: Error, Equatable, Sendable { case badSignature, unsupportedAPI(ModAPIVersion), schema(path: String), contrast(role: String, against: String, ratio: Double), sizeLimit(String), missingRequiredNode(slot: String, node: String), revoked }
  - struct ValidatedMod: Sendable { let manifest: ModManifest; let theme: DSTheme; let warnings: [ModWarning] }   // init 은 fileprivate
  - enum ModValidator { static func validate(_ p: ModPackage, signature: ModSignature?, trust: ModTrustRoots, limits: ModLimits) -> Result<ValidatedMod, ModRejection> }
  - enum ModOrigin: Sendable { case bundled, catalog(ModSignature), localDraft }
- 경계에서 한 번 파싱하고 안에서는 믿는다. ModPackage 는 바깥 세계의 값, ValidatedMod 는 안쪽 세계의 값이다.
- 기본 디자인도 이 길을 지난다. 빌드 때 tokens/tokens.json 과 기본 language.json 을 Resources/Mods/parentodo.felt/ 로 복사하고 앱 시작 시 ModValidator 로 읽는다. 생성 파일의 값은 "검증 실패 시 안전 기본값"으로만 남는다. 기본 모드가 특권 경로를 쓰지 않는다는 것이 API 가 충분하다는 증거가 된다.
- 예외 하나 [종합 시 추가]: 대비 검사만은 기본 모드에 다르게 돈다. ModValidator 는 번들 안의 parentodo.felt 에 대해 token-contrast-baseline.json 을 읽고 "기준선보다 나빠지지 않았는가"만 본다(지금 빌드 검사와 같은 래칫). 다른 모든 모드는 엄격 기준이다. 스키마·크기·고대비 값 필수 검사는 기본 모드도 똑같이 지난다. 이 예외는 결정 11 의 A(기본 모드를 고침)가 끝나면 지운다.
- 레이어
  - Repositories/ModCatalogRepository.swift: protocol ModCatalogRepositoryProtocol { func list(page: ModPageToken?) async throws -> ModCatalogPage; func download(_ id: ModID, version: String) async throws -> (ModPackage, ModSignature); func revocations() async throws -> Set<ModID> }. Firebase 어댑터는 여기만.
  - Repositories/ModLibraryRepository.swift: 설치된 패키지의 디스크 저장(Application Support/Mods/<id>/<version>/). 내용 해시로 무결성 확인.
  - ViewModels/ModGalleryViewModel.swift, ViewModels/ModSettingsViewModel.swift: @Observable. init 은 Repository 프로토콜과 공유 상태만 받는다.
  - Views/Mods/ModGalleryView.swift, ModDetailView.swift, ModKeepOrRevertBar.swift: 항상 안전 팔레트로 그린다.
  - App/ModActivationCoordinator.swift: 시작 시 선택된 모드 로드, 실패 복귀, DSThemeStore.activate 호출.
- 새 [Arch] 규칙 (ArchitectureRules 와 scripts/verify 에 추가)
  - MODS_PURE: Sources/Mods/ 와 Sources/DesignSystem/ 은 Store, Repositories, ViewModels, Firebase 를 import 하거나 참조하지 않는다.
  - MODELS_NO_MODS: Sources/Models/, Sources/Store/, RescheduleCoordinator* 는 Mods 타입을 참조하지 않는다. 일정 로직이 테마를 알 수 없게 한다.
  - MOD_ACTION_CLOSED: T2 행동 enum 에 case 를 추가하면 대응 ViewModel intent 가 없을 때 컴파일이 실패한다(전수 switch).
- T2 를 위한 표시 모델 (Phase 4, ViewModels/ 에 둔다)
  - struct TodoRowDisplay: Sendable { let id: String; let title: String; let dateText: String; let memberLabel: String?; let isCompleted: Bool; let isOverdue: Bool; let tags: [String] }
  - enum ModAction: String, CaseIterable, Sendable { case complete, expand, openScheduleEdit, openEdit, archive, toggleSelect }
  - 표시 모델에는 Date, window_start/window_end, Member ID, 생일이 없다. 모드가 날짜 계산을 다시 할 재료를 주지 않는다. AGENTS.md 의 "body 안에서 변환 금지, ViewModel 로 올린다" 규칙과 같은 방향이다.

Figma 규칙이 바뀌는 방식
- 지금: 화면은 Figma 와 같아야 하고, 앱에만 있는 것은 지운다.
- 바꿀 문장(안): "Figma 는 (1) 기본 모드 parentodo.felt 의 생김새와 (2) 모든 모드에 공통인 화면 구조(어떤 정보와 행동이 어느 화면에 있는가)의 기준이다. 다른 모드의 생김새는 모드 API 계약과 적합성 테스트가 기준이다."
- docs/policies/design/figma-validation-protocol.md: 비교 조건에 "활성 모드 = parentodo.felt"를 추가한다. 캡처 파일 이름에 모드 ID 를 넣는다.
- docs/figma-sync/ds-designer-handoff-2026-11-17.md 의 질문 2(Figma Variables 사용 여부)가 중요해진다. Variables 를 쓰면 Variables → 모드 tokens.json 내보내기가 디자이너의 모드 제작 경로가 된다.
- 디자이너에게 좋은 점: 모드는 JSON 이다. 디자이너의 에이전트가 Swift 를 고치는 대신 모드 파일을 고치면, 실수는 검증기가 설치 전에 막는다. "디자이너 에이전트의 실수를 구조로 막는다"는 기존 방침과 맞는다.
- 정책·AGENTS.md 변경은 독립 리뷰 영수증 대상이다.

테스트가 바뀌는 방식
- 유지: DesignTokenRoleEquivalenceTests, DSMetricTests, DSPaletteDecisionTests 는 "기본 모드의 값" 테스트로 남는다. 테스트를 지우거나 이름을 바꾸지 않는다. Phase 0 의 변경은 기본 모드에서 값이 같아야 하므로 기대값 수정이 0건이어야 한다. 0건이 아니면 리팩터링이 틀린 것이다.
- 새 테스트 (parentodo-ios/ParentodoTests/)
  - ModValidatorTests: 고정 픽스처(대비 미달, highLight 누락, 서명 불일치, 한도 초과, 알 수 없는 API 판)가 각각 정확한 ModRejection 으로 거부된다.
  - ModValidatorFuzzTests: 시드 고정 난수로 깨진 JSON 수천 개를 넣어도 크래시가 없고 Result 만 돌아온다.
  - ModConformanceRenderTests: DSCatalog.all × 번들 모드 전부. 검사: 모든 견본이 그려진다, 터치 영역 44pt 이상(DSHitAreaTests 재사용), 가장 큰 Dynamic Type 에서 글자가 잘리지 않는다(DSControlScalingTests 재사용), dsSurfaceProbe 가 본 모든 역할에 칠이 있다.
  - 적합성 렌더는 세로와 가로 좌·우, 세 방향 크기에서 돈다. 제품이 지원하는 방향 전부다.
  - ModActivationTests: 활성화 표시가 남은 채 두 번 시작하면 기본 모드로 돌아간다.
  - ScheduleShiftUnderModTests: FormalTraceReplayTests 를 다른 모드가 활성인 상태로 한 번 더 돌린다. 결과가 같아야 한다. 무결성이 테마와 무관하다는 것을 기계로 보인다.
- FixedStructureScreenTests [접목 c3]: 일정 이동 확인, 삭제, 동의 화면의 접근성 트리(식별자와 순서)가 모든 번들 모드에서 같다.
- 바뀌는 기존 테스트 지도 [접목 c1]: DSSurface 의 .fill·.edge 를 단언하는 곳은 DSChromeLayoutTests(101~108행), DSSurfaceTests, DSControlSurfaceTests 다. dsFelt·DSFelt 를 쓰는 테스트 파일은 9개다(LayoutMarginInvariantTests, DSMetricTests, DSSurfaceTests, VerticalBarSafeAreaTests, BottomSheetSideInsetTests, DSChromeDecisionTests, HomeSectionCardWidthTests, DSCaptureExport, FeltSurfaceScrollPerfTests). Phase 1 의 DSFelt 흡수 때 이 파일들은 호출 모양만 바뀌고 기대값은 그대로다. 테스트를 지우거나 이름을 바꾸지 않으므로 테스트 파일 변경은 self 영수증 범위다. 같은 머지의 Sources 변경은 독립 영수증이 필요하다.
- 검증기 이중 구현 문제: 기기(Swift)와 제출 파이프라인(Node)이 같은 규칙을 가져야 한다. 저장소가 TLA+ 추적을 Swift 와 Node 양쪽에서 재생하는 방식을 그대로 쓴다. 공유 픽스처 묶음(통과·거부 패키지와 기대 결과)을 양쪽이 돌린다.
- DSCatalog 는 지금 DEBUG 전용이다. 갤러리 미리보기와 적합성 검사에 쓰려면 견본 일부를 릴리스 빌드에 넣어야 한다. 넣는 범위는 Phase 1 에서 정한다.
- UI 테스트: 한 흐름으로 "설정 → 모드 바꾸기 → 유지 → 홈에서 Todo 완료 → 기본으로 되돌리기". 식별자가 모드와 무관하므로 기존 흐름 테스트는 그대로다.

## 7. 안전장치

설치 전 (ModValidator)
- 서명: 카탈로그 모드는 서버가 매니페스트 해시에 Ed25519 서명을 붙인다. 앱은 고정된 공개 키로 확인한다(CryptoKit). 키 교체를 위해 키 ID 를 둔다.
- 대비: 글자 역할(ink.*)과 그 글자가 놓이는 모든 표면 역할 쌍의 대비를 계산한다. 본문 4.5:1, 큰 글자와 아이콘·선 3:1. 쌍 목록은 지금 있는 scripts/tools/token-contrast-pairs.json 하나를 Swift 검증기와 Node 검증기가 같이 쓴다.
- 검사 범위는 모드가 선언한 외관뿐이다 [접목 c1]. dark 를 선언하지 않은 모드는 다크 쌍을 검사하지 않고 라이트로만 적용한다. 고대비 값(highLight)은 늘 검사한다.
- 기본 모드는 예외 경로다 [접목 c1]. 기본 모드는 지금 28쌍이 미달이다(라이트 글자 쌍 예: ink.body 가 fill.tag 위 4.4, surface.hero 위 4.19. 라이트 글자 아닌 쌍 예: stroke.control 이 surface.page 위 1.07). 기본 모드는 지금처럼 token-contrast-baseline.json 래칫으로 관리하고 개선만 허용한다. 커뮤니티 모드에는 이 예외가 없다. 그래서 "기본 모드를 복사해 시작한 모드"가 거부되는 문제가 생긴다. 결정 11 에서 푼다.
  - 미달이면 거부하고 이유(역할 쌍, 비율)를 보여 준다. 자동 보정은 하지 않는다 [접목 c1]. 자동 보정을 하면 같은 검증기를 지나는 기본 모드의 값이 바뀌어 Phase 0 증명 1(기대값 수정 0건)이 깨진다. 편집기는 "기준을 맞춘 색 제안"을 보여 줄 수 있지만, 고르는 것은 창작자다.
  - highLight 값은 지금 생성기 규칙대로 필수다. 고대비 모드도 같은 4.5:1, 3:1 기준이다(scripts/tools/token-contrast-pairs.json 의 modes: light, dark, high).
- 글자: 모드는 기준 크기만 정한다. 확대는 지금처럼 DSTextRole.textStyle 과 UIFontMetrics 가 한다. 모드는 Dynamic Type 을 끌 수 없다.
- 터치: 최소 44pt 는 DSHitArea 가 강제한다. 모드 값과 무관하다.
- 움직임·투명도: 동작 줄이기, 투명도 줄이기 설정을 페인터가 읽는다. 모드가 무시할 수 없다.
- 크기 한도: 패키지 2MB, 이미지 한 변 1024px, 파일 32개, JSON 깊이 16.
- 자산 형식: PNG 와 제한된 벡터만. SVG 는 스크립트·외부 참조를 품을 수 있어 자체 경로 형식으로 바꿔 받는다. 글꼴 파일은 초기에는 받지 않는다(번들 글꼴과 시스템 글꼴 중 선택). 근거: 글꼴 파서는 공격면이고 라이선스 검수가 필요하다.

적용 시
- 유지 확인: 새 모드를 적용하면 화면 위에 "이 디자인을 유지할까요? 15초 뒤 원래대로" 막대가 뜬다. 누르지 않으면 되돌린다. 화면이 안 보이거나 버튼을 못 누르는 모드는 저절로 풀린다. 막대는 안전 팔레트로 그린다.
- 실행 실패 복귀: 적용 직전에 UserDefaults 에 pendingModActivation 을 쓰고, 첫 화면이 뜨고 5초 뒤 지운다. 표시가 남은 채 시작이 두 번 이어지면 기본 모드로 돌아가고 그 모드 판을 격리한다.
- 탈출구 둘: 설정의 "기본 디자인으로" 버튼(안전 팔레트 화면), 그리고 앱 아이콘 길게 누르기 메뉴와 Siri 의 "Parentodo 기본 디자인으로"(기존 AppIntents 구조에 추가). 앱 화면이 완전히 망가져도 밖에서 되돌릴 수 있다.
- 원격 철회: 서명된 철회 목록을 시작 때와 하루 한 번 받는다. 철회된 모드는 다음 시작에 기본으로 바뀌고 사유를 보여 준다.
- 실패의 종류가 좁다: T0~T2 에는 모드 코드가 없다. 크래시가 난다면 우리 렌더러의 버그다. 그래서 퍼즈 테스트와 값 범위 자르기가 주 방어선이다.

성능 예산
- 모드 해석(JSON → DSTheme): 메인 스레드 밖에서 50ms 이내(iPhone 12 기준, 측정 전 목표치).
- 펠트 페인터: 타일 래스터는 지금처럼 캐시한다. 모드가 붓 폭을 바꾸면 타일 종류가 늘어난다. 모드당 타일 종류 수에 한도(예: 24)를 둔다. FeltPrewarm 을 모드 기준으로 다시 돌린다.
- 스크롤: FeltSurfaceScrollPerfTests 를 번들 모드마다 돌린다. D-28 표에 "실기기 스크롤 미측정"이라고 적혀 있으므로 기본 모드의 실기기 수치를 먼저 잰다. 그 수치가 다른 모드의 기준선이다.
- T2: 슬롯당 노드 64개. 홈 목록 100행에서 프레임 누락 없음을 XCTest 지표로 확인한다.

버전 있는 모드 API
- ModAPIVersion(major, minor). 앱은 지원 범위를 선언한다(예: 1.0~1.3).
- minor 는 추가만 한다. 새 역할이 생기면 옛 모드는 그 역할에 기본 모드 값을 받는다. 모르는 키는 무시하고 경고로 남긴다.
- major 는 깨는 변경이다. 앱은 직전 major 를 최소 12개월 읽는다. 서버가 옛 모드를 새 형식으로 자동 변환할 수 있으면 변환하고 다시 서명한다.
- DesignSystem/Tokens/VERSION(지금 0.1.0)을 토큰 스키마 판으로 쓴다. 1.0 으로 올리는 것이 "모드 API 공개" 시점이다.
- 역할 이름을 바꾸거나 지우는 변경은 지금도 42개 파일 컴파일 오류를 낸다(인계 문서). 앞으로는 여기에 "모드 호환성 깨짐"이 더해진다. 역할 이름은 Phase 1 끝에 한 번 정리하고 얼린다. 옛 별칭(surface.*.default.color 등, 앱 코드가 안 씀)은 얼리기 전에 지운다.

아이 데이터 접근
- T0, T1: 데이터 접근 없음. 형식상 불가능하다.
- T2: 필드 이름만 안다. 값은 기기 밖으로 나갈 길이 없다(URL 금지, 스크립트 없음).
- 갤러리 미리보기와 스크린샷: 실제 가족 데이터로 만들지 않는다. HardcodedSampleData 의 견본 가족으로 서버 또는 CI 가 렌더한다. 창작자가 올린 스크린샷은 받지 않는다(가짜 스크린샷과 이미지 검수 부담을 함께 없앤다).
- 창작자 계정: 가족 문서와 분리된 공개 프로필 문서. 표시 이름만. 가족 ID, 아이 정보와 연결되는 필드를 공개 문서에 두지 않는다. Firestore Rules 로 강제하고 Rules 테스트를 붙인다.
- 분석: "어떤 모드를 쓰는가"는 사용자 단위 이벤트다. 아이 정보와 묶지 않는다.
- T3 를 연다면: 모드별·항목별 동의(4.7.3), 아이 이름은 "첫째" 같은 대체 라벨로만 전달.

## 8. 마켓플레이스·수익

배포 구조
- 목록: Firestore 컬렉션 mods(공개 읽기, 쓰기는 Functions 만). 파일: Cloud Storage 의 내용 주소 경로. 다운로드는 클라이언트 읽기, 제출·승인·서명은 Functions. "퍼지 일정 로직만 Functions"라는 기존 방침의 예외가 된다. 서명 키가 서버에만 있어야 하기 때문이다. 방침 문서에 예외로 적는다.
- 링크: parentodo 도메인의 유니버설 링크 /mods/<id>. 공유와 4.7.4 식 목록 요구를 함께 만족한다.
- 개인 초안: 기기 안 편집기로 만든 모드는 서명 없이 본인 기기에서만 쓴다. 공유하려면 제출을 거친다. Family 안 공유도 같은 길이다.

검수 흐름 (Phase 3)
- 1단계 자동: Node 검증기(기기와 같은 픽스처로 동치 확인), 적합성 렌더, 이름·설명 금칙어, 이미지 자동 분류.
- 적합성 렌더는 어디서 도나 [접목 c1]: DSCatalog 는 #if DEBUG 안에 있고(DSCatalog.swift 1행), Cloud Function(Node)은 SwiftUI 를 그릴 수 없다. 그래서 렌더는 Mac 시뮬레이터의 대기열 테스트(DSCaptureExport 와 같은 방식)가 맡는다. 검수 대기열의 패키지를 받아 PNG 를 Storage 에 올린다. 빌드 Mac 의 게이트와 겹치지 않게 대기열로 돌린다. 비용 약 1주(추정), Phase 3 에 넣는다.
- 2단계 사람: 초기에는 전부 사람이 승인한다. 운영 도구는 GLOSSARY 의 Parentodo Admin 에 "모드 검수" 섹션으로 둔다.
- 3단계 사후: 신고 버튼, 창작자 차단, 철회 목록, 공개 연락처(1.2 의 네 항목).
- 연령: 1.2.1(a) 대응으로 모드마다 등급 필드를 두고, 앱 등급을 넘는 것은 게시하지 않는다. 연령 확인 장치(Declared Age Range API 등)가 추가로 필요한지는 Phase 3 제출 전에 확인한다.
- 상표·저작권: "Liquid Glass", "Material" 같은 타사 이름과 캐릭터 그림을 쓴 모드가 올 것이다(5.2.1). 이름 규칙과 DMCA 식 신고·삭제 절차가 필요하다. 법률 검토 UNVERIFIED.

결제와 창작자 몫
- Phase 3 까지는 전부 무료로 간다. 이유: 결제를 붙이면 세금, 환불, 지급, 약관이 한꺼번에 온다. 모드가 실제로 쓰이는지 먼저 본다.
- 유료화 선택지 (10번 결정 2)
  - 팁: IAP 소모성 항목으로 창작자에게 팁. 3.1.1 이 명시적으로 허용한다.
  - 모드별 판매: 가격대별 IAP 비소모성 항목 몇 개에 모드를 대응시킨다. 모드마다 IAP 상품을 만들 수 없기 때문이다. Advanced Commerce API 가 이 문제의 Apple 쪽 해법으로 보이나 접근 승인이 필요하다(Mini Apps 페이지 조회 내용).
  - 구독: "모든 모드 이용" 구독의 수익을 사용량으로 나눈다.
- 돈의 흐름 예시(가정값): 가격 1.99달러, Apple 15%(Small Business Program 조건 충족 시) → 1.69달러. 창작자 70% 면 1.18달러, 우리 0.51달러. 창작자 비율은 오너 결정이다.
- 지급: 우리가 창작자에게 돈을 보내는 주체가 된다. 지급 대행(예: Stripe Connect), 미국 세무 보고, 국가별 제한이 따른다. 모두 UNVERIFIED, 법률·세무 확인 필요.
- 창작자 연령: 만 18세 이상만 제출·수익. 부모용 앱이므로 자연스러운 조건이다.

법률 항목 (모두 전문가 확인 필요)
- 창작자 약관(라이선스 부여, 철회 권한, 수익 조건), 콘텐츠 정책, 개인정보처리방침 개정(공개 프로필 수집 항목), COPPA·GDPR 관점에서 "아이 데이터는 모드에 가지 않는다"는 문장의 근거 자료(7번).

## 9. 단계별 계획

비용 단위는 "에이전트 작업일"(오너 검토 시간 제외)이다. 측정이 아니라 추정이다. 근거는 변경 파일 수와 기존 테스트 구조다.

Phase 0: 간접층 증명 (4~6일 추정, 앱 출시 없음)
- 첫날: 스파이크. Home 하나를 두 번째 테마로 그리고 UITraitDefinition 방식이 되는지 정한다(증명 7).
- 범위: generate-tokens.js 가 조회형 코드를 내보냄. DSTheme, DSThemeStore, DSPalette. 번들 패키지 두 개(parentodo.felt = 현재 값 그대로, parentodo.plain = 펠트 없는 flat + 다른 팔레트). ModValidator 의 스키마·대비 검사만. 디버그 설정 화면의 전환 스위치. 치수를 담은 static let 14곳을 static var 로. 잠금 기반 DSThemeStore.
- 하지 않는 것: 네트워크, 서명, 갤러리, T1 전체, 릴리스 노출.
- 증명 1: 기존 단위·렌더 테스트가 기대값 수정 0건으로 통과한다(parentodo.felt 가 지금과 같다는 뜻).
- 증명 2: ModConformanceRenderTests 가 parentodo.plain 으로 DSCatalog 전체를 통과한다.
- 증명 3: 대비 미달 픽스처가 ModRejection.contrast 로 거부된다.
- 증명 4: 시뮬레이터에서 전환하는 녹화(record-proof.sh). 홈, 새 Todo, 설정 세 화면에서 모드가 닿지 않는 곳의 목록이 나온다. 이 목록이 Phase 1 의 작업량이다.
- 증명 5: 테마를 왕복 전환(felt → plain → felt)한 뒤 DSSurfaceTests 와 DSMetricTests 가 통과한다. 굳은 값이 남지 않았다는 뜻이다. 테스트 실행 순서와 무관해야 한다.
- 증명 6: 새 코드가 Swift 6 에서 탈출구(@unchecked Sendable, nonisolated(unsafe), @preconcurrency) 없이 컴파일되고 arch-ratchet-baseline.json 의 숫자가 늘지 않는다.
- 증명 7: UITraitDefinition 실험의 결과(되면 .id 재구성을 없앰, 안 되면 기록하고 닫음). 이 실험을 첫날 스파이크로 한다 [접목 c4]: 화면 하나(Home)를 두 번째 테마로 그리고 레이아웃 크기가 같은지 본다. 생성기를 바꾸기 전에 간접층 방식이 정해진다.
- 증명 8: 테마를 바꾼 뒤 FeltPrewarm 이 새 테마로 다시 굽는다(Run 키에 테마 revision) [접목 c1]. 이 Run 키 수정은 Phase 0 범위다.
- 증명 9: 기본 모드는 대비 래칫 예외 경로로 통과한다. 기본 모드와 같은 값을 가진 비기본 픽스처는 ModRejection.contrast 로 거부된다. Phase 0 은 이 엄격 기본값으로 가고 오너 결정이 필요 없다. 결정 11 이 나중에 이 규칙을 바꿀 수 있다.
- 멈춤 조건: 증명 1 에서 기대값을 고쳐야 한다면 설계를 다시 본다.

Phase 1: 번들 디자인 언어 (2~3주, App Store 출시 가능, Apple 위험 없음)
- 범위: DSSurfaceRole/DSPainter 분리, 페인터 4종(felt, flat, outline, glass), Views 래칫 규칙 3개와 구멍 메우기, 탭바·다크 선택, 설정의 "디자인" 화면, 유지 확인 막대, 실행 실패 복귀, 번들 모드 3~4개.
- 증명: 번들 모드 전부에서 적합성 테스트 통과. UI 흐름 테스트 통과. 다른 모드 활성 상태에서 FormalTraceReplayTests 결과 동일. 기본 모드의 Figma 비교 결과가 Phase 0 이전과 같다.
- 얻는 것: 사용자가 디자인을 고르는 앱. 모드가 실제로 쓰이는지 측정할 수 있다(모드 변경률, 유지율).
- 결정 관문: 기본 모드가 아닌 것을 고르는 사용자가 적으면 Phase 2 이후를 다시 판단한다.

Phase 2: 원격 모드 v1, 우리만 게시 (3~4주, Apple 위험 낮음)
- 범위: 패키지 형식 1.0 확정과 역할 이름 동결, 서명, ModCatalogRepository, 갤러리 화면, 철회 목록, 기기 안 편집기(색·모양·페인터 선택), 유니버설 링크, 심사 메모 작성.
- 증명: 앱 업데이트 없이 새 모드가 갤러리에 뜨고 적용된다. 변조한 패키지는 badSignature 로 거부된다. 철회한 모드는 다음 시작에 풀린다. Swift 와 Node 검증기가 공유 픽스처에서 같은 결과를 낸다.
- Apple 확인: 이 단계의 제출이 "원격 테마 데이터"에 대한 첫 심사다. 심사 메모에 2.5.2 관점의 설명(실행 코드 없음, 네이티브 렌더러가 읽는 설정값)을 적는다.

Phase 3: 사용자 제출 (4~6주 + 법률, Apple 위험 중간)
- 범위: 창작자 프로필, 제출 흐름, 자동 검수, Parentodo Admin 의 모드 검수, 신고·차단·연락처, 약관. 무료만.
- 증명: 제출부터 게시까지의 흐름을 에뮬레이터에서 끝까지 돌리는 테스트. 신고 → 철회 → 기기에서 풀림까지의 시간 측정. Rules 테스트로 공개 문서에 가족 정보가 없음을 확인.
- 관문: 3.2.2(i) 해석 위험을 오너가 받아들인 뒤 시작한다.

Phase 4: T2 배치 슬롯 (6~8주)
- 범위: 표시 모델, 슬롯 렌더러, ModAction, todoRow 와 homeSection 부터.
- 시작 전: 서버 주도 UI 선례 원문을 조회해 3번의 UNVERIFIED 를 푼다.
- 증명: 기본 홈 행(TodoItemRowFigma)을 T2 JSON 으로 다시 표현해 렌더 결과가 같다. 필수 노드가 빠진 배치는 거부된다. 홈 100행 스크롤 지표.

Phase 5: 결정 관문 — T3 와 유료화
- T3: Apple 에 사전 문의(App Review 문의 또는 Mini Apps Partner Program 신청 과정)에서 답을 받은 뒤에만 설계한다.
- 유료화: 무료 단계의 사용량 수치와 법률·세무 확인 뒤에 정한다.

## 10. 오너 결정 사항

- 결정 1: 어디까지 여는가
  - A. T1 까지, 번들만(Phase 1 에서 멈춤). 비용 약 3~4주. Apple 위험 없음. "마켓"은 없다.
  - B. T1 까지 + 원격·사용자 제출(Phase 3). 누적 약 10~14주 + 법률. 3.2.2(i) 와 1.2 운영 부담. 오너가 말한 "틀을 마켓에 올리고 고른다"가 여기서 이뤄진다. 권장.
  - C. T2 까지(Phase 4). 누적 약 16~22주. 배치까지 바뀐다.
  - D. T3 까지. 기간 미정. 2.5.2·4.7 위험이 가장 크고 거부되면 되돌릴 비용이 크다. 지금은 권하지 않는다.
- 결정 2: 돈
  - A. 계속 무료. 비용 0. 창작자 유인은 명성뿐.
  - B. 팁(IAP 소모성). 약 2~3주 + 지급·세무 준비. 가장 단순한 수익 공유.
  - C. 모드별 판매. 약 4~6주 + Advanced Commerce API 승인 변수.
  - D. 구독 묶음. 약 4~6주. 분배 규칙을 설계해야 한다.
  - 권장: Phase 3 까지 A, 그 뒤 수치를 보고 B.
- 결정 3: 제출 개방 폭
  - A. 초대받은 창작자만(디자이너, 지인). 추가 개발 약 1주(초대 코드와 권한). 운영 주 1시간 이하(추정). 1.2 의무는 그대로다.
  - B. 누구나, 전수 사람 검수. 추가 개발 약 2~3주(가입, 남용 방지, 검수 대기열). 운영은 모드 1건당 5~10분(추정)이 계속 든다.
  - 권장: A 로 시작해 B 로.
- 결정 4: 모드 선택의 단위
  - A. 사용자(부모)마다. 엄마와 아빠가 다른 디자인을 쓴다. 약 1~2일(사용자 문서 필드 하나). 권장.
  - B. 가족마다. 가족 문서에 선택을 저장한다. 약 1주(Rules, 동기화, 한쪽이 바꿨을 때의 안내 화면). 합의 문제가 생긴다.
- 결정 5: Figma 규칙
  - A. 개정안(6번의 문장) 승인. 문서 3개 수정, 약 반나절 + 독립 리뷰 영수증. 권장.
  - B. 현행 유지, 모든 번들 모드를 Figma 에 먼저 그린다. 모드 1개당 디자이너 작업 수일(추정). 사용자 제출 모드와는 양립하지 않는다.
  - 승인이 없으면 Phase 1 의 번들 모드도 "앱에만 있는 것"이 되어 규칙 위반이다.
- 결정 6: 다크 모드(D-21)
  - A. 모드가 다크를 선언할 수 있게 하고 기본 모드는 라이트 고정 유지. 약 2~3일(preferredColorScheme 분기, 다크 대비 검사). 권장.
  - B. 기본 모드에도 다크를 넣는다. A 에 더해 디자이너가 다크 값을 확정해야 하고(지금 값은 생성되지만 검수된 적 없음) 전 화면 캡처 검수 약 1~2주.
  - C. 다크 불허. 비용 0. 가장 흔할 모드 요청을 막게 된다(추론).
- 결정 7: 메인 탭바(D-36)
  - A. 모드가 system 과 custom 중 고른다. 약 3~5일(MainTabView 분기, DSTabBar 재연결, 루트 대화상자 동안 숨김 처리, UI 테스트의 탭 식별자 확인).
  - B. 불허. 비용 0. 탭바는 모든 모드에서 시스템 유리이고, 유리가 아닌 디자인 언어에서는 탭바만 어긋나 보인다.
  - 권장: A. 단 기본 모드는 오너 지시대로 system 유지.
- 결정 8: "말로 만드는 디자인". 사용자가 문장으로 요청하면 LLM 이 T0/T1 JSON 을 만들고 검증기가 거른다. Herdr 방식의 모바일 판이고, 결과물이 데이터라 2.5.2 에 걸리지 않는다는 것이 우리 해석이다. 차별점이 가장 큰 항목이라 권장한다.
  - 공통 바탕 [접목 c1]: 앱이 지금의 모드 API 설명서(스키마 JSON 과 설명 문서)를 내보낸다. Herdr 가 ~/.config/herdr-app 에 AGENTS.md 를 두는 것과 같다. 그러면 창작자의 아무 에이전트(Claude Code 포함, 디자이너도 이미 쓴다)가 모드를 쓸 수 있다. 비용 약 2~3일.
  - A. 기기 안 생성: FoundationModels(iOS 26 이상, project.yml 169~170행에서 이미 약하게 링크). 문장이 기기 밖으로 안 나가므로 5.1.2 의 제3자 AI 동의가 필요 없다. 비용 약 2~3주. iOS 26 미만 기기에서는 안 된다. 생성 품질은 미측정. 권장.
  - 참고: UI 를 만드는 특수 모델 (2026-11-24 조회, 오너 질문에 답함)
    - Tesslate UIGEN 계열: Qwen 을 UI 코드 생성용으로 미세조정한 모델이다. UIGEN-X-8B 는 Qwen3-8B 바탕, Apache-2.0. 출력은 HTML, Tailwind, React 같은 웹 코드다. SwiftUI 언급은 없다(huggingface.co/Tesslate/UIGEN-X-8B). UIGEN-T3-32B 는 비상업 연구 라이선스다.
    - Apple 연구 "Improving User Interface Generation Models from Designer Feedback"(2026-02): Qwen2.5-Coder 를 바탕으로, 디자이너 21명의 평·스케치·직접 수정 1,460건으로 보상 모델을 만들었다. 출력은 HTML 이다. 가중치 공개 여부는 기사에 없다(9to5mac 2026-02-05, 논문 원문은 미조회).
    - Thesys OUI-1(2026-09): Qwen 이 아니라 DiffusionGemma 26B-A4B 미세조정이다. 코드 대신 openui-lang 이라는 선언형 DSL 로 화면을 쓴다. Gemma 이용 약관(2차 기사 기준, 모델 카드는 미조회).
    - 우리에게 주는 뜻: 이 모델들이 내는 HTML·React 코드는 그대로 모드가 될 수 없다(2.5.2, 그리고 우리는 네이티브로 그린다). 쓸모는 두 가지다. (1) OUI-1 처럼 "모델이 쓰기 쉬운 닫힌 선언형 언어"를 출력으로 삼으면 정확도가 크게 오른다는 선례다. 우리 T0~T2 JSON 스키마가 바로 그 자리다. (2) Apple 연구처럼 렌더 스크린숏을 점수 매기는 보상 모델로 "말로 만드는 디자인"의 품질을 올릴 수 있다. 우리 적합성 렌더(DSCatalog 캡처)가 그 입력이 된다. 미세조정은 Phase 2 뒤, 실제 요청 데이터가 쌓인 뒤에 검토한다. 비용 미정.
  - B. 서버 LLM: 품질은 더 높을 수 있다. 비용은 호출 비용과 약 2~3주. 요청 문장을 제3자 AI 에 보내므로 5.1.2 고지·동의가 필요하다. 가족 데이터는 보내지 않는다.
- 결정 9: 글꼴
  - A. 번들·시스템 글꼴만. 비용 0. 디자인 언어의 폭이 줄어든다(한국어·일본어 글꼴이 특히).
  - B. 우리가 검수한 글꼴 목록을 서버가 제공하고 모드는 이름으로 고른다. 약 1~2주 + 글꼴마다 라이선스 확인. Phase 2 뒤 권장.
  - B·C 공통 [접목 c1]: 글꼴은 앱 문구(en, ja, ko 의 .xcstrings 와 Guide 번역, Resources/*.xcstrings 에서 확인)에 나오는 모든 문자를 담아야 한다. 검증기가 글꼴 cmap 과 앱 문자 목록을 비교한다. 빠진 언어에서는 기본 글꼴로 떨어진다(거부 대신 언어별 대체).
  - C. 모드가 글꼴 파일을 싣는다. 약 2주 + 제출마다 라이선스 검수, 파서 공격면, 패키지 한도 상향. 권하지 않는다.
- 결정 10: 기본 모드의 지위
  - A. App Store 스크린샷과 온보딩은 계속 펠트. 비용 0. 브랜드는 기본 모드가 맡고 모드는 선택이다. 권장.
  - B. 온보딩에서 디자인을 고르게 한다. 약 1주(온보딩 단계 추가, verify-onboarding 흐름과 UI 테스트 수정). 첫인상이 갈리고 스크린샷과 실제 화면이 달라진다.
  - 알아 둘 사실: 디자이너 인계 문서(docs/figma-sync/ds-designer-handoff-2026-11-17.md 126행)에 따르면 D-28(모든 표면에 펠트)부터 D-35 까지는 에이전트 세션이 정했고 오너 승인이 아니다. 펠트를 "기본 모드의 재질"로 두는 것(권장)은 D-28 문서를 그렇게 고치는 일이다 [종합 시 확인].
- 결정 11: 기본 모드의 대비 미달과 모드 기준 [접목 c1]
  - A. 기본 모드의 라이트 미달 10쌍을 고친다. 디자이너 판정과 Figma 이탈 기록이 필요하고, 고정값 테스트 기대값을 갱신한다(삭제 없음). 약 1주(추정). 모드 기준을 4.5:1, 3:1 그대로 둘 수 있다. 권장.
  - B. 글자 아닌 쌍만 "기본 모드 비율 이상"을 허용한다. 개발 비용 거의 0. 접근성 하한이 그만큼 낮아진다.
  - C. 엄격 기준을 그대로 둔다. 비용 0. 기본 모드를 닮은 모드는 모두 거부된다.
- 결정 12: 처음 모드는 누가 만드나 [접목 c3]
  - A. 우리가 에이전트로 10~20개를 먼저 만든다. 에이전트 시간 1~2주 + 검수.
  - B. 초대 창작자 소수와 시작한다. 모집 시간, 일정 불확실.
  - C. 둘 다. 권장. 갤러리가 비면 마켓은 실패한다.
- 결정 13: 새 도메인 용어 [접목 c3]
  - CLAUDE.md 의 Ubiquitous Language 표에 "Mod"(총칭)를 넣을지, "Skin"(T0)도 넣을지. "template" 은 모드 형식 이름으로도 쓰지 않는다. 문서 수정 반나절 + 독립 리뷰 영수증(CLAUDE.md 는 정책 파일).
- 결정 14: Apple 에 언제 묻나 [접목 c4]
  - A. 지금 묻는다(원격 테마 데이터, 배치 슬롯, 갤러리 화면). 비용: 답을 기다리는 시간. 답 전에는 Phase 2 를 막는다.
  - B. Phase 1 뒤에 묻는다. 비용 낮음. Phase 2 전에 답이 있어야 한다. 권장.
  - C. 묻지 않는다. 비용 0. 심사 반려 위험이 가장 크다.

## 11. 근거

- 왜 데이터 우선인가
  - 2.5.2 와 DPLA 3.3.1(B) 가 코드 모드의 폭을 정한다. 데이터 모드는 그 문장들의 대상이 아니라는 해석이 가능하고, 틀리더라도 1.2.1 의 "핵심 기능을 바꾸지 않는 콘텐츠"로 물러설 자리가 있다.
  - 아이 데이터와 일정 무결성. 코드가 없으면 유출 통로와 변조 통로가 형식상 없다. 검수가 "이 코드가 무엇을 하는가"에서 "이 값이 범위 안인가"로 바뀐다. 한 사람이 운영할 수 있는 검수는 후자뿐이다.
  - 우리 코드가 이미 이 방향으로 서 있다(tokens.json, 단일 칠 지점, 역할 이름).
- 버린 대안 1: Obsidian 식 웹뷰 UI. 모딩 자유도는 가장 크다. 버린 이유: 화면 전체 재작성, 네이티브 감촉과 접근성 손실, 4.2 위험, 플러그인이 데이터 전체를 보는 모델.
- 버린 대안 2: React Native/Lynx 로 옮겨 JS 모드. 버린 이유: 재작성 비용에 더해 결국 2.5.2 의 같은 줄에 선다.
- 버린 대안 3: JS 플러그인(T3)부터. pi·Herdr 와 가장 닮았다. 버린 이유: Apple 위험이 가장 큰 것을 가장 먼저 하게 되고, 거부되면 남는 것이 없다. T0~T2 는 거부되어도 Phase 1(번들)이 남는다.
- 버린 대안 4: 호출부 400곳을 @Environment(\.dsTheme) 로 바꾸기. SwiftUI 다운 방식이고 부분 미리보기가 된다. 버린 이유: 42개 이상 파일을 고치는 큰 변경인데 사용자가 얻는 것은 같다. 생성기 한 곳 수정으로 같은 결과가 나오고, 부분 미리보기는 "유지 확인 막대"가 대신하면서 안전장치도 겸한다. UITraitDefinition 실험이 성공하면 이 대안의 장점 대부분을 얻는다.
- 버린 대안 5: 셰이더 다운로드로 자유로운 표면 효과. 버린 이유: 컴파일되는 실행 코드다.
- 버린 대안 6: Telegram 식 자동 갱신. 버린 이유: 검수 통과 뒤 내용 바꿔치기. 판을 고정하고 새 판은 다시 검수한다.
- 이 안의 약점 (숨기지 않는다)
  - T1 의 표현력은 우리가 넣은 페인터 수에 묶인다. "틀 자체를 사용자가 만든다"는 말의 가장 강한 뜻(완전히 새로운 렌더링)은 iOS 에서 코드 없이는 안 된다. 사용자가 만드는 것은 틀의 "조합과 매개변수"다.
  - 수요가 증명되지 않았다. 하루 몇 분 쓰는 Todo 앱을 꾸미려는 사람이 얼마나 되는지 모른다. 그래서 Phase 1 뒤에 수치 관문을 뒀다.
  - 3.2.2(i) 는 문장으로 풀리지 않는다. 심사 결과로만 안다.
  - 서버 주도 UI, 미니프로그램, Minecraft 마켓 등 여러 선례를 원문으로 확인하지 못했다. T2 이후 설계 전에 다시 조회해야 한다.
  - 추정 기간은 에이전트 작업일 기준의 추정이다. 실기기 성능(D-28 미측정)과 Views 구멍 61곳의 실제 난이도에 따라 Phase 1 이 늘어날 수 있다.
- 종합에서 바뀐 점(바탕 candidate-2 대비)
  - 기본 모드는 대비 검사에서만 래칫 예외 경로를 탄다. 고대비 7:1 주장은 저장소 규칙(4.5:1, 3:1)과 달라 고쳤다.
  - 대비 자동 보정을 버리고 "거부 + 이유 표시"로 바꿨다. 기본 모드의 대비 미달 28쌍 때문에 자동 보정과 Phase 0 증명 1 이 서로 부딪혔다(candidate-1 이 찾음).
  - 펠트 미리 굽기 Run 키에 테마 revision 을 넣는다(candidate-1).
  - 고정 구조 화면, 공급 전략, 용어 결정(candidate-3). 첫날 스파이크, Apple 문의 시점, 기능 확장은 App Intents 로(candidate-4).
  - "말로 만드는 디자인"에 기기 안 생성(FoundationModels) 선택지를 더했다. 5.1.2 의 제3자 AI 동의를 피한다(candidate-1).
- 조회 실패 목록(재현용): Obsidian 도움말(plugin-security, snippets), WeChat 미니프로그램 문서(본문 키워드 없음), Lynx, Airbnb 기술 블로그, KWGT 문서(404), Widgy, Nova, Material You, Home Assistant 카드(목차만), Scriptable(목차만), VS Code 확장 호스트(본문 추출 실패), FTC COPPA 페이지, herdr.dev/gallery 와 /mods(본문 없음).

## 12. 화면 배치와 흐름까지 바꾸는 모드 (L4 조사, 2026-11-24)

오너 지시: 조사하고 보고서만 갱신한다. 범위 결정은 아직이다. 근거 파일: /Volumes/Build/Work/arena-moddable-ui/l4/research.txt (선행 사례·Apple), /Volumes/Build/Work/arena-moddable-ui/l4/code-map.txt (우리 코드, file:line 근거). 두 조사가 같은 구조에 닿았다.

### 12.1 요약
- 결론: "도메인 커널 + 데이터 셸"로 나눈다. 커널(코드, 모드가 못 닿음) = Models, Store, Repositories, Functions, 닫힌 명령(AppCommand), 읽기 전용 표시 모델, 고정 화면, 라우터, 그래프 검증기. 셸(데이터, 모드가 고름) = 흐름 그래프(앱에 든 화면 노드를 어떤 순서로 어떻게 잇는가), 탭 구성, 슬롯 배치(5번 T2).
- 모드는 새 화면 종류, 새 명령, 새 데이터 필드를 만들지 못한다. 앱에 든 노드를 고르고 잇기만 한다.
- 데이터와 코드의 선은 "JSON 이냐 JS 냐"가 아니라 "모드가 쓴 계산(식, 변수, 반복)이 있느냐"다. 모드는 앱이 정한 이름 있는 조건(isOverdue 같은)만 고른다. 식 언어를 넣으면 DPLA 3.3.1(B) 의 해석형 코드 쪽으로 넘어간다고 보는 것이 안전하다.
- JS 미니앱이 자기 화면과 흐름을 그리는 방식(WeChat 형)은 권하지 않는다. 4.7 의무 전체가 붙고, 4.7.3 때문에 Todo 제목이나 Member 이름을 받을 때마다 동의가 필요하다. 데이터 그래프 방식에서는 모드가 필드 이름만 참조하고 값은 네이티브 렌더러가 채우므로, 모드에 값을 받을 실행 주체가 없다(우리 해석. 조건: 식 없음, URL·웹훅·외부 공유 행동 없음, 모드가 렌더 결과를 못 읽음).
- 1.2.1 "must not change the core features and functionality of the native app" 이 흐름 모드에 가장 아프다. 선: 숨기기·순서·연결·기본 탭 선택은 허용, 기능 화면 제거와 필수 단계 생략은 금지. 검증기가 필수 노드 도달성을 기계로 강제한다.
- 먼저 할 일은 모드가 아니라 커널을 단단히 하는 일이다. 지금 일부 규칙(사용자 시간대 기준 과거 일정 금지, 모든 확인 대화상자, SR-097 경고, 다음 화면 결정)이 View·ViewModel 에만 있다. 흐름을 바꿀 수 있게 되면 이 규칙들이 우회된다.
- 전제 검사: 탭 순서·숨김은 Todoist, TickTick 이 앱 설정으로 이미 준다. 노드와 이동을 자유롭게 잇는 도구는 OS(Shortcuts), 프로슈머(Home Assistant), 업무 도구(Notion, Airtable, Power Apps), 개발자 플랫폼(WeChat)에만 있다. 생활 앱의 제3자 흐름 모드 마켓은 찾지 못했다(검색 범위 좁음). 흐름 모드의 수요 근거는 겉모습 모드보다 약하다.

### 12.2 흐름을 적는 방식 (선행 사례)
- P1 닫힌 앱 행동 + OS 가 조합: App Intents + Shortcuts. 앱 밖 흐름은 강하지만 앱 안 화면은 못 바꾼다. Apple 공식 경로라 위험이 낮다(해석). DPLA 3.3.11(C)(iii) 이 App Intents 로 얻은 정보의 반출을 제한한다.
- P2 선언형 슬롯 + 닫힌 행동: Home Assistant 내장 카드("It is not possible to use templates for actions."), Airtable 인터페이스, DivKit 표준 행동, 우리 T2. 데이터는 호스트가 채운다.
- P3 흐름 그래프 데이터: XState·SCXML 에서 스크립트를 뺀 부분집합. 도달성·막다른 곳 검사가 그래프 알고리즘으로 결정된다. XState 그래프 도구 원문: "Validation - verify all states are reachable and all transitions are exercised". 흐름 모드에 맞는 유일한 형식이다.
- P4 식·수식 언어: Power Fx 의 Navigate, DivKit 식. 표현력은 크지만 검증이 어렵고 해석형 코드에 가깝다. 쓰지 않는다.
- P5 JS 미니앱: WeChat(iOS 에서 논리 층은 JavaScriptCore, 화면 층은 WKWebView. 원문 "JavaScriptCore cannot enable JIT compilation"), Home Assistant 커스텀 카드(상태가 바뀔 때마다 hass 객체를 통째로 받음). 데이터 전체가 모드에 간다.
- P6 LLM 이 닫힌 DSL 을 씀: OpenUI. 별도 런타임이 아니라 P2·P3 의 작성 도구다.
- 교훈 둘. (1) 닫힌 행동 목록에 URL·웹훅이 하나라도 들어가면 누출 통로가 된다(Home Assistant url 행동, Notion "Send webhook"). (2) 숨김은 보안이 아니다. Airtable 원문: "Visibility should not be equated with security in this case." 흐름 모드가 화면을 숨겨도 권한 검사는 Repository 와 Firestore Rules 에 그대로 있다.
- UNVERIFIED: Airbnb·Lyft·DoorDash SDUI 원문(HTTP 403), Power Apps 호스트의 실행 방식과 심사 근거, DivKit 의 SwiftUI 지원.

### 12.3 지금 코드의 흐름 (code-map 측정, 일부는 종합 시 다시 확인)
- 흐름은 데이터가 아니라 코드다. 최상위 AppFlow 7개(App/AppState.swift:18-26)를 RootView 가 switch 로 그린다. currentFlow 대입 16곳이 View 8곳, ViewModel 5곳, RootView 3곳에 흩어져 있다.
- 온보딩 단계 5개(OnboardingStep), 메인 탭 4개 고정(MainTabView.swift:35-65), .sheet 12곳, 대화상자 19개(DSModal 14 + 시스템 alert 5), 일반 딥링크 라우터 없음.
- 이미 있는 재료 셋: AnalyticsScreen(화면 25종 목록, 노드 ID 의 출발점), NotificationDestination(알림 경로 3종), TodoMutationOperation(서버로 가는 명령 큐, payload 11종).
- 바깥 입구: 알림 3종, 초대 링크, 매직 링크, 앱 열기 = 화면을 정하는 입구 6종. 화면 없이 쓰는 입구 3종(Siri 캡처 의도).
- 규칙이 사는 곳:
  - 커널에 있음: 폼 핵심 검증(TodoCreateMutationValidator), 체인 범위(ScheduleShiftService), 상태 전이, 완료일 상한, 서버의 느슨한 하한.
  - View·ViewModel 에만 있음: 사용자 시간대 기준 과거 일정 금지(ScheduleEditViewModel+Feasibility.swift 등. ScheduleShiftService 는 today 를 받지만 읽지 않는다), 모든 확인 대화상자, SR-097 되돌리기 간격 경고, 다음 화면 결정.
  - Store 를 건너뛰는 쓰기: SettingViewModel(departParent, updateMemberBirthDate, createInvite), OnboardingFlowViewModel(joinFamily, createFamily), ATTPromptView(updateATTStatus, View 에서 직접).
- 보정: 1번의 "App/ 에 Intent 5개"는 AppIntent 구조체 4개 + AppShortcutsProvider 1개다.

### 12.4 제안 구조 (스케치, 구현 전 architect 단계에서 다시 검토)
- AppCommand: 사용자 의도 수준의 닫힌 enum(completeTodo, revertTodo, createCustomTodo, editTodo, archiveTodos, shiftSchedule, addGuide, removeGuide, archiveMember, updateBirthDate, createInvite, leaveFamily 등). 하나의 AppCommand 가 0개 이상의 TodoMutationOperation 을 낳는다. 기존 큐·멱등성·서버 판정은 그대로다.
  - 파괴적 명령은 Confirmation 값을 인자로 받는다. Confirmation 은 fileprivate init 이라 확인 화면 파일 밖에서 못 만든다. "확인 없는 파괴적 명령"을 컴파일 단계에서 없앤다(DSTheme 을 ValidatedMod 로만 만드는 것과 같은 수).
  - 과거 일정 금지와 SR-097 은 handle(_:) 안에서 먼저 검사한다. ViewModel 의 같은 검사는 미리보기용으로만 남는다.
  - 인증, 로그아웃, 계정 삭제, 동의, 가족 생성은 AppCommand 에 넣지 않는다. 고정 화면만 부르는 별도 커널 API 로 둔다.
- 표시 모델: TodoRowDisplay, HomeDisplay, MemberDisplay. Date, window 필드, 생일, Member 원본 필드가 없다. availableCommands 는 커널이 계산한다. 모드는 버튼을 숨길 수 있어도 없는 명령을 만들 수 없다.
- 흐름: ScreenKind(모드가 배치할 수 있는 화면, AnalyticsScreen 에서 출발), FixedScreen(고정), FlowGraph(root, tabs, nodes, edges, presentation = tab/push/sheet), ValidatedFlowGraph(검증기만 만듦), AppRouter(@MainActor @Observable, send(trigger), open(deepLink)). currentFlow 대입 16곳과 시트 바인딩 12곳이 라우터 이벤트로 바뀐다.
- 봉인된 하위 흐름: 일정 편집 시트(stepperSelect → datePicker → shiftModeSelect, schedule-edit-confirm)와 온보딩은 각각 불투명 노드 하나다. 모드는 입구로 잇는 간선만 만들고 안의 단계는 못 바꾼다. 일정 편집 시트의 단계 순서 자체가 일정 이동 무결성의 일부이기 때문이다. 온보딩은 초대 질문 같은 선택 단계의 위치만 열지 여부를 따로 정한다.
- 고정 화면: splash·start·login·매직 링크, 동의(ATT, 앞으로의 개인정보·모드 데이터 동의), 결제, 계정 삭제, 일정 이동 확인, 파괴적 확인(보관, 영구 삭제, 되돌리기 간격 경고, 로그아웃, 가족 나가기), 초대 수락과 가족 가입, 온보딩 저장 중, 모드 관리, 안전 모드. 아이 데이터 입력 화면(아이 프로필, 생일 편집)은 노드 위치만 바뀌고 안의 구조는 고정이다.

### 12.5 흐름 그래프 검증 규칙
- 필수 기능 도달: root 에서 Todo 목록, 완료, 추가, 일정 편집, 설정, 계정 삭제(5.1.1(v)), 모드 관리, 안전 모드에 닿는다. 탭 수 기준 깊이 한도(기본 흐름 값 이하). 3.3.1(B)(a) "primary purpose" 와 1.2.1 "core features" 를 기계로 지키는 장치다.
- 막다른 곳 없음: 모든 sheet·push 노드에 닫기 간선이 있다. 모든 노드에서 안전 모드로 가는 길이 있다. 순환은 허용하되 탈출 간선이 있어야 한다.
- 딥링크 덮기: 알림(.home, .todo open, .todo done), 초대, 매직 링크, 앱 열기의 대상 노드가 모든 모드에 있다. 모드가 노드를 숨겨도 알림 탭은 그 화면에 닿아야 한다.
- 확인 지배: 파괴적 명령을 낳는 간선은 고정 확인 노드가 지배(dominate)해야 한다. Confirmation 타입이 실행 시점에 같은 것을 다시 강제한다(이중 방어).
- 고정 노드 불변: 고정 노드에서 나가는 간선은 기본값과 같다.
- 숨은 기능 금지(2.5.19): 모든 노드와 행동은 바이너리 안에 있고 기본 흐름에서도 닿아야 한다. 심사 뒤 원격 흐름이 새 경로를 여는 일이 없다.
- 한도: 노드 64, 간선 256(추정).
- 구현: Swift(기기)와 Node(제출 검수) 두 벌, 공유 픽스처. 그래프 검사 자체는 BFS·지배 계산이라 TLC 가 필요 없다. TLA+ 가 맞는 곳은 라우터 의미론이다(시트·대화상자 중 딥링크 도착, RootDialogHost 큐, 세션 교체, 알림 전달 차단 12조건). FlowRouter.tla 를 formal-scheduler 와 같은 형식으로 둘 수 있다.
- 테스트: 기본 FlowGraph 가 지금과 같은 노드·순서·식별자를 내면 UserFlowUITests 와 verify 스킬은 바뀌지 않는다. 모드 흐름은 그래프에서 경로를 뽑는 모델 기반 테스트와 노드별 렌더·식별자 테스트로 덮는다.

### 12.6 App Intents 넓히기 (가장 싼 "흐름 커스터마이징")
- Todo 를 AppEntity + EntityQuery 로, Todo 상세·Guide 상세 열기를 OpenIntent 로, 완료를 의도로 낸다. 사용자가 흐름을 짜는 일은 Shortcuts 가 맡는다. 지금 AppEntity·AppEnum 은 0개다.
- AppCommand 를 먼저 만들면 App Intents 는 그 위의 얇은 어댑터가 된다(FuzzyTodoCapturing 이 본보기). 반대 순서는 맞지 않는다. 확인 대화상자·시트 단계를 AppIntent 가 표현하지 못한다.
- 결정 필요: Member 를 엔티티로 내면 아이 이름이 Siri·Spotlight·Shortcuts 에 보이고, 사용자 단축어가 그 이름을 밖으로 보낼 수 있다(UNVERIFIED: Shortcuts 의 네트워크 행동). 선택지 (가) Todo 만, (나) Member 는 "첫째" 같은 표시 라벨로만, (다) 이름까지. 조사 권고는 (가).

### 12.7 단계와 비용 (모두 추정, 1인, 리뷰·영수증 시간 제외)
- L4-0 커널 단단히 (모드 없음, 지금 앱에 이득): 4~6일. 과거 일정 금지를 Store 의 shift·편집 진입점으로 내린다(ScheduleShiftService 가 today 를 실제로 읽게, formal-date-scheduler 재검사). Confirmation 토큰 도입. Repository 직접 쓰기를 Store 로 모은다(departParent 중복 제거). 확인 없는 보관 세 길을 제품 결정으로 정한다.
- L4-1 AppCommand + 표시 모델: 6~10일. ViewModel 이 handle(_:) 만 부른다. App Intents 를 그 위로 옮긴다.
- L4-2 AppRouter + 기본 FlowGraph: 8~12일. 합격 조건: UI 테스트와 verify 스킬 무변경 통과, accessibilityIdentifier 138곳 유지.
- L4-3 FlowGraphValidator(Swift + Node + 공유 픽스처) + 노드별 렌더 테스트: 5~8일.
- L4-4 모드가 주는 흐름(탭 순서·구성, 선택 화면 생략, Home 진입 화면) + 안전 모드: 6~10일.
- L4-5 (선택) FlowRouter.tla: 3~5일.
- App Intents 넓히기: 1~2주. L4-1 뒤가 싸다.
- 합계 L4-0~4 약 29~46일. 5번의 T0~T2 마켓 일정과 별도다.
- 권장 순서: L4-0 은 모드와 무관하게 가치가 있다. 그다음 탭 순서·숨김 같은 "고르는 변형"을 번들로 내고 채택률을 본 뒤에 자유 흐름 그래프를 연다. JS 미니앱은 T3 와 같은 관문(Apple 사전 문의) 뒤다.

### 12.8 조사 중 찾은 결함 (모드와 무관, 종합 시 확인)
- 계정 삭제가 없다. Sources 와 functions/src 에 deleteAccount·deleteUser·currentUser.delete 가 0건이다. App Review 5.1.1(v) 원문(2026-11-24 확인): "If your app supports account creation, you must also offer account deletion within the app." 출시 심사에서 거부될 수 있다. 비용 3~5일(추정, 화면 + Functions).
- 삭제 UI 에 닿을 길이 없다. requestSoftDeleteConfirmation(ViewModels/TodoLifecycleViewModel.swift:113), requestPermanentDeleteConfirmation(ViewModels/TodoLifecycleViewModel+PermanentDelete.swift:20)을 부르는 곳이 0건이다. .agents/skills/verify-todo-lifecycle/features/archive-and-delete.md:24, 28 은 todo-delete-button 을 적지만 Sources 에 그 식별자가 없다. 문서와 코드가 어긋난다.
- Todo 편집 경로에 과거 하한이 없다. TodoUpdateMutationValidator 는 창 순서만 보고, firestore.rules 의 validTodoDetailsUpdate·validCustomTodoScheduleFields(630-651행)에 request.time 비교가 없다. 버그 장부의 Q-01 잔여 항목과 같다.
- 서버의 일정 이동 하한은 UTC-12 날짜다(lifecycle-shift.js:155-159). 이 문장은 2026-11-24 기준이다. Q-03 이후 서버는 요청의 time_zone 날짜를 쓰고(chain-shift.js:148), zone이 없는 요청만 이 하한을 쓴다. 버그 장부의 Q-03 항목과 같다.
- 확인 없이 지나는 보관 세 길: 선택 모드 일괄 보관(HomeView+Selection.swift:58-62), 구성원 보관(SettingSections.swift:113-118), Guide 제거(SettingSections.swift:203-210). 보관은 되돌릴 수 있지만, 흐름 모드에서 "파괴적 명령 앞 확인"을 강제하려면 무엇이 확인 대상인지 먼저 정해야 한다.

### 12.9 L4 에 남은 오너 결정
- 흐름 범위: (가) 탭 순서·숨김만 (나) + Home 진입 화면·선택 화면 생략 (다) + 온보딩 선택 단계 위치 (라) 자유 흐름 그래프.
- 1.2.1 선: "숨김·순서·연결은 콘텐츠, 기능 제거는 금지"에 동의하는지.
- Member 엔티티 노출 (12.6 의 가·나·다).
- 삭제 UI 를 되살릴지, 확인 없는 보관 세 길을 유지할지.
- 계정 삭제를 모드 작업보다 먼저 할지(권장: 먼저. 출시 조건).
- Figma: 흐름에 대해서도 "Figma 는 기본 흐름의 기준"으로 좁힐지.
- 흐름 모드 수요를 무엇으로 확인할지(채택률 기준).

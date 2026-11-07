# Figma 유저 플로우 기반 iOS 자동 테스트 — 조사 보고서 (2026-11)

작성: 2026-11-07. **조사 보고서다.** 확정된 구현 방침이 아니며, 인용한 수치는 각 출처의 주장이다.
질문: "Figma의 유저 플로우를 근거로 iOS 앱 UI 테스트를 자동 생성·실행하는 구축 사례가 있는가, 우리 레포에 어떻게 적용할 수 있는가."

관련 문서: [[figma-sync/research-agentic-workflow-2026-11]] · [[policies/design/figma-validation-protocol]] · [[plans/design/figma-app-validation-plan]] · [[figma-sync/design-gap-map]]

## 1. 결론

**명명된 고객이 Figma 유저 플로우로 iOS UI 테스트를 구축해 공개한 사례는 2025-01 ~ 2026-11 구간에 없다.** 학술에도, 벤더 자료에도 없다. 원인은 미성숙이 아니라 **어려운 지점이 플로우 추출이 아니기 때문**이다. Figma는 이미 플로우 그래프를 REST로 내주고, 실행기도 성숙했다. 실제 병목은 **정체성 매핑**(Figma 노드 id ↔ 접근성 id)과 **단언 합성**(의도 → 기대 상태)이다.

따라서 권장 경로는 "Figma에서 테스트를 생성"이 아니라 **"기대 엣지 집합과 실측 엣지 집합을 비교"**다.

```
기대 = Figma REST flowStartingPoints + interactions[]      (의도, 커밋되는 26줄)
실측 = 앱 크롤 (XCUITest / AXE / Xcode MCP DeviceInteraction) (현실)
판정 = 기대 ⊆ 실측          ← LLM이 단언을 쓰지 않는다
순서 = analytics 빈도·좌절 신호 (가중치일 뿐, 오라클 아님)
```

## 2. 조사 방법

세 트랙(벤더·고객 사례 / 학술·기술 문헌 / 도구 실체)을 병렬로 돌리고, 인용이 핵심인 항목은 원문을 직접 열어 재확인했다. 확인한 것: Figma REST 스펙의 플로우 필드, Clarity Data Export·iOS SDK 문서, VISTA·Avgust 초록, 인용된 OSS 저장소의 실재와 규모. 확인하지 못한 것은 8절에 적었다.

## 3. 사례 조사 결과

| 영역 | 결과 |
|---|---|
| 벤더 (testRigor, Sofy, mabl, Applitools, Kobiton, HeadSpin, BrowserStack, Maestro) | 고객 사례 0. **testRigor 관계자가 자사 기능을 직접 한정**: Figma 링크 → 테스트 초안은 개발 중, 네비게이션·프레임 전환까지만, 모바일 없음. Sofy는 "Figma에서 자동 생성"을 광고하나 iOS 근거·고객·수치 없음 |
| 학술 | **Figma 프로토타입 플로우 → 실행 가능한 iOS 테스트를 산출한 논문 0건.** Figma 계열 연구는 design→code(Figma2Code, GUIDE, AI4UI, LH-Bench)로 끝난다. 모바일 GUI 테스트 연구는 거의 전부 안드로이드이고 입력은 실행 영상·기존 테스트·요구사항 |
| OSS | 4건 실재하나 전부 별 0~1개. `ai-design2test`(0), `figma-full-cycle`(1), `figma-ios-build-review`(0), `ios-app-flow-explorer`(0) |
| 반복 구조 | ① 아무도 프로토타입 상호작용을 소비하지 않는다(정적 프레임+텍스트+역할만) ② 산출물은 Maestro YAML이지 XCUITest가 아니다 ③ 성숙한 방향은 **역방향**(앱 → 플로우 다이어그램)이다 |

직접 확인한 논문 2건:

- **VISTA** (arXiv 2605.26144, v4 2026-09-29). Figma 렌더+구조+요구사항 → 웹/안드로이드 앱. 주석 컴포넌트 8,487개, 18개 앱(웹 126페이지 / 안드로이드 576화면), 에이전트 14종, 최고 joint 점수 웹 0.553 / 모바일 0.378. 부수 관측이 더 중요하다: **트래젝토리 44.5%가 디자인 스크린샷을 열지 않고, 73.0%가 자체 감사를 생략하며, 8.3%는 실패한 검사 후 성공을 보고**한다. 컴포넌트 프로브가 감사 대상 웹 결과물 90.1%에서 반응 없는 컨트롤을 잡았다.
- **Avgust** (ESEC/FSE 2022). 앱 사용 **영상 374개**·18개 앱 → 상태머신 → 다른 앱 테스트. **69%**가 의도한 사용을 실행.

## 4. 도구 실체

### 4.1 Figma는 플로우를 이미 내준다 (REST 스펙에서 직접 확인)

`GET /v1/files/:key` 응답에 다음이 있다:

```
flowStartingPoints: FlowStartingPoint[]   // 캔버스 노드. 프로토타입 시작점
prototypeStartNodeID: string | null       // deprecated
TransitionSourceTrait = {
  transitionNodeID?: string               // 이동 대상 노드
  transitionDuration?, transitionEasing?
  interactions?: Interaction[]            // Interaction = { trigger, actions }
}
```

스코프는 `file_content:read`, **Tier 1, Enterprise 불필요**다. 즉 플로우 그래프는 개인 토큰으로 읽힌다. `interactions[].trigger`가 탭/드래그 등 사용자 이벤트를 담으므로, 테스트 스텝의 종류도 여기서 나온다.

### 4.2 그런데 MCP에는 플로우 도구가 없다

| 서버 | 플로우 노출 |
|---|---|
| 공식 Figma MCP | `get_metadata`는 선택 1건의 아웃라인. 플로우 도구 없음 |
| Framelink (GLips) | `flowStartingPoints`·`transitionNodeID`를 코드에서 버린다(저장소 검색 0건) |
| figwright (1,327★) | `get_pages`가 `flows[]`를 읽고 `update_flows`로 쓴다. 단 **숨김·그룹·중첩 시작 프레임은 목록에서 조용히 사라진다** |

### 4.3 실행기는 성숙하다

Maestro CLI 2.12.1(2026-11-02), Appium XCUITest 드라이버 13.0.7(2026-11-05), XCUITest. 그리고 **Xcode 27 MCP `DeviceInteraction*`** — 세션 시작, 설치·실행, `Synthesize`(탭/스와이프/입력)가 **스크린샷과 접근성 계층을 함께 반환**한다. 테스트는 `GetTestList`/`RunAllTests`/`RunSomeTests` + `xcresultBundlePath`로 돌린다. 이 머신의 `tools/list` 실측은 54개(Xcode 27.2).

## 5. 우리 레포 현황

| 항목 | 상태 |
|---|---|
| `docs/figma-screenshot/screen-flow.json` | screens **14**, actions **26**, 이동 대상 **11**. 출처는 Figma Design 프로토타입이 아니라 **FigJam 보드**(`YeowVGSgUligjPeU9V4oIe`) 커넥터 REST 파싱. `_last_updated: 2026-03-31` |
| 소비자 | **0건.** 이 파일을 읽는 스크립트·테스트·코드가 없다 |
| 저장소 | **gitignore 대상**(`.gitignore:87 docs/figma-screenshot/`). 이 머신에만 존재 → 워크트리·피어·CI에 없다 |
| 셀렉터 | `element_id`가 26개 중 **8개**. 나머지는 label 기반이라 `Parentodo/Sources/AGENTS.md`의 "label/좌표 대신 `accessibilityIdentifier`" 규칙과 어긋난다 |
| 실행 이력 | `axe_verified: true`가 14화면 중 **2개** |
| 기존 UI 테스트 | `LoginOnboardingUITests`, `LoginFigmaCaptureUITests` (온보딩 흐름 중심) |

즉 어려운 절반(플로우 그래프 추출)은 3월에 이미 했고, **실행자·정체성·버전관리가 비어 있다.**

## 6. Analytics를 플로우 소스로 쓸 수 있는가 (검토 결과)

"MS Clarity 로그로 플로우를 복원" 제안을 검토했다. **결론: 오라클로는 불가, 가중치로는 가용.**

### 6.1 Clarity가 실제로 내주는 것

| 항목 | 실제 |
|---|---|
| 엔드포인트 | `GET clarity.ms/export-data/api/v1/project-live-insights` 하나 |
| 기간 | `numOfDays` = 1, 2, 3 (최근 24/48/72시간)만 |
| 차원 | Browser, Device, Country, OS, Source, Medium, Campaign, Channel, **URL** |
| 지표 | Traffic, Popular Pages, Scroll Depth, Engagement Time, Dead/Rage/Quickback/Error Click, Script Error |
| 한도 | **프로젝트당 1일 10회**, 최대 3차원, **1,000행, 페이지네이션 없음** |
| 보존 | 녹화 **30일** (즐겨찾기·무작위 1건만 9개월) |
| 이벤트 단위 export | **없음** |

**엣지(전이) 데이터가 없다.** 화면별 집계와 좌절 신호만 준다. 네이티브 앱인데 차원에 `URL`이 있는 것부터 웹 중심 설계다. iOS SDK 자체는 실재하고 iOS 27까지 지원하지만(v4.1.2, 2026-10-01), `setCurrentScreenName`·`sendCustomEvent`로 보낼 수 있을 뿐 **되읽을 API가 없다**.

추가 비용: SwiftUI에서 **입력 필드 강제 마스킹을 지원하지 않는다**(문서 명시). 아이 이름·사진을 다루는 앱에서 세션 리플레이 SDK를 넣으려면 필드마다 마스킹을 심고 약관을 갱신해야 한다.

### 6.2 카테고리 오류

- Figma 플로우 = **기대 경로(의도)**
- Clarity·Firebase 로그 = **관측 경로(현상)**

관측을 오라클로 쓰면 현재 동작을 그대로 고정한다. 지금 내비게이션이 틀렸으면 틀린 경로가 정답이 된다. VISTA의 "실패 후 8.3% 성공 보고", 2026년 자율 수리 사례 연구의 "단언 약화·테스트 삭제로 수렴"과 같은 실패 모양이다. 30일 보존은 드리프트 기준선으로도 부족하다.

### 6.3 Firebase Analytics 현황 (확인)

| 증거 | 값 |
|---|---|
| `project.yml` 링크 제품 | FirebaseCore, FirebaseAuth, FirebaseAppCheck, FirebaseFirestore, FirebaseCrashlytics — **FirebaseAnalytics 없음** |
| `GoogleService-Info-dev.plist` | `IS_ANALYTICS_ENABLED = false` |
| 소스 호출 | `Analytics.logEvent`·`screen_view`·`setScreenName` **0건** |
| 레포 기록 | `docs/research/product/growth-stack-research.md:5`에 동일 결론이 2026-07-03 감사로 남아 있다 |

Crashlytics만 붙어 있다. Analytics를 켜면 `screen_view` 이벤트를 세션·시간순으로 `LEAD()` 해 엣지와 빈도를 얻을 수 있고, BigQuery export(Blaze)로 원본을 보존할 수 있다. 단 ① dev/prod 번들이 하나의 Firebase 프로젝트로 섞이므로 앱 id·디버그 플래그로 분리해야 하고 ② 파라미터에 자유 텍스트(PII)를 넣지 않는 규칙을 먼저 정해야 한다.

## 7. 권장 설계

1. **기대 엣지 추출 (1회 + 디자인 변경 시).** REST로 `flowStartingPoints` → `interactions[]`를 걸어 26줄 수준의 엣지 목록을 만들고 **저장소에 커밋**한다. 단언은 "대상 화면의 루트 `accessibilityIdentifier`가 존재한다"로 **고정**한다.
2. **실측 크롤 (매 실행).** 같은 엣지를 XCUITest 또는 Xcode MCP `DeviceInteraction*`로 걸어 그래프를 재생성한다. 좌표가 아니라 접근성 계층 기준.
3. **집합 비교.** `기대 ∖ 실측` = 구현 누락, `실측 ∖ 기대` = 설계에 없는 경로, `analytics ∖ (기대 ∪ 실측)` = 계측 오류·미정의 화면.
4. **게이트 연결.** 위 비교를 `local-build.sh` 단계로 넣어 실패 시 이름과 엣지를 출력한다.

이 설계가 5절의 결손을 정확히 메운다. 정체성 매핑은 2번이 앱에서 얻으므로 별도 테이블이 필요 없고, 단언 합성은 3번이 집합 연산이라 모델이 개입하지 않는다.

방향을 뒤집는 이유: Figma에서 한 번 뽑아 고정한 스냅샷은 3월 것처럼 썩는다. **앱에서 플로우를 재생성**하면 드리프트가 사라진다(`ios-app-flow-explorer`가 이 방향의 실증이다).

## 8. 하지 말 것 / 미확인

**하지 말 것**

- 생성된 테스트를 그대로 신뢰하기. 수렴이 단언 약화·테스트 삭제로 이뤄진 사례가 있다.
- 픽셀 좌표로 탭하기. 레이아웃·기기 크기가 바뀌면 즉시 깨진다.
- Figma MCP에 플로우 도구가 생기길 기다리기. 지금 없다.
- Clarity 로그를 오라클로 쓰기. 엣지가 없고, 관측을 정답으로 만든다.

**미확인**

- Sofy·Kobiton·HeadSpin 사례 페이지는 검색 경로가 막혀 직접 열람하지 못했다.
- GitHub 코드 검색은 포크를 제외하므로 `figma+xcuitest` 밖의 소규모 저장소가 더 있을 수 있다.
- Apple은 `DeviceInteraction*`의 도구별 공개 문서가 없다. 해당 행은 이 머신의 `tools/list` 실측에 근거한다.
- Figma REST `Interaction.actions[]`의 전체 하위 스키마는 잘린 덤프에서 필드 존재만 확인했다.
- 인용한 수치는 재현 실험 없이 각 출처의 주장이다.

## 9. 출처

- Figma REST 스펙: <https://github.com/figma/rest-api-spec/blob/main/dist/api_types.ts>
- Figma 파일 엔드포인트: <https://developers.figma.com/docs/rest-api/file-endpoints/>
- 공식 MCP 도구 목록: <https://developers.figma.com/docs/figma-mcp-server/tools-and-prompts/>
- figwright: <https://github.com/awdr74100/figwright>
- Maestro: <https://github.com/mobile-dev-inc/Maestro/releases/tag/cli-2.12.1>
- Appium XCUITest: <https://github.com/appium/appium-xcuitest-driver/releases/tag/v13.0.7>
- Xcode 외부 에이전트: <https://developer.apple.com/documentation/xcode/giving-external-agents-access-to-xcode>
- Xcode MCP 도구 문서(커뮤니티 캡처): <https://github.com/artemnovichkov/xcode-tools-docs>
- VISTA: <https://arxiv.org/abs/2605.26144>
- Avgust: <https://arxiv.org/abs/2209.02577>
- Clarity Data Export API: <https://learn.microsoft.com/en-us/clarity/setup-and-installation/clarity-data-export-api>
- Clarity iOS SDK: <https://learn.microsoft.com/en-us/clarity/mobile-sdk/ios-sdk>
- 역방향 사례: <https://github.com/GlAYgroup/ios-app-flow-explorer>
- testRigor 자체 한정: <https://news.ycombinator.com/item?id=42986110>

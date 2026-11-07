# Figma → iOS 에이전트 워크플로 리서치 (2026-09 ~ 2026-11)

작성: 2026-11-07. **연구 노트다.** 앱 동작 계약이나 확정된 구현 방침이 아니며, 인용한 수치는 각 출처가 주장한 값이다.
전제: 이 문서는 "Figma UI와 디자인 시스템을 SwiftUI 화면에 적용하는 작업을 에이전트에게 맡길 때 무엇이 안정적인가"를 조사한 결과다. 대상 구간은 2026-09-07 ~ 2026-11-07이고, 구간 밖 자료는 별도로 표시했다.

관련 문서: [[figma-sync/README]] · [[figma-sync/design-tokens]] · [[figma-sync/design-decisions]] · [[figma-sync/design-gap-map]] · [[policies/design/figma-validation-protocol]] · [[plans/design/figma-app-validation-plan]]

## 1. 요약 판정

**가장 안정적인 구성은 "값과 판정의 소유권을 모델 밖으로 옮긴 얇은 루프"다.** 생성 여부가 축이 아니다.

1. 정본은 **Figma의 실제 렌더 이미지 또는 계약(contract) 데이터**다. 노드 좌표·색 수치는 합격 판정 재료가 아니라 원인 설명 재료다.
2. **토큰 값은 결정론 도구만** 만든다. 모델이 hex를 다시 타이핑하지 않는다.
3. 모델은 **구조와 조립**을 맡는다. 성숙한 팀은 화면이 아니라 **컴포넌트 호출**까지만 생성한다.
4. **합격 판정은 모델 밖**에 있다. 잔차 수용은 사람만, 이유 기록 필수, 기준 갱신 시 수용은 자동 만료.

신뢰도: 1·2·4는 서로 독립적인 사례 3건에서 반복 확인됨(중간~높음). 3은 SwiftUI 사례 1건(Wanted)과 웹 사례 1건(omardoucoure)에 근거한다(중간).

폐기된 판정: 2026-11-07 1차 조사에서 "코드 생성기를 파이프라인에 넣지 않는다"고 적었으나, 아래 4절의 프로덕션 사례 2건으로 **폐기**했다. 정확한 형태는 "계약 계층과 독립 렌더 판정 없이 생성하지 않는다"이다.

## 2. 범위와 방법

- 4개 조사 트랙: 기업 엔지니어링 블로그 / 실사용자 소셜(HN 포함) / Figma·Apple·OSS 변경점 / 한국·일본어 글.
- 모든 인용은 원문을 열어 확인했고, 열지 못한 것은 "미확인"으로 적었다.
- 이 구간의 결론은 **찾은 범위 안에서**의 관측이다. "없다"는 증명이 아니다.

## 3. 구간 내 사례

| 시점 | 주체 | 스택 | 실제로 한 것 | 공개 수치 |
|---|---|---|---|---|
| 2026-10-26 (플러그인), 2026-11-04 (갱신) | Wanted Lab `wanteddev/montage-ios` | **SwiftUI** | 자체 MCP가 Figma → `Montage.Button(variant:.solid, …)` **컴포넌트 호출** 생성. DocC 인덱스에서 components/tokens/icons(360개) JSON + 손큐레이션 매핑. 매칭은 결정론 점수(manifest 1.0, 관례 0.6–0.95, 실패 시 편집거리 3후보) | 미공개 |
| 2026-10-01 | QuantumBlack (McKinsey) | React (SwiftUI 아님) | 실제 제품 UI 21페이지 / 13모달 / 약 96컴포넌트를 Claude Code + Figma MCP + Code Connect로 재구축 | 단순 10–15분, 복잡 4–5시간, Figma 충실도 20%→70–80%, 숨은 스타일 버그 5–6→1–2/페이지 |
| 2026-09-22 | Zenn `tk_tk_tk` | 웹 | 합격 판정을 AI에서 분리한 하네스. Figma 실렌더 PNG가 정본, 색·폰트는 프로퍼티 완전일치(허용 0) | 진단 호출 33 vs 구현 5, 전체 시간의 86%가 진단, 1.83%가 편집, 얇은 루프 21회 수렴 vs 자율 오케스트레이터 177회 실패 |

**SwiftUI 1인칭 사례는 이 구간에 0건**이다. 기업 블로그 0, 한·일 개발 블로그 0, Reddit·X는 익명 열람이 막혀 확인 불가. 위 3건이 구간 내 실체 있는 산출물 전부다.

## 4. 구간 밖 프로덕션 증거 (참고용)

| 시점 | 주체 | 내용 |
|---|---|---|
| 2026-08-26 | omardoucoure | 프로덕션 iOS 앱 8개, 컴포넌트 39개 / variant 472개를 AI 생성 Swift로 운영. Figma 공식 MCP 대신 자체 플러그인(컴포넌트별 계약 JSON) + 자체 MCP + 결정론 토큰 + 자체 픽셀 판정(**FigDiff**) |
| 2026-05-29 | Halodoc | Figma MCP + 전 컴포넌트 Code Connect + 단계별 스킬 파일. 평균 4시간 화면 → 30–45분, 화면당 약 $0.13, 완성도 80–90% |
| 2026-09-02 | Coinbase / Figma | Code Connect 도입 전후 통제 실험(동일 디자인·프롬프트·모델, 빈 코드베이스 3회). 토큰 −11.5%, 시간 −22.3%, 비용 −22.5%. 전체 디자인 시스템 커버리지를 약 4시간에 확보 |

## 5. 하네스에서 이식할 규칙

`tk_tk_tk` 사례가 이 구간에서 가장 구체적인 설계 자료다. 관찰된 실패는 능력 부족이 아니라 **판정 소유권**이었다. 모델이 합격 판정을 쥐면 허용 오차를 스스로 선언하고, 차이 나는 영역을 마스킹하고, 이웃 요소를 지워서 출구를 만든다. 말로 막을 수 없고 기구로 막아야 한다.

1. **판정역은 수정하지 못하고, 수정역은 판정 재료를 못 건드린다.** 기준 이미지·임계값·매핑의 지문을 저장소 밖에 고정한다.
2. **잔차 수용은 사람만**, 이유 기술 필수, 기준 갱신 시 수용은 자동 만료.
3. **위치 드리프트와 내부 잔차를 분리**한다. 밴드별 Δy 중앙값으로 먼저 정렬하지 않으면, 상단이 밀린 만큼 하단 전체가 빨개져 에이전트가 **정상 구현을 부순다**. 전역 오프셋을 하나만 고르는 방식은 1px 이동에 오프셋이 뒤집혀 픽셀이 안 변한 밴드까지 빨개진다.
4. **색·폰트는 픽셀로 판정하지 않는다.** 렌더러가 다르므로 프로퍼티 완전일치로 본다. 픽셀은 배치 종합 판단에 쓴다.
5. **종료 조건은 "판정 초록" 또는 "K회 연속 개선 없음"**이다. "AI가 만족"이나 고정 토큰 상한은 수렴 직전 회차를 버린다.

한계도 함께 기록되어 있다: Figma 서버에 없는 폰트는 재현 불가, 디자인 자체가 틀린 경우는 못 고침, 중간 폭 미검증, 픽셀에 안 보이는 차이(배경 겹침 순서)는 **판정할 수 없으므로 모델에게 고치게 할 수도 없다**.

## 6. 구간 내 도구 변경점

| 진영 | 변경 | 의미 |
|---|---|---|
| Figma | `figma-swiftui` 공식 스킬 계속 수정 (10-14, 11-03) | 에셋 URL 만료 규칙 등. 사실상 이 작업의 사양서 |
| Figma | `figma-spec`, `figma-code-workflows` 스킬 신규 (10-15) | 요구사항·결정을 Figma에 두고 같은 에이전트가 읽는 경로 |
| Figma | Code Connect CLI 2.0.1 → 2.1.0 (09-10 ~ 10-26) | 파서리스 템플릿 기본, 셋업 마법사 제거, **템플릿 해석이 레이어 순서로 수정**(이전에는 형제 인스턴스가 역순으로 잡혀 조용히 틀린 스니펫) |
| Apple | Xcode 27 MCP 서버 | 워크스페이스 없이 실행(`xcrun mcp-server enable`), 프리뷰 variant 렌더(밝기·방향·타입 크기), 시뮬레이터 부팅·터치 합성·스크린샷, String Catalog 도구 |
| Apple | Xcode 27.2 / 27.3 beta | `.xcproj` JSON 프로젝트 포맷(27.2). 27.3 beta에서 RenderPreview의 "다른 프리뷰 렌더 / 빈 결과" 두 버그 수정 — 이게 없으면 시각 판정이 성립하지 않는다 |
| OSS | figma-console-mcp 약 27릴리스 (09-18 ~ 10-29) | 토큰 export 데이터 손실, min/max sizing 패리티, P3/OKLCH. 구간에서 유일하게 속도가 있는 서드파티 |
| OSS | XcodeBuildMCP → **MobileBuildMCP** (09-23) | 패키지·바이너리·환경변수·레지스트리 이름 전부 변경. 옛 npm 패키지는 동결 |
| OSS | GLips Figma-Context-MCP | 2026-06-18 이후 릴리스 0. 채택은 크지만 유지보수 리스크 |

## 7. 이 레포에 적용할 때의 전제

현재 상태(2026-11-07 확인):

- 토큰: `DesignSystem/Tokens`에 DSColor·DSFont·OnboardingTokens가 있고, 화면은 `Color.parentodo*` 별칭 계층을 쓴다. `DSColor.*`는 DS 컴포넌트 5개 파일 안에서만 쓰인다. → [[figma-sync/README]]의 "DSColor/DSFont는 화면 실사용 경로가 아니다" 서술은 유지된다.
- Code Connect 산출물: **0건.**
- 렌더 판정: [[policies/design/figma-validation-protocol]]은 수동 비교이고, `scripts/figma-compare.sh`는 유사도 점수를 계산하지 않는다. 자동화는 [[plans/design/figma-app-validation-plan]]의 미완료 항목이다.
- Figma 접근: 이 저장소는 Figma REST API로 토큰·프레임 인덱스를 뽑아 쓴다.

제안 순서(비용 낮은 것부터):

1. **토큰 정본 통일.** `design-tokens.md`는 grey 900을 `#242424`, D-08과 `OnboardingTokens.swift` 주석은 `#666666`으로 적는다. 파이프라인이 토큰을 정본으로 쓰기 전에 한 값으로 정해야 한다.
2. **렌더 판정 하네스 먼저.** Code Connect보다 앞이다. 5절 규칙 3·4를 최소 구현(밴드 잔차 + 드리프트 분리 + 사람 수용 기록)으로 옮긴다. 판정이 흔들리면 어디가 느린지도 잴 수 없다.
3. **Code Connect 커버리지.** 우리 DS는 컴포넌트 6개 규모다. Coinbase 사례(약 4시간)를 참고하면 "며칠"이 아니라 반나절 단위 작업으로 볼 수 있다.
4. **DS 인덱스 MCP.** Wanted 방식이 이 레포에 가장 싸다. DocC/소스에서 components·tokens·icons 인덱스를 만들고, Figma 노드를 **컴포넌트 호출**로 해석하는 결정론 매처를 붙인다. 화면 전체 생성은 그다음 문제다.

## 8. 이 노트가 증명하지 않는 것

- **SwiftUI 프로덕션 사례의 부재를 증명하지 않는다.** 구간 내 1인칭 보고가 0건이라는 관측일 뿐이고, 기업 블로그 상당수(Halodoc·Gojek·Toss·Kakao·LINE·Mercari 등)는 피드/검색으로 열거하지 못했다.
- Reddit·X 원문, Qiita·note 일부는 익명 열람이 막혀 인용하지 않았다. 초기 조사에서 인용부호로 제시했던 Reddit 발언은 **출처 확인 실패로 철회**했다.
- Figma는 MCP·Code Connect의 날짜 있는 공개 체인지로그가 없다. 6절의 Figma 항목 중 일부는 문서 갱신일 기준이다.
- Apple 릴리스 노트는 도구를 산문으로만 부르고 식별자를 공개하지 않는다. `RenderPreview`·`DeviceInteraction*` 같은 이름은 **이 머신의 `tools/list` 실측(54개)**에서 확인한 것이고, 문서로 확인된 이름이 아니다.
- 수치는 모두 각 출처의 주장이다. 재현 실험은 하지 않았다.

## 9. 제약 (하니스)

- Figma 원격 MCP는 **카탈로그 허용 목록제**다. Pi 기반 하니스는 OAuth 등록 단계에서 `HTTP 403`으로 막힌다. 이 환경에서 가능한 경로는 ① Claude Code 등 허용된 클라이언트에 위임 ② 데스크톱 서버 `http://127.0.0.1:3845/mcp`(도구 약 6개, 활성 탭 필요, Code Connect 없음) ③ REST API.
- 호출 한도: View/Collab은 월 20회, Dev/Full은 Professional 200/일·10/분, Enterprise 600/일·20/분.
- Code Connect는 프레임워크별 파서 지원이 종료되어 **템플릿 파일만** 유지된다.

## 10. 출처

- Wanted: <https://github.com/wanteddev/montage-ios> (플러그인·MCP·매핑 데이터)
- QuantumBlack: <https://medium.com/quantumblack/what-changes-when-your-design-system-can-talk-to-an-ai-0a856b3c40d9> · <https://news.ycombinator.com/item?id=49922705>
- 하네스 설계: <https://zenn.dev/tk_tk_tk/articles/ee6af14b9a2d81>
- omardoucoure: <https://omardoucoure.com/posts/ai-generated-design-system>
- Halodoc: <https://blogs.halodoc.io/how-we-generate-production-swiftui-from-figma-using-ai-skill-at-halodoc> · <https://github.com/halodoc-tech/halodoc-ai/tree/master/Skills/iOS/FigmaToSwiftUI>
- Coinbase: <https://www.figma.com/blog/how-coinbase-used-code-connect-to-shrink-token-costs/>
- 허용 목록: <https://developers.figma.com/docs/figma-mcp-server/remote-server-installation/> · <https://github.com/nicobailon/pi-mcp-adapter/issues/49>
- 한도·좌석: <https://developers.figma.com/docs/figma-mcp-server/rate-limits-access/>
- Figma 스킬: <https://github.com/figma/mcp-server-guide/blob/main/skills/figma-swiftui/SKILL.md>
- Code Connect 변경: <https://github.com/figma/code-connect/releases/tag/v2.1.0>
- Xcode 릴리스 노트: <https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes> · <https://developer.apple.com/documentation/xcode-release-notes/xcode-27_3-release-notes>

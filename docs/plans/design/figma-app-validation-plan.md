# Figma와 앱 자동 검증 계획

상태는 미완료 계획이다. [이전 계획](../../archive/superseded/2026-11-02/plans/design/figma-app-validation-plan.md)은 제안과 과거 내용을 보존한다.

## 확인한 현재 상태

`scripts/release/figma-compare.sh`는 AXe와 simctl을 이용한 캡처를 시도하고 앱 및 Figma 이미지의 존재와 크기를 출력한다. 이미지 차이나 유사도 점수를 계산하지 않는다. 스크립트의 빌드 선택, 서명 및 화면 이동에는 [수동 비교 프로토콜](../../policies/design/figma-validation-protocol.md)에 적은 제한이 있다. 이 감사에서 실제 캡처 성공은 검증하지 않았다.

`docs/figma-screenshot/`은 gitignore 대상이고 이번 worktree에는 없다. 로컬 또는 외부 자산의 존재와 최신성은 확인하지 않았다. 저장소 코드 검색에서는 `screen-flow.json` 소비 경로를 찾지 못했다.

## 남은 작업

1. 디자이너와 개발자가 화면, 상태, 기준 이미지 및 흐름 명세의 관리 방식을 정한다.
2. 화면 흐름 명세를 작성하고 이를 읽는 검증을 구현한다. 파일명 `screen-flow.json`은 제안이다.
3. 기준 이미지와 앱 캡처를 같은 조건으로 준비하고 비교 방식을 구현한다. 허용 오차와 판정 기준은 실제 사례를 바탕으로 정한다.
4. 비교 결과와 실패 원인을 확인할 수 있는 리포트를 만든다.
5. 실제 화면에서 흐름과 비교 결과를 검증하고 실행 증거를 기록한다.

---

## 전체 구조 (한눈에 보기)

```
Figma 디자인
    ↓ 스크린샷 다운로드 + 화면 흐름 정리
docs/figma-screenshot/
    ├── 01_start.png ~ 43_component1.png   ← 참조 이미지
    └── screen-flow.json                   ← 화면 흐름 명세서 (핵심!)
    ↓ 자동 테스트가 읽음
자동 테스트 (XCUITest)
    ├── 앱을 시뮬레이터에서 실행
    ├── 버튼을 누름
    ├── 올바른 화면이 나왔는지 확인    ← 화면 흐름 검증
    └── 스크린샷을 찍어서 Figma와 비교  ← 시각적 검증
    ↓
결과 리포트
    ├── ✅ "설정 화면 → Figma와 일치 (92%)"
    └── ❌ "홈 화면 → Figma와 불일치 (67%) — 레이아웃 변경 감지"
```

---

## 디자이너에게 필요한 것

### 1. 화면 흐름 명세 (screen-flow.json)

디자이너와 개발자가 **함께 관리하는 파일**입니다.
Figma의 프로토타입 연결 정보를 코드 저장소에 기록합니다.

**예시:**

```
Start 화면
  └── [次へ 버튼] → 클릭하면 → 자녀 수 선택 화면

자녀 수 선택 화면
  ├── [戻る 버튼] → 클릭하면 → Start 화면 (뒤로)
  └── [次へ 버튼] → 클릭하면 → 자녀 프로필 화면

메인 화면 (탭 바)
  ├── [ホーム 탭] → 홈 화면
  ├── [コンテンツ 탭] → 컨텐츠 화면
  ├── [활동 탭] → 활동 화면
  ├── [ステータス 탭] → 상태 화면
  └── [設定 탭] → 설정 화면
```

이 정보를 JSON 형식으로 저장하면, 테스트 코드가 자동으로 읽어서 검증합니다.

### 2. Figma 스크린샷 업데이트

디자인이 변경되면:

1. 변경된 화면의 스크린샷을 다시 다운로드
2. `docs/figma-screenshot/`의 해당 파일을 교체
3. 테스트를 실행하면 → 앱이 새 디자인과 다르면 실패로 알림

### 3. 화면별 스크린샷 매핑

현재 43개 스크린샷과 앱 화면의 대응 관계:

| Figma 스크린샷 | 앱 화면 | Swift 파일 |
|---|---|---|
| `01_start.png` | Start 화면 | `StartView.swift` |
| `02_splash.png` | 스플래시 | `SplashView.swift` |
| `03_onboarding01.png` | 자녀 수 선택 | `ChildCountView.swift` |
| `04_onboarding02-1a.png` ~ `09_onboarding02-3.png` | 자녀 프로필 입력 | `ChildProfileView.swift` |
| `10_onboarding03.png` ~ `14_onboarding03_detail_d.png` | Guide 선택 및 Todo 제목 미리보기 | `TodoSetSelectionView.swift`, `GuideTodoTitlePreview.swift` |
| `15_contents.png` | 컨텐츠 | `ContentsView.swift` |
| `16_complete_a.png` ~ `20_complete_e.png` | 튜토리얼 | `TutorialView.swift` |
| `21_setting_a.png`, `22_setting_b.png` | 설정 | `SettingView.swift` |
| `23_status.png` | 진행 상황 | `StatusView.swift` |
| `24_new_edit.png` | 할일 생성/수정 | `NewEditView.swift` |
| `25_main_a.png` ~ `31_main_g.png` | 홈 (메인) | `HomeView.swift` |
| `32_iphone13mini.png` | 기기 프레임 참조 | (해당 없음) |
| `33_frame141.png` ~ `36_frame158.png` | 할일 항목 상세 | `HomeView.swift` (부분) |
| `37_filter_a.png`, `38_filter_b.png` | 필터 | `FilterView.swift` |
| `39_frame161.png` ~ `43_component1.png` | UI 컴포넌트 | (공통 컴포넌트) |

---

## 두 가지 검증

### 검증 1: 화면 흐름 (Navigation Flow)

> "버튼을 누르면 올바른 화면으로 이동하는가?"

| 검증 항목 | 예시 |
|---|---|
| 온보딩 흐름 | Splash → Start → 자녀수 → 프로필 → Guide 선택/미리보기 → 튜토리얼 → 메인 |
| 탭 전환 | 홈/컨텐츠/활동/상태/설정 탭 간 전환 |
| 시트 표시 | 홈에서 + 버튼 → 새 할일 시트 |
| 뒤로가기 | 온보딩 중 戻る → 이전 단계 |

Figma의 프로토타입 연결과 동일한지 자동으로 확인합니다.

### 검증 2: 시각적 비교 (Visual Regression)

> "화면이 Figma 디자인과 비슷하게 보이는가?"

자동 테스트가 시뮬레이터에서 스크린샷을 찍고, `docs/figma-screenshot/`의 이미지와 비교합니다.

**중요한 점**: 픽셀 단위로 완벽하게 같지는 않습니다.

| 차이 원인 | 설명 | 허용 여부 |
|---|---|---|
| 해상도 차이 | Figma: 375×812, 시뮬레이터: 393×852 등 | ✅ 허용 |
| 폰트 렌더링 | OS가 그리는 방식이 Figma와 다름 | ✅ 허용 |
| 상태바 내용 | 시간, 배터리 등 시스템 정보 | ✅ 허용 (마스킹 처리) |
| 레이아웃 다름 | 요소 위치/크기가 다름 | ❌ 감지 대상 |
| 색상 다름 | 배경색, 텍스트 색 등 | ❌ 감지 대상 |
| 요소 누락 | Figma에는 있는데 앱에 없음 | ❌ 감지 대상 |

**유사도 기준:**
- 85% 이상 → ✅ 합격 (사소한 렌더링 차이)
- 70~85% → ⚠️ 경고 (확인 필요)
- 70% 미만 → ❌ 불합격 (디자인 불일치)

---

## 디자이너 워크플로우

### 디자인 변경 시

```
1. Figma에서 디자인 수정
2. 변경된 화면 스크린샷 다운로드 → docs/figma-screenshot/ 교체
3. (화면 흐름 변경 시) screen-flow.json 업데이트
4. Git commit & push
5. 자동 테스트 실행 → 결과 확인
```

### 새 화면 추가 시

```
1. Figma에서 새 화면 디자인
2. 스크린샷 다운로드 → docs/figma-screenshot/{번호}_{이름}.png
3. screen-flow.json에 새 화면 + 연결 정보 추가
4. 개발자가 화면 구현 + 접근성 식별자 추가
5. 테스트 코드 추가
```

### Figma MCP 자동화 (향후)

현재 스크린샷은 수동 다운로드이지만, Figma API를 통해 자동화할 수 있습니다:

- Figma에서 최신 스크린샷 자동 다운로드
- 프로토타입 연결 정보 자동 추출 → `screen-flow.json` 생성
- 디자인 토큰 (색상, 간격, 폰트) 자동 추출 → Swift 코드 생성

---

## 구현 단계

| 단계 | 작업 | 담당 | 기간 |
|------|------|------|------|
| **1** | `screen-flow.json` 작성 | 디자이너 + 개발자 | 함께 2시간 |
| **2** | 앱 뷰에 접근성 식별자 추가 | 개발자 | 3시간 |
| **3** | 테스트 환경 구성 | 개발자 | 30분 |
| **4** | 화면 흐름 테스트 코드 | 개발자 | 4시간 |
| **5** | 시각적 비교 테스트 코드 | 개발자 | 6시간 |
| **6** | Figma API 자동 동기화 | 개발자 | 4시간 (나중에) |

**1단계가 가장 중요합니다** — 디자이너와 개발자가 함께 `screen-flow.json`을 작성해야 합니다.
이 파일이 "Figma 디자인의 의도"를 코드 저장소에 기록하는 것입니다.

---

## 기대 효과

| Before | After |
|---|---|
| "이 화면 디자인 바뀌었는데 반영됐나?" → 직접 확인 | 테스트가 자동 감지 후 알림 |
| "버튼 누르면 어디로 가야 해?" → 채팅/회의 | `screen-flow.json` 참조 |
| "지난주 디자인 변경이 깨진 건 없나?" → 모름 | CI에서 매 빌드마다 검증 |
| 디자이너-개발자 간 인식 차이 | 공통 명세서(`screen-flow.json`)로 정렬 |

---

## 스크린샷 네이밍 규칙 (제안)

현재 파일명을 기반으로 정리한 규칙입니다:

```
{번호}_{화면이름}_{상태}.png

예:
01_start.png              → Start 화면
03_onboarding01.png       → 온보딩 1단계
25_main_a.png             → 메인 화면 (상태 a)
37_filter_a.png           → 필터 화면 (상태 a)
```

**상태 구분** (a, b, c...): 같은 화면의 다른 상태를 나타냅니다.
예) `25_main_a.png` = 기본 상태, `26_main_b.png` = 스크롤 후 상태

---

## 문의

이 문서에 대한 질문이나 `screen-flow.json` 작성 시 도움이 필요하면 개발팀에 연락해주세요.

## Related
- [[policies/design/figma-validation-protocol]]
- [[policies/product/service-overview]]

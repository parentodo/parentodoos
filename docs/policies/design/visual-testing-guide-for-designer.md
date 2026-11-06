# 디자이너용 시각 검증 안내

Figma 기준 이미지와 앱 화면을 같은 조건에서 캡처해 나란히 비교한다. [이전 안내](../../archive/superseded/2026-11-02/policies/design/visual-testing-guide-for-designer.md)의 화면별 결과는 당시 기록이며 현재 결과가 아니다.

## 비교하기

1. 개발자와 화면, 기기 크기, 언어, 입력 상태를 정한다.
2. 최신 Figma 기준 이미지를 준비한다. `docs/figma-screenshot/`은 gitignore 대상이므로 로컬 자산 유무를 확인한다.
3. 해당 앱 화면을 캡처하고 `docs/app-screenshots/`의 이미지와 기준 이미지를 구분한다.
4. 배치, 간격, 색상, 글자 및 잘림을 직접 비교한다. 발견한 차이와 재현 조건을 기록한다.

`scripts/figma-compare.sh`는 화면 캡처를 시도하고 파일 존재 및 크기를 나열한다. 이미지 비교, 유사도 판정, `screen-flow.json`을 이용한 흐름 검증은 수행하지 않는다. 스크립트는 오래된 빌드를 선택하거나 서명 없는 fallback 빌드를 사용할 수 있으므로 결과 화면을 직접 확인한다. 자세한 절차는 [Figma 디자인 검증 프로토콜](figma-validation-protocol.md)을 따른다.

이 프로젝트는 **AXe + simctl** 도구를 사용해 시뮬레이터에서 앱을 자동으로 탐색하고,
Figma 스크린샷과 실제 앱 화면을 자동으로 비교합니다.

디자이너가 올바른 파일을 제공하면, **나머지는 자동화**됩니다.

---

## 전체 흐름

```
디자이너 (Figma)                   개발자 (코드)
─────────────────                  ──────────────────
① 새 화면 디자인                    
② 스크린샷 → docs/figma-screenshot/
③ screen-flow.json 업데이트        ④ 화면 구현
                                   ⑤ 접근성 식별자 추가
                                   ⑥ 자동 테스트 실행
                                   ⑦ 결과 리포트 → 디자이너에게 공유
```

---

## 디자이너가 해야 할 일 (3가지)

### 1. Figma 스크린샷 제공

화면을 디자인하거나 수정할 때마다:

```
docs/figma-screenshot/{번호}_{화면이름}_{상태}.png
```

로 저장합니다.

**파일명 규칙:**

| 파일명 예시 | 의미 |
|---|---|
| `44_home_empty.png` | 홈 화면 — 할일 없는 상태 |
| `45_home_with_todos.png` | 홈 화면 — 할일 있는 상태 |
| `46_new_edit_open.png` | 할일 추가 시트 — 열린 상태 |
| `47_filter_selected.png` | 필터 화면 — 옵션 선택 상태 |

> **기존 파일 목록**: 현재 `01_start.png` ~ `43_component1.png` (43개)
> 새 화면은 `44_`부터 번호를 이어서 사용합니다.

**스크린샷 내보내기 설정 (Figma):**

- 해상도: **1x** (2x 아님 — 시뮬레이터와 같은 포인트 단위)
- 프레임: **iPhone 15 Pro 기준** (390×844pt)
- 상태바 포함 여부: **포함** (시뮬레이터 비교 시 마스킹 처리됨)
- 형식: **PNG**

---

### 2. screen-flow.json 업데이트

`docs/figma-screenshot/screen-flow.json` 파일에 새 화면의 **버튼 → 이동 경로**를 기록합니다.

이 파일이 자동 테스트의 "지도" 역할을 합니다.

**형식:**

```json
{
  "screens": [
    {
      "id": "home",
      "figma_screenshot": "25_main_a.png",
      "title": "홈 (할일 목록)",
      "accessibility_id": "screen-home",
      "actions": [
        {
          "element_label": "Add",
          "element_id": "plus.circle.fill",
          "action": "tap",
          "navigates_to": "new-edit",
          "description": "오늘 섹션의 + 버튼 → 할일 추가 시트"
        },
        {
          "element_label": "Filter",
          "element_id": "line.3.horizontal",
          "action": "tap",
          "navigates_to": "filter",
          "description": "필터 버튼 → 필터 시트"
        }
      ]
    },
    {
      "id": "new-edit",
      "figma_screenshot": "24_new_edit.png",
      "title": "할일 추가/수정",
      "accessibility_id": "screen-new-edit",
      "actions": [
        {
          "element_label": "닫기",
          "element_id": "dismiss-button",
          "action": "tap",
          "navigates_to": "home",
          "description": "시트 닫기 → 홈으로"
        }
      ]
    }
  ]
}
```

**디자이너가 채워야 할 필드:**

| 필드 | 설명 | 예시 |
|------|------|------|
| `id` | 화면 고유 이름 (영문, 하이픈) | `"home"`, `"filter"` |
| `figma_screenshot` | 해당 화면의 Figma 스크린샷 파일명 | `"25_main_a.png"` |
| `title` | 화면 한국어 이름 | `"홈 (할일 목록)"` |
| `element_label` | 버튼에 표시되는 텍스트 | `"Next"`, `"추가"` |
| `navigates_to` | 이동하는 화면의 `id` | `"new-edit"` |
| `description` | 어떤 상황인지 설명 | `"+ 버튼 → 할일 추가 시트"` |

> `element_id`는 개발자가 채웁니다. 디자이너는 몰라도 됩니다.

---

### 3. 변경 통보

디자인이 변경되면 개발자에게 알립니다:

```
"홈 화면 변경했어요.
 → 파일: docs/figma-screenshot/25_main_a.png 교체
 → screen-flow.json의 home 섹션 업데이트
 → 변경 내용: 탭 바 아이콘 교체, 섹션 헤더 간격 변경"
```

이 메시지만 있으면 개발자가 테스트를 다시 실행합니다.

---

## 현재 앱 화면 목록 (구현 완료)

오늘(2026-03-30) 시뮬레이터 자동 탐색 결과:

| 화면 | Figma 파일 | 자동화 상태 |
|------|-----------|------------|
| Start (온보딩 첫 화면) | `01_start.png` | ✅ 탐색 가능 (`--label "Next"`) |
| 홈 (할일 목록) | `25_main_a.png` ~ `31_main_g.png` | ⚠️ 일부만 (아래 참고) |
| 할일 추가/수정 | `24_new_edit.png` | 미검증 |
| 필터 | `37_filter_a.png` | ✅ (`--id "line.3.horizontal"`) |
| 컨텐츠 | `15_contents.png` | 미검증 |
| 상태 | `23_status.png` | 미검증 |
| 설정 | `21_setting_a.png` | 미검증 |

---

## 자동화 테스트가 보는 것 (접근성 트리)

자동화 도구(AXe)는 픽셀을 보는 것이 아니라 **접근성 트리(Accessibility Tree)**를 읽습니다.

오늘 홈 화면의 접근성 트리를 읽은 결과:

```
홈 화면 (All Todos)
├── [버튼] "Complete todos"  ← 식별자: checkmark.square ✅
├── [버튼] "Filter"          ← 식별자: line.3.horizontal ✅
├── [버튼] "Rescheduled, 9"  ← 식별자: 없음 ⚠️
├── [섹션] Today 10/16 Wed
│   ├── [버튼] "Add"         ← 식별자: plus.circle.fill ✅
│   ├── [버튼] "School orientation" ← 식별자: 없음 ⚠️
│   ├── [버튼] "Meeting"     ← 식별자: 없음 ⚠️ (Tomorrow에도 동일 이름 존재!)
│   └── [버튼] "Class visit" ← 식별자: 없음 ⚠️
└── [탭 바] Home / Contents / Activity / Status / Settings ← 식별자: 없음 ⚠️
```

**⚠️ 문제**: 할일 항목들에 고유 식별자가 없어서, "Meeting"이 두 개 있으면 
자동화 도구가 어느 것을 탭해야 하는지 알 수 없습니다.

**개발자 액션**: 각 할일 행과 탭 바에 고유 식별자(`accessibilityIdentifier`) 추가 필요.

---

## 디자이너가 새 UI 추가 시 체크리스트

새 화면이나 UI 컴포넌트를 디자인할 때:

- [ ] Figma 프레임이 iPhone 15 Pro 기준인가? (390×844pt)
- [ ] 모든 버튼에 명확한 텍스트 레이블이 있는가? (아이콘만 있으면 접근성 레이블 필요)
- [ ] 화면 전환 경로가 Figma 프로토타입에 연결되어 있는가?
- [ ] 스크린샷을 `docs/figma-screenshot/`에 저장했는가?
- [ ] `screen-flow.json`을 업데이트했는가?
- [ ] 개발자에게 변경 내용을 알렸는가?

---

## 자동 비교 결과 읽는 법

개발자가 테스트를 실행하면 이런 리포트를 받습니다:

```
📋 시각적 비교 결과 (2026-03-30)
─────────────────────────────────
✅ Start 화면       → 유사도 91%  (합격)
✅ 필터 화면        → 유사도 88%  (합격)
⚠️  홈 화면         → 유사도 78%  (확인 필요)
   차이: 섹션 헤더 간격, 탭 바 아이콘 크기
❌ 할일 추가 화면   → 유사도 62%  (불합격)
   차이: 날짜 선택기 레이아웃 다름
```

| 유사도 | 판정 | 의미 |
|--------|------|------|
| 85% 이상 | ✅ 합격 | 렌더링 차이만 있음, 문제 없음 |
| 70~85% | ⚠️ 확인 | 디자이너가 직접 확인 후 판단 |
| 70% 미만 | ❌ 불합격 | 구현이 디자인과 다름, 수정 필요 |

---

## 아이콘만 있는 버튼 처리

Figma에서 텍스트 없이 아이콘만 있는 버튼을 디자인할 때,
**접근성 레이블**을 Figma 주석에 명시해 주세요.

개발자가 이를 보고 코드에 추가합니다.

**예시:**
```
[필터 아이콘 버튼]
→ 접근성 레이블: "Filter"
→ 접근성 식별자: "filter-button"
```

현재 앱에서는 SF Symbol 이름(`line.3.horizontal`, `checkmark.square`)이
자동으로 식별자로 설정되어 있습니다. 이는 아이콘이 바뀌면 식별자도 바뀌어
테스트가 깨질 수 있으므로, 명시적 식별자를 지정하는 것이 더 안전합니다.

---

## 관련 문서

| 문서 | 내용 |
|------|------|
| [`figma-validation-protocol.md`](figma-validation-protocol.md) | 비교 절차 및 점수 기준 |
| [`figma-app-validation-plan.md`](../../plans/design/figma-app-validation-plan.md) | 화면별 Figma↔코드 매핑 |
| [`service-overview.md`](../product/service-overview.md) | 서비스 전체 개요 |
| `docs/figma-screenshot/` | Figma 참조 스크린샷 디렉토리 |

---

## 연락처

`screen-flow.json` 작성이나 스크린샷 명명에 대해 모르면 개발팀에 문의하세요.
자동화 테스트 설정은 개발자가 담당하며, 디자이너는 **스크린샷과 흐름 명세 제공**에 집중하면 됩니다.

## Related
- [[policies/design/figma-validation-protocol]]
- [[policies/operations/simulator-debugging]]

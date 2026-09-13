# Figma 디자인 검증 프로토콜

Figma 디자인과 앱 구현을 비교할 때 **반드시** 아래 프로토콜을 따를 것.

## 참조 자료

- Figma 스크린샷: `docs/figma-screenshot/` (01_start.png ~ 43_component1.png)
- 화면-파일 매핑: `docs/plans/design/figma-app-validation-plan.md`

## 비교 절차 (절대 생략 금지)

1. **코드만 보고 판단하지 말 것** — "요소가 존재하는가?" ≠ "디자인과 일치하는가"
2. **반드시 스크린샷을 캡처** — 모든 UI 변경 후 `build → install → AXe 캡처 → Figma와 비교`
3. **구성(composition)을 비교** — 요소 체크리스트가 아닌 아래 항목을 확인:
   - 수직 중심점(visual center of gravity)이 동일한가?
   - 요소 간 간격 비율(spacing ratio)이 동일한가?
   - 여백 분포(whitespace above vs below)가 동일한가?
   - 전체 화면 대비 각 요소의 비율이 동일한가?
   - 배경색 블렌딩이 자연스러운가?
4. **점수를 매기기 전에 차이점을 먼저 서술** — 차이점 나열 → 그 다음 점수. 순서 바꾸지 말 것.
5. **자기 수정에 관대하지 말 것** — "이전보다 나아졌다" ≠ "Figma와 일치한다"

## 자동 비교 스크립트

```bash
./scripts/figma-compare.sh          # 전체 화면 자동 캡처 + 비교 리포트
./scripts/figma-compare.sh start    # 특정 화면만 캡처
```

## 도구

- **AXe** (`brew install cameroncooke/axe/axe`): 시뮬레이터 UI 자동화 (탭, 스와이프, 텍스트 입력)
- **simctl**: 시뮬레이터 제어 (부팅, 설치, 스크린샷)
- 두 도구를 함께 사용: simctl로 디바이스 제어, AXe로 UI 네비게이션

## Related
- [[plans/design/figma-app-validation-plan]]
- [[policies/design/visual-testing-guide-for-designer]]

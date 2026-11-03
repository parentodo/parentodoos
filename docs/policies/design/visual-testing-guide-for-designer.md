# 디자이너용 시각 검증 안내

Figma 기준 이미지와 앱 화면을 같은 조건에서 캡처해 나란히 비교한다. [이전 안내](../../archive/superseded/2026-11-02/policies/design/visual-testing-guide-for-designer.md)의 화면별 결과는 당시 기록이며 현재 결과가 아니다.

## 비교하기

1. 개발자와 화면, 기기 크기, 언어, 입력 상태를 정한다.
2. 최신 Figma 기준 이미지를 준비한다. `docs/figma-screenshot/`은 gitignore 대상이므로 로컬 자산 유무를 확인한다.
3. 해당 앱 화면을 캡처하고 `docs/app-screenshots/`의 이미지와 기준 이미지를 구분한다.
4. 배치, 간격, 색상, 글자 및 잘림을 직접 비교한다. 발견한 차이와 재현 조건을 기록한다.

`scripts/figma-compare.sh`는 화면 캡처를 시도하고 파일 존재 및 크기를 나열한다. 이미지 비교, 유사도 판정, `screen-flow.json`을 이용한 흐름 검증은 수행하지 않는다. 스크립트는 오래된 빌드를 선택하거나 서명 없는 fallback 빌드를 사용할 수 있으므로 결과 화면을 직접 확인한다. 자세한 절차는 [Figma 디자인 검증 프로토콜](figma-validation-protocol.md)을 따른다.

자동 비교와 흐름 명세는 [구현 계획](../../plans/design/figma-app-validation-plan.md)에 남아 있다. 실제 디자인 자산과 수동 비교 결과는 별도 확인이 필요하다.

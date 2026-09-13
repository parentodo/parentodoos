# Parentodo Vault Index

> 이 파일은 CLAUDE.md에서 `@docs/INDEX.md`로 참조되는 단일 진입점이다. 세션 시작 시 필요한 문서를 이 허브에서 탐색한다.

## 🏠 도메인 규칙

- [[parentodo-master-document]] — 데이터 모델, Firestore 스키마, 도메인 규칙 마스터
- [[guide-authoring]] — Guide 작성 규약
- [[data-model-interview]] — 데이터 모델 결정 이력
- [[seed-firestore-data-model]] — Firestore seed 스키마
- [[architecture/Todo]] | [[architecture/Guide]] | [[architecture/FamilyMember]]

### 📊 데이터 모델 검증 (Phase 1)

종합 정책 검증: 10개 해결된 정책을 28개 사용자 시나리오와 4개 심각도 차원에서 검증

- [[data-model-round5-review-summary]] — Round 5 리뷰 요약 (min-interval 배지 전환, occurred_on 신설, join key 승격)
- [[data-model-round5-user-scenarios]] — Round 5 사용자 시나리오 가이드 (변경별 Before/After)
- [[data-model-decisions.integration-test-v2]] — Integration Test 우선 데이터 모델 결정 v2 (H1-H10, C1-C5 반영)
- [[review-data-model-v2-implementation-bugs-2026-07-10]] — 2026-07-10 pre-Round 5 구현 버그 검토 스냅샷 (현재 차단 판정 아님)
- [[review-integration-test-scenarios]] — Phase 1 구현 검증용 Integration Test 시나리오
- [[VALIDATION-SUMMARY]] — 검증 결과 요약 (4 CRITICAL + 2 HIGH 갭 식별, 3주간 개선 로드맵)
- [[invariant-inventory]] — Step 0: 20개 불변식 (5개 상태 머신 정책)
- [[scenarios-by-frequency]] — Step 1: 28개 사용자 시나리오 (일일/주간/월간/엣지)
- [[cascade-composition-catalog]] — Step 1.5: 6개 캐스케이드 + 15개 오버랩 분석
- [[criticality-classification-matrix]] — Step 2: 빈도 × 영향 매트릭스 (3 CRITICAL, 3 HIGH 식별)
- [[coverage-matrix-step3]] — Step 3: 정책×시나리오, 정책×불변식, 정책×캐스케이드 커버리지
- [[step4-deep-dives]] — Step 4: 6가지 CRITICAL+HIGH 시나리오를 5개 차원 검증
- [[step5-gaps-recommendations]] — Step 5: 근본 원인 분석 + 3주간 로드맵
- [[step6-integration-tests]] — Step 6: 8개 Gherkin 통합 테스트 (QA 구현용)
- [[CRITICAL-gaps-solutions]] — 4가지 CRITICAL 갭 정책 강화안 (E7, E8, E9, E5); data-model-decisions.md 통합 대상

## 🏗 소프트웨어 아키텍처

- [[software-architecture]] — Firestore 접근 패턴, 인증 아키텍처
- [[user-state-diagram]] — 인증/네비 상태 다이어그램
- [[architecture/HomeViewModel]] | [[architecture/NewEditViewModel]] | [[architecture/ScheduleEditViewModel]]
- [[architecture/AppState]] | [[architecture/RescheduleCoordinator]]
- [[architecture/TodoRepository]] | [[architecture/FamilyRepository]] | [[architecture/AuthRepository]]
- [[architecture/ScheduleShiftService]] | [[architecture/FamilyDataStore]]

## 🚀 인프라·배포

- [[ios-distribution-pipeline]] — TestFlight → App Store 파이프라인
- [[env-setup-guide]] — .env 설정
- [[ai-agent-rules]] — 에이전트 규약

## 🔥 Firebase·Firestore

- [[firestore-region-strategy]] — 리전 전략
- [[family-invite-flow]] — 가족 초대 딥링크
- [[managed-agents-architecture]] — 관리형 에이전트 구조
- [[firestore-data-model-contract]] — Firestore Rules/Indexes/Seed 계약

## ⚠️ 함정·디버깅

- [[known-traps]] — XcodeGen/Firebase/SwiftUI 함정 모음 (자주 참조)
- [[build-traps]] — 빌드 함정
- [[simulator-debugging]] — 시뮬레이터 디버깅

## 🔬 전략·리서치

- [[two-track-reminder-strategy]] | [[fuzzy-date-reminder-strategy]]
- [[service-overview]] | [[growth-stack-research]]
- [[figma-validation-protocol]] | [[figma-app-validation-plan]] | [[visual-testing-guide-for-designer]]
- [[onboarding-ui-improvement-plan]] — 온보딩 UI 진단과 단계별 개선 계획
- [[i18n-figma-workflow-executive-summary-ko]] — Figma 기반 i18n 도입 요약 보고서
- [[i18n-figma-workflow-research-ko]] — Figma 디자인 조직을 위한 Parentodo i18n 워크플로 리서치
- [[ip-geolocation-privacy-guide]] | [[isoapp-ad-architecture]] | [[ideation]]
- [[research_branding_todosets_20260404]]

## 📅 세션 로그

`docs/sessions/` — Stop hook이 자동 생성하는 세션별 요약
- [Parentodo i18n Figma 핸드오프와 QA 매트릭스](i18n-figma-handoff-and-qa.md)

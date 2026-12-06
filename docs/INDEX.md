# Parentodo Vault Index

> 이 파일은 `docs/`의 단일 진입점이다. 문서를 읽을 때 먼저 **정책**, **구현 계획**, **리서치**, **보관 문서**를 구분한다.

## 문서 수명주기

- **정책**: 현재 앱 동작·데이터·운영의 기준. 코드와 충돌하면 코드·테스트를 확인한 뒤 갱신한다.
- **구현 계획**: 아직 실행할 작업과 QA 기준. 구현 완료 후 `archive/implemented/`로 이동한다.
- **리서치**: 외부 자료와 가설. 제품 동작 계약으로 사용하지 않는다.
- **보관**: 대체되었거나 구현 완료된 역사 기록. 현재 판단의 단독 근거로 사용하지 않는다.

상세 규칙: [[policies/README]] | [[plans/README]] | [[research/README]] | [[archive/README]]

## 🏠 현재 정책

### 도메인·데이터

- [[policies/domain/schedule-shift-rules]] — 일정 window·이동·연쇄·intent·완료·today·anchor·선택·시간대·오프라인 배출 규칙의 단일 기준
- [[policies/domain/firestore-data-model-contract]] — Firestore Rules/Indexes/Seed/Cloud Functions 계약
- [[policies/domain/guide-authoring]] — Guide JSON 작성 규약
- [[policies/domain/family-invite-flow]] — 가족 초대 플로우
- [[policies/domain/fuzzy-date-algorithm]] — 기간·정밀도 계산의 구현 참조(규칙은 schedule-shift-rules)
- [[policies/domain/two-track-reminder-strategy]] — 네 브리핑 범위와 알림 현행 동작·구현 공백
- [[policies/domain/promoted-individual-reminders]] — 자동 승격 Todo의 개별 예약 기본값과 구현 한계

### 제품·내비게이션

- [[policies/product/service-overview]] — 제품 개요
- [[policies/product/user-state-diagram]] — 인증·온보딩·네비게이션 상태

### 아키텍처·소스 참조

- [[policies/architecture/software-architecture]] — Firestore 접근·인증 아키텍처
- [[architecture/Todo]] | [[architecture/Guide]] | [[architecture/FamilyMember]]
- [[architecture/AppState]] | [[architecture/RescheduleCoordinator]]
- [[architecture/TodoRepository]] | [[architecture/FamilyRepository]] | [[architecture/AuthRepository]]
- [[architecture/ScheduleShiftService]] | [[architecture/FamilyDataStore]]
- [[architecture/HomeViewModel]] | [[architecture/NewEditViewModel]] | [[architecture/ScheduleEditViewModel]]

### 디자인·다국어·개인정보

- [[policies/design/figma-validation-protocol]] — Figma ↔ 앱 비교 규칙
- [[figma-sync/ds-designer-handoff-2026-11-17]] — 디자이너 인계: DS 현재 상태, 덮어쓰기 경로, Figma 이탈 판정 목록 (2026-11-17)
- [[figma-sync/research-agentic-workflow-2026-11]] — Figma→iOS 에이전트 워크플로 리서치 (2026-09~11)
- [[figma-sync/research-flow-driven-tests-2026-11]] — Figma 유저 플로우 기반 iOS 자동 테스트 조사
- [[policies/design/visual-testing-guide-for-designer]] — 디자이너용 시각 테스트 규칙
- [[policies/localization/i18n-implementation-adr]] — i18n 구현 결정
- [[policies/privacy/ip-geolocation-privacy-guide]] — IP Geolocation 개인정보·심사 대응
- [[policies/privacy/2026-11-26-app-privacy-answers]] — App Store Connect App Privacy 답변 초안(데이터 종류별 답, 매니페스트 변경 제안)
- [[policies/privacy/2026-11-26-siwa-revoke-setup]] — Sign in with Apple 토큰 폐기를 위한 Apple 개발자 콘솔·Firebase 설정 안내(오너용)

### 운영

- [[policies/operations/ios-distribution-pipeline]] — iOS 빌드·배포 파이프라인
- [[policies/operations/env-setup-guide]] — CI/CD 환경 변수
- [[policies/operations/known-traps]] — 개발 함정 모음
- [[policies/operations/build-traps]] — 빌드 전 점검
- [[policies/operations/simulator-debugging]] — 시뮬레이터 디버깅
- [[policies/operations/ai-agent-rules]] — 에이전트 작업 규칙
- [[policies/operations/modularity-budget]] — 파일 도메인 예산 가드와 예외 6개
- [[policies/operations/domain-split-program]] — 도메인 분할 프로그램 마감 기록(분할 목록·가드 5개·예외 6개·함정)
- [[policies/operations/firebase-deploy]] — Firebase 프로젝트·Rules 배포와 Firestore REST 직접 조회
- [[policies/operations/review-receipts]] — 리뷰 영수증(독립·self) 판정 범위, 테스트 제거 검사, 훅, Docs Bot 절차
- [[policies/operations/autopilot-train]] — 오토파일럿 통합 줄, 판정 기준 1-14, 디자이너 머지, imac 야간 리드, 라벨
- [[policies/operations/local-build-deploy]] — 로컬 빌드·배포 명령, 빌드 슬롯(build-slot.sh), 디스크 여유 규칙, 완료 보고 정확성
- [[policies/operations/firebase-emulator]] — 에뮬레이터 실행·로그인·알려진 함정
- [[policies/operations/firebase-emulator-testing]] — 에뮬레이터 기반 테스트 작성·실행 규칙
- [[policies/operations/worktree-rules]] — worktree 분기 규칙과 병렬 에이전트 격리
- [[policies/operations/security-boundary]] — 시크릿 커밋 금지, 수동 리뷰 경계, prod 조작 금지
- [[policies/operations/agent-harness]] — 런타임 중립 가드(Claude Code·pi·prime-agent 어댑터), reference-transaction 훅, 스킬 링크, 리뷰어 신원
- [[policies/operations/skill-routing]] — 스킬 명시 로드·위임·코드 리뷰 auditor 규칙
- [[policies/operations/screen-proof-recording]] — `record-proof.sh` 화면 증거 수집 규칙
- [[policies/operations/simulator-operating-rules]] — 부팅 상한 2대, 캡처·녹화 가드, `sim-guard.sh` 종료 코드

## 🛠 구현 계획

- [[plans/data-model/export-feature]] — Family/Todo Export 후속 이슈 (현재 미구현)
- [[plans/design/figma-app-validation-plan]] — Figma ↔ 앱 자동 검증 구현 계획
- [[plans/design/onboarding-ui-improvement-plan]] — 온보딩 UI 진단과 단계별 개선 계획
- [[plans/localization/i18n-figma-handoff-and-qa]] — i18n Figma 핸드오프·QA 계획
- [[plans/testing/fuzzy-date-verification]] — fuzzy 승격 연결·달력 경계 검증 계획과 실행 상태
- [[plans/testing/partial-user-flow-coverage-handoff-2026-11-14]] — 중요 사용자 흐름 8개의 현재 테스트 공백과 후속 작업·완료 기준

## 투자자 설명 자료

- [Fuzzy date 알고리즘 설명 HTML](investor/fuzzy-date.html) — 구현된 기간 표현의 강점과 미검증 사업 가설

## 🔬 리서치

- [[research/reminders/fuzzy-date-reminder-strategy]] — 기존 fuzzy-date 연구 (현재 정책은 2-트랙 문서)
- [[research/siri/siri-fuzzy-todo-capture-2026-11]] — Siri fuzzy capture 선행 조사 (구현 전 스냅샷)
- [[research/siri/siri-fuzzy-capture-decision-2026-11-08]] — App Intents 구현 결정과 검증·미검증 범위
- [[research/siri/siri-capture-simulator-automation]] — Siri 캡처 자동 검증과 실기기 검증 경계
- [[research/siri/siri-capture-eval-2026-11-09]] — Siri Todo 생성 평가 세트 (수동 실행, 실패 분류 포함)
- [[research/domain/firestore-region-strategy]] — Firestore 글로벌 리전 조사
- [[research/product/growth-stack-research]] — 그로스 스택 조사
- [[research/product/research_branding_todosets_20260404]] — Guide 브랜딩 조사
- [[research/2026-11-25-account-deletion]] — 앱 안 계정 삭제(App Review 5.1.1(v)) 조사, 공유 가족 처리 선택지와 오너 질문
- [[research/2026-11-25-privacy-inventory]] — 앱·서버의 실제 수집 데이터와 Privacy Manifest·처리방침 선언 대조, 보관 기간과 오너 질문
- [[research/2026-11-26-f6-duration-rule-plan]] — F-6: duration 있는 규칙의 anchor 재계산 끝(G36) 수정 계획, 코드 위치·예시·출시 순서·증명·레인 브리프
- [[research/product/2026-11-24-moddable-ui-marketplace]] — 모딩 가능한 UI·디자인 언어 마켓 조사와 변경안 (arena, 오너 결정 포함)
- [[research/localization/i18n-figma-workflow-research-ko]] | [[research/localization/i18n-figma-workflow-executive-summary-ko]]
- [[research/agents/managed-agents-architecture]] — Managed Agents 조사
- [[research/analytics/bigquery-looker-semantic-agent-report]] — BigQuery/LookML 조사
- [[research/build/xcode-cloud-platform-evidence-2026-11-14]] — Apple 문서로 확인한 Xcode Cloud 플랫폼 사실·추론·계정 확인 항목 (보관(제거됨))
- [[research/build/xcode-cloud-pipeline-evidence-2026-11-14]] — 현재 로컬 빌드 파이프라인의 이관 가능 범위와 증거 계약 (보관(제거됨))
- [[research/build/xcode-cloud-orca-evidence-2026-11-14]] — App Store Connect API·인증·Orca 레인 연동 근거 (보관(제거됨))
- [[research/build/xcode-cloud-orca-migration-2026-11-14]] — Orca와 Xcode Cloud 이전 방안, 단계별 완료 기준과 미검증 범위 (보관(제거됨))
- [[research/build/xcode-cloud-report-review-2026-11-14]] — 이전 방안 보고서의 독립 리뷰 기록 (조사 시점 스냅샷) (보관(제거됨))
- [[research/monetization/isoapp-ad-architecture]] — 광고 아키텍처 조사
- `research/monetization/*.pdf` — 광고·ATT·퍼블리셔 전략 원문
- `newsletter/` — 경쟁사·시장 동향 리포트
- [[research/schedule/shift-bugs-vs-formal-2026-11-22]] — 일정 밀기·당기기 버그 15개와 형식 모델이 놓친 이유, 그림 설명(HTML, 키보드로 한 장씩)
- [[research/2026-11-26-min-version-gate]] — 최소 앱 버전 게이트 조사: 거부된 동기화 작업의 실제 처리, 선택지, 필수 필드 Rules 순서 규칙, 오너 결정
- [[plans/data-model/2026-11-26-min-version-gate-design]] — 최소 앱 버전 게이트 설계: 쓰기 수준, appConfig 문서, 차단 화면과 큐, client_write_level, Rules 호환 검사

## 🗄 보관·호환 문서

- [[archive/superseded/2026-11-02/README]] — 코드 불일치 문서 원문과 현행화 범위
- [[archive/data-model/README]] — 보관 데이터 모델 문서 안내
- [[archive/data-model/validation/README]] — 구현 전후 검증 스냅샷
- [[archive/implemented/cloud-functions-deletion-lifecycle]] — 구현 완료 이슈 기록
- [[archive/data-model/legacy/parentodo-master-document]] — 대체된 초기 마스터 문서
- [[archive/data-model/decisions/data-model-interview]] — 초기 정책 인터뷰
- [[data-model-decisions]] — 검증 스크립트가 읽는 원본 결정 로그. 최신 계약은 위 `policies/domain/` 문서를 우선한다.
- [[data-model-implementation-gap-report]] — 2026-05-31 생성 갭 리포트. 경로 호환을 위해 남긴 역사 스냅샷이며 현재 계획이 아니다.

## 📚 작업 기록

- [[sessions/2026-11-04-audit-remediation-verification]] — 감사 지적별 처리와 실제 빌드·테스트 증거 및 검증 한계
- [[sessions/2026-11-11-designer-workstation-triage]] — 별도 Mac 디자인 환경 보고의 소스 대조, 시드 스크립트 재작성, 지역 필터 수정과 미검증 범위
- `sessions/` — 세션 로그. 정책 출처로 사용하기 전에 현재 코드와 정책 문서로 재확인한다.
- [[policies/README]] — 정책 문서 보관 규칙
- [[plans/README]] — 구현 계획 문서 보관 규칙

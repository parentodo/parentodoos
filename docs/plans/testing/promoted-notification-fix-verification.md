# 자동 승격 개별 알림 수정 검증 결과

2026-11-03. `fix/promoted-fuzzy-notifications` 작업 트리의 수정된 코드로 실행했다. 아직 병합·배포하지 않았다. 예약 기본값은 [[policies/domain/promoted-individual-reminders]]에 기록한다.

## 수정 전과 후

기준 제품 코드 `53bec87`의 이전 실제 unit 실행은 1,153개 중 1,152개 통과, 1개 실패였다. 실패한 `FuzzyNotificationVerificationTests/promotedFuzzyTodoProducesIndividualRequest()`는 승격된 Todo ID에 연결된 개별 요청이 없음을 확인했다. 이는 수정 전 증거이며 수정 후 결과로 재사용하지 않았다.

수정 후에는 같은 원본 테스트를 바이트 단위로 보존한 채 실행해 통과했다. 자동 승격 결과를 Todo와 함께 전달하고 비법정 생성기를 연결했다. Todo의 원래 유형, 기존 승격 임계값, 법정·습관 정책과 저장 모델은 바꾸지 않았다.

## 실제 실행 결과

| 검사 | 결과 |
|---|---|
| 엄격한 SwiftLint | 197개 파일, 위반 0개 |
| Unit | 1,162 통과, 실패·skip 0 |
| Integration | 70 통과, 실패·skip 0 |
| UI onboarding | 전용 simulator에서 1 통과, 실패·skip 0 |
| Integration 분류 규약 | 표준 runner의 동일 블록 별도 실행 통과, 14 suite |
| 커버리지 | unit·Integration의 per-file MAX 81.5%, 동일 80% 검사 블록 별도 실행 통과 |

Unit과 Integration은 `-parallel-testing-enabled NO`로 실행했다. 새 테스트는 세 자동 승격 유형의 metadata, 미래 오전 9시, 유예 상한, DST, 불교력 환경의 날짜 해석, 중복 add 방지와 제거·교체 동작을 확인한다. 원래 연간 일정과 완료 Todo 대조군도 유지했다.

표준 `local-build.sh` 전체를 실행한 것은 아니다. 광범위한 preflight 조사와 다른 booted simulator의 Keychain 초기화를 피하려고 세 개의 별도 xcodebuild 프로세스를 사용했다. 이후 표준 runner의 Integration 분류 규약과 커버리지 계산·검증 블록을 변경 없이 별도 실행했다. 커버리지는 실제 line union이나 UI coverage가 아니다.

Unit에는 기존 RenderTests 위치의 State·FocusState 접근 runtime warning 10개가 기록됐다. 테스트 실패는 없지만 경고가 없는 실행은 아니다. 전용 emulator·simulator와 임시 의존성 링크는 정리했다.

## 증거와 한계

작업 트리의 `.audit/evidence/postfix/`에 실제 summary·test tree, 명령·exit code, 소스 SHA-256, 커버리지 gate 결과와 원본 검사 script hash를 보존했다. 전체 xcresult는 `/tmp/fuzzy-fix-resume-verification/attempt4/`에 있다. `.audit/verification.md`는 실행 방식과 이전 실패를 함께 설명한다.

확인한 것은 요청 생성과 테스트된 수명주기다. OS의 실기기 전달, 64슬롯 경합에서의 모든 요청 보존, 영구 승격과 수동 승격 UI를 보장하지 않는다. 커밋·병합·배포 상태는 테스트 통과와 별개다.

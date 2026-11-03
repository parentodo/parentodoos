# Fuzzy date 검증 계획과 실행 기록

> 분류: 실행 계획과 수정 전 기록. 기준 코드 `53bec87`, 2026-11-02. 2026-11-03 수정 후 unit 1,162개·Integration 70개·UI 1개 통과와 별도 커버리지 gate 81.5% 결과는 [[plans/testing/promoted-notification-fix-verification]]에 기록한다. 아래 RED와 81.4%는 수정 전 결과다.

## 목적과 판정

기간 계산, 알림 라우팅, 저장, OS 전달은 서로 다른 경계다. 현행 동작은 [[policies/domain/fuzzy-date-algorithm]]과 [[policies/domain/two-track-reminder-strategy]]를 참조한다. 이전 설계의 제품 의도는 archive에 남긴다. 코드의 공백을 기대값으로 승인하지 않는다.

## 1. 승격 이후 요청 연결

`FuzzyNotificationVerificationTests`는 실제 `RescheduleCoordinator.performReschedule()`을 호출하고 `NotificationScheduling` fake에서 전체 요청을 기록한다.

- 미완료 Guide fuzzy Todo의 종료일을 평가일 5일 뒤로 두고 승격 결과를 확인한다.
- 같은 Todo에 연결된 미래 개별 요청과 브리핑 부재를 확인한다.
- annual event의 브리핑 생성은 양성 대조군, 완료 fuzzy의 요청 부재는 음성 대조군이다.
- pending fuzzy의 개별 요청 누락은 환경 복구 후 재현됐다. 실패를 비활성화하거나 예상 실패로 처리하지 않았다. 이 테스트는 기본 unit pass에 포함되므로, 제품 수정 전 표준 파이프라인은 red다. 수정 후에는 원래 테스트를 보존한 채 통과했다. 최신 결과는 별도 수정 검증 기록을 따른다.

기준일 경계 검사는 별도로 8·7·6일을 비교한다. 7·8·14·15·20·21일 노출 helper와 descriptor의 차이는 현재 특성 검사이며 승인된 발송 횟수나 OS 전달 결과가 아니다.

## 2. 기간 계산

`DateSelectionMonthRangeVerificationTests`는 2024~2031년 96개 월에서 전체·상순·중순·하순을 검사한다. 기대 월 길이는 독립적인 Gregorian 길이표와 윤년 식으로 계산한다. 시작·끝·정밀도·`dueAt`을 비교한다. 다른 달력·모든 시간대·모든 연도에 대한 증명은 아니다.

## 3. 실행과 증거

독립 worktree에서 다음 표준 경로를 사용한다. Auth·Firestore 에뮬레이터, unit·integration·UI pass 분리를 보존한다.

```bash
XCODEBUILD_DERIVED_DATA_PATH=/tmp/wt-fuzzy-verification \
PARENTODO_BUILD_LOG=/tmp/fuzzy-verification-build.log \
./scripts/local-build.sh
```

프로세스 전역 coordinator 상태 때문에 suite 내부 `.serialized`만으로 다른 suite와의 격리가 보장되지 않는다. 실행기는 기존 unit 직렬 설정을 유지해야 한다. 현재 조정기는 내부 `Date()`를 사용하므로 자정 경합은 입력과 실행 시각으로 진단한다. 빌드가 막히면 실행 실패와 컴파일 여부를 분리해 기록한다.

| 항목 | 상태 | 근거 |
|---|---|---|
| 회귀 테스트 두 파일 작성 | 컴파일·실행 확인 | `ParentodoTests/FuzzyNotificationVerificationTests.swift`, `DateSelectionMonthRangeVerificationTests.swift` |
| 최초 표준 실행 | 환경 차단, 종료 코드 1 | CoreSimulator 1171.7.0과 요구 버전 불일치. unit 실행 0개 기록은 `.audit/evidence/unit-xcresult-summary.json`에 보존 |
| 환경 복구 후 표준 실행 | unit 실패, 종료 코드 1 | `xcodebuild -runFirstLaunch`로 CoreSimulator 1174.21 복구. `.audit/verification-r2.md` |
| unit xcresult 최상위 집계 | 1,153개 중 통과 1,152개, 실패 1개 | `.audit/evidence/unit-r2-summary.json`. 기기별 파라미터 실행 집계와 구분 |
| 월 범위 2024~2031 | 96개 월 사례 통과 | 각 월 전체·상순·중순·하순의 날짜·정밀도·dueAt 검사 |
| 승격 요청 누락 재현 | 수정 전 재현, 이후 수정·회귀 통과 | Todo ID로 찾은 개별 요청이 nil. 미래 trigger 검사는 require 실패 이후라 미실행. [[plans/testing/fuzzy-promoted-notification-gap]] |
| 대조군·승격·노출 경계 | 통과 | annual event 브리핑, 완료 fuzzy 무알림, 8·7·6일 경계 및 노출 특성 검사 |
| 분리 Integration 실행 | 통과 | 최종 xcresult 70개 중 70개 통과. 최초 2회는 firebase-admin 부재로 Functions fixture 로드 실패 후 각각 8개 familyNotFound. 의존성 복구 후 같은 routing 통과 |
| 분리 UI 실행 | 통과 | 새 전용 iPhone 17 Pro simulator에서 LoginUITest.testFullOnboarding 1개 통과. 기존 Keychain 미초기화. fuzzy 입력부터 OS 전달까지의 검사는 아님 |
| 보존 결과의 비UI 소스 커버리지 | 진단 계산 81.4% | local-build.sh의 동일 per-file MAX 계산식, 기준 80%. Views·UI 제외. 표준 gate는 실행되지 않았으며 전체 파이프라인은 unit 실패로 red |
| 앱 입력·저장·재실행 경로 | 미실행 | mock 통과로 대체하지 않음 |
| 실제 iOS 알림 전달 | 미실행 | pending 요청과 구분 |
| TLA+ 모델 | 보류 | 구체적인 비동기 순서 위험을 실제 Swift로 재현한 뒤 가치 판단 |

## 추적 중인 검증 항목

| ID | 위험 | 현재 근거와 상태 |
|---|---|---|
| FZ-001 | 승격 후 개별 요청 누락 | [[plans/testing/fuzzy-promoted-notification-gap]]에 재현 입력·실패 단언·후속 기준과 수정 후 통과 기록. 영구 승격·실제 전달은 별도 |
| FZ-002 | 대상 월 대신 현재 월말로 승격 판정 | PromotionEngine 정적 확인. 다른 대상 월 경계의 실행 검증 대기 |
| FZ-003 | 노출 날짜 개수와 반복 발송 횟수 차이 | descriptor 필터·반복 요청 소스 확인. 실제 장기간 전달 미검증 |

## 후속 검증

최초 환경 차단 기록은 `.audit/verification-r1.md`와 `.audit/evidence/local-build-run.log`, `local-build-detail.log`에 보존했다. 사용자의 SW 설치 승인 후 Xcode 번들 구성요소를 설치해 복구했고 같은 표준 명령을 재실행했다. 재실행 기록은 `.audit/verification-r2.md`, 로그는 `.audit/evidence/local-build-r2-run.log`와 `local-build-r2-detail.log`다. 사용자 시뮬레이터·전역 캐시는 강제 초기화하지 않았다. 사용량 제한은 발생하지 않았다.

표준 실행기는 unit 실패 시 중단하므로 Integration·UI·coverage는 그 실행에서 시작하지 않았다. 분리한 Integration 최종 실행은 70개 모두 통과했다. `.audit/verification-r3.md`와 `.audit/evidence/integration-r3/`에 명령, 초기 fixture 실패 2회, 성공 결과를 보존했다. Functions 포트가 열려 있어도 함수 정의가 로드되지 않을 수 있으므로 로그에서 실제 callable 로드를 확인했다. 같은 lockfile의 기존 의존성을 일시 링크했고 종료 후 링크만 제거했다. Node 20 대신 호스트 Node 25 사용, 테스트 종료 후 Firestore shutdown timeout 경고는 남아 있다. UI는 새 전용 simulator를 UUID로 지정해 실행했고 온보딩 1개가 통과했다. 기존 Keychain을 초기화하지 않았고, 생성한 simulator만 shutdown했다. UI 기록과 보존된 개별 결과는 `.audit/verification-r4.md`, `.audit/evidence/ui-r4/`에 있다. UI 범위는 로그인·자녀 온보딩·Guide 선택·Home Todo·Contents 미리보기이며 fuzzy 알림의 실제 전달 검증은 아니다.

표준 coverage gate는 unit 실패 때문에 실행되지 않았다. 다만 보존된 unit·Integration 결과에 `local-build.sh`의 동일한 per-file MAX 계산식을 별도 적용해 81.4%를 확인했다. Views와 UI는 제외되며 실제 line union이 아닌 파일별 최대 coveredLines의 합이다. 계산식은 `.audit/calculate-preserved-coverage.py`, 계산 결과는 `.audit/evidence/preserved-coverage-calculation.json`, 원본 xccov 보고서는 `.audit/evidence/unit-r2-coverage.json`과 `.audit/evidence/integration-r3/coverage.json`에 보존했다. 별도 단계와 커버리지 수치가 기준을 충족해도 표준 전체 검증은 unit 실패 때문에 red다.

단일 연결 검사 이후에는 창·노출 경계, slot 포화, 추가 실패·재시도, 재시작과 구독·Member 범위를 검사한다. 실제 앱에서 날짜 선택·이동·완료 후 저장 데이터와 pending 요청을 함께 확인한다. 실제 전달은 기기에서 별도로 관측한다.

관련 결함을 찾으면 재현 입력과 실패 단언을 남기고 제품 수정은 별도 결정으로 분리한다. 단위 테스트 통과나 코드 구조만으로 투자자 자료의 성과 수치를 만들지 않는다. 사용량 제한은 발생 시각부터 3시간 이후 재시도하며, 다른 환경 실패와 구분한다.

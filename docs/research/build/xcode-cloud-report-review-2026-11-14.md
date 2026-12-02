2026-11-22: 소유자 결정으로 Xcode Cloud 빌드를 제거했다. 이 문서는 조사 기록으로만 남긴다.

# Xcode Cloud·Orca 이전 보고서 독립 리뷰

- 작성일: 2026-11-14
- 리뷰 대상: `docs/research/build/xcode-cloud-orca-migration-2026-11-14.md`
- 리뷰 당시 대상 경로: `/Volumes/Build/Worktrees/xcloud-report/docs/research/build/xcode-cloud-orca-migration-2026-11-14.md` (해당 워크트리는 제거됐고, 문서는 현재 저장소에 복원됐다)
- 기준 커밋: `6d284639e0e5a4099f3b0fd254b780473da2b00c`
- 리뷰 범위: 문서·저장소·Apple 공식 문서의 읽기 전용 대조. 프로덕션 코드, 워크플로, Cloud/API, 계정은 변경하지 않았다.
- 성격: 리뷰 기록. 제품 동작 계약이 아니다.
- throughput checkpoint: n/a, read-only investigation.
- 판정 (delta, corrected report): **APPROVE**
- 초기 판정 (2026-11-14, corrected report 이전): **REQUEST_CHANGES**. 초기 기록은 §1-§6에 보존한다.
- Reviewed report SHA-256: `038564d23e6761d0ced857b05624c5bcc3b94e44d2c49f1707ddd6955cbbb229`
- Reviewed report line count: 292 (초기 275행)
- 복원 후 변경: 대상 문서의 제거된 워크트리 경로 3개를 저장소 상대 경로로 바꾸고, 문서 끝에 `2026-11-14` 통합 기록 절을 추가했으며, 머리말 메타데이터를 trailing space 없는 목록으로 정리했다. 아래 SHA-256과 줄 수는 리뷰 당시 원본 바이트 기록이며, 이 리뷰는 이후 통합 커밋의 리뷰가 아니다.

> 문서 구성: §0은 corrected report의 delta 리뷰다. §1-§6은 corrected report 이전의 초기 리뷰 기록이다. §1-§6의 "최종 N"은 초기 275행 보고서 기준이고, corrected report의 줄 번호는 §0에 적었다.

## 0. Delta review (corrected report)

- Reviewed bytes: `docs/research/build/xcode-cloud-orca-migration-2026-11-14.md` (리뷰 당시 경로는 위와 같다)
- SHA-256: `038564d23e6761d0ced857b05624c5bcc3b94e44d2c49f1707ddd6955cbbb229`
- Line count: 292 (초기 275행)
- Current verdict: **APPROVE**

### 0.1 Corrected-finding status

| ID | Corrected report location | Status | Evidence |
|---|---|---|---|
| P1-1 | 82-90, 112-114, 221, 272, 279 | FIXED | API 표에 `GET /v1/ciBuildActions/{id}/testResults` 추가. 114행이 페이지네이션, xcresult 실행 수, 건너뜀 제외, 0/누락 실패, 이중 계산 금지를 규정. 221행이 완료 기준을 바꿈. A13과 R2(225-237) 추가. |
| P1-2 | 146, 159, 221 | FIXED | 146행 "직렬 실행", 159행 `-parallel-testing-enabled NO` 보존과 Cloud test plan 동등 설정 확인, 221행 직렬 test plan. |
| P2-1 | 185, 246, 283 | FIXED | 185행이 전체 이력 필요와 생략 금지를 규정, 246행이 이력 깊이를 미검증으로 둠, R6 인용. |
| P2-2 | 167, 246 | FIXED | 167행이 `parentodo-ios/project.yml:5` 16.0과 137행 Xcode 27.3을 명시하고 의도·툴체인 대조를 요구. 선언값으로 컴파일러/Cloud 가용 버전을 추정하지 말라고 함. |
| P2-3 | 279 | FIXED | R2에 `225-237` 추가. |
| P2-4 | 85, 135 | FIXED | 85행이 `GET /v1/ciWorkflows/{id}/buildRuns`를 명시, 135행이 제품별 목록, 컬렉션 부재, SHA 필터 없음, 클라이언트 대조를 명시. |
| P3-1 | 129 | FIXED | 요청 시점 workflow 설정, Xcode 환경, destination 기기·런타임, 테스트 범위 기록. 이후 수정된 workflow 설정을 과거 빌드에 쓰지 말라고 함. |
| P3-2 | 11, 13, 150, 284 | FIXED | 13행이 사용자 요구와 shipped enforcement를 분리하고, 기준 커밋의 UDID/2대 검사, `fix/visible-ui-tests` 레인을 명시. R7 추가. |
| P3-3 | 11 | FIXED | "녹화 파일"을 "스크린샷·결과 번들"로 좁힘. |
| P3-4 | 11 | FIXED | 유닛 우선 이유(서명·업로드 자격 증명 분리)를 명시. |
| P3-5 | 286 | FIXED | prompt·mode·작업 시작 증거 문장 제거. |

### 0.2 New claims verified

- `CiTestStatus`의 값은 `SUCCESS`, `FAILURE`, `MIXED`, `SKIPPED`, `EXPECTED_FAILURE`다. A13의 `CiTestResult`가 이 타입을 링크한다. 114행의 건너뜀 처리는 API로 확인 가능하다.
- `xcrun xcresulttool get test-results summary --schema` (version 25502, schema 0.5.0)에 `totalTestCount`, `passedTests`, `failedTests`, `skippedTests`, `expectedFailures`가 있다. 114행의 xcresult 실행 수 방식은 도구로 확인 가능하다.
- `fix/visible-ui-tests`는 `/Volumes/Build/Worktrees/visible-ui-tests`, HEAD `e3f7c4f`다. `369e3e6` "require one visible iPhone 18 Pro for UI test runners", `2d117f1`, `157e44e`, `e3f7c4f`가 단일 iPhone 18 Pro 선택, `sim-guard prepare`, 레인 증거를 추가한다. 13행의 "진행 중"은 사실이다. 17행은 이를 배포된 동작으로 취급하지 않는다.
- 17, 92, 252행은 실제 Cloud 실행이 없음을 명시하고, 292행은 구현 시 계정 확인과 완료 기준을 다시 적용하라고 한다. live Cloud 실험을 주장하지 않는다.

### 0.3 Remaining non-blocking notes

- 13행의 `[R7]`은 기준 커밋 검사만 가리킨다. "강제화 변경 진행 중"은 `visible-ui-tests` 레인의 보고서(`docs/plans/testing/2026-11-14-visible-ui-report.md`)나 `e3f7c4f`를 인용하면 더 좋다. 주장 자체는 사실이다.
- 114행의 xcresult 방식은 A13/R2에 직접 인용되지 않는다. `xcresulttool`을 출처에 추가하거나 구현 제안으로 표시하면 더 좋다. 방식 자체는 도구 스키마로 확인했다.
- 두 항목은 출처 표기 개선이며, 구현 지침의 타당성이나 verdict를 바꾸지 않는다.

### 0.4 Verdict

**APPROVE**

corrected report는 P1 두 건과 P2 네 건, P3 다섯 건을 모두 반영했다. 새로운 `testResults`/xcresult 실행 수, 직렬 실행, 이력 깊이, `project.yml` 버전 의도, 목록 API, destination 스냅샷, 사용자 요구와 shipped enforcement 구분은 근거와 맞는다. 실제 Cloud 실험을 성공으로 주장하지 않는다. 남은 두 항목은 비차단 출처 표기 개선이다.

## 1. 판정 요약

> 이 절은 corrected report 이전의 초기 리뷰 요약이다. 현재 판정은 §0의 APPROVE다.

최종 보고서는 원본 레인의 다섯 가지 알려진 오류를 실제로 교정했다. 시뮬레이터 구분, 잘못된 SHA 절단 예시 제거, 웹훅 ID 비인증 처리, 같은 SHA만으로 재사용 금지, 오래된 릴리스 노트로 현재 버전을 단정하지 않기가 모두 본문에 반영되어 있다. 프로젝트 부재, 테스트 액션의 두 단계, 커스텀 스크립트 산출물 수명, GUI 미제공, 가격·compute 합산, 30일 보관, 취소 API 부재도 공식 문서와 일치한다.

남은 문제는 결론이 아니라 증거 경로다. 첫째, "실행 테스트 수"를 확인하는 API 경로가 빠져 있어 `completionStatus=SUCCEEDED`와 액션 목록만으로는 0개 테스트를 걸러낼 수 없다. 둘째, 첫 이전 대상으로 권장한 유닛 테스트의 직렬 실행 조건이 빠져 있어 Swift Testing의 프로세스 전역 상태 가정이 깨질 수 있다. 이 두 가지는 구현 단계에서 바로 막히므로 P1으로 둔다.

## 2. 발견 사항 (심각도 순)

| ID | 심각도 | 위치 | 문제 | 수정 |
|---|---|---|---|---|
| P1-1 | P1 | 최종 80-86, 108, 118-120, 207 | 실행 테스트 수를 확인할 API 경로가 없다. `executedTests`의 출처가 없다. | `GET /v1/ciBuildActions/{id}/testResults`를 API 흐름에 추가하거나, 다운로드한 xcresult에서 실행 수를 추출한다고 명시한다. |
| P1-2 | P1 | 최종 138, 207 | 유닛 테스트의 `-parallel-testing-enabled NO` / test plan 직렬 실행 조건이 빠졌다. | test plan의 병렬 실행을 끄거나 같은 플래그를 유지한다고 §5·§8에 적는다. |
| P2-1 | P2 | 최종 169, 171, 229-235 | 리뷰 영수증의 `git merge-base --is-ancestor`가 요구하는 전체 Git 이력(얕은 클론 위험)이 빠졌다. | §6과 §10에 체크아웃 이력 깊이 확인·`git fetch --unshallow` 필요성을 추가한다. |
| P2-2 | P2 | 최종 13, 155 | `parentodo-ios/project.yml:5`의 `xcodeVersion: "16.0"`과 같은 파일 137행의 Xcode 27.3 전제가 빠졌다. | 선택한 Cloud Xcode 환경과 `project.yml`의 `xcodeVersion`을 맞추거나 유지 이유를 적는다. |
| P2-3 | P2 | 최종 263 (R2) | R2가 "실행 수"를 인용하지만 인용 범위 `38-48,255-330,354-466`에 실행 수 추출부(225-237)가 없다. | R2에 `225-237`을 추가한다. |
| P2-4 | P2 | 최종 80-86, 127 | "기존 실행 목록"을 확인한다고 하지만 목록 엔드포인트가 없다. `GET /v1/ciBuildRuns` 컬렉션은 없다. | `GET /v1/ciWorkflows/{id}/buildRuns` 또는 `GET /v1/ciProducts/{id}/buildRuns`를 명시하고 SHA 필터 없음·페이지네이션을 적는다. |
| P3-1 | P3 | 최종 123 | `configurationFingerprint`에 destination 기기·런타임이 없고, 요청 시점 스냅샷이라는 설명도 없다. | destination과 "요청 시점 기록"을 추가한다. |
| P3-2 | P3 | 최종 11, 142 | "iPhone 18 Pro 시뮬레이터 한 대"는 저장소가 강제하지 않는다. UDID만 검사하고, `sim-guard.sh`는 2대까지 허용한다. | 운영 절차임을 밝히거나 device type 가드를 추가한다. |
| P3-3 | P3 | 최종 11 | "녹화 파일"은 Apple 문서가 보장하는 범위보다 넓다. 문서가 보장하는 것은 UI 테스트가 만든 스크린샷이 포함된 결과 번들이다. | "테스트가 만든 스크린샷·결과 번들"로 좁히거나, 영상은 미확인으로 표시한다. |
| P3-4 | P3 | 최종 11, 200-212 | 첫 이전 순서가 파이프라인 레인의 "아카이브 먼저"와 다르지만 이유가 없다. | 유닛 테스트를 먼저 두는 이유(서명·emulator 불필요)를 한 문장으로 적는다. |
| P3-5 | P3 | 최종 269 | "Orca의 prompt·mode·작업 시작 증거가 확인된 뒤"는 이 리뷰에서 확인할 수 없는 과정 주장이다. | 근거를 붙이거나 문장을 제거한다. |

### P1-1. 실행 테스트 수의 출처가 없다

최종 보고서는 108행에서 "테스트가 0개였는지"를 확인해야 한다고 적고, 118-120행의 `BUILD_RESULT`에 `executedTests`를 넣고, 207행의 유닛 실험 완료 기준을 "실제 실행 수가 0보다 크고"로 둔다. 그런데 80-86행의 API 흐름에는 액션과 산출물만 있고 테스트 결과를 읽는 단계가 없다. `completionStatus=SUCCEEDED`는 테스트가 0개여도 성공할 수 있으므로, 이 흐름만으로는 보고서가 스스로 요구한 검사를 수행할 수 없다.

저장소도 이 실패 모드를 알고 있다. `scripts/build/lib/test-passes.sh:210-222`는 "reported no executed-test count"와 "executed 0 tests"를 실패로 처리한다. 전체 상태만으로 통과시키면 이 가드가 막던 문제가 Cloud 게이트에서 다시 열린다.

Apple 문서는 `GET /v1/ciBuildActions/{id}/testResults`를 제공한다. 설명은 "List all test results for a specific test action Xcode Cloud performed as part of a build."다. `CiTestResult`는 `className`, `name`, `status`, `destinationTestResults`, `fileSource`, `message`를 돌려주고, `limit` 최대값은 200이다. `CiBuildAction`의 관계에도 `testResults`가 있다. 따라서 수정은 API 표에 한 줄을 추가하고 `executedTests`를 이 응답(페이지네이션 포함)에서 세거나, `CI_RESULT_BUNDLE_PATH`로 받은 xcresult에서 센다고 명시하는 것이다.

주의: 최종 173행은 "공식 xcresult·로그는 Cloud 아티팩트 API로 수집"이라고 적지만, 이를 `executedTests`와 연결하지 않는다. xcresult 경로를 쓸 경우에도 실행 수 추출 명령과 0건 거부 조건을 적어야 한다.

### P1-2. 유닛 테스트의 직렬 실행 조건이 빠졌다

저장소의 유닛 pass는 `-parallel-testing-enabled NO`를 사용한다. `scripts/build/lib/test-passes.sh:242-254`이 그렇고, 257-261행 주석은 이 플래그가 "load-bearing for unit tests"라고 설명한다. Swift Testing이 프로세스 전역 `RescheduleCoordinator` 알림 상태를 바꾸는 suite를 병렬로 돌리면 결정적 단언이 순서 의존 실패로 바뀐다는 내용이다.

최종 보고서는 138행에서 "Integration·UI가 제외된 공유 test plan, 실행 수·coverage 수집"이라고만 적고, 207행의 완료 기준에도 직렬 실행이 없다. Xcode Cloud의 test action은 test plan을 쓸 수 있으므로, test plan의 병렬 실행을 끄거나 같은 `xcodebuild` 플래그를 유지해야 한다. 이 조건이 빠지면 첫 유닛 실험이 간헐적으로 실패하고, 그 실패를 Cloud 환경 문제로 오진할 수 있다.

### P2-1. 얕은 클론과 리뷰 영수증 계약

`scripts/review/review-receipt.sh` 의 `is_ancestor`는 `git merge-base --is-ancestor`로 base와 head의 계보를 검사한다. `cmd_record` 는 base가 head의 조상이어야 하고, `verify_with` 는 rev가 영수증 범위 안에 있어야 한다고 요구한다. 전체 이력이 없는 얕은 체크아웃에서는 이 검사가 실패할 수 있다. 원본 파이프라인 보고서 §6도 "얕은 클론"을 차단 요소로 적었다.

최종 169행은 리뷰 영수증이 Git common 디렉터리에 연결된다고만 하고, 229-235행의 미검증 범위에도 체크아웃 깊이가 없다. Cloud 체크아웃이 전체 이력을 주는지 확인하고, 필요하면 `ci_post_clone.sh`에서 `git fetch --unshallow`를 실행해야 한다.

### P2-2. `project.yml`의 Xcode 버전 선언

`parentodo-ios/project.yml:5`는 `xcodeVersion: "16.0"`을 선언한다. 같은 파일 137행 주석은 Xcode 27.3의 preview linking 동작을 언급한다. 최종 13행은 "사용 가능한 Cloud Xcode 버전을 먼저 해결"하라고 하지만, 155행은 `project.yml`을 생성 출처로만 소개하고 이 선언값을 다루지 않는다. Cloud가 Xcode 27 계열을 제공하더라도 생성 프로젝트의 `xcodeVersion`이 16.0으로 남아 있으면 도구 동작이 예상과 달라질 수 있다. 선택한 Cloud Xcode와 `project.yml`의 값을 맞추는 항목을 §6에 추가하는 편이 좋다.

### P2-3. R2 인용 범위가 실행 수를 포함하지 않는다

최종 263행 R2는 `scripts/build/lib/test-passes.sh` at 0e5a23ce, lines 38-48,255-330,354-466을 인용하면서 "실행 수"를 확인했다고 적는다. 실제 실행 수 추출은 225-237행에 있다.

```bash
executed="$(tail -c +"$((pass_log_offset + 1))" "$BUILD_LOG" \
  | grep -aoE 'Executed [0-9]+ test|Test run with [0-9]+ test' \
  | grep -oE '[0-9]+' | sort -n | tail -1 || true)"
```

인용 범위에 이 구간이 없으므로, 독자는 R2만으로 "실행 수" 근거를 찾을 수 없다. R2에 `225-237`을 추가해야 한다.

### P2-4. 중복 확인 목록 엔드포인트가 이름 없이 지시된다

최종 127행은 "요청 원장과 기존 실행 목록으로 시작 여부를 먼저 확인한다"고 적는다. 하지만 80-86행의 API 표에는 목록 엔드포인트가 없고, `GET /v1/ciBuildRuns` 컬렉션도 존재하지 않는다. Apple API는 `GET /v1/ciWorkflows/{id}/buildRuns`와 `GET /v1/ciProducts/{id}/buildRuns`를 제공한다. 두 목록 모두 SHA 서버 필터가 없고 페이지네이션이 필요하다. 한 줄을 추가해 실제 경로와 한계를 적어야 한다.

### P3-1. `configurationFingerprint`의 범위

최종 123행은 지문에 "workflow 설정, 선택한 Xcode 환경과 테스트 범위"를 기록한다고 적는다. 여기에 destination 기기·런타임이 빠져 있다. 유닛 테스트는 destination 영향이 작지만, 통합 테스트나 다른 destination을 쓰는 검사에서는 같은 SHA·workflow라도 결과가 다를 수 있다. 또한 workflow를 빌드 후에 수정하면 현재 설정과 빌드 시점 설정이 달라지므로, 지문은 요청 시점에 기록한 스냅샷이어야 한다. 두 문장을 보강하는 편이 좋다.

### P3-2. iPhone 18 Pro 한 대는 코드가 강제하지 않는다

최종 11행과 142행은 "iPhone 18 Pro 시뮬레이터 한 대"를 현재 조건처럼 적는다. 저장소를 보면 `scripts/build/local-build.sh:269-273`은 UDID 형식만 검사하고, `scripts/build/sim-pool.sh`의 `choose_simulator`는 사용 가능한 iPhone 중 아무거나 고르며, `scripts/build/sim-guard.sh:30,158`는 동시에 2대까지 부팅을 허용한다. 원본 파이프라인 보고서도 이 제약이 운영 절차로만 지켜진다고 적었다. 최종 보고서가 요구사항을 서술하는 것은 맞지만, 코드가 보장한다고 읽히지 않게 "운영 절차"라고 밝히거나 device type 가드를 추가해야 한다.

### P3-3. "녹화 파일"의 범위

최종 11행은 "Cloud 테스트 결과나 녹화 파일을 실시간 DeviceHub 화면과 같은 증거로 인정하지 않는다"고 적는다. Apple의 첫 workflow 문서가 보장하는 것은 "A test result bundle, including screenshots you create in your automated user interface tests"다. Cloud가 실행 영상을 기본 제공하는지는 이번에 읽은 문서에서 확인되지 않았다. 문장 자체가 Cloud가 영상을 제공한다고 단정하지는 않지만, "녹화 파일"은 그렇게 읽힐 수 있다. "테스트가 만든 스크린샷·결과 번들"로 좁히는 편이 정확하다.

### P3-4. 첫 이전 순서의 근거

최종 11행은 유닛 테스트를 첫 이전 대상으로 권장한다. 원본 파이프라인 보고서 §5는 아카이브와 TestFlight 업로드를 먼저 옮기고 유닛 테스트를 그다음에 두라고 제안한다. 최종 보고서가 순서를 바꾸는 것은 가능하지만, 이유가 없다. 유닛 테스트가 서명·emulator·배포 자격 증명을 요구하지 않는다는 장점을 한 문장으로 적으면 독자가 혼동하지 않는다.

### P3-5. 확인하지 못한 과정 주장

최종 269행은 "Orca의 prompt·mode·작업 시작 증거가 확인된 뒤 조사했다"고 적는다. 세 작업 트리가 모두 기준 커밋 `6d28463`에 있다는 것은 확인했다. 그러나 prompt·mode·작업 시작 증거는 이 리뷰에서 읽지 못했다. 보고서의 결론에 영향을 주지 않으므로, 근거를 붙이거나 문장을 제거하는 편이 좋다.

## 3. 확인한 주장 (문제 없음)

| 주장 | 위치 | 확인 결과 |
|---|---|---|
| 생성된 Xcode 프로젝트가 Git에 없다. | 최종 13, 155 | `.gitignore:105`가 `parentodo-ios/Parentodo.xcodeproj/project.pbxproj`를 제외한다. `git ls-files parentodo-ios/Parentodo.xcodeproj`는 `project.xcworkspace/contents.xcworkspacedata`와 `Package.resolved`만 반환한다. |
| Apple은 지속적으로 존재하는 프로젝트를 요구하고, 동적 생성 도구는 초기 설정·이후 빌드를 실패시킬 수 있다. | 최종 13 | Apple "Setting up your project to use Xcode Cloud": "Xcode Cloud requires a consistent Xcode project or workspace that's continuously present. If you use a third-party tool that dynamically generates or edits your project or workspace, the initial configuration of Xcode Cloud and subsequent builds may fail." |
| 테스트 액션은 두 단계이고 두 번째 단계에는 소스 코드가 없다. | 최종 163 | Apple "Configuring your Xcode Cloud workflow's actions": "A test action runs in two separate phases" / "The source code isn't available when Xcode Cloud runs your tests in the second phase." |
| 액션마다 임시 환경을 쓰므로 액션 간 산출물을 기대할 수 없다. | 최종 163, 165 | 같은 문서: "Xcode Cloud performs each action separately in a temporary build environment. As a result, an action's artifacts might not be available to other actions." |
| 커스텀 스크립트가 만든 파일은 다음 스크립트에서 쓸 수 없고 삭제되며, 다운로드 아티팩트에도 포함되지 않는다. | 최종 159, 173 | Apple "Writing custom build scripts": "Files you create with a custom build script aren't available to other custom build scripts, and Xcode Cloud deletes any files a custom build script creates. As a result, downloadable Xcode Cloud build artifacts don't include files you create with custom build scripts." |
| `sudo`를 쓸 수 없다. | 최종 159 | 같은 문서: "You can't obtain administrator privileges by using sudo". 기본 셸 zsh도 같은 문서에서 확인했으나, 최종 보고서의 직접 주장은 아니다. |
| 테스트 결과 번들에는 UI 테스트가 만든 스크린샷이 포함되고, 아티팩트는 30일 보관된다. | 최종 11, 173 | Apple "Configuring your first Xcode Cloud workflow": "A test result bundle, including screenshots you create in your automated user interface tests" / "You can access build information and artifacts for 30 days from the moment Xcode Cloud completes a build." |
| Cloud 문서에 실행 중 시뮬레이터 화면을 보는 기능이 없다. | 최종 11 | 이번에 읽은 Xcode Cloud 문서(workflow actions, first workflow, custom scripts, environment variables, webhooks)에 스트리밍·VNC·원격 Device Hub 항목이 없다. Device Hub 문서는 로컬 Mac 제어를 전제한다. 이는 부재 증거이며, 비공개 기능의 부재를 증명하지 않는다. |
| 웹훅은 빌드 생성·시작·종료 시 전송되고, HTTPS 수신기가 필요하다. | 최종 125, 127 | Apple "Configuring webhooks in Xcode Cloud": "Xcode Cloud sends an HTTP request to each webhook's configured HTTPS endpoint every time it creates, starts, and finishes a build." 제품당 최대 5개, 30초 응답 제한도 같은 문서에 있다. |
| 웹훅의 `buildRunId` 일치만으로 발신자를 인증할 수 없다. | 최종 127 | 같은 문서에 HMAC 비밀 서명 절차가 없다. 최종 판정을 인증된 API 조회로 두는 처리는 타당하다. |
| 가격은 25/100/250/1,000/10,000 compute hours에 US$49.99/99.99/399.99/3,999.99다. | 최종 179-185 | Apple "Xcode Cloud"와 "Get started" 가격표가 일치한다. 25시간은 Apple Developer Program에 포함된다. |
| compute 사용량은 병렬 액션 시간의 합이다. | 최종 187 | WWDC22 "Get the most out of Xcode Cloud": "each one of these actions, when observed in sequence, give us the total compute usage of the build." |
| 미사용 compute hour는 이월되지 않는다. | 최종 187 | Apple "Get started": "Please note that unused compute hours don't roll over to the next month." |
| 예산 계산 5×20×15÷60=25, 10×20×15÷60=50은 맞다. | 최종 191-194 | 산술 검산 결과 25시간, 50시간. 가정값(15분, 20일)도 표에 명시되어 있다. |
| 빌드 시작은 `POST /v1/ciBuildRuns`, 상태는 `GET /v1/ciBuildRuns/{id}`, 액션은 `.../actions`, 산출물은 `.../artifacts`다. | 최종 80-86 | Apple App Store Connect API 문서가 네 경로를 모두 제공한다. `POST`는 201과 `CiBuildRunResponse`를 반환한다. |
| 빌드 시작 요청에는 workflow·sourceBranchOrTag·pullRequest·buildRun 관계만 있고 직접 SHA 필드는 없다. | 최종 60, 92-106 | `CiBuildRunCreateRequest.Data.Relationships`는 `workflow`, `buildRun`, `pullRequest`, `sourceBranchOrTag`다. SHA를 받는 필드는 없다. |
| 빌드 취소 전용 엔드포인트가 없다. | 최종 131 | Apple "Build Runs" 컬렉션의 엔드포인트는 `GET /v1/ciBuildRuns/{id}`(및 하위), `POST /v1/ciBuildRuns`뿐이다. `PATCH`/`DELETE`/취소 경로가 없다. `cancelReason`은 읽기 속성이다. |
| `sourceCommit.commitSha`로 실제 SHA를 대조할 수 있다. | 최종 108 | `CiBuildRun.Attributes.SourceCommit` 설명은 "The latest commit of a Git branch or tag, or of a pull request's source branch."이고 `commitSha` 필드를 가진다. 태그 빌드에도 적용된다. |
| `executionProgress=COMPLETE`와 `completionStatus=SUCCEEDED`가 각각 종료·성공을 뜻한다. | 최종 108 | `CiBuildRun.Attributes`가 두 속성을 정의하고, `CiBuildAction.Attributes`도 같은 상태를 가진다. |
| 테스트 액션은 테스트용 빌드를 수행하므로 별도 Build 액션이 필수는 아니다. | 최종 147 | Apple "Configuring your Xcode Cloud workflow's actions": "Adding a test action builds your app or framework for testing. You don't need to add a build action to run your tests." |
| 자동 서명이 요구되고, 공유 scheme과 archive 액션이 필요하다. | 최종 159 | Apple "Setting up your project to use Xcode Cloud": "Allow Xcode to manage signing for you." / "Use shared schemes." / "Enable the archive action for the scheme that builds your app or framework." |
| 테스트 destination은 workflow 환경에 종속된다. | 최종 230 | 같은 actions 문서: "Available destinations depend on the workflow's environment setting." |
`scripts/review/review-receipt.sh` 의 `is_ancestor`는 `git merge-base --is-ancestor`로 base와 head의 계보를 검사한다. `cmd_record` 는 base가 head의 조상이어야 하고, `verify_with` 는 rev가 영수증 범위 안에 있어야 한다고 요구한다. 전체 이력이 없는 얕은 체크아웃에서는 이 검사가 실패할 수 있다. 원본 파이프라인 보고서 §6도 "얕은 클론"을 차단 요소로 적었다.
| 저장소 근거 R3-R6의 줄 범위가 실제 내용과 맞는다. | 최종 264-267 | `emulator-lib.sh:80-96` 포트·상태, `scripts/build/build-slot.sh`의 `slot_is_live`·`choose_derived_data` owner·derived, `release-verify.sh:18-61` 브랜치·시뮬레이터·게이트, `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`·`cmd_record`, `scripts/review/lib/verify-report.sh` 의 `receipt_reports` 영수증·보고서·실행 수. |
| 세 레인 작업 트리가 같은 기준 커밋에서 시작했다. | 최종 269 | `xcloud-research`, `xcloud-build`, `xcloud-api`의 `git rev-parse HEAD`가 모두 `6d284639e0e5a4099f3b0fd254b780473da2b00c`다. |

## 4. 원본 레인의 알려진 오류 처리

| 알려진 오류 | 최종 보고서의 처리 | 충분성 |
|---|---|---|
| 물리 iPhone을 시뮬레이터로 잘못 표기 | 11, 45, 142행이 "시뮬레이터"로 적고, 225행이 API 보고서의 "실기기" 표현을 사용자 요구와 구분했다고 명시한다. | 충분. 다만 P3-2의 코드 비강제 사실은 별도로 남는다. |
| `${SHA%????????????}`가 앞 12자를 남긴다는 잘못된 설명 | 66-73행이 전체 SHA 태그를 쓰고, 225행이 "마지막 글자를 제거하는 식"을 최종안에 쓰지 않았다고 밝힌다. | 충분. |
| 웹훅 ID 일치를 인증으로 오해 | 127행이 "알려진 `buildRunId`가 메시지에 들어 있다는 사실만으로 발신자를 인증했다고 보지 않는다"고 적고, 최종 판정을 인증된 API 조회로 둔다. | 충분. |
| 같은 SHA만으로 다른 workflow 결과를 재사용 | 123행이 "같은 SHA·workflow·검증 설정"을 요구하고, 220행이 같은 SHA만으로 재사용하는 주장을 거부한다. | 충분. P3-1의 지문 범위 보강은 권장. |
| 오래된 릴리스 노트로 현재 Xcode 27 미지원을 단정 | 219행이 그 추론을 거부하고, 229행이 계정에서 실제 선택 가능한 버전을 미검증으로 둔다. | 충분. |

## 5. 출처와 검증 방법

### Apple 공식 문서

모든 접근일은 2026-11-14이다. 문서 페이지는 JavaScript 셸이라 Apple의 문서 JSON 엔드포인트(`/tutorials/data/documentation/...json`)로 본문을 읽었다.

- `xcode/configuring-your-xcode-cloud-workflow-s-actions`: 액션별 임시 환경, 테스트 두 단계, 두 번째 단계의 소스 코드 부재, destination 환경 종속, 테스트 액션이 빌드를 수행함.
- `xcode/setting-up-your-project-to-use-xcode-cloud`: 일관된 프로젝트 요구, 동적 생성 도구 실패 가능성, 공유 scheme, archive 액션, 자동 서명.
- `xcode/writing-custom-build-scripts`: zsh, `sudo` 불가, `ci_scripts` 위치, 스크립트 산출물 삭제·아티팩트 미포함.
- `xcode/configuring-your-first-xcode-cloud-workflow`: 결과 번들·UI 테스트 스크린샷, 30일 보관, 임시 환경.
- `xcode/configuring-webhooks-in-xcode-cloud`: HTTPS 엔드포인트, 생성·시작·종료 이벤트, 제품당 5개, 30초 재전송.
- `xcode/environment-variable-reference`: `CI_TEST_DESTINATION_DEVICE_TYPE`, `CI_TEST_DESTINATION_RUNTIME`, `CI_TEST_DESTINATION_UDID`, `CI_RESULT_BUNDLE_PATH` 등.
- `xcode/xcode-cloud-workflow-reference`: 사용 가능한 Xcode·macOS 버전 선택, 주기적 버전 갱신.
- `xcode-cloud/`와 `xcode-cloud/get-started/`: 25시간 포함, 유료 4단계 가격, compute hour 정의, 미사용 시간 비이월.
- WWDC22 `videos/play/wwdc2022/110374/`: 병렬 액션과 합산 사용량.
- App Store Connect API: `cibuildruncreaterequest`, `get-v1-cibuildruns-_id_`, `post-v1-cibuildruns`, `build-actions`, `artifacts`, `ciartifact`, `cibuildrun`, `cibuildaction`, `citestresult`, `get-v1-cibuildactions-_id_-testresults`, `build-runs` 컬렉션.

OpenAPI 스펙 zip(`app-store-connect-openapi-specification.zip`)은 내려받아 열지 않았다. 최종 보고서 A1이 그 zip을 인용하지만, 이 리뷰의 엔드포인트·관계 확인은 Apple 문서 페이지로 했다. zip 자체의 버전(4.6)과 스키마 세부는 미확인이다.

### 저장소

기준 커밋 `6d28463`에서 다음 읽기 전용 명령으로 확인했다.

```bash
git rev-parse HEAD
git ls-files parentodo-ios/Parentodo.xcodeproj
git check-ignore -v parentodo-ios/Parentodo.xcodeproj/project.pbxproj
git show 6d28463:.gitignore | nl -ba | sed -n '100,110p'
git show 6d28463:parentodo-ios/project.yml | nl -ba | sed -n '1,12p;125,145p'
git show 6d28463:scripts/build/lib/test-passes.sh | nl -ba | sed -n '200,250p;250,335p;350,470p'
git show 6d28463:scripts/dev/emulator-lib.sh | nl -ba | sed -n '70,95p'
git show 6d28463:scripts/build/build-slot.sh | nl -ba | sed -n '190,300p'
git show 6d28463:scripts/build/sim-guard.sh | nl -ba | sed -n '20,35p;125,160p'
git show 6d28463:scripts/build/local-build.sh | nl -ba | sed -n '232,242p;420,460p'
git show 6d28463:scripts/release/release-verify.sh | nl -ba | sed -n '1,65p'
git show 6d28463:scripts/review/review-receipt.sh | nl -ba | sed -n '15,30p;70,100p;145,170p;215,245p'
git show 6d28463:parentodo-ios/fastlane/Fastfile | nl -ba | sed -n '15,35p;38,110p;112,176p'
```

### 확인하지 않은 것

- 실제 Cloud 계정의 Xcode·macOS 목록, 동시 빌드 한도, iPhone 18 Pro destination 제공 여부. 계정 접근이 없다.
- 실제 Cloud 빌드, 워크플로 생성, API 호출, 푸시, 배포. 하지 않았다.
- `fix/visible-ui-tests` 작업 트리. 초기 리뷰에서는 제외했다. delta 리뷰에서는 커밋·diff만 읽기 전용으로 확인했다(§0.2).
- `how` 스킬: 읽었지만 코드 서브시스템 설명용이고, 이 작업은 문서 리뷰이며 자식 에이전트가 금지되어 있어 직접 읽기·대조로 대체했다.
- Orca prompt·mode·작업 시작 증거(P3-5).
- OpenAPI zip의 스키마 원문.

## 6. 초기 판정 (기록)

> 이 절은 corrected report 이전의 초기 판정이다. 현재 판정은 §0의 APPROVE다.

**REQUEST_CHANGES**

결론과 권장 범위는 승인할 수 있다. UI 테스트를 로컬 iPhone 18 Pro 시뮬레이터에 남기고, Cloud는 컴파일·유닛 테스트 후보로 제한하며, 프로젝트 인식과 Xcode 버전을 먼저 해결하고, Cloud 성공을 릴리스 영수증으로 바로 쓰지 않는다는 판단은 근거와 맞는다. 다섯 가지 알려진 오류도 충분히 교정되었다.

승인 전에 P1 두 건을 고쳐야 한다. `GET /v1/ciBuildActions/{id}/testResults`(또는 xcresult 실행 수 추출)를 API 흐름과 완료 기준에 연결하고, 첫 유닛 실험의 직렬 실행 조건을 §5·§8에 추가한다. P2 네 건은 같은 편집에서 함께 고치는 편이 좋다. P3는 문장 정확도와 범위 명시 문제이며 결론을 바꾸지 않는다.

2026-11-22: 소유자 결정으로 Xcode Cloud 빌드를 제거했다. 이 문서는 조사 기록으로만 남긴다.

<!-- cites-at: e4752bcd537bb6360b6d17ca8b127ce7fee74f2d -->

# Xcode Cloud 이관 증거 인벤토리 (2026-11-14)

## 문서 성격

이 문서는 Parentodo의 개발·빌드·배포 파이프라인을 Xcode Cloud로 옮길 수 있는지 판단하기 위한 연구 기록이다. 앱 동작 계약이 아니다.

- 기준 커밋: `6d284639e0e5a4099f3b0fd254b780473da2b00c`
- 기준 브랜치: `xcloud-build` (`dev/build`와 같은 SHA)
- 조사 방법: 정적 읽기와 읽기 전용 명령만 실행했다. 빌드, 시뮬레이터, 에뮬레이터, 테스트, 설치는 실행하지 않았다.
- 제외: `fix/visible-ui-tests` 워크트리는 미완료 작업이므로 현재 동작으로 포함하지 않았다.
- 수정 범위: 이 문서만 수정했다.

## 핵심 결론

Xcode Cloud는 이 저장소를 그대로 빌드할 수 없다. 가장 큰 이유는 생성된 `Parentodo.xcodeproj/project.pbxproj`가 Git에 없기 때문이다. `.gitignore:105`가 이 파일을 무시하고, `git ls-files parentodo-ios/Parentodo.xcodeproj`는 워크스페이스 데이터와 `Package.resolved` 두 개만 반환한다. 새 체크아웃에는 Xcode 프로젝트가 없으므로, Xcode Cloud가 빌드하기 전에 `xcodegen generate`를 실행하는 `ci_scripts/ci_post_clone.sh`가 필요하다.

두 번째 이유는 릴리스 게이트가 로컬 상태에 묶여 있기 때문이다. 게이트는 `dev/build` 브랜치, 깨끗한 작업 트리, `HEAD` SHA, `<git-common-dir>/parentodo-review-receipts`, `/tmp` 증거 디렉터리, `coverage-summary.json`의 절대 xcresult 경로를 요구한다. Xcode Cloud의 임시 VM은 이 경로와 수명을 제공하지 않는다.

세 번째 이유는 UI 테스트 제약이다. 사용자는 모든 UI 테스트를 보이는 iPhone 18 Pro 시뮬레이터 한 대에서만 실행하고, 헤드리스 실행은 허용하지 않는다. Xcode Cloud의 테스트 액션은 원격 VM의 시뮬레이터를 대상으로 한다. 따라서 UI 테스트, 접근성 감사, 화면 증거 녹화는 Xcode Cloud로 옮길 수 없다.

## 판정 요약

| 구성요소 | 현재 구현 | 판정 | 핵심 근거 |
|---|---|---|---|
| XcodeGen, ArchitectureRules, SwiftLint, test-only symbols | Xcode 빌드 phase와 릴리스 게이트 | 이관 가능, 어댑터 필요 | `parentodo-ios/project.yml:63-152`, `scripts/release/release-verify.sh:51-53` |
| Unit 테스트 pass | `xcodebuild test` 1회, coverage 측정 | 이관 가능, 어댑터 필요 | `scripts/build/lib/test-passes.sh:239-251` |
| Integration 테스트 pass | Firebase 에뮬레이터와 3-pass 분리 | 다른 러너 또는 스파이크 필요 | `scripts/build/lib/test-passes.sh:253-267`, `scripts/dev/emulator-lib.sh:420` |
| UI 테스트 pass | 보이는 시뮬레이터 1대, Keychain 초기화 | 이관 불가, 사용자 제약 | `scripts/build/lib/test-passes.sh:255-262`, `scripts/build/local-build.sh:439-449` |
| 접근성 감사 | 부팅된 앱의 AXe 트리 검사 | 이관 불가, 사용자 제약 | `scripts/build/local-build.sh:477-485`, `parentodo-ios/scripts/accessibility-audit.sh:71` |
| Dev/Prod 아카이브와 TestFlight 업로드 | Fastlane `dev`, `release` lane | 이관 가능, 어댑터 필요 | `parentodo-ios/fastlane/Fastfile:40-174` |
| TestFlight 실기기 스모크 | `devicectl`로 실제 기기 확인 | 다른 러너 또는 로컬 | `scripts/release/testflight-dev-smoke.sh:312-357` |
| Firebase Functions와 Rules 배포 | `firebase deploy` | 다른 러너 | `scripts/release/tf-deploy.sh:90-94` |
| Firestore rules suite | 오프셋 300 에뮬레이터와 Node 테스트 | 다른 러너 | `scripts/verify/run-rules-suite.sh:12,114` |
| Functions 단위 테스트 | `npm test` | 다른 러너 | `scripts/build/local-build.sh:324-332` |
| TLA+ 형식 검증 | TLA+ Toolbox jar와 Java 17 | 다른 러너 | `.agents/skills/formal-scheduler/check.sh:16-17` |
| 리뷰 영수증 게이트 | Git common dir와 로컬 보고서 경로 | 어댑터 필요, 외부 증거 저장소 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record` |
| 화면 증거 녹화 | 로컬 시뮬레이터 `recordVideo` | 이관 불가, 사용자 제약 | `scripts/dev/record-proof.sh:77,83-103` |
| 빌드 슬롯, 에뮬레이터 포트, 시뮬레이터 소유권 | pid 파일과 `/tmp` 상태 | Xcode Cloud 작업 격리가 대체 | `scripts/build/build-slot.sh`, `scripts/build/sim-guard.sh:25-29` |
| Preflight 23개 검사 | 로컬 저장소, 슬롯, 시뮬레이터 검사 | 부분 이관, 로컬 검사는 제외 | `scripts/verify/preflight-doctor.sh:4,167-202` |

## 1. 실제 파이프라인

### 1.1 로컬 빌드 진입점

표준 진입점은 `scripts/local-build.sh` shim이고, 구현은 `scripts/build/local-build.sh`다. 첫 동작은 빌드 슬롯 임대다. `BUILD_SLOT`이 없으면 스스로 `build-slot.sh run`으로 다시 실행한다.

- 슬롯 재실행: `scripts/build/local-build.sh:141-142`
- 빌드 로그: `scripts/build/local-build.sh:300` (`$DERIVED_DATA_PATH/logs/local-build.log`)
- preflight: `scripts/build/local-build.sh:255-270`
- DerivedData 선택: `scripts/build/local-build.sh:222-244`
- Firestore rules suite: `scripts/build/local-build.sh:331`
- Functions 단위 테스트: `scripts/build/local-build.sh:324-332`
- plist 확인과 XcodeGen: `scripts/build/lib/xcode-project.sh`(`provision_google_service_plist`, `regenerate_project_if_stale`; local-build.sh sources it)
- 테스트 pass 진입: `scripts/build/local-build.sh:348`
- 앱 빌드와 시뮬레이터 실행: `scripts/build/local-build.sh:414-448`
- 접근성 감사: `scripts/build/local-build.sh:476-484`

`--help`는 14개 preflight 검사라고 말하지만, `scripts/verify/preflight-doctor.sh:4`는 23개 검사라고 말한다. 문서가 코드보다 오래됐다. 실제 실행 목록은 `scripts/verify/preflight-doctor.sh:167-202`이다.

### 1.2 테스트 3-pass

`scripts/build/lib/test-passes.sh`는 한 번의 실행에서 세 개의 `xcodebuild test` 프로세스를 만든다.

1. Unit pass는 integration suite를 모두 `-skip-testing`하고 UI target도 제외한다. coverage를 켠다. `scripts/build/lib/test-passes.sh:242-254`
2. Integration pass는 `ParentodoTests/Integration/`의 suite만 `-only-testing`한다. coverage를 켜고 `-parallel-testing-enabled NO`를 강제한다. `scripts/build/lib/test-passes.sh:256-270`
3. UI pass는 `ParentodoUITests` scheme을 사용하고 coverage를 끈다. 실행 전에 시뮬레이터 Keychain을 초기화한다. `scripts/build/lib/test-passes.sh:251-265`

Integration suite 목록은 하드코딩하지 않는다. `ParentodoTests/Integration/`의 최상위 `struct <Name>Tests` 또는 `class <Name>Tests` 선언을 grep으로 찾는다. `scripts/build/lib/test-passes.sh:78`. 이 규칙을 어기면 unit pass에 integration test가 섞여 Firestore 싱글턴 데드락이 재발하므로, 스크립트가 즉시 실패한다. `scripts/build/lib/test-passes.sh:96-131`.

각 pass는 `-resultBundlePath`로 xcresult를 남긴다. 산출물 위치는 `parentodo-ios/build/test_output`이다. `scripts/build/lib/test-passes.sh:44-55`. coverage는 unit과 integration xcresult를 `xcrun xccov view --report --json`으로 읽어 파일별 최대값을 합산한다. `scripts/build/lib/test-passes.sh` at 97ae78b3, lines 354-382. 최종 `coverage-summary.json`은 `0600`으로 원자적 쓰기를 한다. `scripts/build/lib/test-passes.sh` at 97ae78b3, lines 401-466.

### 1.3 릴리스 게이트

`scripts/release/release-verify.sh`는 `dev/build`에서만 실행된다. 작업 트리가 깨끗해야 하고, `PARENTODO_SIMULATOR_ID`가 필수다. `scripts/release/release-verify.sh:18-37`.

게이트는 네 개다.

1. `strict_lint`: `swiftlint lint --strict --quiet Parentodo/Sources`
2. `architecture`: `ArchitectureRules` 검사기 빌드 후 `architecture-check`
3. `local_build`: `./scripts/local-build.sh`
4. `app_build`: generic iOS 빌드, `CODE_SIGNING_ALLOWED=NO`

명령은 `scripts/release/release-verify.sh:51-55`에 있다. 각 게이트는 `scripts/release/run-release-verification.rb`를 통해 로그와 영수증을 만든다. 영수증에는 `command` 배열, `artifact_path`, `artifact_sha256`, 시작과 완료 SHA, UTC 시각이 들어간다. `local_build`만 `coverage_percent`를 추가한다. `scripts/release/run-release-verification.rb:44-80`.

마지막에 `FamilyCreateReleaseCheckpoint.prepare_gate!`가 `verification-manifest.json`과 `release-gate.json`을 봉인한다. ``scripts/release/release-verify.sh` at e4752bcd, line 60-63`. 증거 디렉터리는 저장소 밖의 절대 경로여야 하고, 심볼릭 링크가 없어야 하며, 권한이 `0700`이어야 한다. `parentodo-ios/fastlane/family_create_release_checkpoint.rb:107-118`.

`scripts/release/tf-deploy.sh`는 같은 게이트를 배포 직전마다 다시 검증한다. `scripts/release/tf-deploy.sh:50,53,57,61`. 그다음 Functions, Firestore Rules, TestFlight dev 앱을 배포한다. `scripts/release/tf-deploy.sh:55-65`. 마지막에 워크트리 DerivedData를 정리한다. `scripts/release/tf-deploy.sh:116`.

### 1.4 배포 lane

`parentodo-ios/fastlane/Fastfile`에는 세 lane이 있다.

- `test`: XcodeGen 후 `run_tests`로 `Parentodo` scheme과 `Parentodo` test plan을 실행한다. 기기는 `iPhone 17 Pro`로 고정되어 있다. `parentodo-ios/fastlane/Fastfile:20-32`.
- `dev`: dev plist 복사, XcodeGen, `match` appstore 인증서, App Store Connect API 키, TestFlight 빌드 번호 증가, Debug 아카이브, dSYM 업로드, TestFlight 업로드. `parentodo-ios/fastlane/Fastfile:40-107`.
- `release`: 깨끗한 트리 확인, `test` lane, prod plist 복사, XcodeGen, `match`, 빌드 번호 증가, Release 아카이브, dSYM 업로드, TestFlight 업로드. `parentodo-ios/fastlane/Fastfile:115-174`.

dSYM 업로드는 `~/Library/Developer/Xcode/DerivedData/Parentodo-*/SourcePackages/checkouts/firebase-ios-sdk/Crashlytics/upload-symbols`를 직접 찾는다. `parentodo-ios/fastlane/Fastfile:92,159`.

## 2. 로컬 상태 의존 목록

### 2.1 프로세스 ID

| 의존 | 파일:줄 | 동작 | 클라우드에서 필요한 것 |
|---|---|---|---|
| 빌드 슬롯 소유자 | `scripts/build/build-slot.sh`의 `pid_alive`·`slot_is_live` | `kill -0`으로 owner와 parent PID 확인 | 작업 단위 격리. PID 파일 불필요 |
| 시뮬레이터 소유자 | `scripts/build/sim-guard.sh:72,84-89` | `owner_pid`와 `owner_start`로 재사용된 PID 구분 | 로컬 UI 세션에서만 필요 |
| 에뮬레이터 프로세스 | `scripts/dev/emulator-lib.sh:90-96,156,176` | `/tmp/parentodo-emulators-<slug>`의 PID와 lock | 다른 러너의 프로세스 수명 관리 |
| 녹화 프로세스 | `scripts/dev/record-proof.sh:51-68,121-126` | 슬롯 lock과 UDID lock, `kill -0` | 로컬에서만 가능 |
| xcodebuild watchdog | `scripts/build/lib/test-pass.sh` (`run_test_pass`의 `kill -0` 감시) | `/tmp` PID 파일과 `kill -0` | 작업 타임아웃으로 대체 가능 |
| 살아 있는 xcodebuild 탐지 | `scripts/build/xcodebuild-isolated.sh:50-68` | `ps -ww`로 같은 DerivedData 사용자 확인 | VM 안에서만 의미 있음 |
| 테스트 실행기 탐지 | `scripts/build/xcodebuild-test.sh:138-140` | `pgrep -f`로 같은 DerivedData 사용자 확인 | VM 안에서만 의미 있음 |
| preflight 프로세스 검사 | `scripts/verify/preflight/checks.sh:261-292`, `checks-scripts.sh:14-81` | DD lock, 오래된 빌드, 시뮬레이터, recorder 위생 | 로컬 검사는 클라우드에서 제외 |

### 2.2 워크트리와 DerivedData

- DerivedData 루트는 `/Volumes/Build/DerivedData`이고, 없으면 `/tmp`다. `scripts/build/build-paths.sh:18,39-41`.
- 워크트리 루트는 `/Volumes/Build/Worktrees`이고, 없으면 `~/parentodo-wt`다. `scripts/build/build-paths.sh:18,56`.
- 링크된 워크트리는 `<derived-data-root>/wt-<worktree-name>`을 쓴다. 메인 체크아웃은 `parentodo-ios/.derivedData`를 쓴다. `scripts/build/xcodebuild-isolated.sh:26-43`.
- 빌드 슬롯은 `<derived-data-root>/wt-<worktree>-slot<N>`을 쓴다. `scripts/build/build-slot.sh`.
- 에뮬레이터 상태와 포트 오프셋은 워크트리 이름에서 만든 slug를 쓴다. `scripts/dev/emulator-lib.sh:29-39,90-96`.
- preflight는 `git worktree list`로 현재 디렉터리가 등록된 워크트리인지 확인한다. `scripts/verify/preflight/checks.sh:26-38`.

Xcode Cloud에는 워크트리가 하나만 있다. 체크아웃 경로는 `CI_PRIMARY_REPOSITORY_PATH`이고, DerivedData는 `CI_DERIVED_DATA_PATH`다. Apple 문서 `Environment variable reference` 참조. 현재 스크립트는 이 두 변수를 사용하지 않는다. `build-paths.sh`는 `/Volumes/Build`가 없으면 `/tmp`를 선택하므로, 클라우드에서는 `/tmp`에 쓰게 된다. 이는 동작할 수 있지만, 게이트 증거를 VM 밖으로 내보내야 한다.

### 2.3 브랜치 계보

| 검사 | 파일:줄 | 내용 | 클라우드 영향 |
|---|---|---|---|
| 릴리스 브랜치 | `scripts/release/release-verify.sh:18-20` | `dev/build`가 아니면 실패 | 기능 브랜치 빌드는 게이트를 봉인할 수 없다 |
| 릴리스 작업 트리 | `scripts/release/release-verify.sh:20-21` | `git status --porcelain`이 비어야 함 | 클라우드 체크아웃은 깨끗하지만, XcodeGen이 파일을 만든 뒤 상태가 바뀔 수 있다 |
| 게이트 브랜치 | `parentodo-ios/fastlane/family_create_release_checkpoint.rb:135-145` | `dev/build`, 깨끗한 트리, `HEAD == EXPECTED_RELEASE_SHA` | 기능 브랜치에서는 봉인 불가 |
| 검증 실행기 브랜치 | `scripts/release/run-release-verification.rb:113-121` | 같은 세 조건 | 각 게이트마다 동일 |
| 리뷰 영수증 게이트 | Git common dir와 로컬 보고서 경로 | 어댑터 필요, 외부 증거 저장소 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record` |
| 리뷰 영수증 base | `scripts/review/review-receipt.sh` 의 `cmd_record`(base 조상 검사) | base가 head의 조상이어야 함 | 전체 Git 이력이 필요하다. 얕은 클론은 실패한다 |
| 리뷰 영수증 범위 | `scripts/review/review-receipt.sh` 의 `verify_with` | base와 head 사이에 rev가 있어야 함 | 동일 |
| merge 예외 | `scripts/review/review-receipt.sh` at e85b7071, lines 119-145 | integration 브랜치 merge는 lane 영수증으로 커버 | `dev/build`의 first parent 규칙을 재현해야 한다 |
| preflight merge 검사 | `scripts/verify/preflight/checks-review.sh:40-70` | 최근 merge 8개를 `dev/build`에서 검사 | 전체 이력과 영수증이 필요하다 |

릴리스 게이트의 핵심은 "이 커밋을 검증했다"가 아니라 "이 커밋이 `dev/build` 계보 안에 있고, 그 범위를 리뷰 영수증이 덮는다"이다. Xcode Cloud가 기능 브랜치를 빌드해도 이 계약은 성립하지 않는다. 게이트는 `dev/build`에서 다시 봉인하거나, merge 시점에 클라우드 증거를 검증하는 새 계약이 필요하다.

### 2.4 영수증 디렉터리

- 리뷰 영수증: `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`. `scripts/review/review-receipt.sh` 의 `COMMON_DIR`, `RECEIPTS_DIR`.
- 다른 체크아웃의 영수증을 쓰려면 `PARENTODO_REVIEW_RECEIPTS_DIR`을 쓴다. `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`.
- 릴리스 증거: 기본값 `/tmp/parentodo-release-<epoch>`, 권한 `0700`. `scripts/release/release-verify.sh:26-30`.
- 마지막 증거 포인터: `/tmp/parentodo-release-latest`. ``scripts/release/release-verify.sh` at e4752bcd, line 10,63`.
- 증거 디렉터리는 저장소 밖이어야 한다. `parentodo-ios/fastlane/family_create_release_checkpoint.rb:117`.
- 리뷰 보고서와 레인 보고서 경로는 영수증에 절대 경로로 들어간다. `scripts/review/review-receipt.sh` at e85b7071, lines 167-177.
| 리뷰 영수증 게이트 | Git common dir와 로컬 보고서 경로 | 어댑터 필요, 외부 증거 저장소 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record` |
| 리뷰 영수증 base | `scripts/review/review-receipt.sh` 의 `cmd_record`(base 조상 검사) | base가 head의 조상이어야 함 | 전체 Git 이력이 필요하다. 얕은 클론은 실패한다 |
| 리뷰 영수증 범위 | `scripts/review/review-receipt.sh` 의 `verify_with` | base와 head 사이에 rev가 있어야 함 | 동일 |
- 레인 보고서는 `DONE-VERIFIED`와 `Executed N>0` 또는 `Test run with N>0`을 포함해야 한다. `scripts/review/lib/verify-report.sh` 의 `receipt_reports`.

Xcode Cloud VM의 `<git-common-dir>`와 `/tmp`는 빌드가 끝나면 사라진다. Apple 문서 `Writing custom build scripts`는 커스텀 스크립트가 만든 파일을 다른 스크립트에서 쓸 수 없고, 다운로드 가능한 아티팩트에도 포함되지 않는다고 말한다. 따라서 영수증, 보고서, 로그는 스크립트가 실행되는 동안 외부 저장소로 업로드해야 한다.

### 2.5 로컬 로그와 산출물

| 경로 | 생산자 | 용도 |
|---|---|---|
| `$DERIVED_DATA_PATH/logs/local-build.log` | `scripts/build/local-build.sh:300` | 빌드와 테스트 로그, 실패 tail |
| `/tmp/parentodo-preflight.json` | `scripts/verify/preflight-doctor.sh:64` | preflight 결과 |
| `/tmp/parentodo-build-slots` | `scripts/build/build-slot.sh:14` | 슬롯 상태와 PID |
| `/tmp/parentodo-sim-guard` | `scripts/build/sim-guard.sh:25` | 부팅 스탬프 |
| `/tmp/parentodo-emulators-<slug>` | `scripts/dev/emulator-lib.sh:90` | 에뮬레이터 PID, offset, 로그 |
| `/tmp/parentodo-record` | `scripts/dev/record-proof.sh:13` | 녹화, 매니페스트, 프레임 |
| `/tmp/formal-scheduler-out` | ``.agents/skills/formal-scheduler/check.sh` at e4752bcd, line 132` | TLC 로그와 보고서 |
| `parentodo-ios/build/test_output` | `scripts/build/lib/test-passes.sh:44-55` | xcresult와 coverage summary |

Xcode Cloud는 빌드 로그와 `CI_RESULT_BUNDLE_PATH`를 제공하지만, 위 경로를 자동으로 보존하지 않는다. 클라우드 작업은 이 파일들을 명시적으로 아티팩트로 내보내야 한다.

### 2.6 시뮬레이터와 DerivedData 슬롯

- `local-build.sh`는 `PARENTODO_SIMULATOR_ID`가 없으면 실패한다. `scripts/build/local-build.sh:304-308`.
- 빌드 슬롯은 사용 가능한 iPhone 시뮬레이터 중 하나를 고른다. 기종을 iPhone 18 Pro로 강제하지 않는다. `scripts/build/sim-pool.sh`의 `choose_simulator`.
- `sim-guard.sh`는 동시에 부팅된 시뮬레이터를 최대 2대로 제한한다. `scripts/build/sim-guard.sh:30,158`.
- 부팅 후 90초 안에는 캡처와 녹화를 거절한다. `scripts/build/sim-guard.sh:29,133-134`.
- 빌드가 실행 중이면 캡처와 녹화를 거절한다. `scripts/build/sim-guard.sh:127-140`.
- UI pass는 지정된 UDID의 Keychain을 초기화한다. `scripts/build/lib/test-passes.sh:255`.
- 로컬 빌드는 시뮬레이터 GUI를 열려고 시도한다. `scripts/build/local-build.sh:449`, `scripts/build/open-simulator-gui.sh:1-20`.

현재 코드는 "iPhone 18 Pro 한 대"를 강제하지 않는다. UDID만 요구한다. 사용자 제약은 운영 절차로만 지켜진다. 이 제약을 코드로 고정하려면 UDID의 device type을 검사하는 가드가 필요하다. Xcode Cloud의 테스트 액션은 원격 VM의 시뮬레이터를 쓰므로, 이 제약과 근본적으로 충돌한다.

### 2.7 Git에서 빠진 plist와 비밀 값

- `.env`는 Git에서 제외된다. `.gitignore:69`.
- `*.p12`, `*.mobileprovision`, `*.p8`은 Git에서 제외된다. `.gitignore:77-79`.
- 생성된 `Parentodo/Resources/GoogleService-Info.plist`는 Git에서 제외된다. `.gitignore:82`.
- 원본 `GoogleService-Info-dev.plist`와 `GoogleService-Info-prod.plist`는 Git에 포함되어 있다. `git ls-files | grep -i 'plist'` 결과.
- 새 워크트리에는 생성된 plist가 없으므로 preflight가 메인 체크아웃에서 복사한다. `scripts/verify/preflight/checks.sh:86-104`.
- `local-build.sh`는 plist가 없으면 같은 체크아웃의 추적 dev plist에서 복사하고, 이상한 상태에서만 거절한다. `scripts/build/lib/xcode-project.sh:70`의 `provision_google_service_plist`, 호출은 `scripts/build/local-build.sh:140`.
- 빌드 phase가 `CONFIGURATION`에 따라 dev 또는 prod plist를 복사한다. `parentodo-ios/project.yml:72-91`.
- `Fastfile`도 빌드 전에 plist를 복사한다. `parentodo-ios/fastlane/Fastfile:49,123`.

`.env`에는 `MATCH_GIT_URL`, `MATCH_PASSWORD`, `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_CONTENT`, `DEVELOPMENT_TEAM`, `APPLE_ID`가 들어간다. `docs/policies/operations/env-setup-guide.md` 참조. 이 값은 이 문서에 쓰지 않았다.

Xcode Cloud로 아카이브를 옮길 때 이 값들은 Xcode Cloud의 secret 환경 변수 또는 Xcode Cloud의 App Store Connect 연동으로 옮겨야 한다. `match` 저장소를 그대로 쓰려면 읽기 전용 자격 증명이 필요하다. `project.yml`의 수동 서명 설정은 Xcode Cloud의 자동 서명과 충돌할 수 있다. `parentodo-ios/project.yml:158-176`.

### 2.8 도구와 네트워크

현재 로컬 게이트가 요구하는 도구는 다음과 같다.

- `xcodegen`, `swiftlint`, `node`, `npm`, `python3`, `ruby`, `bundle`, `fastlane`, `firebase`, `java`, `axe`, `xcrun`, `simctl`, `devicectl`, `xccov`, `unzip`, `plutil`, `shasum`, `lsof`, `ps`, `pgrep`, `pkill`, `curl`, `git`, `swift`.

확인된 로컬 경로는 `/opt/homebrew/bin/xcodegen`, `/opt/homebrew/bin/swiftlint`, `/opt/homebrew/bin/firebase`, `/opt/homebrew/bin/axe`, `/opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java`다. TLA+ 검사는 고정한 `tla2tools.jar`를 `~/.local/share/tla/tla2tools.jar`에서 찾고, 없으면 `/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar`를 쓴다. ``scripts/verify/lib/tla-toolchain.sh` at e4752bcd, line 13-21`.

네트워크 가정은 다음과 같다.

- Firebase 에뮬레이터는 localhost의 9099, 8080, 5001 포트를 쓴다. 오프셋이 붙으면 각 포트가 증가한다. `scripts/dev/emulator-lib.sh:80-83`.
- rules suite는 기본 오프셋 300을 쓴다. `scripts/verify/run-rules-suite.sh:12`.
- UI pass 전에 emulator 데이터를 `curl`로 지운다. `scripts/build/lib/test-passes.sh:229-249`.
- Firebase 배포는 네트워크와 자격 증명이 필요하다. `scripts/release/tf-deploy.sh:90-94`.
- `match`는 별도 인증서 Git 저장소에 접근한다. `parentodo-ios/fastlane/Fastfile:56-61`.
- TestFlight 업로드는 App Store Connect에 접근한다. `parentodo-ios/fastlane/Fastfile:101,168`.
- SPM은 Firebase와 GoogleSignIn을 GitHub에서 가져온다. `parentodo-ios/project.yml:9-15`.
- Xcode Cloud는 HTTP 프록시를 제공하고 `HTTP_PROXY`, `HTTPS_PROXY`를 설정한다. Apple 문서 `Environment variable reference`.

## 3. Xcode Cloud가 제공하는 것

Apple 문서 `Writing custom build scripts`와 `Environment variable reference`를 2026-11-14에 확인했다.

- 프로젝트 또는 워크스페이스와 같은 디렉터리에 `ci_scripts`를 두어야 한다. 이 저장소에서는 `parentodo-ios/ci_scripts`가 된다. 현재 이 디렉터리는 없다.
- 스크립트 이름은 `ci_post_clone.sh`, `ci_pre_xcodebuild.sh`, `ci_post_xcodebuild.sh` 세 가지다.
- Xcode Cloud는 기본 셸로 `zsh`를 쓰고, shebang과 실행 권한을 요구한다.
- 커스텀 스크립트에서 `sudo`를 쓸 수 없다.
- 커스텀 스크립트가 만든 파일은 다른 스크립트에서 쓸 수 없고, Xcode Cloud가 삭제한다. 다운로드 가능한 아티팩트에도 포함되지 않는다.
- 빌드 환경은 임시 VM이고, 소스는 빌드가 시작될 때 가져오고 끝나면 버린다. `.agents/skills/axiom-shipping/skills/app-store-ref.md`의 Xcode Cloud 절.
- 제공 변수에는 `CI_COMMIT`, `CI_BRANCH`, `CI_GIT_REF`, `CI_BUILD_ID`, `CI_BUILD_NUMBER`, `CI_WORKFLOW`, `CI_XCODEBUILD_ACTION`, `CI_DERIVED_DATA_PATH`, `CI_RESULT_BUNDLE_PATH`, `CI_ARCHIVE_PATH`, `CI_APP_STORE_SIGNED_APP_PATH`, `CI_TEST_DESTINATION_UDID`가 있다.
- 테스트 액션의 목적지는 원격 VM의 시뮬레이터다. `CI_TEST_DESTINATION_UDID`는 그 시뮬레이터의 UDID다.

이 사실만으로도 다음이 결정된다. `project.pbxproj`가 없는 체크아웃은 `ci_post_clone.sh`에서 XcodeGen을 실행해야 한다. 커스텀 스크립트가 만든 영수증은 외부 저장소로 업로드해야 한다. 보이는 시뮬레이터가 필요한 UI 테스트와 녹화는 Xcode Cloud로 옮길 수 없다.

## 4. 클라우드 작업이 반환해야 하는 증거

현재 게이트를 유지하려면 클라우드 작업은 아래 증거를 커밋 SHA에 묶어서 반환해야 한다.

| 증거 | 현재 생산자 | 필수 필드 | 클라우드 반환 방식 |
|---|---|---|---|
| `release-gate.json` | `family_create_release_checkpoint.rb:38-52` | `schema_version`, `expected_release_sha`, `project_yml_sha256`, `created_at_utc`, `verification_manifest_sha256` | 아티팩트 업로드, merge 작업에서 0700 디렉터리에 복원 |
| `verification-manifest.json` | `family_create_release_checkpoint.rb:155-166` | `schema_version`, `expected_release_sha`, `started_at_sha`, `completed_at_sha`, `strict_lint`, `architecture`, `local_build`, `app_build`, `coverage_percent` | 동일 |
| 4개 게이트 영수증 | `run-release-verification.rb:44-80` | `gate`, `status=passed`, `command` 배열, `artifact_path`, `artifact_sha256`, SHA와 UTC 시각, `local_build`의 `coverage_percent` | 동일 |
| 4개 게이트 로그 | `run-release-verification.rb:128-145` | 영수증의 `artifact_sha256`과 일치 | 동일 |
| `coverage-summary.json` | `test-passes.sh` at 97ae78b3, lines 401-466 | `schema_version`, `coverage_percent>=80`, `minimum_percent`, `unit_xcresult`, `integration_xcresult`, `status=passed` | 동일. xcresult 경로가 VM 절대 경로이므로 아티팩트 ID로 바꾸는 계약 변경이 필요 |
| unit, integration xcresult | `test-passes.sh:57-62` | 테스트 결과 번들 | Xcode Cloud 아티팩트 또는 외부 저장소 |
| 테스트 실행 수 | `test-passes.sh:211-231` | `Executed N tests` 또는 `Test run with N tests`, N>0 | lane 보고서에 기록 |
| 리뷰 영수증 게이트 | Git common dir와 로컬 보고서 경로 | 어댑터 필요, 외부 증거 저장소 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record` |
| 리뷰 영수증 base | `scripts/review/review-receipt.sh` 의 `cmd_record`(base 조상 검사) | base가 head의 조상이어야 함 | 전체 Git 이력이 필요하다. 얕은 클론은 실패한다 |
| 리뷰 영수증 범위 | `scripts/review/review-receipt.sh` 의 `verify_with` | base와 head 사이에 rev가 있어야 함 | 동일 |
| 리뷰 영수증 | `scripts/review/review-receipt.sh` 의 `cmd_record` | `baseSha`, `headSha`, `range`, `reviewer`, `verdict`, `reportPath`, `laneReportPath`, `recordedAt` | 외부 저장소. merge 작업에서 `PARENTODO_REVIEW_RECEIPTS_DIR`로 내려받기 |
| 리뷰 보고서 | `scripts/review/lib/verify-report.sh` 의 `receipt_reports` | 5줄 이상, APPROVE 포함 | 동일 |
| 레인 보고서 | `scripts/review/lib/verify-report.sh` 의 `receipt_reports` | `DONE-VERIFIED`, `Executed N>0` 또는 `Test run with N>0` | 동일 |
| 아카이브와 IPA | `Fastfile:82-101` | IPA SHA-256, bundle ID, version, build, dSYM | Xcode Cloud 아카이브와 배포 결과 |
| TestFlight 실기기 스모크 | `testflight-dev-smoke.sh:312-357` | IPA SHA-256, `installed_tuple`, ASC 영수증, 기기 인벤토리, flow 증거 | 클라우드 불가. 로컬 실기기 |
| 화면 증거 | `record-proof.sh:83-103,137-141` | `recording.mov`, `manifest.txt`, `meta.json`, frames | 클라우드 불가. 로컬 보이는 시뮬레이터 |
| 접근성 감사 | `accessibility-audit.sh:162-173` | `total_interactive`, `with_identifier`, `missing_identifier`, `coverage_pct`, `missing` | 클라우드 불가. 로컬 부팅 앱 |
| 형식 검증 | ``formal-scheduler/check.sh` at e4752bcd, line 170-282` | cfg별 OK/BAD, distinct states, depth, 위반한 invariant, `<cfg>.log`, 전체 PASS/FAIL | 별도 러너 |
| rules, functions 테스트 | `run-rules-suite.sh:114`, `functions/package.json` | 실행 수와 실패 목록 | 별도 러너 |

레인 보고서는 `DONE-VERIFIED`와 `Executed N>0` 또는 `Test run with N>0`을 포함해야 한다. `scripts/review/lib/verify-report.sh` 의 `receipt_reports`.

클라우드 작업이 최소한으로 반환해야 하는 식별자는 `CI_COMMIT`, `CI_BRANCH`, `CI_GIT_REF`, `CI_BUILD_ID`, `CI_BUILD_NUMBER`, `CI_WORKFLOW`, `CI_XCODEBUILD_ACTION`이다. 이 값이 없으면 영수증의 `expected_release_sha`와 현재 커밋을 연결할 수 없다.

## 5. 이관 순서 제안

1. UI 테스트, 접근성 감사, 화면 증거 녹화는 로컬에 둔다. 이 세 가지는 보이는 iPhone 18 Pro 시뮬레이터 제약 때문에 Xcode Cloud로 옮길 수 없다.
2. 아카이브와 TestFlight 업로드를 먼저 옮긴다. `parentodo-ios/ci_scripts/ci_post_clone.sh`에서 `xcodegen`과 `swiftlint`를 설치하고, `xcodegen generate`를 실행하고, dev 또는 prod plist를 복사한다. 서명은 Xcode Cloud의 App Store Connect 연동으로 바꾸고, 빌드 번호는 `CI_BUILD_NUMBER`를 쓴다. dSYM 경로는 `CI_DERIVED_DATA_PATH` 기준으로 다시 계산한다.
3. Unit 테스트를 옮긴다. `ParentodoTests`만 포함하고 `Integration/`과 `ParentodoUITests`를 제외하는 별도 test plan을 만든다. `ci_post_xcodebuild.sh`에서 `CI_RESULT_BUNDLE_PATH`를 복사하고 coverage를 계산한다. `-parallel-testing-enabled NO`를 test plan 또는 별도 `xcodebuild` 명령으로 유지한다.
4. Integration 테스트, rules suite, functions 테스트, TLA+ 검증, Firebase 배포, 실기기 스모크는 다른 러너로 분리한다. GitHub Actions나 전용 macOS 러너가 Xcode Cloud보다 이 작업에 맞다.
5. 게이트 증거를 외부 저장소로 옮긴다. 클라우드 작업은 커밋 SHA를 키로 영수증, 로그, coverage summary, xcresult, 리뷰 보고서, 레인 보고서를 업로드한다. merge 작업은 그것을 0700 디렉터리에 내려받아 `review-receipt.sh verify`와 `family_create_release_checkpoint.validate_entry!`를 실행한다. 이 단계가 없으면 클라우드 빌드는 게이트를 대체하지 못한다.

## 6. 확인 필요 사항과 차단 요소

- **Xcode 프로젝트 부재**: `project.pbxproj`가 Git에 없다. Xcode Cloud 온보딩이 프로젝트를 인식하려면 `ci_post_clone.sh` 이전에 프로젝트가 있어야 하는지 확인해야 한다. 최소한 `ci_post_clone.sh`에서 `xcodegen generate`가 필수다. `.gitignore:105`.
- **Xcode 버전**: `project.yml`은 `xcodeVersion: "16.0"`을 선언하지만, 같은 파일 주석은 Xcode 27.3을 언급한다. `parentodo-ios/project.yml:5,160`. Xcode Cloud 이미지의 Xcode 버전과 맞는지 확인해야 한다.
- **sudo 금지**: Xcode Cloud 커스텀 스크립트는 `sudo`를 쓸 수 없다. `brew install xcodegen swiftlint`가 클라우드 이미지에서 동작하는지 스파이크가 필요하다. Apple 문서 `Writing custom build scripts`.
- **에뮬레이터 수명**: 커스텀 스크립트가 만든 파일은 다른 스크립트에서 쓸 수 없고 삭제된다. `firebase emulators:start`를 `ci_pre_xcodebuild.sh`에서 띄우고 테스트 액션까지 유지할 수 있는지 확인해야 한다. 불가능하면 integration은 다른 러너로 가야 한다.
- **병렬 테스트 설정**: integration과 unit pass는 `-parallel-testing-enabled NO`에 의존한다. Xcode Cloud test plan에서 같은 설정을 보장해야 한다. `scripts/build/lib/test-passes.sh:242-270`.
- **coverage 절대 경로 계약**: `coverage-summary.json`은 unit과 integration xcresult의 절대 경로를 요구한다. `scripts/release/run-release-verification.rb:185-232`. 클라우드 VM의 경로는 빌드 후 사라진다. 아티팩트 ID 기반 계약으로 바꾸지 않으면 게이트가 깨진다.
- **브랜치 계보 계약**: 릴리스 게이트는 `dev/build`에서만 봉인된다. `scripts/release/release-verify.sh:18-20`, `family_create_release_checkpoint.rb:135-145`. 기능 브랜치의 클라우드 빌드를 게이트로 인정하려면 계약 변경이 필요하다.
| 리뷰 영수증 게이트 | Git common dir와 로컬 보고서 경로 | 어댑터 필요, 외부 증거 저장소 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record` |
| 리뷰 영수증 base | `scripts/review/review-receipt.sh` 의 `cmd_record`(base 조상 검사) | base가 head의 조상이어야 함 | 전체 Git 이력이 필요하다. 얕은 클론은 실패한다 |
| 리뷰 영수증 범위 | `scripts/review/review-receipt.sh` 의 `verify_with` | base와 head 사이에 rev가 있어야 함 | 동일 |
- 레인 보고서는 `DONE-VERIFIED`와 `Executed N>0` 또는 `Test run with N>0`을 포함해야 한다. `scripts/review/lib/verify-report.sh` 의 `receipt_reports`.
| 리뷰 영수증 | `scripts/review/review-receipt.sh` 의 `cmd_record` | `baseSha`, `headSha`, `range`, `reviewer`, `verdict`, `reportPath`, `laneReportPath`, `recordedAt` | 외부 저장소. merge 작업에서 `PARENTODO_REVIEW_RECEIPTS_DIR`로 내려받기 |
| 리뷰 보고서 | `scripts/review/lib/verify-report.sh` 의 `receipt_reports` | 5줄 이상, APPROVE 포함 | 동일 |
| 레인 보고서 | `scripts/review/lib/verify-report.sh` 의 `receipt_reports` | `DONE-VERIFIED`, `Executed N>0` 또는 `Test run with N>0` | 동일 |
- **얕은 클론**: `git merge-base --is-ancestor`가 리뷰 영수증 검증의 핵심이다. `scripts/review/review-receipt.sh` 의 `is_ancestor`, `verify_with`. Xcode Cloud 체크아웃이 전체 이력을 제공하는지 확인해야 한다.
- **실기기 스모크**: `testflight-dev-smoke.sh`는 `TEST_DEVICE_UDID`와 `devicectl`을 요구한다. `scripts/release/testflight-dev-smoke.sh:312-357`. Xcode Cloud에는 연결된 실기기가 없다.
- **보이는 시뮬레이터**: UI 테스트, 접근성 감사, 녹화는 로컬 GUI와 부팅된 시뮬레이터를 요구한다. `scripts/build/local-build.sh:439-468`, `scripts/dev/record-proof.sh:77`. Xcode Cloud의 원격 시뮬레이터로 대체할 수 없다.
- **문서 불일치**: `.agents/skills/local-build/SKILL.md:12-13`은 `--deploy dev`, `--deploy prod`를 안내하지만, `scripts/build/local-build.sh`의 인자 처리에는 해당 옵션이 없다. 또한 `scripts/build/local-build.sh:97`는 preflight를 14개 검사라고 부르지만 `scripts/verify/preflight-doctor.sh:4`는 23개라고 부른다. 이관 작업 전에 문서를 고쳐야 한다.

## 7. 재현 명령

이 문서의 근거는 아래 읽기 전용 명령으로 확인했다.

```bash
git rev-parse HEAD
git branch --show-current
git worktree list
git ls-files parentodo-ios/Parentodo.xcodeproj
git check-ignore -v parentodo-ios/Parentodo.xcodeproj/project.pbxproj
git ls-files | grep -i 'plist'
command -v xcodegen swiftlint node npm python3 bundle firebase axe java
wc -l scripts/build/local-build.sh scripts/build/lib/test-passes.sh
grep -nE 'BUILD_SLOT|preflight-doctor|run-rules-suite|npm test|SIMULATOR_ID|accessibility-audit' scripts/build/local-build.sh
grep -nE 'run_test_pass|xcresult|coverage|WIPE_URL|keychain|parallel-testing' scripts/build/lib/test-passes.sh
grep -nE 'dev/build|RELEASE_EVIDENCE_DIR|run_gate|prepare_gate' scripts/release/release-verify.sh
grep -nE 'dev/build|firebase deploy|fastlane dev|release-verify' scripts/release/tf-deploy.sh
grep -nE 'lane :test|lane :dev|lane :release|match|build_ios_app|upload_to_testflight' parentodo-ios/fastlane/Fastfile
grep -nE 'git-common-dir|RECEIPTS_DIR|is_ancestor|DONE-VERIFIED|Executed' scripts/review/review-receipt.sh
grep -nE 'GATE_FILE|MANIFEST_FILE|VALID_GATES|0700|coverage_percent' parentodo-ios/fastlane/family_create_release_checkpoint.rb
grep -nE 'STATE_DIR|pid_alive|choose_simulator|derived=' scripts/build/build-slot.sh
grep -nE 'MAX_BOOTED|owner_pid|build_running|recordVideo' scripts/build/sim-guard.sh scripts/dev/record-proof.sh
grep -nE 'EMU_STATE_DIR|firebase emulators:start|PORT_OFFSET' scripts/dev/emulator-lib.sh
grep -nE 'OFFSET=300|emulators:exec' scripts/verify/run-rules-suite.sh
grep -nE 'TLA2TOOLS|JAVA=|OUT_DIR' .agents/skills/formal-scheduler/check.sh
grep -nE 'axe|exit 7|REPORT_FILE' parentodo-ios/scripts/accessibility-audit.sh
```

Xcode Cloud 기능은 아래 문서로 확인했다.

- https://developer.apple.com/documentation/xcode/writing-custom-build-scripts
- https://developer.apple.com/documentation/xcode/environment-variable-reference

## 8. 한계

- 이 문서는 정적 읽기 결과다. 실제 Xcode Cloud 빌드, 시뮬레이터 테스트, 에뮬레이터 테스트, 배포를 실행하지 않았다.
- 저장소에는 Xcode Cloud 워크플로 설정이 없다. 워크플로는 App Store Connect에 있으므로 이 저장소에서 확인할 수 없다.
- `fix/visible-ui-tests` 워크트리는 미완료 작업이므로 분석에서 제외했다.
- Xcode Cloud 이미지에 Java, TLA+ 도구, AXe, Firebase CLI가 있는지 확인하지 않았다. 필요한 경우 `ci_post_clone.sh`에서 설치해야 하며, `sudo` 없이 가능한지 스파이크가 필요하다.
- `Parentodo.xcodeproj/project.pbxproj`가 Git에 없으므로, Xcode Cloud 온보딩 단계에서 프로젝트를 어떻게 인식하는지 실제 계정으로 확인해야 한다.

2026-11-22: 소유자 결정으로 Xcode Cloud 빌드를 제거했다. 이 문서는 조사 기록으로만 남긴다.

# Xcode Cloud 플랫폼 증거 조사 (2026-11-14)

> 조사일: 2026-11-14 (모든 출처 접근일 동일)
> 범위: Parentodo가 단일 M4 Mac에서 수행하는 빌드와 테스트를 Xcode Cloud로 옮길 수 있는지 판단하기 위한 공식 자료 조사.
> 이 문서는 리서치 기록이다. 제품 동작 계약이나 구현 우선순위를 결정하지 않는다. 프로덕션 코드, 워크플로, 빌드, App Store Connect는 변경하지 않았다.
> 고정 요구사항: UI 테스트는 iPhone 18 Pro 시뮬레이터 1대에서 실제 GUI가 보이는 상태로만 실행한다. 헤드리스 UI 테스트는 허용하지 않는다. 이 요구사항은 이 문서에서 완화하지 않는다.
> throughput checkpoint: n/a, read-only investigation.

## 결론 요약

- Xcode Cloud는 UI 테스트를 실행할 수 있다. 다만 원격 임시 환경에서 `xcodebuild build-for-testing` 후 `test-without-building`으로 실행되고, 남는 것은 테스트 결과 번들(.xcresult)과 아티팩트다 [S7][S8]. 이번 조사에서 확인한 공식 문서에는 실행 중 시뮬레이터 화면을 사람이 보는 기능이 없다. 따라서 "실제 GUI가 보이는 UI 테스트" 요구는 충족하지 못한다. 판정: **불가**.
- Xcode Cloud 릴리스 노트의 최신 환경은 Xcode 26.2 / macOS Tahoe 26.2다 (2025-12-19 추가) [S11]. Xcode 27은 2026-09-14에 출시됐지만 [S12] Xcode Cloud 지원 항목이 없다. 로컬 Xcode 27.3으로 만든 프로젝트는 현재 문서 기준으로 빌드 불가 가능성이 높다. 판정: **미확인, 계정 확인 필요**.
- 무료 쿼터는 Apple Developer Program 포함 월 25 compute hours다. 유료 구독은 100/250/1,000/10,000시간이다 [S1]. 사용량은 병렬 액션들의 실행 시간 합이다 [S1][S14].
- compute hours는 이월되지 않는다 [S2].
- 동시 빌드 수(concurrency), iPhone 18 Pro destination 제공 여부, 실제 머신 사양은 공식 문서에 없다. 판정: **미확인**. 계정(Apple Developer app 구독 화면 또는 App Store Connect)에서만 확인할 수 있다.

## 1. 문서로 확인된 사실

### 1.1 요구 버전과 환경

- Xcode Cloud 사용 조건은 Xcode 15.0 이상과 Apple Developer Program 멤버십이다 [S2].
- 워크플로 Environment 섹션에서 "available Xcode and macOS versions" 중 하나를 고른다 [S9].
- Apple은 "Periodically, Xcode Cloud may update available macOS and Xcode versions"라고 명시한다. 버전 목록은 고정이 아니다 [S9].
- 2025-12-19 릴리스 노트는 "Xcode 26.2 (17C52) and macOS Tahoe 26.2 (25C56) are now available on Xcode Cloud"라고 적는다 [S11].
- 2025-09-30 릴리스 노트는 오래된 Xcode와 macOS 버전의 지원 종료 목록을 공개한다. 버전 수명 주기가 짧다 [S11].
- 2026-02-10 릴리스 노트는 IP egress 대역 변경만 다룬다. Xcode 27 지원 공지는 없다 [S11].
- Xcode 27(27A266a)은 2026-09-14 Apple 릴리스로 공개됐다 [S12].
- WWDC26 Xcode Cloud 세션은 "builds and tests your app in the cloud in parallel across multiple devices and OS versions"라고 요약한다. 버전 번호는 언급하지 않는다 [S18].

### 1.2 가격, 쿼터, 사용량 계산

- Apple Developer Program 멤버십에 월 25 compute hours가 포함된다 [S1][S2].
- 유료 구독은 100시간 US$49.99, 250시간 US$99.99, 1,000시간 US$399.99, 10,000시간 US$3,999.99다 [S1].
- compute hour 정의는 "an hour of time used to execute a specific task in the cloud"이다. Apple의 예시는 "running 5 tests of 12 minutes each equals one compute hour"다 [S1].
- "Xcode Cloud runs tests in parallel with other actions, such as analyzing, archiving, and building"라고 설명한다 [S1].
- WWDC22 사용량 설명은 더 직접적이다. 액션이 병렬로 실행되어 빌드 소요 시간은 가장 긴 액션과 같지만, "each one of these actions, when observed in sequence, give us the total compute usage of the build"라고 말한다 [S14].
- 사용량 화면은 App Store Connect의 Users and Access와 앱별 Xcode Cloud 탭에서 보며, .csv로 내보낼 수 있다 [S19].
- 사용하지 않은 시간은 다음 달로 이월되지 않는다 [S2].

### 1.3 실행 구조와 환경 한계

- 액션마다 임시 빌드 환경을 새로 만든다. "Xcode Cloud performs each action separately in a temporary build environment"라고 명시한다 [S7].
- 마케팅 페이지는 더 강하게 적는다. "the ephemeral build environments are destroyed when your build completes" [S1].
- 액션 아티팩트는 다른 액션에서 쓰지 못할 수 있다. 예로 테스트 액션의 결과 번들은 다른 액션에서 사용할 수 없다 [S7].
- 테스트 액션은 두 단계다. 1단계에서 소스를 받아 `xcodebuild build-for-testing`, 2단계에서 `xcodebuild test-without-building`을 실행한다 [S7].
- 2단계에서는 소스 코드를 사용할 수 없다 [S7].
- 결과물은 상세 빌드 로그, 익스포트된 앱 아카이브 또는 프레임워크, 테스트 결과 번들이다 [S8].
- 아티팩트는 빌드 완료 후 30일 동안 접근할 수 있다 [S8].
- 빌드 환경에는 macOS와 Xcode 기본 도구, Python, Homebrew가 포함된다 [S5][S9].
- `sudo`로 관리자 권한을 얻을 수 없다 [S5][S6].
- 커스텀 스크립트가 만든 파일은 다음 스크립트에서 쓸 수 없고 삭제된다. 그래서 커스텀 스크립트 산출물은 다운로드 가능한 빌드 아티팩트에 포함되지 않는다 [S5].
- 이번 조사에서 확인한 공식 문서에는 빌드 머신의 CPU, 메모리, GPU 사양이 없다. M4 Mac과의 성능 비교는 문서로 확인할 수 없다.

### 1.4 테스트 실행, destination, 아티팩트, 녹화

- 테스트 액션에는 destination을 하나 이상 추가한다. "Available destinations depend on the workflow's environment setting"이라고 적는다. destination 수가 많을수록 빌드 시간이 늘어난다 [S7].
- destination은 시뮬레이터 기기다. 환경 변수 설명은 `CI_TEST_DESTINATION_DEVICE_TYPE`을 "The device type of the simulated device you choose as the test action's destination"로 정의한다 [S10].
- App Store Connect API의 `CiTestDestination`은 "The test destination of a test action that Xcode Cloud performs"이며 `deviceTypeName` 예시가 "iPhone 12"다 [S17].
- 테스트 결과 번들 경로는 `CI_RESULT_BUNDLE_PATH`로 제공된다 [S10].
- 아티팩트 설명에 "A test result bundle, including screenshots you create in your automated user interface tests"가 있다. 즉 스크린샷은 테스트 코드가 첨부한 것이다 [S8].
- Xcode 테스트 리포트는 "download screenshots and videos of your runs"를 제공한다 (WWDC25) [S15]. 이 발표는 Xcode 테스트 리포트 범위이며, Xcode Cloud가 같은 영상을 기본 제공하는지는 문서로 확인되지 않는다.
- 이번 조사에서 확인한 Xcode Cloud 문서에는 실행 중 화면 스트리밍, VNC, 원격 Device Hub, 라이브 시뮬레이터 뷰어 기능이 없다.
- Device Hub는 로컬 Mac 앱이다. "In Xcode, when you run your app on a simulated or physical device, Device Hub opens a compact window showing your app on a device screen where you can interact with it using your Mac controls"라고 설명한다 [S13]. 원격 기능 언급은 없다.
- 마케팅 페이지의 "live status indicators"는 빌드 작업 진행 상태를 뜻한다. 기기 화면 노출이 아니다 [S1].

### 1.5 의존성과 ci_scripts

- 커스텀 스크립트는 프로젝트 옆 `ci_scripts` 디렉터리에 둔다. 파일명은 `ci_post_clone.sh`, `ci_pre_xcodebuild.sh`, `ci_post_xcodebuild.sh` 세 가지다 [S5].
- 기본 셸은 zsh다. shebang이 없으면 `zsh $filename`으로 실행한다 [S5].
- 빌드 환경에 Homebrew가 있어 서드파티 도구를 설치할 수 있다. Python도 기본 포함이다 [S5][S9].
- CocoaPods는 기본 설치되어 있다. Carthage는 기본 설치가 아니므로 스크립트로 설치해야 한다 [S6].
- Swift Package Manager는 자동 해석을 쓰지 않는다. `Package.resolved` 파일을 저장소에 커밋해야 한다 [S6].
- 비공개 의존성은 지원 SCM 제공자에 호스팅되어야 한다 [S6].
- 관리자 권한이 필요한 설치 방식은 쓸 수 없다 [S5][S6].

### 1.6 서명과 자격 증명

- 프로젝트 요구사항에 "Allow Xcode to manage signing for you"가 있다. Xcode의 자동 서명을 켜야 한다 [S3].
- Xcode Cloud는 개발, Ad Hoc, App Store, Developer ID용으로 서명된 아카이브 경로를 환경 변수로 제공한다 (`CI_DEVELOPMENT_SIGNED_APP_PATH`, `CI_AD_HOC_SIGNED_APP_PATH`, `CI_APP_STORE_SIGNED_APP_PATH`, `CI_DEVELOPER_ID_SIGNED_APP_PATH`) [S10].
- 보안 페이지는 "Your credentials, such as Git tokens, are never exposed directly to a build environment"라고 적는다 [S16].
- 데이터는 전송 중과 저장 시 암호화된다. 아티팩트와 로그도 포함된다 [S16].
- Git 자격 증명은 빌드 환경에 직접 노출되지 않는다 [S16].

### 1.7 소스 저장소 요구사항

- 원격 Git 저장소가 필요하다. 지원 SCM은 Bitbucket Cloud와 Bitbucket Server, GitHub와 GitHub Enterprise, GitLab과 self-managed GitLab이다 [S3].
- 저장소는 포트 443의 지속적인 HTTPS 연결을 제공해야 한다 [S4].
- Git LFS를 지원한다 [S4].
- IP allow list를 쓰는 self-hosted SCM은 Apple이 공개한 IP 대역을 허용해야 한다 [S3][S11].
- 일관된 Xcode 프로젝트 또는 워크스페이스가 필요하다. 프로젝트를 동적으로 생성하거나 수정하는 도구를 쓰면 최초 구성과 이후 빌드가 실패할 수 있다 [S3].
- 공유 scheme을 써야 하고, 앱을 빌드하는 scheme은 archive 액션이 켜져 있어야 한다 [S3].

### 1.8 동시성

- 이번 조사에서 확인한 공식 Xcode Cloud 소개, 시작하기, 워크플로 레퍼런스, 사용량 문서, 릴리스 노트에는 플랜별 동시 빌드 수가 없다.
- 따라서 Orca 레인이 Xcode Cloud에서 몇 개 빌드를 동시에 돌릴 수 있는지는 문서로 판단할 수 없다. 계정에서 확인해야 한다.

## 2. 추론 (문서 근거가 있으나 직접 진술은 아님)

1. **GUI 노출 불가 추론.** 테스트 액션은 임시 원격 환경에서 실행되고 [S7], 산출물은 결과 번들이다 [S8]. 원격 화면 열람 기능이 문서에 없고, Device Hub는 로컬 Mac 제어를 전제한다 [S13]. 따라서 실행 중 실제 시뮬레이터 GUI를 보는 요구는 구조적으로 충족할 수 없다고 판단한다. Apple이 비공개 기능을 준비 중일 가능성은 배제하지 못한다.
2. **Xcode 27 빌드 불가 추론.** 릴리스 노트 최신 환경이 Xcode 26.2이고 [S11], Xcode 27 지원 공지가 없다. 로컬 Xcode 27.3 프로젝트가 그대로는 빌드되지 않을 가능성이 높다. 다만 릴리스 노트가 늦게 갱신될 수 있으므로 계정 확인이 필요하다.
3. **iPhone 18 Pro destination 미제공 추론.** destination 목록은 워크플로 환경의 Xcode와 런타임에 종속된다 [S7][S9]. Xcode Cloud에 Xcode 27 계열 환경이 없으면 iPhone 18 Pro 시뮬레이터 런타임도 없을 가능성이 높다. 로컬 Xcode 27.3에는 `com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro`와 iOS 27.3 런타임이 있다. 이는 로컬 사실이며 클라우드 제공 근거가 아니다.
4. **스크린샷과 영상의 차이.** 문서가 보장하는 것은 테스트 코드가 만든 스크린샷이다 [S8]. 실행 영상은 Xcode 테스트 리포트 기능으로 소개됐지만 [S15], Xcode Cloud 기본 제공 여부는 별도 확인이 필요하다. 어느 쪽도 실행 중 GUI 노출은 아니다.

## 3. 계정 레벨 확인이 필요한 항목

| 항목 | 확인 방법 | 확인하지 못하면 |
|---|---|---|
| Xcode 27.x, macOS 27.x 환경 선택 가능 여부 | App Store Connect의 워크플로 Environment 목록 | Xcode 27.3 프로젝트 빌드 불가로 판정 |
| iPhone 18 Pro 시뮬레이터 destination 제공 여부 | Test 액션 destination 추가 화면 | 요구 기기에서 테스트 불가 |
| 플랜별 동시 빌드 수와 대기열 동작 | Apple Developer app 구독 화면, App Store Connect 사용량, 실제 빌드 2개 동시 실행 | Orca 레인 처리량 산정 불가 |
| 빌드 1회당 compute hour 청구 방식과 반올림 | 실제 빌드 후 사용량 대시보드의 분 단위 기록 | 예산 산정 불가 |
| 테스트 결과 번들에 실행 영상이 포함되는지 | UI 테스트 1회 실행 후 .xcresult 다운로드 및 검사 | 영상 증거 확보 방식 불가 |
| 빌드 머신 사양과 M4 대비 성능 | 실제 빌드 시간 비교 | 빌드 시간 회귀 판단 불가 |
| Test 액션 UI에 화면 표시 옵션이 있는지 | 워크플로 편집 화면 전체 확인 | GUI 요구 충족 가능성 최종 판정 불가 |

## 4. 요구사항 판정 매트릭스

판정 값은 가능(feasible), 불가(infeasible), 미확인(unverified) 셋이다.

| 요구 또는 기능 | 판정 | 근거 | 비고 |
|---|---|---|---|
| UI 테스트 자체 실행 | 가능 | 테스트 액션이 `build-for-testing` 후 `test-without-building` 실행 [S7] | 테스트 계획과 destination 사용 |
| iPhone 18 Pro 시뮬레이터 1대 지정 | 미확인 | destination은 환경의 Xcode와 런타임에 종속 [S7][S9] | Xcode 27 환경 필요 |
| 실행 중 실제 시뮬레이터 GUI 노출 | 불가 | 원격 화면 열람 기능 없음, 임시 환경, 결과 번들만 [S7][S8][S13] | 요구의 핵심 |
| 헤드리스 UI 테스트 금지 | 불가 (요구 위반) | Xcode Cloud 테스트는 무인 원격 실행 [S7] | 요구를 완화하지 않음 |
| Xcode 27.3 프로젝트 빌드 | 미확인 (사실상 불가 추론) | 최신 공식 환경은 Xcode 26.2 [S11], Xcode 27 공지 없음 [S12] | 계정 확인 필요 |
| 단위 테스트와 통합 테스트 | 가능 | 테스트 액션 [S7] | Xcode 버전 제약 동일 |
| 테스트 스크린샷 아티팩트 | 가능 | 테스트가 만든 스크린샷 포함 [S8] | 실행 중 GUI 아님 |
| 실행 영상 아티팩트 | 미확인 | Xcode 테스트 리포트의 영상 다운로드 [S15] | Cloud 기본 제공 여부 미확인 |
| 아티팩트 보관 | 가능 (30일) | 완료 후 30일 접근 [S8] | 장기 보관은 직접 다운로드 |
| 커스텀 의존성 설치 | 가능 (제한) | Homebrew, Python, CocoaPods 기본 제공 [S5][S6][S9] | sudo 불가, 파일 비영속 |
| 자동 서명 | 가능 | 자동 서명 요구 [S3], 서명 아카이브 경로 제공 [S10] | 수동 서명 워크플로는 별도 검증 |
| 지원 SCM 저장소 | 가능 | Bitbucket, GitHub, GitLab 계열 [S3][S4] | HTTPS 443, Git LFS 지원 |
| 플랜별 동시 빌드 수 | 미확인 | 공식 문서에 없음 | 계정 확인 필요 |
| 무료 쿼터와 가격 | 확인 | 25시간 무료, 유료 4단계 [S1] | 이월 없음 [S2] |
| compute hour 계산 | 확인 | 병렬 액션 시간의 합 [S1][S14] | 예: 12분 테스트 5개 = 1시간 |
| M4 대비 빌드 성능 | 미확인 | 확인한 문서에 머신 사양 없음 | 실측 필요 |

## 5. Parentodo 권고

1. **요구사항을 바꾸지 않는다.** "iPhone 18 Pro 1대, 실제 GUI 표시, 헤드리스 금지"는 Xcode Cloud의 문서화된 기능 집합으로 충족할 수 없다. 클라우드 UI 테스트를 위해 요구를 완화하는 결정은 제품 결정이며, 이 문서는 그 결정을 대신하지 않는다.
2. **UI 테스트는 로컬 M4 Mac에 남긴다.** Device Hub로 iPhone 18 Pro 시뮬레이터 화면을 띄우는 현재 방식이 요구를 정확히 만족한다 [S13].
3. **Xcode Cloud는 빌드와 단위 테스트 후보로만 둔다.** 그 전에 계정에서 Xcode 27.x 환경이 선택되는지 확인한다. 없으면 Xcode Cloud는 Parentodo의 현재 툴체인과 호환되지 않는다.
4. **클라우드에서 GUI가 필요하면 Xcode Cloud가 아니라 GUI 세션이 있는 self-hosted Mac 러너를 검토한다.** 이 경우도 화면 공유와 세션 유지 방식은 별도 검증이 필요하다.
5. **동시성과 비용은 실측으로 정한다.** 공식 문서에 동시 빌드 수가 없으므로 Orca 레인 병렬화는 실제 빌드 2개를 동시에 실행해 대기열과 사용량을 확인한 뒤 결정한다.

## 6. 출처 표

모든 출처 접근일은 2026-11-14이다. 인용문은 원문 그대로다.

| ID | 제목 | URL | 인용 |
|---|---|---|---|
| S1 | Xcode Cloud Overview | https://developer.apple.com/xcode-cloud/ | "A compute hour is an hour of time used to execute a specific task in the cloud" / "running 5 tests of 12 minutes each equals one compute hour" / "the ephemeral build environments are destroyed when your build completes" |
| S2 | Get started with Xcode Cloud | https://developer.apple.com/xcode-cloud/get-started/ | "you'll need Xcode 15.0 or later and membership in the Apple Developer Program" / "unused compute hours don't roll over to the next month" |
| S3 | Setting up your project to use Xcode Cloud | https://developer.apple.com/documentation/xcode/setting-up-your-project-to-use-xcode-cloud | "Allow Xcode to manage signing for you" / "Xcode Cloud requires a consistent Xcode project or workspace that's continuously present" |
| S4 | Source code management setup | https://developer.apple.com/documentation/xcode/source-code-management-setup | "provide a continuous secure HTTPS connection on port 443" / "Xcode Cloud comes with support for Git LFS" |
| S5 | Writing custom build scripts | https://developer.apple.com/documentation/xcode/writing-custom-build-scripts | "Xcode Cloud uses zsh as its default Unix shell" / "You can't obtain administrator privileges by using sudo" / "Xcode Cloud deletes any files a custom build script creates" |
| S6 | Making dependencies available to Xcode Cloud | https://developer.apple.com/documentation/xcode/making-dependencies-available-to-xcode-cloud | "it includes Homebrew, an open source package manager" / "Xcode Cloud doesn't use automatic package resolution" |
| S7 | Configuring your Xcode Cloud workflow's actions | https://developer.apple.com/documentation/xcode/configuring-your-xcode-cloud-workflow-s-actions | "A test action runs in two separate phases" / "Available destinations depend on the workflow's environment setting" / "Xcode Cloud performs each action separately in a temporary build environment" |
| S8 | Configuring your first Xcode Cloud workflow | https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow | "A test result bundle, including screenshots you create in your automated user interface tests" / "for 30 days from the moment Xcode Cloud completes a build" |
| S9 | Xcode Cloud workflow reference | https://developer.apple.com/documentation/xcode/xcode-cloud-workflow-reference | "choose from available Xcode and macOS versions" / "Periodically, Xcode Cloud may update available macOS and Xcode versions" |
| S10 | Environment variable reference | https://developer.apple.com/documentation/xcode/environment-variable-reference | "The device type of the simulated device you choose as the test action's destination" / "The path to the test action's result bundle (.xcresult)" |
| S11 | Xcode Cloud release notes | https://developer.apple.com/xcode-cloud/release-notes/ | "Xcode 26.2 (17C52) and macOS Tahoe 26.2 (25C56) are now available on Xcode Cloud" |
| S12 | Xcode 27 (27A266a) release | https://developer.apple.com/news/releases/?id=09142026h | "Xcode 27 (27A266a)" |
| S13 | Device Hub | https://developer.apple.com/documentation/xcode/device-hub | "Device Hub opens a compact window showing your app on a device screen where you can interact with it using your Mac controls" |
| S14 | Get the most out of Xcode Cloud (WWDC22) | https://developer.apple.com/videos/play/wwdc2022/110374/ | "each one of these actions, when observed in sequence, give us the total compute usage of the build" |
| S15 | Record, replay, and review: UI automation with Xcode (WWDC25) | https://developer.apple.com/videos/play/wwdc2025/344/ | "download screenshots and videos of your runs" |
| S16 | Xcode Cloud Security | https://developer.apple.com/xcode-cloud/security/ | "Your credentials, such as Git tokens, are never exposed directly to a build environment" |
| S17 | CiTestDestination (App Store Connect API) | https://developer.apple.com/documentation/appstoreconnectapi/citestdestination | "The test destination of a test action that Xcode Cloud performs" |
| S18 | Build, deliver, and automate with Xcode Cloud (WWDC26) | https://developer.apple.com/videos/play/wwdc2026/261/ | "builds and tests your app in the cloud in parallel across multiple devices and OS versions" |
| S19 | Reviewing Xcode Cloud usage data | https://developer.apple.com/documentation/xcode/reviewing-xcode-cloud-usage-data | "export usage information as a .csv file" / "the time it takes to complete a build and the usage time Xcode Cloud reports are different" |

인용문은 원문 그대로다. 문서 렌더링에서 생기는 인라인 코드 표시와 링크 표시는 인용에서 뺐다. 모든 URL은 2026-11-14에 HTTP 200으로 응답했고, 인용 문자열은 해당 페이지 본문 또는 문서 Markdown 본문에서 확인했다.

## 7. 로컬 확인 기록

이 절은 Xcode Cloud가 아니라 로컬 M4 환경의 사실이다. 클라우드 가용성 근거로 쓰지 않는다.

- `xcodebuild -version`: Xcode 27.3, Build version 27C5020n
- `xcrun simctl list devicetypes`: `iPhone 18 Pro (com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro)`
- `xcrun simctl list runtimes`: `iOS 27.3 (27.3 - 24C5037i)`
- macOS: 27.2.1
- 이 조합은 Xcode Cloud 릴리스 노트의 최신 환경(Xcode 26.2)과 다르다.

## 8. 미해결 질문

1. Xcode Cloud 계정에 Xcode 27.x와 macOS 27.x 환경이 실제로 열려 있는가.
2. Test 액션 destination 목록에 iPhone 18 Pro가 있는가.
3. 플랜별 동시 빌드 수는 몇 개인가.
4. UI 테스트 실행 영상이 .xcresult에 포함되는가.
5. 빌드 머신 사양과 빌드 시간이 M4 Mac과 얼마나 다른가.
6. Xcode Cloud에 향후 원격 기기 화면 열람 기능이 예고됐는가. 현재 공식 문서에는 없다.

## 9. 남은 작업

- 위 1번부터 5번은 App Store Connect 계정과 실제 빌드 1회가 있어야 확인할 수 있다. 이 조사에서는 계정 접근과 빌드 실행을 하지 않았다.
- 6번은 Apple 릴리스 노트와 WWDC 세션을 다시 추적해야 한다.
- Xcode 27 환경이 확인되면 빌드와 단위 테스트만 Xcode Cloud로 옮기는 비교 실험을 설계할 수 있다. UI 테스트는 로컬 GUI 요구 때문에 제외한다.

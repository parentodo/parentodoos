# 시뮬레이터 운영 규칙

시뮬레이터 부팅은 싸 보이지만 실제 비용은 크다. 2026-11-13 실측:

| 상태 | CPU |
|------|-----|
| 앱 없는 idle 부팅 시뮬레이터 1대 | 219% |
| 부팅 직후 90초 icon-cache storm 1대 | 531% |
| 레인 3개가 각각 1대씩 부팅 | 머신 포화 |

화면 캡처와 녹화 비용은 이에 비해 작다. 그래서 규칙은 권고가 아니라 거절로 강제한다. 가드는 `scripts/build/sim-guard.sh` 하나이고, preflight도 같은 스크립트를 호출한다.

## 출시 전 단계: 기기 우선 (2026-11-13 결정)

출시 전에는 **실기기에서 테스트하는 것을 우선**한다. 시뮬레이터는 iPhone Duo 확인에만 쓴다. 기기가 연결돼 있지 않으면 시뮬레이터 두 대를 모두 써도 된다.

| 상황 | 허용 |
|---|---|
| 실기기 연결됨, 일반 화면 | 실기기 1대 |
| 실기기 연결됨, Duo 확인 | 실기기 + Duo 시뮬레이터 1대 |
| 실기기 없음 | 시뮬레이터 최대 2대 (2026-11-24부터 3대: 아래 규칙 1) |

근거: 실기기 캡처 5회 4.8초(장당 0.95초, 실패 0) vs 시뮬레이터 부하 중 21초·생성 실패 사례. 빌드 비용은 양쪽 동일하지만 유휴 시뮬레이터의 219% 고정비가 사라진다.

## 규칙

1. 동시에 부팅된 시뮬레이터는 최대 3대(2026-11-24 소유자 결정, 2대에서 올림). 이미 3대가 부팅돼 있으면 네 번째 `boot`는 거절한다.
2. 부팅 후 90초 안에는 캡처/녹화하지 않는다. icon-cache storm 구간이다.
3. `xcodebuild` 또는 `xcodebuild-test.sh`가 살아 있는 동안 캡처/녹화하지 않는다.
4. 녹화는 `scripts/dev/record-proof.sh`가 맡는다. 가드에는 `record` 명령이 없고, `sim-guard.sh record`는 그 스크립트를 안내하며 exit 2로 거절한다. `simctl io ... recordVideo`를 직접 부르지 않는다(→ [[screen-proof-recording]]).
5. 부팅은 `sim-guard.sh boot`로만 한다. `local-build.sh`도 이 명령을 부른다. 부팅 시각, 소유자 PID, 프로세스 시작 시각(`owner_start_utc`. 예전 사본이 읽는 `owner_start`도 함께)을 `boots/<udid>.stamp`에 남긴다. PID가 재사용되어 시작 시각이 다르면 소유자가 아니다. 시작 시각을 읽는 규칙은 규칙 9의 마지막 항목과 같다.
6. 소유자도 살아 있는 슬롯 lease(`held_by`)도 없는 부팅 기기는 `shutdown --stale`로 정리한다. 살아 있는 lease나 스탬프 소유자가 있으면 건드리지 않는다.
7. 슬롯 lease가 끝나면(`build-slot.sh run` 종료, `release`) 그 슬롯의 시뮬레이터를 Shutdown한다. 살아 있는 xcodebuild가 쓰는 기기는 유지하고 `kept <udid> booted: in use by <pid>`를 남긴다.

8. **M4(LocalHostName `Jasons-MacBook-Air`)는 iPhone Duo 시뮬레이터만 쓴다.** M4에서 iPhone 12가 부팅된 일이 있어서다. 판정과 Fix 문구는 한 곳(`scripts/build/lib/m4-simulator.js`, 셸에서는 `lib/m4-simulator.sh`의 `m4_simulator`·`m4_destination`)에 있고, 시뮬레이터를 고르거나 부팅하거나 목적지로 삼는 스크립트는 모두 이것을 직접 부른다: `local-build.sh`, `build-slot.sh`(`acquire`, `run`, `run --ui`), `xcodebuild-test.sh`(모든 `-destination`), `lib/test-passes.sh`, `ui-test-simulator.js`(`select`·`destination`·`viewer`·`prepare`), `sim-guard.sh`(`boot`·`prepare`·`capture`), `verify-onboarding.sh`, `scripts/dev/local-dev.sh`(에뮬레이터를 띄우기 전에), `scripts/dev/record-proof.sh`, `scripts/release/figma-compare.sh`, `scripts/tools/validate-ios-simulator-results.js`, `open-simulator-gui.sh <udid>`. `build-slot.sh run -- <명령>`은 명령의 인자에 직접 든 `-destination`도 검사한다(`bash -c '...'` 문자열 안의 것은 읽지 않는다). `PARENTODO_SIMULATOR_ID`가 비어 있으면 Duo를 고르고, 다른 기기나 이름으로 지정한 목적지(`name=...`)는 종료 코드 2로 거절하며 Duo UDID를 넣은 Fix를 출력한다. 기기 없는 목적지(`generic/platform=...`)는 통과한다. 새 스크립트가 이 호출을 빠뜨리면 git 훅 검사 `SIMULATOR-GUARD`(`scripts/verify/checks.d/75-simulator-guard.sh`)가 커밋을 막는다. 기기를 고르는 것으로 치는 것: `simctl boot`·`bootstatus`·`install`·`launch`·`io`·`spawn`·`openurl`, `-destination`, `-CurrentDeviceUDID`. 이 검사는 파일 단위다. 파일 안에 가드 호출이 하나라도 있으면 그 파일의 모든 선택을 통과시키므로, 가드를 부르는 파일에 새로 더한 선택은 잡지 못한다. 그런 변경은 리뷰에서 확인한다. 아직 막지 못하는 것: `.vscode/tasks.json`의 build·run 작업(이름 `iPhone 17 Pro`로 부팅·빌드), 에이전트가 셸에서 직접 치는 `xcrun simctl boot`나 raw `xcodebuild`. imac(`Jasons-MacBook-Pro`)과 opti(`Jasons-Mac-Pro`)는 제한이 없다.
9. `build-slot.sh run`은 다른 살아 있는 레인이 그 기기를 임대 중이거나, 슬롯 없는 살아 있는 xcodebuild(예: `~/.local/bin/buildslot` 아래 유닛 실행)가 그 기기를 쓰는 중이면 누가 쥐고 있는지(임대라면 쥔 지 몇 초인지도) 출력하며 기다린다(두 에이전트가 build-slot 밖에서 Duo를 함께 쓴 일이 있다). M4에서는 기기를 지정하지 않아도 Duo를 기다린다(`BUILD_SLOT_WAIT_SECONDS` 기본 3600초, `BUILD_SLOT_WAIT_POLL_SECONDS` 기본 15초). 시간이 지나면 `gave up after ...`와 함께 종료 코드 2로 끝난다. `--no-wait`는 예전처럼 바로 거절한다. `acquire`는 기다리지 않고 같은 경우 바로 거절한다. `run --ui`는 UI 실행 표를 쥔 채로 이 기기를 기다린다.
   - 같은 기기를 기다리는 run은 도착한 순서대로 받는다(`/tmp/parentodo-build-slots/queue`의 번호표). 늦게 온 run은 `promised to pid <P>, which has waited for it longer`를 출력하며 기다린다.
   - xcodebuild로 치는 것은 실행 파일이 xcodebuild인 프로세스뿐이고, 자기 조상 프로세스는 빼고 센다. 그래서 `PARENTODO_SIMULATOR_ID=<U> build-slot.sh run -- xcodebuild ... id=<U>`처럼 명령줄에 xcodebuild와 UDID가 든 run이 자기 자신을 기다리지 않는다.
   - `run`의 임대 주인은 그 run의 build-slot 프로세스(pid와 시작 시각)다. run이 죽으면 호출한 셸이 살아 있어도 임대가 풀리고, 호출한 셸이 먼저 끝나도 run이 도는 동안 임대가 유지된다. 손으로 한 `acquire`는 예전처럼 호출한 셸이 주인이다. PID가 재사용되어 시작 시각이 다르면 주인이 아니다.
   - 슬롯 기록을 바꾸는 짧은 잠금(`/tmp/parentodo-build-slots/lock`)도 주인의 pid와 시작 시각으로 판정한다. 잠금을 `BUILD_SLOT_LOCK_TIMEOUT_SECONDS`(기본 120초) 넘게 쥔 살아 있는 주인은 pid와 명령줄로 보고된다(`acquire`는 종료 코드 2). 기다리는 `run`은 그것도 기다릴 이유로 치고 자기 대기 시간까지 계속 기다린다.
   - 시작 시각은 임대, 잠금, 대기 표, UI 실행 기록, 부팅 스탬프 모두 `scripts/build/lib/proc-start.sh`의 `proc_start`로 읽는다. `ps -o lstart=`는 읽는 셸의 로케일과 시간대를 따른다(같은 프로세스가 en_US에서는 `Mon Nov 23 02:15:50 2026`, ko_KR에서는 `2026년 11월 23일 월요일 02시 15분 50초`). 그래서 `LC_ALL=C TZ=UTC0`으로 읽은 한 가지 형식만 기록하고 비교한다. 이전에는 한국어 터미널에서 잡은 임대를 en_US 셸이 죽은 것으로 보고 같은 기기에서 두 번째 run을 돌렸다(2026-11-23 리뷰 재현). `ps`가 시작 시각을 읽지 못하면(부하 중 fork 실패 등) 살아 있는 것으로 본다. 정말 죽은 주인은 다음 확인에서 `kill -0`이 잡는다.

## 명령

```text
scripts/build/sim-guard.sh boot <name|udid>
scripts/build/sim-guard.sh prepare <udid>
scripts/build/sim-guard.sh capture <udid> <out.png>
scripts/build/sim-guard.sh shutdown <udid|--stale>
scripts/build/sim-guard.sh status
```

`SIMCTL_BIN`으로 simctl 명령을 바꿀 수 있다(기본값 `xcrun simctl`). 테스트는 이 값을 PATH shim으로 바꾼다. 상태는 `${TMPDIR:-/tmp}/parentodo-sim-guard/` 아래에만 쓴다.

## 빌드 시 부하 줄이기 (2026-11-14)

`local-build.sh`는 테스트와 시뮬레이터 빌드 전에 `prepare`를 실행한다.
UDID로 시뮬레이터를 지정한 `xcodebuild-test.sh`와 온보딩 검증도 같은 준비 절차를 사용한다.

- 선택한 기존 기기를 재사용한다. 이미 부팅돼 있으면 다시 부팅하지 않는다.
  기기 생성·삭제·전체 초기화는 하지 않는다. OS 설정과 초기 설정 완료 상태를 보존한다.
- 부팅 완료 후 기기 내부의 `com.apple.PosterBoard`와 `com.apple.chronod`를
  `launchctl disable`로 제외한다. 이미 로드된 서비스는 `bootout`으로 내린다.
  명령이 실패하면 빌드도 중단한다. 호스트 macOS 서비스는 변경하지 않는다.
- UI pass의 Auth·Firestore 데이터 삭제와 Keychain 초기화는 유지한다.
  Siri·Shortcuts와 진단 로그 서비스는 제외하지 않는다.
- 배경화면과 위젯 서비스가 없는 상태이므로 해당 시스템 기능을 검증하는 실행에는
  이 준비 절차를 사용하지 않는다. 복구할 때는 해당 기기 안에서 두 서비스를
  `launchctl enable system/<서비스 이름>`으로 활성화한 뒤 기기를 다시 부팅한다.

`local-build.sh`는 `ui` 단계가 있으면 preflight 전에 `ui-test-simulator.js viewer <UDID>`로 보이는 화면을 한 번 확인한다. 이 모드는 창을 열거나 기기를 부팅하지 않는다. 실패하면 `prepare` 없이 바로 exit 2로 거절한다. 상세: [[policies/operations/local-build-deploy]]의 "단계 선택과 빠른 거절".

이 절차는 화면 앱을 숨기거나 닫지 않는다. DeviceHub 실행 성공만으로 실제 기기 화면이
표시됐다고 판정해서는 안 된다.

`scripts/build/check-ui-simulator-viewer.swift`는 DeviceHub를 먼저 찾는다. DeviceHub는
Xcode 27에만 들어 있고 arm64 전용이라 Intel Mac에서는 실행되지 않는다. DeviceHub 창이
없으면 Simulator.app(Xcode 26)으로 대체한다. 대체 경로는 Accessibility 트리만으로 판정한다.
앱이 숨겨지지 않았고, 제목이 기기 이름인 창이 최소화되지 않았으며, 그 창의 Home과
Save Screen 버튼이 활성 상태여야 통과한다. 창 목록의 창 이름은 화면 기록 권한이 있어야
읽히는데 Intel 빌드 Mac에는 그 권한이 없어서, 대체 경로는 창 이름을 비교하지 않는다.
그래서 대체 경로에서는 창이 다른 데스크톱(Space)에 있어도 통과한다.

## UI 테스트 동시 실행 (2026-11-15)

각 Mac에는 iPhone 12 타입 시뮬레이터가 둘 있다(`iPhone 12`, `Pool iPhone 12 A`).

- UI 테스트는 두 기기 중 어느 쪽에서든 UDID로 지정하면 돌릴 수 있다.
  `ui-test-simulator.js`는 `deviceTypeIdentifier`가 iPhone-12 또는 iPhone-Duo인 사용 가능한 기기만 받아들인다.
  iPhone Duo는 사용자가 접는 화면 레이아웃을 확인하는 기기라 UDID로 지정하면 UI 테스트를 돌릴 수 있다(2026-11-16 결정).
  다른 기기 타입이나 없는 UDID는 종료 코드 2로 거절한다. UDID 없는 `select`는 이름이 정확히 `iPhone 12`인 기기 하나만 고른다.
- **동시 UI 실행 수는 Mac마다 정한다. 기본값은 1이다.** UI 실행은 **맨 먼저** 대기열에 선다. `scripts/build/build-slot.sh run --ui`는 슬롯 임대·기기 선택·명령 실행(에뮬레이터 기동 포함) 전에 `ui_run_enter`(`scripts/build/lib/ui-test-lock.sh`)로 Mac 전체 UI 실행 표(`$TMPDIR/parentodo-ui-run-<pid>`)를 받는다. 살아 있는 UI 실행 수가 상한 이상이면 슬롯도 기기도 에뮬레이터도 쥐지 않은 채 기다린다(`waiting for a UI run slot`). 표를 받은 실행 안에서 `xcodebuild-test.sh`가 잡는 기기 잠금은 같은 실행이므로 다시 세지 않는다. `run --ui` 밖에서 시작한 UI 실행(`local-build.sh`의 UI pass 등)은 기존처럼 `ui_test_lock_acquire`에서 같은 상한으로 기다린다. 15초마다(`PARENTODO_UI_TEST_WAIT_POLL_SECONDS`) 다시 확인하고, 3600초(`PARENTODO_UI_TEST_WAIT_SECONDS`)가 지나면 `gave up after ...`와 함께 종료 코드 2로 끝난다. 세기와 잠금 잡기는 짧은 Mac 전체 뮤텍스 안에서 하므로, 동시에 시작한 두 실행이 상한을 함께 넘지 않고, 둘 다 결국 차례로 돈다. 이 뮤텍스는 `$TMPDIR/parentodo-ui-admit.lock`에 거는 커널 flock이다. 쥔 프로세스만 풀 수 있고, 그 프로세스가 죽으면 커널이 풀므로 남은 잠금을 치울 일이 없다. 상한은 `PARENTODO_UI_TEST_MAX_CONCURRENT` 환경 변수, 없으면 `~/.config/parentodo/ui-test-max-concurrent` 파일의 첫 줄, 둘 다 없으면 1이다. 주인 프로세스가 죽은 잠금은 세지 않는다. 주인은 pid와 `start_utc`(규칙 9의 `proc_start`)로 판정하고, `start_utc`가 없는 예전 기록은 `start`로 판정한다.
  - 2로 올리는 것은 그 Mac에서 두 UI 실행을 동시에 돌려 둘 다 통과한 기록이 있을 때만이다.
  - opti(4코어 i7)는 1이다. 2026-11-15~16에 테스트까지 간 동시 실행 세 번이 모두 실패했다(부하 50~84). 실패는 매번 다른 단계의 짧은 대기에서 났다(생일 시트 Done 3초, Home 행 활성화 30초, 자녀 수 5초, 초대 화면 10초). 393초까지 간 한 실행만 다른 이유(알림 버튼 단언)로 실패했다. 같은 시각 두 에뮬레이터 스위트의 연결은 정상이었다. 두 스위트를 함께 띄운 상태에서 각자의 HTTP 함수와 Firestore 트리거가 자기 스위트에서만 실행된 것을 확인했다.
  - 상한과 별개로 부팅 기기 수는 `sim-guard.sh`의 `MAX_BOOTED=3`가 막는다. `prepare <udid>`는 대상 외에 부팅된 기기가 `MAX_BOOTED` 미만이면 통과하므로, 유닛 테스트용으로 부팅된 다른 기기는 UI 준비를 막지 않는다.
- 동시 UI 실행마다 자기 빌드 슬롯 오프셋을 가진다. 에뮬레이터 스위트도 오프셋별로 따로 띄운다.
  UI 테스트가 시작할 때 Auth·Firestore 데이터를 모두 지우기 때문이다. 상태 디렉터리는 `PARENTODO_EMULATOR_PORT_OFFSET`이 있으면 `/tmp/parentodo-emulators-<slug>-o<offset>`이다.
- 오프셋은 `scripts/build/build-slot.sh run`이 임대한 값만 쓴다. 손으로 정한 값(예: 370)은 `emulator-lib.sh`의 `require_live_lease`가 거절한다. `~/.local/bin/buildslot`은 mkdir 잠금일 뿐 오프셋을 임대하지 않는다.
- 오프셋은 Auth·Firestore·Functions·UI 포트뿐 아니라 hub(6400+), logging(6900+), eventarc(7400+), tasks(9600+), Firestore websocket(5500+)에도 붙는다. Firebase 기본값(4400, 4500, 9299, 9499, 9150)을 두 스위트가 같이 쓰면, 동시에 띄울 때 eventarc 9299가 겹쳐 두 번째 스위트가 죽는다(2026-11-15 확인).
- 포트 표는 `scripts/dev/emulator-ports.sh` 한 곳에 있고 `build-slot.sh`와 `emulator-lib.sh`가 함께 쓴다. 오프셋 범위는 10..190이다(200은 auth를 기본 스위트의 eventarc 9299에 올린다). 어떤 포트든 기본 스위트의 포트나 WHATWG fetch bad port(예: 5060, 5061, 4190)에 떨어지는 오프셋은 건너뛴다. Node의 fetch는 bad port를 거절하므로 오프셋 60(functions 5061)에서는 모든 HTTP 호출이 실패했다. 그래서 쓰는 오프셋은 60과 190을 뺀 17개다. 어떤 두 오프셋도, 기본 스위트와도 포트를 공유하지 않는다는 것을 `scripts/dev/emulator-lib.test.js`가 검사한다.
- `xcodebuild-test.sh`는 에뮬레이터를 띄우지 않는다. 에뮬레이터가 없으면 테스트가 `Could not connect to the server`(127.0.0.1:9099+오프셋)로 실패하는데, 이것은 테스트 실패가 아니라 blocked다.
- Keychain 초기화는 자기 `$SIMULATOR_ID`에서만 일어나므로 다른 기기에 영향이 없다.
- 보이는 화면 검사(`check-ui-simulator-viewer.swift`)는 하드코딩된 이름이 아니라 대상 기기 이름(예: `Pool iPhone 12 A`)을 받는다.
- Simulator.app을 활성화하는 것만으로는 두 번째 부팅 기기에 창이 생기지 않는다(2026-11-15 확인: `Pool iPhone 12 A`가 부팅돼 있어도 창이 없어 검사가 거절). 그래서 `open-simulator-gui.sh <udid>`가 Simulator의 File > Open Simulator > <기기 이름> 메뉴로 그 기기의 창을 연다. `open --args -CurrentDeviceUDID`는 앱을 새로 띄울 때만 적용되므로 이미 떠 있는 Simulator에는 효과가 없다. 기기가 두 개 이상의 런타임에 있으면 이 메뉴는 런타임별 하위 메뉴(`iOS 26.3`, `iOS 26.5`)로 나뉜다(2026-11-16 imac 확인). 그래서 스크립트는 메뉴 최상위 항목에 기기 이름이 있으면 바로 누르고, 없으면 simctl 이 알려 준 그 기기의 런타임 하위 메뉴에서 누른다. osascript 호출 하나는 5초, 전체 재시도는 기본 30초(`PARENTODO_SIMULATOR_WINDOW_SECONDS`)로 끊는다. 그래서 `ui-test-simulator.js prepare` 가 이 단계에 주는 60초 안에, 메뉴가 내놓은 항목을 적은 오류로 끝난다.
- Simulator.app은 자기가 실행 중일 때 부팅된 기기에만 창을 만든다. Simulator.app보다 먼저(예: `simctl boot`로) 부팅된 기기는 메뉴로 열어도 창이 생기지 않는다(imac에서 확인). 그래서 `ui-test-simulator.js prepare`는 창을 연 뒤 보이는 화면 검사를 2초 간격으로 10번 확인하고, 그래도 실패하면 대상 기기만 `simctl shutdown` + `simctl boot`으로 다시 부팅하고(`[ui-tests] <기기> has no visible window; rebooting it` 출력) 창을 다시 연 뒤 최대 30번 더 확인한다. 다른 기기는 건드리지 않는다. UI 잠금은 유닛 실행을 막지 않으므로, 다시 부팅하기 전에 그 UDID를 쓰는 살아 있는 xcodebuild가 있는지 `sim-pool.sh`의 `simulator_xcodebuild_pid`로 확인하고, 있으면 다시 부팅하지 않고 종료 코드 2로 거절한다.
- **부팅된 시뮬레이터는 유지한다.** 빌드 슬롯 해제(`build-slot.sh run`이 끝날 때, `release`)는 기기를 내리지 않는다(`build-slot: kept <udid> booted`). 실행마다 다시 부팅하면 인텔 Mac에서 약 90초의 부팅과 아이콘 캐시 부하가 생긴다. `acquire`는 다른 슬롯이 잡지 않은 부팅된 iPhone을 먼저 고른다. 부팅 기기 수는 여전히 `sim-guard.sh`의 `MAX_BOOTED=3`가 막는다.

### UI 실행 절차 (상한이 2인 Mac에서는 두 개를 동시에)

1. UI 스킴을 한 번 빌드한다: `~/.local/bin/buildslot scripts/build/xcodebuild-test.sh build -derivedDataPath <dd> -destination 'platform=iOS Simulator,id=<아무 iPhone 12 UDID, M4에서는 iPhone Duo UDID>' -scheme ParentodoUITests`
2. 먼저 선택자를 확인한다: `scripts/build/xcodebuild-test.sh check "${sel[@]}"`. 기기나 슬롯을 기다리기 전에 잘못된 선택자를 거절한다. 그다음 실행마다 아래 명령을 띄운다. `run --ui`는 먼저 UI 실행 대기열에 서고(상한을 넘으면 아무것도 쥐지 않고 기다림), 차례가 오면 슬롯과 iPhone 12 타입 기기(M4에서는 iPhone Duo)를 임대한다. 다른 슬롯이 잡지 않았고 살아 있는 xcodebuild의 목적지도 아닌 기기 중 부팅된 것을 먼저 고른다. 특정 기기가 필요하면 `PARENTODO_SIMULATOR_ID=<udid>`를 앞에 붙인다. `simpool`·`simlock` 래퍼는 쓰지 않는다.

   ```
   scripts/build/build-slot.sh run --ui --keep-derived-data -- bash -c '
       source scripts/dev/emulator-lib.sh
       start_or_reuse_emulators "$PWD" || exit 9
       trap cleanup_emulators EXIT
       scripts/build/xcodebuild-test.sh test -derivedDataPath <dd> \
         -destination "platform=iOS Simulator,id=$PARENTODO_SIMULATOR_ID" \
         -only-testing:ParentodoUITests/<Suite>/<test>'
   ```

   `build-slot.sh run`이 오프셋을 임대하고 `PARENTODO_EMULATOR_PORT_OFFSET`·`BUILD_SLOT`을 넘긴다. `XCODEBUILD_DERIVED_DATA_PATH`는 공유 `<dd>`로 지정하지 않는다. 먼저 끝난 실행의 해제가 다른 실행이 쓰는 DerivedData를 보고 거절(exit 5)하기 때문이다. 해제해도 기기는 부팅된 채로 남는다.
3. 두 실행은 각자 `RUN_DIR`·`Result.xcresult`를 따로 만든다. 출력의 `RESULT_BUNDLE=`로 확인한다.
4. 에뮬레이터 시작 대기는 벽시계 한도가 아니라 멈춤 검사다(소유자 결정 2026-11-26). 에뮬레이터 프로세스가 살아 있고 로그가 계속 바뀌면 기다리고, 로그가 `PARENTODO_EMULATOR_STALL_SECONDS`(기본 600초) 동안 바뀌지 않거나 프로세스가 끝나면 마지막 로그 줄을 보이며 실패한다. 부하 30 이상에서 느린 시작은 실패가 아니다. `Emulators are not ready ... stalled` 실패는 blocked이며, 그 로그 줄을 읽고 원인을 고친 뒤 다시 돌린다.

## 종료 코드

| 코드 | 의미 |
|------|------|
| 0 | 성공 |
| 2 | 사용법 오류 |
| 4 | 부팅 거절: 이미 3대 부팅됨 |
| 5 | 캡처/녹화 거절: 부팅 후 90초 미만 |
| 6 | 캡처/녹화 거절: 빌드 프로세스가 살아 있음 |
| 7 | 기기가 부팅 상태가 아님 |
| 1 | simctl 실패 (`boot`만 1로 매핑하고, 그 외는 simctl의 종료 코드를 그대로 전달) |

## preflight

`check_simulator_guard`는 `sim-guard.sh status`가 출력하는 `max_booted=`(지금 3)보다 많이 부팅돼 있으면 REFUSE로 실패시킨다. `max_booted=`가 없으면 그것도 REFUSE다. 스탬프가 없고 슬롯에도 잡히지 않은 기기는 측정된 부팅 나이가 10분을 넘을 때만 REFUSE이고, 나이를 읽을 수 없으면 WARN이다. 살아 있는 슬롯 lease(`held=`)가 있는 기기는 세션으로 보고 통과시킨다. 해결 명령은 `scripts/build/sim-guard.sh shutdown --stale`이고, 이 명령도 살아 있는 lease와 소유자는 건드리지 않는다. `xcrun`이 없는 환경에서는 검사를 건너뛴다.

## UI 세션에 전달할 한 줄

Read docs/policies/operations/simulator-operating-rules.md before booting a simulator, capturing a screen or recording one.

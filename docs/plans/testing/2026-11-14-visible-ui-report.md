# visible-ui 레인 보고서 — iPhone 18 Pro 단일 + DeviceHub 화면 노출 강제

> 문서 분류: 레인 완료 보고
> 작성일: 2026-11-14
> 레인: `visible-ui`
> 브랜치: `fix/visible-ui-tests`
> 기준: `dev/build` (`6d28463`)

## 1. 목적

Parentodo UI 테스트를 실행할 수 있는 모든 저장소 진입점이 **정확히 하나의 iPhone 18 Pro
시뮬레이터**와 **실제 DeviceHub 화면**을 요구하도록 러너 경계를 강제한다. 실기기, Duo,
다른 시뮬레이터, 복수 destination, 병렬/클론 UI 실행, 화면 미부착·최소화·숨김 상태는
UI 테스트가 시작되기 전에 실패한다. 기존 `UserFlowUITests` 흐름은 바꾸지 않았다.

## 2. 구현

### 2.1 공통 정책 경계

- `scripts/build/ui-test-simulator.js`가 단일 판정 지점이다.
  - `select`: 이름이 `iPhone 18 Pro`이고 device type이
    `com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro`인 기기를 정확히 1대 찾는다.
  - `destination`: `platform=iOS Simulator,id=<그 UDID>`만 허용한다. name 기반, 누락,
    다른 UDID, 중복 필드는 거부한다.
  - `prepare`: 다른 부팅된 시뮬레이터가 있으면 거부하고, `sim-guard.sh prepare`로 기기를
    재사용 준비한 뒤 DeviceHub를 열고 네이티브 checker를 실행한다.
- `scripts/build/check-ui-simulator-viewer.swift`는 on-screen이고 숨김·최소화가 아닌
  DeviceHub 창에서 `com.apple.devicekit.actionbar.control.home`과
  `.screenshot` AX 식별자가 모두 enabled일 때만 성공한다. PID, 부팅 상태, Start 패널만으로는
  통과하지 않는다.
- `scripts/build/sim-guard.sh prepare <udid>`는 기기와 OS 데이터를 재사용하고,
  `com.apple.PosterBoard`와 `com.apple.chronod`만 disable/bootout한다. 실패는 즉시 중단한다.
  Siri/Shortcuts와 진단 서비스는 건드리지 않는다.

### 2.2 진입점 배선

| 진입점 | 강제 방식 |
|--------|-----------|
| `scripts/local-build.sh` | 테스트/시뮬레이터 실행 전 `select`로 Pro UDID를 확정하고 `PARENTODO_SIMULATOR_ID`로 고정한 뒤 슬롯을 임대한다. 슬롯 안에서 `sim-guard prepare` 후 테스트를 시작한다. |
| `scripts/build/lib/test-passes.sh` | UI pass 직전마다 `ui-test-simulator.js prepare`를 다시 호출한다. |
| `scripts/build/xcodebuild-test.sh` | `--` 뒤 인자까지 파싱한다. UI selector가 있으면 destination 정확히 1개를 요구하고, helper로 destination과 화면을 검증한 뒤 `-parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1`을 덧붙인다. UI 실행은 공유 mutex(`ui-test-lock.sh`)로 직렬화하고, 비UI name destination은 기존대로 통과시킨다. |
| `scripts/build/build-slot.sh` | 호출자가 고정한 시뮬레이터를 슬롯에 예약하고, 같은 UDID가 다른 살아있는 슬롯에 있으면 거부한다. |
| `parentodo-ios/scripts/test.sh` | `local-build.sh`로 위임한다. |
| `.agents/skills/verify-onboarding/scripts/verify-onboarding.sh` | `select`로 Pro를 확정하고, 부팅 준비와 UI 직전 재검증을 모두 통과해야 `xcodebuild`를 실행한다. |
| `parentodo-ios/fastlane/Fastfile` lane `:test` | UI 대상이 아니다. `Parentodo.xctestplan`은 `ParentodoTests`만 포함하므로 수정하지 않았다. |

### 2.3 공유 UI 실행 mutex (cross-entry)

UI를 실제로 실행하는 모든 경로가 같은 잠금을 잡는다. 잠금은 `scripts/build/lib/ui-test-lock.sh` 하나가 소유한다.

- 잠금 경로: `${TMPDIR:-/tmp}/parentodo-ui-test-<udid>`. 소유자는 호출 셸의 `pid`와 프로세스 시작 시각이다.
- `pid`나 `start`가 빠진 불완전한 기록은 **죽은 것으로 취급하지 않고 거부**한다.
- 외부 기록은 live, stale, incomplete 모두 거부한다. 자동 회수·rename·삭제·재시도는 없다. stale 기록은 "UI 실행이 남아 있지 않음을 사람이 확인한 뒤 수동으로 제거"할 때까지 fail closed다.
- `release`는 자기 기록일 때만 지운다. 다른 실행의 잠금은 남긴다.
- 진입점: `xcodebuild-test.sh`는 acquire 후 EXIT trap으로 release, `lib/test-passes.sh`의 UI pass는 prepare 전 acquire와 모든 반환 경로에서 release, `verify-onboarding.sh`는 acquire 후 기존 `cleanup_on_exit`과 정상 경로에서 release.

이전 구현은 `xcodebuild-test.sh`에만 비공유 `mkdir` 잠금이 있었다. `local-build` UI pass와 `verify-onboarding`은 `prepare`만 하고 잠금을 잡지 않아, 같은 Pro에서 직접 실행과 동시에 UI를 시작할 수 있었다.

## 3. 검증

### 3.1 스위트 (코드 head `f5f199d`)

```text
node --test scripts/build/ui-test-lock.test.js scripts/build/ui-test-simulator.test.js \
  scripts/build/sim-guard-prepare.test.js scripts/build/build-slot.test.js \
  scripts/build/local-build.test.js scripts/build/local-build-emulator.test.js \
  scripts/build/xcodebuild-test.test.js
tests 111, pass 111, fail 0
```

이 수치는 스크립트 테스트 수다. 앱 UI flow 실행 수가 아니다.

자동 회수가 없으므로 회수 경합도 없다. 두 호출자가 같은 stale 기록을 만나면 둘 다 exit 2로 거부하고 기록을 그대로 둔다(`ui-test-lock.test.js`의 "two callers facing a stale foreign record both refuse and leave it in place").

`bash -n` 통과: `sim-guard.sh`, `local-build.sh`, `xcodebuild-test.sh`, `build-slot.sh`,
`test-passes.sh`, `parentodo-ios/scripts/test.sh`, `verify-onboarding.sh`,
`open-simulator-gui.sh`. `git diff --check` exit 0. `check-modularity.js` exit 0.

### 3.2 가드 제거 red 증거

일회용 복사본에서 가드를 지우고 같은 스위트를 실행했다.

| 제거한 가드 | 실패한 테스트 |
|-------------|---------------|
| helper의 단일 Pro 판정 + viewer checker 호출 | 4 (missing, Duo, ambiguous, unattached viewer) |
| build-slot의 동일 UDID 거부 | 1 (duplicate pinned lease) |
| xcodebuild-test의 UI destination/준비 gate | 8 |
| local-build의 select/prepare/UI 재검증 | 1 |
| xcodebuild-test의 직접 UI 락 | 2 (교정 전 red 증거: live 보유자 거부, 데드 pid 회수/반납) |
| local-build UI entry의 공유 락 acquire/release 제거 | 1 (락 보유 중 UI pass 시작) |

후속 mutex 작업의 red 근거: 이전 head `8bd9654`의 `lib/test-passes.sh`에는 `ui_test_lock` 호출이 0개였고, 같은 경계에서 acquire/release를 제거한 사본은 "락 보유 중 UI pass 시작"으로 테스트가 실패했다.

2026-11-14 최종 교정: 이전 head의 자동 stale 회수를 제거했다. 이전 동작은 stale 기록을 회수해 acquire가 성공했고, 새 동작은 같은 기록에서 exit 2로 거부하며 pid/start를 그대로 남긴다.

### 3.3 실제 화면 gate (UDID `01B3A6E4-A435-420A-83AA-778590AE7254`, iOS 27.3)

- `node scripts/build/ui-test-simulator.js prepare 01B3A6E4-...` → exit 0.
- DeviceHub 창 캡처: `/tmp/ui-gate/devicehub-visible.png` (창 ID 57, 2,040,169 bytes).
  캡처에는 DeviceHub 창과 iPhone 18 Pro SpringBoard가 함께 보인다. framebuffer 캡처가 아니다.
- 최소화 negative: AX로 창을 최소화한 뒤 checker → exit 2
  (`Open the attached iPhone 18 Pro screen...`). 즉시 복원 후 checker → exit 0.
- 숨김 negative: `NSRunningApplication.hide()`가 실제로 적용되지 않아 checker가 계속 exit 0.
  이 조건은 **미검증**으로 남긴다. 최소화 negative가 화면 미노출 거부를 증명한다.

### 3.4 슬롯/장치 상태

- 실제 Pro UDID는 `xcrun simctl list devices available --json`에서 발견해 검증했다.
- 검증 시점에 부팅된 시뮬레이터는 iPhone 18 Pro 1대뿐이었다.
- 빌드 슬롯은 임대하지 않았고, 전체 UI flow는 반복 실행하지 않았다.

## 4. 남은 작업

- 2026-11-14 최종 교정(공유 UI mutex, 코드 head `f5f199d`): 자동 stale 회수를 제거하고 외부 기록을 모두 거부한다. 독립 재리뷰 APPROVE/CLEAR: `docs/plans/testing/2026-11-14-visible-ui-fail-closed-review.md`. 영수증은 최종 head에 기록한다.
- 독립 리뷰(이전 delta): `docs/plans/testing/2026-11-14-visible-ui-review.md` (head `3ed5f51`, APPROVE/CLEAR, MEDIUM 0).
- 전체 `local-build.sh` UI flow는 이번 레인에서 실행하지 않았다. 공유 슬롯/에뮬레이터
  자원과 다른 레인과의 충돌을 피하기 위한 범위 제한이며, 러너 경계 자체는 위 스위트와
  실제 gate로 검증했다.
- 숨김 앱 negative는 재현되지 않아 미검증으로 기록했다.

DONE-VERIFIED

Executed 111 tests

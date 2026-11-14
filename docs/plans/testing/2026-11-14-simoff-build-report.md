# simoff-build 레인 보고서

Playbook: Bug fix, step 5 (stage the failing repro before the fix in git history)
Principle: Prove It Works (fake-simctl 단위 테스트에서 멈추지 않고 실제 부팅된 풀 기기에서 lease 종료를 확인했다)

## 결과

DONE-VERIFIED

빌드 슬롯 lease가 끝나면 그 슬롯의 시뮬레이터를 `scripts/build/sim-guard.sh shutdown <udid>`로 내린다. 대상은 `build-slot.sh run`의 정상 종료, INT, TERM(기존 `run_release` trap)과 `build-slot.sh release`다. 살아 있는 xcodebuild나 다른 살아 있는 lease가 그 기기를 쓰면 내리지 않고 `kept <udid> booted: in use by <pid>`를 남긴다. 종료 실패는 로그만 남기고 감싼 명령의 종료 코드를 바꾸지 않는다.

## 범위

- branch: `simoff-build`
- base: `44e9dc34` (dev/build), merge-base: `44e9dc347604ac31e7029cfb4005f91ce0912c0e`
- code tip (reviewed): `fb03c796aea79647caf39c4adee2aac532ef0935`. 이 보고서를 담은 마지막 커밋은 코드를 바꾸지 않는다.
- commits:
  - `19d0ea03` refactor(build-slot): move simulator selection into sim-pool.sh
  - `31d89715` test(build-slot): lease end shuts the slot simulator down
  - `2dbeb0f1` fix(build-slot): shut down the slot simulator when the lease ends
  - `c7156007` docs(build-slot): record that a lease ends with its simulator shutdown
  - `fb03c796` test(build-slot): cover cross-lease keep and SIGTERM shutdown
  - 이 보고서와 리뷰 보고서를 담은 docs(testing) 커밋
- files:
  - `scripts/build/sim-pool.sh` (new, 63줄)
  - `scripts/build/build-slot.sh` (477/500줄, baseline 예외 없음)
  - `scripts/build/build-slot.test.js`
  - `scripts/AGENTS.md`
  - `docs/policies/operations/simulator-operating-rules.md`

## 원인

`build-slot.sh choose_simulator`는 `state == "Booted"`인 기기를 건너뛴다. 그런데 lease가 끝날 때 그 슬롯의 기기를 내리는 코드가 없었다. 완료된 실행이 기기를 Booted로 남기면 풀의 두 기기가 모두 Booted가 되고, 새 lease는 `no free iPhone simulator available`로 실패한다. 슬롯은 비어 있고 xcodebuild도 없는데 새 작업이 막히는 상태다.

## 변경

1. 500/500줄 예산을 먼저 지켰다. `valid_udid`와 `choose_simulator`를 `scripts/build/sim-pool.sh`로 옮겼다(동작 보존).
2. `sim-pool.sh`에 `release_simulator`를 추가했다. xcodebuild 명령줄에서 UDID를 찾고, 없으면 같은 UDID를 가진 다른 살아 있는 슬롯을 찾는다. 둘 다 없을 때만 `sim-guard.sh shutdown`을 호출한다.
3. `cmd_release`가 슬롯 기록을 지우기 전에 `release_simulator`를 호출한다. `run_release`가 `cmd_release`를 부르므로 정상 종료, INT, TERM이 같은 경로를 쓴다.
4. 종료 실패(exit 7 = 이미 내려감 제외)는 stderr에 남기고 `return 0`으로 끝낸다.
5. 옵트아웃 플래그는 추가하지 않았다. 실제로 필요한 호출자가 없었다.

## 검증

- split 전 baseline: `node --test scripts/build/build-slot.test.js` → tests 32, pass 32, fail 0.
- split 후: tests 32, pass 32, fail 0. `bash -n` 통과.
- 빨강 (수정 전 코드, 새 테스트 4개):

```text
✖ run shuts down the leased simulator when the lease ends
✖ release shuts down the leased simulator
✖ run keeps the simulator booted while a live xcodebuild uses it
✖ a failing shutdown keeps the wrapped command exit code
ℹ tests 4
ℹ pass 0
ℹ fail 4
```

두 실패는 shutdown 로그 파일이 없어서, 두 실패는 `kept ...` / `failed to shut down ...` stderr가 비어 있어서 났다.

- 초록: Executed 37 tests (`node --test scripts/build/build-slot.test.js`: tests 37, pass 37, fail 0, exit 0).
- `node scripts/verify/check-modularity.js` → `[modularity] every file is inside its domain budget`, exit 0.
- 실제 기기 증명. 사전 확인: 슬롯 2개 free, xcodebuild 없음, `01B3A6E4`는 lease 없이 Booted. 그 기기를 lease에 고정해 실행했다.

```text
$ PARENTODO_SIMULATOR_ID=01B3A6E4-A435-420A-83AA-778590AE7254 ./scripts/build/build-slot.sh run --keep-derived-data -- true
build-slot: shutdown 01B3A6E4-A435-420A-83AA-778590AE7254
RUN_RC=0
$ ./scripts/build/build-slot.sh status
slot 1  free  pid -  offset -  simulator -  derived_data -  age -
slot 2  free  pid -  offset -  simulator -  derived_data -  age -
$ xcrun simctl list devices | grep -E '01B3A6E4|2CE37C3E'
    iPhone 18 Pro (01B3A6E4-A435-420A-83AA-778590AE7254) (Shutdown)
    iPhone Duo (2CE37C3E-84A9-4D78-BDDD-1DB249192B50) (Shutdown)
```

## 진입점 점검

- `scripts/build/local-build.sh`: `BUILD_SLOT`이 없으면 `build-slot.sh run --keep-derived-data`로 재실행한다. 이번 변경을 그대로 물려받는다.
- `scripts/release/release-verify.sh`: `./scripts/local-build.sh` 게이트를 부른다. 같은 경로다.
- `scripts/build/xcodebuild-test.sh`: `sim-guard.sh prepare`를 부르지만 표준 흐름은 lease 안에서 실행된다. lease 밖에서 고정 UDID로 직접 돌리는 경우에는 그 기기의 소유자가 호출자이므로 여기서 내리지 않는다. 변경하지 않았다.
- `scripts/build/sim-guard.sh prepare`: 부팅 프리미티브다. lease 개념이 없으므로 변경하지 않았다.
- `scripts/build/ui-test-simulator.js prepare`: `xcodebuild-test.sh`의 UI 경로 안에서 `sim-guard.sh prepare`를 부른다. 같은 lease 경로다.
- `.agents/skills/verify-onboarding/scripts/verify-onboarding.sh`: `sim-guard.sh prepare`를 직접 부르고 자신의 기기를 내리지 않는다. `build-slot`을 우회한다. 이 레인의 허용 파일 밖이라 고치지 않았다. 후속 작업이다.

## 리뷰

- 전체 범위 `44e9dc34..c7156007`: APPROVE, blocking 0. should-fix 1(다른 lease 유지 분기 미테스트)과 nit 1(INT/TERM 미테스트)을 받아 `fb03c796`에서 테스트를 추가했다.
- 델타 `c7156007..fb03c796`: APPROVE, blocking 0. 코드 변경 없음.
- 남은 nit: `build-slot.test.js`의 한 실패 메시지가 반전되어 있다(`the other lease record was removed`인데 단언은 유지 확인). 리뷰어가 non-blocking으로 분류했다. 동작과 단언은 맞고 실패 시 문구만 틀리다.
- 리뷰 보고서: `docs/plans/testing/2026-11-14-simoff-build-review.md`

## 미검증 / 남은 일

- INT(`exit 130`) 경로는 TERM과 같은 `run_release`를 쓰지만 별도 신호 테스트는 없다.
- 실제 기기 증명은 1회다. 동시 다중 슬롯 경합은 단위 테스트 범위 밖이다.
- `verify-onboarding` 우회는 이 레인에서 고칠 수 없다(허용 파일 밖).
- 이 레인에서 남은 작업은 없다.

## 영수증

- 최종 head에 `review-receipt.sh record --verdict APPROVE` 영수증을 기록했다. 경로는 `<git-common-dir>/parentodo-review-receipts/<final-head-sha>.json`이고 `verify HEAD`, `verify-report HEAD`가 통과한다.

# 시뮬레이터 운영 규칙

시뮬레이터 부팅은 싸 보이지만 실제 비용은 크다. 2026-11-13 실측:

| 상태 | CPU |
|------|-----|
| 앱 없는 idle 부팅 시뮬레이터 1대 | 219% |
| 부팅 직후 90초 icon-cache storm 1대 | 531% |
| 레인 3개가 각각 1대씩 부팅 | 머신 포화 |

화면 캡처와 녹화 비용은 이에 비해 작다. 그래서 규칙은 권고가 아니라 거절로 강제한다. 가드는 `scripts/build/sim-guard.sh` 하나이고, preflight도 같은 스크립트를 호출한다.

## 규칙

1. 동시에 부팅된 시뮬레이터는 최대 2대. 이미 2대가 부팅돼 있으면 세 번째 `boot`는 거절한다.
2. 부팅 후 90초 안에는 캡처/녹화하지 않는다. icon-cache storm 구간이다.
3. `xcodebuild` 또는 `xcodebuild-test.sh`가 살아 있는 동안 캡처/녹화하지 않는다.
4. 녹화는 `--fps` 15 이하, `--scale` 0.5 이하만 허용한다.
5. 부팅은 `sim-guard.sh boot`로만 한다. 부팅 시각과 소유자(PPID)를 `boots/<udid>.stamp`에 남긴다.
6. 소유자가 없는 부팅 기기는 `shutdown --stale`로 정리한다.

## 명령

```text
scripts/build/sim-guard.sh boot <name|udid>
scripts/build/sim-guard.sh capture <udid> <out.png>
scripts/build/sim-guard.sh record <udid> <out.mp4> [--fps N] [--scale S]
scripts/build/sim-guard.sh shutdown <udid|--stale>
scripts/build/sim-guard.sh status
```

`SIMCTL_BIN`으로 simctl 명령을 바꿀 수 있다(기본값 `xcrun simctl`). 테스트는 이 값을 PATH shim으로 바꾼다. 상태는 `${TMPDIR:-/tmp}/parentodo-sim-guard/` 아래에만 쓴다.

## 종료 코드

| 코드 | 의미 |
|------|------|
| 0 | 성공 |
| 2 | 사용법 오류 |
| 4 | 부팅 거절: 이미 2대 부팅됨 |
| 5 | 캡처/녹화 거절: 부팅 후 90초 미만 |
| 6 | 캡처/녹화 거절: 빌드 프로세스가 살아 있음 |
| 7 | 기기가 부팅 상태가 아님 |
| 8 | 녹화 거절: fps > 15 또는 scale > 0.5 |
| 1 | simctl 실패 |

## preflight

`check_simulator_guard`가 부팅 3대 이상, 또는 10분 넘게 부팅됐는데 stamp가 없는 기기를 REFUSE로 실패시킨다. 해결 명령은 `scripts/build/sim-guard.sh shutdown --stale`이다. `xcrun`이 없는 환경에서는 검사를 건너뛴다.

## UI 세션에 전달할 한 줄

Read docs/policies/operations/simulator-operating-rules.md before booting a simulator, capturing a screen or recording one.

# 화면 증거 수집 규칙

화면 동작을 영상으로 남기는 검증은 `scripts/dev/record-proof.sh`만 쓴다. `simctl io ... recordVideo`를 직접 부르지 않는다.

```text
scripts/dev/record-proof.sh start --slot <name> --label "<what>" [--seconds N]
scripts/dev/record-proof.sh stop  --slot <name>
scripts/dev/record-proof.sh frames --slot <name> --at 1,2,3
scripts/dev/record-proof.sh burst --slot <name> --count 20
scripts/dev/record-proof.sh status | reap
```

- 슬롯 하나 = 시뮬레이터 하나 = recorder 하나. 같은 슬롯을 두 번 잡으면 보유자 PID를 알려주고 거절한다.
- `stop`은 SIGINT 후 **duration을 검사**해서 실제로 확정된 영상만 통과시키고 `manifest.txt`(sha256, duration, fps, bytes)를 남긴다. 매니페스트가 없는 영상은 증거로 인정하지 않는다.
- `local-build.sh`의 preflight가 recorder 위생을 검사한다. 락 없이 돌아가는 recorder가 있으면 경고가 기록되고, 두 개 이상이면 실패한다.
- `Resource busy`는 "오래된 상태"가 아니라 **살아 있는 recorder의 증거**다. `status`로 PID를 찾아 `stop`하라.

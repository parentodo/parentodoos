# Triage Labels

엔지니어링 스킬은 다섯 가지 표준 triage 역할로 말한다. 이 파일은 각 역할을 이 레포 이슈 트래커의 실제 라벨 문자열에 대응시킨다.

| Label in mattpocock/skills | Label in our tracker | 의미                                     |
| -------------------------- | -------------------- | ---------------------------------------- |
| `needs-triage`             | `needs-triage`       | 메인테이너가 이슈를 평가해야 함          |
| `needs-info`               | `needs-info`         | 보고자의 추가 정보를 기다리는 중         |
| `ready-for-agent`          | `ready-for-agent`    | 명세가 끝나 AFK 에이전트가 바로 작업 가능 |
| `ready-for-human`          | `ready-for-human`    | 사람이 구현해야 함                       |
| `wontfix`                  | `wontfix`            | 처리하지 않음                            |

스킬이 역할을 언급하면(예: "apply the AFK-ready triage label") 위 표의 해당 라벨 문자열을 쓴다.

실제로 쓰는 어휘가 바뀌면 "Label in our tracker" 열을 고친다.

## Autopilot labels

오토파일럿은 triage 라벨과 별도로 다섯 라벨을 쓴다. 정의는 [[policies/operations/autopilot-train]]이다.

| Label | 의미 |
| --- | --- |
| `agent:running` | 리드가 이슈나 PR을 클레임했고 작업 중 |
| `agent:blocked` | 검증이나 수용 기준에서 막힘. 오너나 작성자의 입력이 필요 |
| `owner-gate` | 오너 결정이나 신뢰 경로 작업이 필요. 머지하지 않는다 |
| `merge-ready` | 판정 카드가 MERGE-READY이고 신선함 |
| `HOLD` | 오너 정지. 새 클레임과 머지를 멈춘다 |

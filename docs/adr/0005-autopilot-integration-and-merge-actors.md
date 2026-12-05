# 0005. 오토파일럿 통합 줄과 두 머지 실행자

- 상태: 채택 (2026-12-04)
- 날짜: 2026-12-04
- 관련: [[adr/0004-branching-release]], 이슈 #146, [[policies/operations/autopilot-train]], `.agents/playbooks/parentodo-autopilot.md`

## 맥락

저장소는 로컬 게이트와 리뷰 영수증으로 변경을 증명한다. 원격 `dev/build`는 아직 팀원 PR의 통합 줄이 아니다. 오너는 팀원 PR을 원격에서 검증하고, 디자이너가 자기 Swift PR을 머지하기를 원한다. 클라우드 CI와 GitHub Actions는 쓰지 않는다. 이 private 저장소는 무료 플랜이라 branch protection과 rulesets가 없다.

## 선택지

1. 로컬 착지만 유지한다. 디자이너가 원격에서 머지할 수 없다.
2. 원격 `dev/build`를 통합 줄로 두고, 오너가 모든 PR을 머지한다. 디자이너 병목이 남는다.
3. 원격 `dev/build`를 통합 줄로 두고, 오너와 디자이너가 같은 판정 카드로 머지한다(채택).

## 결정

- `origin/dev/build`가 유일한 통합 줄이다. 로컬 `dev/build`는 fetch로만 움직이는 미러다.
- 머지는 오너 또는 그 PR을 쓴 디자이너가 GitHub에서 한다. 자동 머지 호출은 없다.
- 디자이너는 자기 제품·UI PR만 머지한다. 신뢰 경로, 트레인, `owner-gate`는 오너가 머지한다.
- 폴러는 imac의 프로세스 하나다. M4는 게이트 호스트다.
- 판정 기준 1부터 14는 이슈 #146이 정본이다. 카드와 `preflight.sh`가 그 기준을 검사한다.
- 무료 플랜의 강제력은 가드, 사후 감사, `HOLD`다. 유료 Team은 `autopilot/verdict`를 required check로 걸어 예방한다.
- `main`은 릴리즈 포인터다. ADR 0004의 릴리즈·태그 모델은 그대로다. 통합 줄의 머지 실행자와 착지 방식은 이 ADR이 ADR 0004를 개정한다.
- 직접 push는 릴리즈 때만, 오너 지시로 한다.

## 결과

- 팀원 PR과 내부 레인이 같은 판정을 받는다.
- 디자이너는 오너를 기다리지 않고 자기 PR을 머지할 수 있다.
- 무료 플랜에서는 GitHub가 머지를 막지 못한다. 가드와 감사가 탐지하고, `HOLD`가 새 카드를 멈춘다.
- 머지 영수증은 독립 세션이 기록한다. 봇은 승인하지 않는다.
- 비용은 판정 카드, 사전 점검, 사후 감사, 야간 리드다.

## 후속

- `scripts/verify/train.sh`, `scripts/autopilot/pr-verdict.js`, `preflight.sh`, `merge-guard.js`를 구현한다.
- 라벨 `agent:running`, `agent:blocked`, `owner-gate`, `merge-ready`, `HOLD`가 있는지 확인한다.
- `CLAUDE.md`의 릴리즈 예외와 이 정책을 같은 레인에서 맞춘다.
- `docs/plans/process/2026-12-03-autopilot-and-merge-train.md`는 폐기 표시하고 이 정책을 가리킨다.
- `formal-autopilot` 모델과 `docs/plans/process/autopilot-merge-train-2026-12-03.md`는 로컬 착지 모델을 검증한다. 새 정책에 맞춰 재실행·갱신하는 것은 후속이다.
- `scripts/AGENTS.md`와 `docs/policies/operations/local-build-deploy.md`의 로컬 착지 설명을 릴리즈 전용으로 고치는 것은 후속이다.
- `risk-tier.js`의 `docs/policies`·`docs/adr` 하한과 죽은 `^\.githooks/` 대안을 정리하는 것은 후속이다.

# 빌드·검증 2트랙 설계 (제안)

상태: 제안 · 2026-12-02 · 기준 m4/dev/build 7ed80ff89 · 코드 변경 없음

## 원칙

앱·서버 변경(A)과 하네스 변경(B)은 검증을 바꿀 수 있는 능력이 다르다. 트랙은 변경 경로를 기반 커밋의 분류기(scripts/verify/risk-tier.js)로 정한다. A는 parentodo-ios 앱 소스·테스트·ArchitectureRules, functions, firebase 설정, parentodo-web, 토큰·문자열·에셋, project.yml, 제품 docs다. B는 scripts, functions/tools, parentodo-ios/scripts, 훅, 게이트 도구, docs/policies, 에이전트 설정, 루트 AGENTS·CLAUDE·README·GLOSSARY·Makefile·package, .github다. 검사 트랙은 그 검사를 실행하는 게이트의 트랙이고, 검사 코드를 바꾸는 변경은 B다. A는 제품 게이트, B는 하네스 게이트를 지난다. 잠금·훅 진입점·영수증 저장소는 공유하고 검사 묶음·증거·스탬프 종류는 공유하지 않는다. 모르는 경로, gitlink, 대소문자 충돌, 혼합 범위는 MIXED다. MIXED는 기본으로 두 랜딩으로 나누고, integ/ 트레인에서는 B→A 두 랜딩으로 두 스탬프를 받는다.

## 2트랙 표

| 현재 단계 | A 제품 | B 하네스 |
|---|---|---|
| 커밋 (branch-policy, pre-commit, commit-msg) | docs·테스트 허용 목록만 직접 커밋. A 검사 묶음, 11·32·43·50은 push 유예 | 정책·하네스 코드는 직접 커밋 불가, 테스트는 허용 목록. B 검사 묶음과 빠른 핀 |
| pre-merge-commit (MERGE-GATE, 영수증) | 제품 스탬프. 기반 plan이 kind 결정 | harness 스탬프. merge-gate가 기반 plan으로 판정 |
| pre-push·post-merge (push-std lock·lead·release, run-checks, receipts, checked-trees) | 범위 A 검사, 독립/self. A 트리 기록 | 범위 B 검사(전체 트리), 항상 독립. 트리 기록 |
| preflight (preflight-doctor, checks-scripts) | A preflight. script suite는 closure만 | B preflight(공통 repo·worktree·branch·lock·uncommitted, 빠른 핀, review gate, merge receipts, script references) |
| script tests·digest·closure (227 files) | closure 스탬프. 기반 전체 suite 통과와 함께일 때만 skip | 전체 실행과 전체 digest 발급 |
| 게이트 plan·행 (risk-tier --plan, merge-gate, GATES, AFTER, t0/t1/t2) | 기반 판독, design·full·calendar 제품 행 | 기반 판독, harness kind(빠른 핀·기반 차분·run-checks --all·전체 suite·경로 닿는 제품 행). TRACK-SELF는 게이트가 거부 |
| 스탬프 4종 (게이트 태그, pass store, 전체 digest, checked-trees) | 자기 트랙만 읽고 쓴다 | 소유. 교차 사용 없음 |
| 영수증 (독립·self·chain·merge-only·사본) | self는 제품 docs·테스트만 | 항상 독립, self 금지, track 필드 |
| land-ff·checkPush·gate session·GATE-HOLD·gate-running | A 스탬프, 공유 세션 | harness 스탬프, 공유 세션 |
| 알 수 없는 경로·혼합 | MIXED. 분리 또는 integ/ B→A | 같음 |

검사 배분(38). A 10·11·12·15·31·32·40·41·43·45·46·50·51. B 20·23·30·65-lock·70·71·72·73·74·75·76. 공유 13·14(2)·21·42·52·55·60·61·62·63·64·65-red·80. `# run-checks: track`과 track-split 테스트로 핀한다.

스탬프 4종. 게이트 태그는 refs/gates/<kind>/<tree>[/base] 또는 harness/<tree>/<base>이고 게이트가 쓰고 훅·land-ff·fetch-gate-stamps가 읽는다. pass store는 refs/parentodo-checks/<all|staged>/<tree>이고 훅·게이트가 쓰고 훅이 읽는다. 전체 digest는 parentodo-script-tests.stamp이고 전체 suite만 쓴다. checked-trees는 <common-dir>/parentodo-checked-trees이고 훅·post-merge가 쓰고 훅이 읽는다.

자기 약화 방지. 기반 차분은 기반 커밋의 핀 테스트와 그 검사기를 head worktree에서 실행하는 것이다. 동결 runner는 risk-tier, merge-gate, diff-risk, gate-runner, run-merge-gate, land-ff, changed-paths, gate-stamp, check-stamps, 훅, push-std다. TRACK-SELF는 head plan이 기반 plan보다 싼 트랙을 내면 거부한다. 기반 plan이나 scripts/ 복사본이 없으면 MIXED로 거부한다.

닫힌 실패. 기반 도구·node·TLC가 없음, 기반 plan이나 복사본이 없음, 분류기 오류, 잘못된 kind/track, 위조 스탬프, 영수증 트랙 불일치, 낡은 영수증 도구, shallow·grafts, 더러운 트리, 비후손, symlink는 거부한다.

생략과 남는 보호. A 게이트는 verify-arch, A run-checks 행, design이면 local-build --phase unit, full·calendar면 local-build 전체와 경로 닿는 formal·emulator, calendar면 tier B를 그대로 실행한다. A가 생략하는 B 검사와 script suite의 보호는 B 게이트의 전체 suite·기반 차분·closure다. B는 앱 빌드·에뮬레이터·TLC를 생략한다. 보호는 기반 차분·동결 runner·경로 닿는 제품 행·다음 A 랜딩의 app phase다. scripts/build 변경은 B 게이트가 local-build --phase unit을 실행한다.

## 아레나

후보 2개를 opus와 haiku가 채점했다(fable 좌석은 모델 미제공). opus 27/24, haiku 27/22, 둘 다 후보 1. 후보 1은 기반 감독자 재실행과 기반 차분으로 자기 심사를 닫았고, 후보 3은 분류기·preflight 분리를 잘했지만 B 게이트가 head 테스트를 실행해 구멍이 남았다. 후보 1의 digest 축소는 폐기하고, 후보 3에서 closure·검사별 트랙·preflight 표·docs/policies 경계·top-level 열거·track= 증거를 옮겼다.

## 변경 파일

risk-tier.js(track, --plan TRACK=, parentodo-web·ArchitectureRules 행, harness kind), merge-gate.js·diff-risk.js·gate-stamp.js(harness kind, GATES.harness, NEEDS, TRACK-SELF, tag track=), 새 two-track-gate.js(기반 scripts/ 재실행·차분·스탬프), 새 lib/harness-suite.sh(suite·digest·closure), run-checks.sh·checks.d/*(`# run-checks: track`, --track), preflight-doctor(--track), 훅(트랙 판정·MIXED 거부), self-eligible.sh(B self·direct-exempt 금지), review-receipt.sh·check-review-receipts.sh(track), land-ff.sh(harness 스탬프), changed-paths.js(HARNESS에 게이트 스크립트·checks.d), 새 lib/impact-manifest.js(영향 타깃 목록: 행·검사 id·선택된 functions 테스트·핀·격리 항목(id·소유자·만료일)의 정규 JSON, 같은 base·head는 같은 바이트와 sha256, merge-gate --plan의 IMPACT=, gate-runner의 manifest 파일과 태그 impact=), 새 lib/flaky-quarantine.js·flaky-quarantine.txt(플레이크 격리: 테스트 경로·오너·만료일·이유, 만료 전 건너뜀과 skip 기록, 만료 시 정상 실행, 잘못된 줄은 거부, 자동 재시도 없음, digest 키에 활성 집합 포함), track-split.test.js(top-level)·track.test.js, 문서 scripts/AGENTS.md·review-receipts.md·local-build-deploy.md·루트 AGENTS·CLAUDE·README·GLOSSARY.

## 이관 순서

1) 분류기만 넣고 아무도 읽지 않는다(track, --plan TRACK=, track·corpus). 2) closure 스탬프와 preflight 분리(harness-suite.sh, --track, deps closure). 3) harness kind와 tag track=를 미사용 상태로 넣는다. 4) 기반 감독자를 shadow로 넣고 B는 옛 게이트와 둘 다 통과한다. 5) B를 opt-in해 실제 B 레인 하나를 양쪽 보고서로 비교한다. 6) B를 flip해 harness kind를 유일한 B 게이트로 만든다. 7) A를 flip해 A preflight·게이트에서 전체 suite 행을 지운다. 8) 혼합·문서를 정리하고 legacy track=both를 없앤다. 각 단계 롤백은 그 B 랜딩 하나를 revert한다. 6단계 전에는 옛 게이트가 A의 신뢰를 바꾸지 않는다.

## 위험

- 분류기 누락. unknown=MIXED, top-level 열거·corpus 핀으로 막는다. 경로 추가가 랜딩을 막는 것은 의도다.
- 하네스 자기 약화. 기반 차분·동결 runner·독립 영수증·TRACK-SELF로 막는다.
- A가 script test가 읽는 앱 입력을 바꿈. closure 스탬프는 기반 전체 suite 통과 트리, head 트리, 실행한 테스트, 그 입력 digest를 적는다. 둘 중 하나가 없거나 deps 목록이 낡으면 전체 suite를 실행한다. 후보 1 원안의 축소 digest는 폐기했다.
- B 비용과 병목. B 행을 경로로 게이트하고 변경을 배치한다. 6단계에서 실측해 조정한다. B가 A보다 비쌀 수 있다.

## 남는 제품 결정

혼합은 기본 분리(랜딩 2회), 옵션 integ 트레인(B→A 두 랜딩)과 리드 waive(구멍 기록). B 리뷰는 독립 세션 중 누가(현행/리드/오너). B 긴급 waive는 금지/게이트+24시간 내 독립(짧은 구멍). app test는 A(제품 게이트)/B(하네스 게이트). docs/policies는 B 기본(정책 리뷰)/세부 A(제품 리뷰). digest의 클론 간 신뢰는 이 클론(재실행)/가져오기(위조 면).

# 병렬 에이전트 시대의 병합 시점 검증

> **한 줄 결론:** 병합 게이트는 코드를 다시 읽는 곳이 아니라, **"지금 합쳐질 바로 그 조합"이 green임을 가장 싸게 증명하는 곳**이다. 앞 단계의 결과는 입력 해시·로그·서명으로 식별될 때만 신뢰한다.

## 1. 시스템별로 무엇이 도는가

### 대규모 사내 시스템

**Google TAP 프리서브밋** [1][2]
- **병합:** 변경이 영향을 주는 프로젝트의 빠른 테스트 부분집합. TAP는 의존성 그래프로 "안전을 보장하는 최소 집합"을 고른다.
- **신뢰:** CitC 워크스페이스에서의 빌드·테스트 결과. "프리서브밋 통과 → 나머지 테스트도 95%+ 통과"를 전제로 낙관적으로 통합한다.
- **플레이크:** 불안정한 테스트는 프리서브밋에서 일시 제거하고, flaky 태그가 붙은 테스트만 재실행한다. 가능한 한 hermetic 테스트를 쓴다.
- **증거:** 프리서브밋 통과. 제출 후 TAP가 영향받는 모든 테스트를 비동기 실행하고, 릴리스는 true head가 아니라 green head에서 컷한다.

**Google 병합(서브밋) 경로** [1]
- **병합:** 합쳐진 커밋을 다시 빌드하는 GitHub식 큐가 아니라 **낙관적 통합**이다. 프리서브밋이 도는 동안 트렁크가 바뀌어도 제출을 허용한다.
- **신뢰:** 프리서브밋 시점 스냅샷의 결과. 그 사이의 불일치는 포스트서브밋이 회수한다는 전제.
- **플레이크:** 포스트서브밋 실패는 빌드 캅과 자동 롤백으로 처리하고, 원인은 배치 분할·격리 재실행·바이섹션으로 찾는다.
- **증거:** 프리서브밋 통과 + 포스트서브밋 green head.

**Meta 착지 검증 + Sapienz 계열** [3][4][5]
- **병합:** 변경별 CI 신호와 리뷰. ML 테스트 선택이 변경마다 돌릴 테스트 부분집합을 정하고, Diff Risk Score(DRS)가 위험 점수와 리뷰어를 추천한다.
- **신뢰:** 과거 결과로 학습한 선택 모델(인프라 비용 절반, 실패 95%·결함 변경 99.9% 보고)과 위험 모델. 둘 다 이력이 있어야 성립한다.
- **플레이크:** 선택 모델이 테스트 결과의 비결정성을 반영한다. SapFix 패치는 컴파일 여부·크래시 지속·새 크래시 유무와 개발자/Sapienz 테스트로 검증한다.
- **증거:** 선택된 테스트 결과 + 위험 점수 + 사람 승인. SapFix는 승인 후 자동 착지하고 나머지 후보 패치는 정리한다.

**Uber SubmitQueue** [6]
- **병합:** 미래 HEAD 상태들을 예측한 추측 트리에서 여러 변경을 병렬 리베이스·검증하고, 배치로 착지한다. VCS·충돌·병합은 Runway에 위임한다.
- **신뢰:** 추측 경로에서 이미 통과한 검증 결과. 검증이 통과하면 자동 착지한다.
- **플레이크:** 공개된 flaky 정책은 없다. 대신 실패한 변경만 격리·거부하고 같은 배치의 나머지는 계속 착지시킨다.
- **증거:** 검증 성공 + accepted→landed 전 구간을 남기는 요청 로그.

**Bazel 원격 캐시 + 타깃 선택** [9][10][11]
- **병합:** 변경 영향 타깃만 계산해 테스트한다(bazel-diff: 두 리비전의 canonical SHA256 해시 비교). 원격 캐시 히트는 재사용한다.
- **신뢰:** 룰 속성과 입력을 재귀적으로 해싱한 액션/타깃 해시. "빌드가 재현 가능하면" 다른 머신의 출력도 안전하다는 조건부 신뢰다.
- **플레이크:** 테스트 러너 밖의 문제다. 태그·샤딩·재시도는 CI 정책 몫.
- **증거:** 영향 타깃 목록 + 캐시 히트/미스 + 테스트 결과. CI 캐시는 read-only로 두고 쓰기는 CI에만 허용한다.

### 제품과 에이전트

**GitHub merge queue** [7]
- **병합:** base+PR+앞선 PR을 합친 `gh-readonly-queue/{base}` 브랜치에서 required checks를 다시 돌린다(`merge_group` 이벤트). FIFO, 그룹·동시 빌드 상한 있음.
- **신뢰:** 큐 입장 전 PR 체크 통과. 입장 후에는 **합쳐진 상태로 다시** 검증한다.
- **플레이크:** 내장 격리 없음. 실패·충돌·타임아웃이면 PR을 큐에서 빼고 나머지 그룹을 재구성한다.
- **증거:** merge group SHA에 붙은 required status checks.

**Graphite stacked PR** [8]
- **병합:** 스택 인지 큐. 스택 전체/PR별 CI를 병렬로 돌리고, 추측 실행과 배칭을 쓴다.
- **신뢰:** "그 정확한 변경"에 이미 CI를 돌렸으면 재실행을 생략한다. 단 skip API는 fail-open이라 오류 시 CI를 건너뛰지 않는다.
- **플레이크:** 실패한 스택은 축출하고, 배치에서는 이분/병렬로 범인을 격리한 뒤 통과 스택을 재입장시킨다.
- **증거:** 스택 tip의 CI 결과 + 큐 코멘트.

**Anthropic Claude Code** [12][13]
- **병합:** 자체 병합은 없다. GitHub Action이 CI 안에서 `@claude` 멘션/자동화 프롬프트로 실행되고, 병합은 기존 required checks와 브랜치 보호가 맡는다.
- **신뢰:** `actions: read`로 CI 결과를 읽는다. CLAUDE.md·스킬은 확률적 지시, 훅·거부 규칙은 결정적 강제다.
- **플레이크:** 내장 없음. 호스트 CI 정책을 따른다.
- **증거:** PR·리뷰 코멘트·CI 로그. 문서가 말하는 마지막 말은 "브랜치 보호와 병합을 승인하는 사람"이다.

**OpenAI Codex** [14][15]
- **병합:** 격리 환경에서 작업·테스트하고 터미널 로그와 테스트 출력을 인용해 PR을 만든다. Code Review는 findings만 게시하며 승인·병합은 하지 않는다.
- **신뢰:** 에이전트가 실행한 테스트와 로그(인터넷 기본 차단). 사람의 검토가 필수다.
- **플레이크:** 명시 없음. "통과할 때까지 테스트 반복"은 실제 버그를 은폐할 수 있다.
- **증거:** diff + 인용된 로그. 병합 전 "최신 리비전·체크·미해결 피드백"을 확인하라고 안내한다.

**Devin / Cognition** [16]
- **병합:** 클라우드 IDE/VM에서 실행·테스트하고 draft PR로 인계한다. 자체 병합 게이트는 문서화되어 있지 않다.
- **신뢰:** 세션 산출물(IDE 안의 테스트 실행). 사람 리뷰.
- **플레이크:** 명시 없음.
- **증거:** PR + 테스트 실행.

**Cursor cloud agents** [17]
- **병합:** 격리 VM에서 브랜치를 push하고 PR을 연다. 스크린샷·비디오·로그를 검증 산출물로 만든다.
- **신뢰:** 에이전트 측 검증 아티팩트. 필수 CI·승인 게이트는 문서화되어 있지 않다.
- **플레이크:** 명시 없음.
- **증거:** PR + 아티팩트. 이는 데모이지 병합 게이트가 아니다.

**aider** [18]
- **병합:** 없음. 편집 후 자동 lint/test를 돌리고 편집마다 자동 커밋한다.
- **신뢰:** 로컬 lint/test 출력. pre-commit 훅은 기본적으로 건너뛴다(`--git-commit-verify`로 실행).
- **플레이크:** 해당 없음.
- **증거:** git 커밋 + 로컬 테스트 출력.

## 2. 2인 팀 + 여러 에이전트 레인이 베낄 것

1. **병합 게이트는 "합쳐진 상태"에서 단 한 번.** `merge_group`(또는 동등한 merge train)에서 required check를 돌리고, 에이전트 브랜치의 green을 병합 근거로 쓰지 않는다.
2. **프리서브밋은 빠르고 결정적으로.** lint·typecheck·단위 테스트 + 영향 타깃만. 느린 E2E는 포스트머지나 야간으로 보낸다.
3. **영향 타깃은 그래프로 계산하고 목록을 남긴다.** bazel-diff/`rdeps`로 산출한 target manifest를 PR 체크에 첨부해 "왜 이 테스트만 돌았는지"가 감사 가능해야 한다.
4. **캐시는 입력 해시로만 신뢰하고 쓰기 권한을 분리한다.** CI 캐시는 read-only, 에이전트 레인은 쓰기 금지. 캐시 키가 hermetic 입력 전체를 덮는지 확인한다.
5. **트렁크는 단일 큐로 직렬화하되 추측 실행한다.** 실패한 PR만 축출하고 나머지는 재검증한다(Uber/Graphite 방식). 2인 팀은 GitHub merge queue로 충분하다.
6. **플레이크는 태그→프리서브밋 제외→오너·기한.** 재시도는 태그된 테스트만. 격리 목록은 주 1회 비운다.
7. **착지 증거는 기계가 읽는 형태로 붙인다.** merge-group SHA, CI run URL, target manifest, 캐시 digest, 에이전트 트랜스크립트 경로. 사람은 마지막 버튼만 누른다.
8. **레인마다 브랜치/스택 하나, 트렁크 쓰기 금지, 동시 실행 상한.** 에이전트는 브랜치에만 쓰고 병합 권한은 사람에게 둔다.

## 3. 베끼지 말 것

- **자체 merge queue·ML 테스트 선택·위험 점수 모델을 만들지 말 것.** 2인 팀에는 학습할 이력이 없고 유지비만 든다.
- **모든 에이전트 커밋마다 전체 스위트를 돌리지 말 것.** 비용과 플레이크를 함께 증폭시킨다.
- **에이전트의 "테스트 통과" 자기보고나 스크린샷을 병합 증거로 인정하지 말 것.** Codex/Cursor의 아티팩트는 데모용이다.
- **실패를 일괄 자동 재시도하지 말 것.** 실제 버그를 flaky로 오분류한다.
- **공유 캐시에 에이전트 쓰기를 허용하지 말 것.** Bazel 문서가 경고하는 cache poisoning 경로다.

## 출처

1. Software Engineering at Google, ch.23 — https://abseil.io/resources/swe-book/html/ch23.html
2. Google Testing Blog, flaky tests — https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html
3. Machalica et al., Predictive Test Selection — https://arxiv.org/abs/1810.05286
4. Meta, SapFix/Sapienz — https://engineering.fb.com/2018/09/13/developer-tools/finding-and-fixing-software-bugs-automatically-with-sapfix-and-sapienz/
5. Meta, Diff Risk Score — https://engineering.fb.com/2025/08/06/developer-tools/diff-risk-score-drs-ai-risk-aware-software-development-meta/
6. Uber SubmitQueue — https://github.com/uber/submitqueue · https://github.com/uber/submitqueue/blob/main/doc/index.md
7. GitHub, managing a merge queue — https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue
8. Graphite merge queue — https://graphite.com/docs/graphite-merge-queue · https://graphite.com/docs/merge-queue-optimizations · https://graphite.com/docs/stacking-and-ci
9. Bazel remote caching — https://bazel.build/remote/caching
10. bazel-diff — https://github.com/Tinder/bazel-diff
11. Bazel query guide (`rdeps`) — https://bazel.build/query/guide
12. Claude Code best practices — https://code.claude.com/docs/en/best-practices
13. Claude Code GitHub Actions — https://code.claude.com/docs/en/github-actions
14. OpenAI, introducing Codex — https://openai.com/index/introducing-codex/
15. OpenAI Codex code review — https://learn.chatgpt.com/docs/code-review
16. Devin docs — https://docs.devin.ai/
17. Cursor cloud agents — https://docs.grok.com/build/agents-window/cloud-agent
18. aider lint/test — https://aider.chat/docs/usage/lint-test.html · https://aider.chat/docs/git.html

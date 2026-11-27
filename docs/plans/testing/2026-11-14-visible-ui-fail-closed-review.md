# visible-ui fail-closed 교정 독립 코드 리뷰

- 리뷰 대상: `/Volumes/Build/Worktrees/visible-ui-tests`, 브랜치 `fix/visible-ui-tests`
- delta: `9d269c0..d1c85bd` (f5f199d fail-closed lock + tests, d1c85bd lane report)
- 통합 범위: `dev/build (6d28463)..HEAD` — `dev/build`는 HEAD의 조상임을 확인 (`git merge-base --is-ancestor` 통과)
- 리뷰어: 에이전트 `omo-native-code-reviewer` (senpi-task child `st_01a1d880`), 모델 계열 `z-ai/glm-5.3-flash-ultrafast` (PI_MODEL)
- 작성일: 2026-11-14

## 스킬 관점 확인 (skill-perspective check)

- 로드 실행: **예**. `docs/policies/operations/skill-routing.md`의 코드 리뷰 규칙에 따라 변경 성격(빌드·툴링 셸 스크립트 + 테스트)을 판정하고, 지정된 `.agents/skills/axiom-testing/skills/testing-auditor.md`를 전문 로드해 테스트 관점(플레이 패턴, 단언 부재, 구현 미러링, 커버리지 형태)을 적용했다. 변경이 셸/JS 스크립트이므로 testing-auditor의 Swift 관련 카테고리(Swift 6, XCTest 마이그레이션)는 적용 대상이 없어 생략했다. `axiom-build`에는 auditor 파일이 없어(`ls .agents/skills/axiom-build/skills/` — build-debugging/lldb 등 참조 문서만 존재) 추가 로드 대상이 없었다.
- `remove-ai-slops`, `programming` 스킬: **저장소에 존재하지 않음** (`.agents/skills/` 목록 확인). 프롬프트에 명시된 기준을 대체 적용해 과적합/slop 패스를 수행했다. 결과: 삭제-only 테스트 없음, "요청된 제거만 검증하는" 테스트 없음(새 테스트는 전부 거부 동작 + 기록 보존 + 소유자 반납이라는 실제 행동을 단언), 동어반복 테스트 없음, 구현 상수를 미러링하는 테스트 없음, 목적에 불필요한 생산 코드 파싱/정규화/추출 없음(회수 로직이 오히려 **삭제**되어 코드가 단순해졌다). 두 스킬 관점 위반 없음.

## 계약 항목별 검증

1. **원자적 단일 `mkdir` acquire — 확인.** `scripts/build/lib/ui-test-lock.sh:32`의 `mkdir "$dir"` 하나가 acquire의 전부. `ui_test_lock_try_reclaim` 함수와 tombstone, `for attempt` 재시도 루프가 delta에서 완전히 삭제됐다(`git diff 9d269c0..HEAD`에서 삭제 확인). 라이브러리 전체 grep에서 `mv`, `tombstone`, `reclaim`, 재시도 루프 0건(라인 55의 `rm -rf`는 release뿐).
2. **완전한 pid+start 소유권, fail closed — 확인.** `ui_test_lock_owner`(15~21행)는 pid와 start가 모두 있어야 성공. 완전한 외부 기록은 36~40행에서 "another UI run owns … remove … manually"와 함께 exit 2, 불완전 기록은 42~43행에서 "ownership cannot be proven, refusing"과 함께 exit 2. 어떤 경우에도 기록을 옮기거나 지우지 않는다.
3. **소유자 본인만 release — 확인.** `ui_test_lock_release`(46~56행)는 `ui_test_lock_owner`로 기록을 읽고, pid가 `$$`와 일치**하고** start가 `ps -o lstart=`의 현재 셸 시작 시각과 일치할 때만 `rm -rf "$dir"`(55행). 다른 셸의 release는 no-op. 이것이 라이브러리 전체에서 유일한 제거 경로다.
4. **셀프 재진입 불필요 — 확인.** 3개 호출자 모두 확인: `xcodebuild-test.sh:103-104`(프로세스당 1회 acquire + EXIT trap release), `lib/test-passes.sh:147`(UI pass마다 acquire, 147/238/243/247/252의 모든 반환 경로에서 release — acquire↔release가 항상 균형, 같은 셸이라 `$$`·start 일치), `verify-onboarding.sh:329`(acquire, 338 release + `UI_LOCK_UDID=""`, 257 cleanup도 release — release는 멱등). 어느 곳도 release 없이 2회 acquire하지 않으므로 재진입 제거가 호출자를 깨지 않는다.
5. **3-actor 겹침 일정이 구조적으로 불가능 — 확인.** 회수·rename·외부 기록 삭제 경로가 존재하지 않으므로 어떤 러너도 다른 러너의 live lock을 공개 경로에서 치울 수 없다. 유일한 제거 경로는 `ui_test_lock_release`의 `rm -rf`(55행)이며 pid+start 이중 일치로 자기 기록만 지운다. B가 A의 live lock을 "옮길" 코드가 없어졌으므로 코디네이터가 지적한 경합 일정은 더 이상 구성 불가능하다.
6. **테스트 교체 — 확인.** 회수 테스트 2개(`a stale reclaimer restores…`, `try_reclaim removes only…`) 삭제. 신규/교체: "a stale foreign record is refused and left in place"(exit 2 + pid/start 불변 단언, ui-test-lock.test.js:106), "two callers facing a stale foreign record both refuse and leave it in place"(spawn 2개 병렬, `exits [2,2]` + pid/start 불변 + `.reclaim.` 잔재 없음, :120), "a foreign live pid with a mismatched start is still refused"(:108, pid 재사용 방어 유지). Fresh acquire/release(:52), 외부 셸 release no-op(:59), incomplete 거부(:84) 유지. 교차 진입 거부 유지: `xcodebuild-test.test.js:243`(live holder가 직접 wrapper 차단), `xcodebuild-test.test.js:308,327`(incomplete/stale), `local-build.test.js:374-403`(live holder가 local-build UI pass 차단, 외부 lock 보존, 소유자 반납). 시각 가드·디바이스 검증 테스트는 이번 delta에서 건드리지 않았다(diff stat로 확인).
7. **앱 소스 변경 없음 — 확인.** `git diff 9d269c0..HEAD --name-only`에 `parentodo-ios/Parentodo/Sources` 및 `.swift` 0건.
8. **레인 보고서 정확성 — 확인.** `docs/plans/testing/2026-11-14-visible-ui-report.md` §3.1 "이 수치는 스크립트 테스트 수다. 앱 UI flow 실행 수가 아니다." 명시. §2.3이 fail-closed 계약(live/stale/incomplete 전부 거부, 자동 회수·rename·삭제·재시도 없음, 수동 제거 조건)을 정확히 기술. `Executed 111 tests`는 실측과 일치.

## 실행한 검증

- `node --test scripts/build/ui-test-lock.test.js … xcodebuild-test.test.js` (7파일): **tests 111, pass 111, fail 0** — 보고서 수치와 일치.
- `bash -n scripts/build/lib/ui-test-lock.sh` 통과, `git diff --check` exit 0, `node scripts/verify/check-modularity.js` exit 0.
- 어버설 프로브(격리 TMPDIR, 시뮬레이터 부팅 없음, 라이브러리 직접):
  - P1 stale 완전 기록: acquire exit 2, pid/start 불변 — PASS
  - P2 불완전 기록(pid만): exit 2, 디렉터리 보존 — PASS
  - P3 live 외부 홀더가 직접 acquire 차단(exit 2), 홀더 스스로 release하면 디렉터리 제거 — PASS (1차 실행은 홀더에 release를 호출시키지 않고 kill한 내 프로브 결함이었고, 설계된 fail-closed 동작 그 자체였다. 수정 프로브로 재확인)
  - P4 다른 셸의 release: no-op, `STILL_HELD` — PASS
  - P5 동일 셸 fresh acquire+release: lock 제거, `GONE` — PASS
- 라이브러리 grep: `mv`/`tombstone`/`reclaim`/재시도 0건, `rm -rf`는 release의 자기 기록 1곳뿐. 다른 `reclaim` 히트(build-slot.sh, emulator-lib)는 UI lock과 무관한 별개 도메인.

## Findings

### CRITICAL
없음.

### HIGH
없음.

### MEDIUM
없음. slop/과적합 패스에서 쓸모없는 테스트나 불필요한 생산 복잡도가 발견되지 않았고, 발견된 것을 HIGH로 올릴 만한 정확성·회귀·유지보수 실패도 없다.

### LOW
1. **레인 보고서 §3.2 red-증거 표의 잔재 표현** — `docs/plans/testing/2026-11-14-visible-ui-report.md` §3.2 표 행 "xcodebuild-test의 직접 UI 락 | 2 (살아있는 보유자 거부, 데드 pid 회수/반납)". "데드 pid 회수/반납"은 회수 구현 시점의 테스트 이름이며 현재는 "refuses a stale UI lock record and leaves it in place"로 대체됐다. 바로 아래 "2026-11-14 최종 교정" 노트가 변경을 설명해 오해 가능성은 낮다. 다음 문서 손대 때 표 행을 현행 테스트 이름으로 갱신하면 충분.
2. **회수 잔재 부정 단언** — `scripts/build/ui-test-lock.test.js:142`의 `.reclaim.` 이름 필터 단언은 삭제된 tombstone 구현의 잔재다. 부정 검증(잔재 없음)으로 무해하지만, 회수가 없는 현재 코드에는 근거가 없는 단언이다. 유지보수 관점에서 제거 후보.
3. **첫 동시 acquire의 과도 메시지** — 두 프로세스가 빈 상태에서 동시에 acquire하면 승자가 mkdir과 pid/start 기록 사이(:32-35)일 때 패자가 "another UI run owns"가 아니라 "incomplete owner record"로 거부될 수 있다. fail-closed이고 재실행하면 해소되는 자가 치유적 트레이드오프이며, 계약("incomplete도 거부")과 모순되지 않는다. 정보성 기록.

## 영수증 커버 가능성

`scripts/review/review-receipt.sh`의 verify 로직은 `is_ancestor(rev_sha, r_head)`로 커버를 판단한다. 즉 **리뷰 보고서 커밋을 포함한 최종 head에서 영수증을 기록해야 그 head가 커버된다.** 절차: 이 보고서를 커밋해 최종 head를 만든 뒤 `review-receipt.sh record --range dev/build..HEAD --reviewer <저자 아닌 신원> --verdict APPROVE --report /tmp/ui-gate/visible-ui-fail-closed-review.md`를 실행한다(record는 기본적으로 head == worktree HEAD를 요구하므로 보고서 커밋 **이후** 기록). `dev/build (6d28463)`는 현재 HEAD의 조상임을 확인했으므로 base 요건은 충족된다. 보고서를 /tmp에만 두고 커밋하지 않는 선택도 가능하다(현 HEAD d1c85bd에서 기록하면 그대로 커버).

## 판정

판정: **APPROVE**

- codeQualityStatus: **CLEAR**
- recommendation: **APPROVE**
- blockers: 없음
- 조건부 후속(비블로커): LOW 3건 — 문서 표 갱신, `.reclaim.` 잔재 단언 정리, 필요 시 동시 첫-acquire 메시지 구분.

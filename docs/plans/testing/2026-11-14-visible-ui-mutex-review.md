# 코드 리뷰: stale-lock 회수 경합 수정 후속 (fix/visible-ui-tests)

- 리뷰 대상: `git diff 9849c73..HEAD` (코드 `1494b46`, lane report 갱신 `718e68a`, HEAD = `718e68a`) 및 통합 범위 `git diff dev/build..HEAD`
- 리뷰어: Omo native code reviewer (senpi-task child `st_01a1d87b`), 모델 계열 `z-ai/glm-5.3-flash-ultrafast` (PI_MODEL / PI_PROVIDER=opengateway). 저자 레인 보고서와 이전 승인은 신뢰하지 않고 diff·알고리즘·런타임 실행으로 독립 검증했다.
- 로드한 스킬: `docs/policies/operations/skill-routing.md`의 코드 리뷰 규칙에 따라 `.agents/skills/axiom-testing/skills/testing-auditor.md`를 로드해 테스트 품질 기준(결정성, assertion 유무, flaky 패턴, 커버리지 형태)을 적용했다. delta가 셸/Node 툴링이므로 Swift 절차 중 판정 기준만 적용했다.
- **스킬 관점 검증 수행 여부**: `remove-ai-slops`와 `programming` 스킬은 이 워크스테이션에 존재하지 않는다(`/`, `~/.omo`, `.agents/skills` 전역 탐색, 일치 없음). 툴 로드가 불가능하므로 태스크 브리프에 명시된 두 스킬의 문서화 기준(삭제 전용 테스트, tautological 테스트, 구현 상수 미러링 테스트, 불필요한 파싱/정규화, 취약한 프롬프트 테스트, 무분별 추상화, untyped escape hatch)을 대신 적용했다. **결과: 두 스킬 관점 위반 없음** — 아래 §5.

## 판정: **APPROVE**

## 1. 경합 정리 — 실제 알고리즘 대조

`ui_test_lock_try_reclaim` (scripts/build/lib/ui-test-lock.sh:24-49), `ui_test_lock_acquire` (:51-87)을 줄 단위로 확인했다.

1. **공유 잠금 디렉터리에 대한 무방비 `rm -rf` 없음.** 회수의 유일한 삭제 지점은 `rm -rf "$tombstone"` 3곳(:33, :40, :45)이고, 모두 `$1.reclaim.$$`라는 호출 프로세스 전용 이름(:25)을 대상으로 한다. 공유 이름 `$dir`에 대한 삭제는 `ui_test_lock_release`(:98)의 자기 기록 대조 통과 시뿐이다. 삭제 전에 반드시 이동된 기록을 다시 읽어(:29) **읽었던 정확한 pid+start와 일치할 때만**(:32) tombstone을 지운다(:33). 코디네이터가 지적한 "B가 자기 rm -rf를 이미 결정한 뒤 실행해 A의 새 잠금을 지운다"는 스케줄은 더 이상 성립하지 않는다 — B의 rm은 dir가 아니라 B가 옮겨놓은 tombstone을 대상으로 하고, 그 기록이 읽었던 것과 다르면 지우지 않는다.
2. **소유자 변경 분기는 복원 후 거부, 복원 실패 시 fail-closed.** 기록 불일치면 `mv tombstone dir`로 복원(:36)하고 exit 2(:38). 복원이 실패해도(:40) 명령을 실행하지 않고 exit 2로 거부한다(:41-42) — 어떤 경로에서도 "회수 실패 = 실행 진행"이 아니다. 불완전 기록 분기(:44-48)도 동일하게 거부로 끝난다.
3. **acquire 재구조화도 안전.** mkdir 성공 → 기록 기입(:60-63). 실패 시 소유자 기록을 읽어(:65) 재진입(:68-69) / 살아있는 소유자 거부(:71-74, start 재조회로 생존 확인) / 죽었거나 pid 재사용인 경우에만 try_reclaim(:75) / 불완전 기록 거부(:80-83). 5회 시도 후 포기(:84-86) — 전부 거부 방향으로 닫힌다.

### 잔여 인터리빙 분석 (구성 가능한 스케줄)

- **B가 죽은 기록을 읽음 → A가 회수 후 새 잠금 획득 → B가 회수 시도**: B의 `mv dir→tombstone_B`가 A의 새 잠금을 옮기지만, 기록 불일치 → 복원 성공(이 시점 dir는 없음) → A의 live pid+start 보존, B는 exit 2. **A의 잠금은 살아남는다.** 결정적 테스트와 실제 경합 스톰(§4) 모두 이 스케줄에서 복원이 실제로 발동·성공함을 확인했다.
- **B의 mv와 복원 사이 제3자 C가 dir를 다시 만들어 복원이 실패하는 경우**: 이 시점에 이미 A의 잠금 dir가 B의 mv로 옮겨진 뒤 C가 mkdir에 성공했으므로, A·C 동시 실행은 B의 rm 여부와 무관하게 **mkdir 탈취 단계에서 이미 발생한 상태**다. B의 `rm -rf tombstone`(:40)은 이미 고아가 된 A의 기록을 정리하는 것일 뿐 위반을 유발하지 않는다. 같은 파일시스템 내 rename 실패 자체가 드물어 실제 도달 가능성은 극히 낮다. → LOW (§3 F1).
- **A가 mkdir 직후 pid/start 기입 전에 B가 mv**: tombstone이 비어/불완전해 소유자 판독 실패 → 불완전 분기 → 복원 성공 → A가 복원된 dir에 기록. 안전.
- **시그니처 결론**: 살아있는 소유자의 잠금을 지우는 경로는 목표 스케줄에서 존재하지 않는다. 잔여 위험은 모두 "이미 깨진 배타성을 더 않좋게 만들지 않는" 정리 동작이다.

## 2. 테스트 검증

- **"a stale reclaimer restores a lock acquired after its read"** (scripts/build/ui-test-lock.test.js:113-125): B의 "읽음"을 죽은 pid + 가짜 start 인자로 고정하고, A의 "획득 후" 상태를 fifo로 정지시킨 실제 홀더 프로세스(holdLock, :26-42)로 모델링한다 — 즉 B-read → A-acquire → B-reclaim 순서가 sleep이 아니라 관측된 READY 배리어로 결정적으로 고정된다. assert: exit 2, stderr `lock ownership changed while reclaiming`, `dir/pid` == 홀더 pid(:120), `dir/start` == `ps -o lstart=` 실측값(:122-123). **A의 live pid와 start가 보존됨과 B의 거부를 모두 단언한다.** try_reclaim을 직접 호출하는 화이트박스 시임이지만, acquire의 사전 검사(소유자 사망 판정)는 별도 테스트("a reused live pid...", "a complete record with a dead owner...")가 담당하므로 합리적 분해다.
- **"try_reclaim removes only the exact stale record it read"** (:126-138): 정확 일치 시 tombstone을 지우고 **`.reclaim.` 잔여 디렉터리가 없음**을 `readdirSync` 필터로 단언한다(:136). 확인 완료 — 잔여 없음.

## 3. Findings

| 심각도 | 개수 |
|---|---|
| CRITICAL | 0 |
| HIGH | 0 |
| MEDIUM | 0 |
| LOW | 4 |

- **LOW F1** scripts/build/lib/ui-test-lock.sh:40 — 복원 실패 시 `rm -rf "$tombstone"`가 이동된 기록(불일치 = 제3자 소유일 수 있음)을 파괴한다. §1에서 보았듯 이 시점 배타성은 이미 mkdir 탈취로 깨진 뒤이고 명령은 거부되므로 위반을 유발하지 않는다. 주석 한 줄로 의도를 남기면 좋다.
- **LOW F2** scripts/build/lib/ui-test-lock.sh:45 — 불완전 기록 분기의 복원 실패 시 `rm -rf "$tombstone"`. F1과 같은 부류. 판독 불가 기록의 원 소유자가 살아있을 가능성을 배제할 수 없으나, restore rename이 성공하는 것이 보통이고 명령은 항상 거부된다.
- **LOW F3** scripts/build/lib/ui-test-lock.sh:25 — tombstone 접미사가 `$$`뿐이라, 회수 중 SIGKILL로 남은 tombstone + 이후 pid 재사용 시 `mv dir tombstone`이 기존 디렉터리 **안으로** 이동한다(BSD mv 의미론). 결과는 소유자 판독 실패 → 불완전 거부/복원으로 fail-closed이고 살아있는 소유자 해arm은 없으나, 죽은 회수자의 tombstone이 TMPDIR에 남을 수 있다.
- **LOW F4 (사전 존재, 본 delta 아님)** scripts/build/lib/ui-test-lock.sh:80-83 — mkdir 실패 직후 소유자 판독 전에 잠금이 정상 release되면 "incomplete owner record" 오거부(exit 2)가 된다. 9849c73에서도 동일 동작으로 회귀가 아니며, fail-closed라 안전하나 드문 창에서 불필요한 실행 중단을 만든다.

## 4. 실행한 검증 (모두 직접 실행, 시뮬레이터 부팅/복제/소거/최소화 없음, 레포 파일 수정·커밋 없음)

- `node --test` 7개 스위트: **tests 112, pass 112, fail 0** (레인 보고서 수치와 일치).
- `bash -n scripts/build/lib/ui-test-lock.sh` exit 0. `git diff --check` exit 0. `node scripts/verify/check-modularity.js` exit 0 ("every file is inside its domain budget").
- 악성 프로브 (stub, `/tmp/ui-gate/`):
  1. 살아있는 외부 홀더 → 직접 UI 실행 시도 차단: `another UI run owns ... (pid N)`, rc=2. ✅
  2. pid-only 기록 → `incomplete owner record` 거부, rc=2, dir 보존. ✅
  3. 완전한 죽은 기록 → 회수 후 ACQUIRED, release 후 dir 소거, `.reclaim.*` 잔여 0. ✅
- 동시성 스톰: 죽은 기록 1개를 레이서 6개가 경쟁, 20라운드. 매 라운드 단일 소유자 획득→release, **tombstone 잔여 0**, 실제 경합에서 복원 경로("lock ownership changed while reclaiming") 다수 발동·성공. ✅

## 5. 스킬 관점 (remove-ai-slops / programming 대체 기준)

- 신규 테스트 2개는 모두 실제 bash 프로세스를 띄워 파일시스템 상태와 exit code라는 관측 가능한 결과를 단언한다. 삭제 전용 테스트, "삭제를 검증만 하는" 테스트, tautological 테스트, 구현 상수 미러링 없음. `Mon Jan  1 00:00:00 2001` 리터럴은 프로덕션 상수 미러링이 아니라 "기록된 start와 현재 start의 불일치"를 만드는 픽스처 입력이다.
- 프로덕션 측: tombstone 기록 재판독·비교는 목표(2차 회수자 방지)가 요구하는 최소 로직이고, 불필요한 데이터 추출/파싱/정규화, untyped escape hatch, needless abstraction 없음. 함수 분리(try_reclaim 추출)는 acquire 루프 재시도 구조와 함께 가독성을 실제로 올린다.
- `axiom-testing` testing-auditor 기준: sleep/poll 없음(READY 배리어 + fifo), shared mutable state 없음(테스트마다 mkdtemp 픽스처), assertion 없는 테스트 없음.

## 6. 기존 요구사항 재확인

- **단일 공유 mutex**: 진입점 3개 모두 `ui-test-lock.sh` source + acquire/release (xcodebuild-test.sh:103-104 EXIT trap, lib/test-passes.sh:147·147·238·243·247·252 모든 반환 경로, verify-onboarding.sh:262·287·320·338 cleanup_on_exit trap 내 release). `ui-test-lock.test.js`의 진입점 소스 검사 테스트도 112에 포함.
- **불완전 기록 = 사망 아님, 거부**: 프로브 2와 스위트로 확인.
- **release는 자기 기록만**: pid+start 대조 후 rm (lib:93-98), 스위트 "release from another shell leaves the owner's lock in place".
- **비-UI 동작 / 앱 소스 불변**: 통합 범위에서 `parentodo-ios/Parentodo/` 변경 없음(diff 비어 있음). `parentodo-ios/scripts/test.sh`는 자체 xcodebuild 중복 구현을 지우고 `local-build.sh`로 위임하는 변경(bbe8cfd, 이전 승인 범위)으로 UI 게이트 목적에 부합.
- **레인 보고서**: "이 수치는 스크립트 테스트 수다. 앱 UI flow 실행 수가 아니다." 명시(:58 부근) + 전체 local-build UI flow 미실행을 범위 제한으로 정직하게 기록. `DONE-VERIFIED` / `Executed 112 tests` 존재 → `review-receipt.sh record --evidence` + `verify-report` 요건 충족.
- **영수증이 리뷰-보고서 커밋까지 커버 가능**: `review-receipt.sh` `cmd_verify`(`scripts/review/review-receipt.sh` at e85b7071, lines 146-160)는 `is_ancestor(r_base, rev) && is_ancestor(rev, r_head)`를 요구한다. 즉 리뷰 보고서 커밋이 HEAD에 추가된 **후에** `record --range dev/build..<최종 head>`로 기록하면 최종 head를 커버한다(반대로 1494b46을 head로 먼저 기록하면 이후 커밋을 커버하지 못하니 순서 준수 필요).

## 결론

코디네이터가 지적한 2차 회수자 경합은 tombstone 원자 이동 + 기록 재대조 + 복원/거부로 실제로 정리됐고, 결정적 테스트와 20라운드 실경합 스톰이 이를 뒷받침한다. 잔여 위험은 전부 LOW(이미 깨진 상태의 정리 동작, fail-closed)이며 승인을 막을 것이 없다.

- `codeQualityStatus`: **CLEAR**
- `recommendation`: **APPROVE**
- `reportPath`: /tmp/ui-gate/visible-ui-mutex-review.md (사본: .omo/evidence/st_01a1d87b-code-review.md)
- `blockers`: 없음

# visible-ui 레인 독립 코드 리뷰 (재검증, FINAL head)

- 리뷰 대상: `fix/visible-ui-tests` 브랜치, 최종 head `3ed5f51` (커밋 369e3e6 / 2d117f1 / 157e44e / e3f7c4f / 3ed5f51). 이번 재검증 범위는 델타 `git diff e3f7c4f..3ed5f51` 1커밋 "fix(build): serialize direct UI runs and restore unit destinations"이며, 통합 실수 확인을 위해 전체 `git diff dev/build..3ed5f51`(17파일, +665/−84)도 읽음.
- 리뷰어: omo senpi-task child `omo-native-code-reviewer` (task `st_01a1d86f`), 모델 계열: GLM (PI_MODEL 기준, 저자 레인 에이전트와 다른 신원)
- 리뷰 일시: 2026-11-14
- 워크트리: `/Volumes/Build/Worktrees/visible-ui-tests`
- 선행 리뷰: 2026-11-14 e3f7c4f APPROVE(WATCH, MEDIUM 2 / LOW 5). 본 문서는 그 후속 커밋에 대한 독립 재검증이며 저자의 주장을 그대로 믿지 않고 직접 검증함.

## 로드한 스킬 (skill-routing 요구)

- `.agents/skills/axiom-testing/skills/testing-auditor.md` — 신규/수정 테스트 2개(락 거부, 데드 pid 회수+반납)와 수정된 1개(name 기반 unit destination)를 비결정성·무지정 억제·구현 미러링·완결성 관점에서 검토함.
- `remove-ai-slops`, `programming` 스킬은 이번에도 워크스페이스와 ~/.omo 어디에도 없음을 재확인함 → 태스크 지시에 명시된 기준(삭제 전용 테스트, 제거-검증 전용 테스트, tautological 테스트, 구현 상수 미러링 테스트, 불필요한 파싱/정규화, 취성 프롬프트 테스트, untyped escape hatch, 불필요한 추상화, 경계 밖 검증/파싱)을 프롬프트 기준으로 수동 적용했음. 결과는 아래 "슬롭/프로그래밍 관점" 절에 기록. **스킬 관점 점검은 실행되었으나 스킬 파일 부재로 문서화된 기준의 수동 적용임.**

## 내가 실제로 실행한 것 (주장이 아니라 관측)

1. 델타/전체 diff 열람: `git diff e3f7c4f..3ed5f51`, `git diff dev/build..3ed5f51`. `git show dev/build:scripts/build/xcodebuild-test.sh`로 비(非)UI 분기의 dev/build 기준선(시뮬레이터 분기 자체가 없었음 = name 기반 destination 통과)을 직접 확인.
2. `node --test scripts/build/ui-test-simulator.test.js scripts/build/sim-guard-prepare.test.js scripts/build/build-slot.test.js scripts/build/local-build.test.js scripts/build/local-build-emulator.test.js scripts/build/xcodebuild-test.test.js` → **tests 101, pass 101, fail 0** (예상 101과 일치; 신규 테스트 2개 `✔ refuses a second direct UI run…`, `✔ reclaims a UI lock whose owner pid is dead…` 확인).
3. `bash -n` → `xcodebuild-test.sh`, `local-build.sh`, `sim-guard.sh` 전부 통과. `xcrun swiftc -typecheck scripts/build/check-ui-simulator-viewer.swift` → 통과. `git diff --check`(전체 + 델타) → 깨끗함. `node scripts/verify/check-modularity.js` → exit 0.
4. `git ls-tree 3ed5f51 scripts/build/` → `local-build.sh` / `sim-guard.sh` / `xcodebuild-test.sh` 모두 `100755` 유지, `check-ui-simulator-viewer.swift`는 644(인터프리터 경유, 적절).
5. **실스크립트 프로브** (실제 `xcodebuild-test.sh` + 스텁 node/xcodebuild, `TMPDIR` 격리):
   - **(a) name 기반 unit destination이 xcodebuild에 도달**: `-destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:ParentodoTests/AnalyticsCoverageTests` → **rc=0**, `BUILD_STARTED`, `-scheme Parentodo` 부착 확인. e3f7c4f에서는 rc=2였던 회귀가 실제로 사라짐.
   - **(b) UI 게이트 유지**: UI 셀렉터+destination 없음 → rc=2("UI tests need exactly one…", xcodebuild 미기동); name 전용 destination → rc=2; destination 2개 → rc=2; 외래 UDID → rc=2.
   - **실 validator 보강** (읽기 전용, 부트 없음): 실제 `node scripts/build/ui-test-simulator.js destination …` → 유효 UDID rc=0 / name 전용 rc=2 / 외래 UDID rc=2 (실기기 `01B3A6E4-…7254` 기준).
   - **(c) 락**: 살아있는 pid(`sleep 60 &`)로 선점 → **rc=2, `another UI run owns <udid> (pid N)`**; 죽은 pid → **rc=0 회수 성공**; 정상 실행 후 **락 디렉터리 부재 확인**(trap 반납). 세 가지 모두 실측.
   - 락 선점 시 xcodebuild 미기동(BUILD_STARTED 없음)도 확인.
6. **local-build 조건 판독 (실빌드 미실행)**: `scripts/build/local-build.sh:91` `if [ "$CLEAN_ONLY" = false ] && { [ "$DEVICE" = false ] || [ "$SKIP_TESTS" = false ]; }` → `--clean-only`는 select를 건너뛰고, `--skip-tests` / `--device` 기존 동작은 불변. 내부 unit pass(`lib/test-passes.sh:156`)는 애초 `platform=iOS Simulator,id=$SIMULATOR_ID`를 쓰므로 id 기반 unit 런의 `sim-guard prepare` 유지는 레인 설계와 정합.
7. 시뮬레이터를 부팅/삭제/최소화/숨기지 않았음. 저장소 파일을 수정하거나 커밋하지 않았음.

## 이전 리뷰 관측 정정 (정직성)

- 선행 리뷰의 "`--` 뒤 destination → rc=2" 관측은 **틀렸음**으로 판명. 실측 결과 e3f7c4f와 3ed5f51 모두 `-- -destination <유효 dest>`는 rc=0으로 통과하며, `--` 케이스는 `--` 토큰만 버리고 이후 인자를 정상 파싱하기 때문에 **게이트 우회가 아니라 게이트가 그대로 적용됨**(destination_count, node destination 검증, 락, 병렬 억제 플래그 전부 부착 확인). 저자 레인 보고서도 "`--` 뒤 인자까지 파싱한다"고 정확히 기술했음. 코드 결함이 아니라 내 관측 오류였음을 정정함.

## 슬롭/프로그래밍 관점 (remove-ai-slops·programming 스킬 부재 → 기재 기준 수동 적용)

- **삭제 전용 / 제거-검증 전용 테스트**: 없음. 바뀐 3개 테스트는 모두 긍정/부정 동작(rc, BUILD_STARTED, 락 존재 여부, stderr 메시지)을 단언한다.
- **Tautological / 구현 상수 미러링**: 없음. `deadPid()`는 `spawnSync("true")`로 실제 종료된 pid를 얻는 합법적 방법이고 sleep/타이밍 의존이 없음. TMPDIR을 테스트 루트로 격리해 실제 락 경로 오염이 없음.
- **불필요한 파싱/정규화/추상화**: 델타가 추가한 프로덕션 코드는 락 10줄과 조건 1줄, 메시지 보간 1줄뿐. 목표(직접 UI 실행 직렬화, unit destination 복원)에 필요한 최소 변경. untyped escape hatch, 취성 프롬프트 테스트 없음.
- **스킬 관점 위반 없음.**

## Findings

### 블로커 (머지 전 필수)

없음.

### MEDIUM — 둘 다 닫힘 (독립 확인)

1. **MEDIUM-1(직접 동시 UI 실행 상호 배제) — 닫힘.** `xcodebuild-test.sh:104-117`: 원자적 `mkdir` 락 `${TMPDIR:-/tmp}/parentodo-ui-test-<udid>`, 살아있는 보유자면 rc=2, 죽은 pid면 회수, `trap … EXIT`로 반납. 실측 (c) 3건 + 신규 테스트 2개로 독립 확인. 잔여 한계는 LOW 수준(아래 LOW-2).
2. **MEDIUM-2(비UI 분기 범위 확장 회귀) — 닫힘.** name 기반 destination이 다시 xcodebuild에 도달하고(실측 (a)), prepare는 `id=` 필드가 있을 때만 실행. dev/build 기준선 대비 id 기반 unit 런에 prepare가 남지만, 내부 유일 호출자(`lib/test-passes.sh:156`)가 id 기반으로 호출하는 레인 설계상 의도된 동작이고 문서화되어 있어 회귀가 아님. 회귀 성격의 절반(name 거부)이 제거되어 MEDIUM 요건 소멸.

### LOW

1. `scripts/build/local-build.sh:90`의 `--clean-only` select-건너뛰기(구 LOW-3 수정)에 대응하는 테스트 케이스가 없음(`local-build.test.js`에 clean-only 케이스 부재 — grep으로 확인). 조건 판독으로는 정확함. 후속 테스트 1개 추가 권장.
2. `xcodebuild-test.sh:107-110` 락 회수가 판독 불가/비숫자 pid를 "죽음"으로 취급(fail-open). pid 재사용 창은 반대 방향(살아있는 재사용 pid → 오탈 거부, fail-closed)이라 안전 쪽으로 치우침. mkdir 원자성 덕분에 회수 경쟁에서도 단일 승자만 보장됨.
3. UI 직렬화 락 획득이 `prepare` **이후**에 이루어져, 경쟁하는 두 직접 실행이 락 대결 전에 각각 prepare(멱등, 테스트로 검증됨)를 1회씩 실행할 수 있음. 기능 문제 없음.
4. 선행 리뷰의 LOW-4(화면 녹화 권한 없을 때 kCGWindowName 공백 → fail-closed), LOW-5(prepare 타임아웃 120초 상한), LOW-6(`parentodo-ios/scripts/test.sh` 구 `coverage` 인자 무시)는 이번 델타에서 다루지 않음 — 여전히 유효한 저위험 참고사항.
5. LOW-7은 수정 확인: `check-ui-simulator-viewer.swift:61` 오류 메시지가 요청된 `deviceName`을 보간함.

### 참고

- 커밋 메시지의 4개 주장(락, name destination 복원, clean-only 스킵, 메시지 보간)은 모두 실측과 일치. 과장 없음.
- 선행 리뷰의 실기기 viewer 실측(rc=0/오명 rc=2), 99→101 테스트 증가(+2 신규)도 일관.

## 판정

판정: **APPROVE**

- CRITICAL: 0, HIGH: 0, MEDIUM: 0(둘 다 닫힘), LOW: 5(신규 2 + 유지 3).
- codeQualityStatus: **CLEAR** — 열린 MEDIUM/HIGH 없음.
- recommendation: **APPROVE**
- reportPath: `/tmp/ui-gate/visible-ui-review.md`
- blockers: 없음

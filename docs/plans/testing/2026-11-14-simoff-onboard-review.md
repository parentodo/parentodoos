# Code Review: simoff-onboard — verify-onboarding 시뮬레이터 종료

- 검토 대상: `git diff dev/build..HEAD` (커밋 1개: 3f4aeeaa, +7/-0)
- 검토 파일: `.agents/skills/verify-onboarding/scripts/verify-onboarding.sh` (446행)
- Head sha: `3f4aeeaaa526fa5b24a8dd8e7c4e31f530bf9141`
- 검토자: 독립 코드 리뷰어 (omo-native-code-reviewer, 저자와 다른 신원)
- 날짜: 2026-11-14

## 검증 방법

diff와 스크립트 전문(446행)을 직접 읽었고, `scripts/build/sim-guard.sh`의
`cmd_boot`/`cmd_prepare`/`cmd_shutdown` 구현(108-226행)과
`scripts/build/ui-test-simulator.js`(부팅 동작 없음 — booted 다른 기기 존재 시
refuse만 함)도 확인했다. 실행은 하지 않았다(정적 검토).

## 요청된 확인 항목별 판정

1. **stop_recording 이후 shutdown** — 충족. `cleanup_on_exit`(255-271행) 내
   순서가 `ui_test_lock_release`(257) → `stop_recording`(258) → shutdown
   (260-264). 녹화 프로세스가 시뮬레이터 화면을 캡처하므로 종료를 먼저 하면
   녹화가 깨질 수 있는데, 순서가 올바르다.
2. **exit 코드 보존** — 충족. `cleanup_on_exit`는 진입 시 `local rc=$?`로
   저장(256행)하고 마지막에 `return "$rc"`(270행). EXIT trap 함수가 `exit`를
   호출하지 않으므로 원래 종료 상태가 유지된다. 새로 추가된
   `bash ... && log ... || log WARN` 복합문은 `log`(printf)가 항상 0을
   반환하고 rc는 진입 시 이미 저장됐으므로 종료 코드 오염 가능성이 없다.
3. **prepare 미실행 시 shutdown 없음** — 충족. `PREPARED_SIMULATOR`는
   `sim-guard.sh prepare` 성공 직후에만 설정되고(308행), cleanup은
   `[ -n "${PREPARED_SIMULATOR:-}" ]`로 unset을 안전히 통과한다(`set -u`
   대응 포함). trap은 293행에서 설정되므로 trap 이전 종료 경로(doctor
   REFUSED, resolve 실패, prepare_app_inputs 실패)에는 기기 부팅 자체가
   없어 shutdown 시도도 없다.
4. **`set -uo pipefail` 상호작용** — 문제 없음. 스크립트는 `set -e` 없이
   `set -uo pipefail`만 쓴다(10행). `&&`/`||` 가드 복합문은 `-e`가 있어도
   안전한 형태고, shutdown 실패가 스크립트를 죽이지 않고 WARN 로그만 남긴다.
   sim-guard 출력 억제(`>/dev/null 2>&1`)는 자체 `log` 라인이 성공/실패를
   대신 전달하므로 관측성 손실 없음. shutdown 대상이 이미 종료된 경우
   `cmd_shutdown`이 `is_booted` 실패로 die 7 → WARN 로그로 처리됨(멈춤 없음).
5. **기기를 Booted로 남기는 경로** — trap 설정 이후의 모든 경로(잠금 획득
   실패, ui-test-simulator prepare 실패, xcodebuild 결과 무관, verdict 무관)
   는 EXIT trap을 거쳐 shutdown된다. 유일한 빈틈은 아래 LOW 1(prepare 내부
   실패). 시그널(SIGINT/SIGTERM) 경로도 bash가 EXIT trap을 실행하므로
   커버된다(KILL 제외, 어쩔 수 없음).

## Findings

### CRITICAL

없음.

### HIGH

없음.

### MEDIUM

없음.

### LOW

1. **prepare 내부 실패 시 기기가 Booted로 남음** — `verify-onboarding.sh:306`.
   `cmd_prepare`는 `cmd_boot` 성공 후 `simctl bootstatus -b`(sim-guard.sh:173)
   와 `launchctl disable/bootout`(sim-guard.sh:175-182)을 돌리고, 이 중 하나가
   실패하면 die 1로 `exit 3`된다. 이 시점에는 기기가 이미 부팅됐는데도
   `PREPARED_SIMULATOR`가 아직 설정되지 않아 trap이 shutdown하지 않는다.
   드문 실패 경로이고, `cmd_boot`이 쓴 stamp 소유자가 스크립트 종료 후
   죽었으므로 sim-guard의 `shutdown --stale` 스윕이 정리한다. 목표 달성(다음
   빌드 슬롯이 기기를 쓸 수 있음)을 완전히 막지는 않는다. 원하면
   `PREPARED_SIMULATOR` 설정을 prepare 호출 앞으로 옮기면 닫힌다(기기가 안
   켜진 상태에서의 shutdown은 die 7 → WARN 로그로 무해).
2. **`PREPARED_SIMULATOR` 전역이 상단 선언 블록에 없음** — 스크립트 상단의
   `RECORDER_PID=""` 등 전역 초기화 목록에 추가하면 일관성이 좋다. 동작에는
   영향 없음(`:-` 가드로 안전).

### 스킬 관점 검사 (remove-ai-slops / programming)

- 스킬 로드 여부: **불가** — 이 환경의 스킬 루트에는 `bun` 스킬만 존재하고
  `remove-ai-slops`/`programming` 스킬 파일이 없다. 프롬프트에 명시된 기준
  (삭제 전용 테스트, "삭제를 검증만 하는" 테스트, 자기참조(tautological)
  테스트, 구현 상수 미러링 테스트, 목표 밖 프로덕션 파싱/정규화/데이터
  추출, 타입 없는 탈출구, 불필요한 추상화, 근거 없는 경계 검증)을 문서된
  기준으로 대신 적용했다.
- 적용 결과: **위반 없음.** 이 diff는 테스트 파일을 추가/삭제하지 않았고
  (스크립트 전용 변경), slop 패턴에 해당하는 테스트가 없다. 프로덕션 측에서도
  새 파싱/정규화/추상화 없이 기존 sim-guard CLI를 한 번 호출하는 7줄이며,
  도구 경계 호출이므로 `programming` 관점의 "경계 밖 검증 금지" 위반도 없다.
  `cmd_shutdown` 재사용으로 중복 구현도 피했다. 기존 스크립트의 파이썬 인라인
  파싱 등은 본 diff 범위 밖이다.

## 회귀 위험

낮음. shutdown 실패가 스크립트 종료 코드에 영향을 주지 않고(`|| log WARN`
가드), 기존 cleanup 순서(잠금 해제 → 녹화 중지 → 에뮬레이터 정리) 사이에
삽입되어 기존 동작을 바꾸지 않는다. shutdown은 sim-guard가 소유 stamp 기준으로
대상 기기만 다루므로 타 레인 기기를 건드리지 않고, `--stale` 스윕과 달리
build_running 검사가 필요 없는 대상 지정 모드다. 에뮬레이터 정리(simctl 무관)
와의 의존도도 없다.

## 판정

**Verdict: APPROVE**

- codeQualityStatus: CLEAR
- recommendation: APPROVE
- blockers: 없음
- 참고(비차단): LOW 1(prepare 내부 실패 경로), LOW 2(전역 선언 위치)

## Delta review 35c3044f

- 범위: `git diff 3f4aeeaa..HEAD` (커밋 1개 추가: 35c3044f, +2/-1).
  **이 보고서는 이제 `dev/build..35c3044f` 전체(3f4aeeaa + 35c3044f, merge-base 49721592)를 커버한다.**
- 검토자: 독립 코드 리뷰어 (omo-native-code-reviewer, 저자와 다른 신원), 날짜 2026-11-14. 정적 검토 + `bash -n` 통과.

### 델타 내용

`verify-onboarding.sh:307-309` — `PREPARED_SIMULATOR="$simulator"` 를
`sim-guard.sh prepare` 호출 **앞**으로 옮긴 것 하나. 선행 리뷰의 LOW 1
(prepare가 부팅 후 실패하면 기기가 Booted로 남음)을 닫는 수정이다.

### 요청 확인 항목: prepare가 부팅 전에 실패할 때

직접 읽고 확인했다:

1. 부팅되지 않은 기기에 `cmd_shutdown`은 `is_booted || die 7`로 exit 7(scripts/build/sim-guard.sh).
2. `cleanup_on_exit`의 shutdown 호출은 `>/dev/null 2>&1 && log || log WARN` 형태라
   die 7이 WARN 로그 한 줄로 흡수되고, `return "$rc"`가 진입 시 저장한 원래
   종료 코드를 그대로 돌려준다. 스크립트 종료 코드 변화 없음(여전히 `|| exit 3`의 3).
3. 부팅 **후** 실패(bootstatus/launchctl die 1)면 이제 shutdown이 실제로 기기를
   내린다 — 수정의 의도대로.
4. 스킬 관점(remove-ai-slops / programming): 이번 델타에서는 두 스킬 파일을
   실제로 로드해 적용했다(선행 리뷰의 "스킬 없음" 기재는 런타임에 스킬이
   존재하므로 정정). 테스트 추가/삭제 없음, 새 파싱·추상화·검증 없음,
   WHY 주석은 두 스킬 모두 KEEP 해당. 위반 없음.

### Findings (델타)

- CRITICAL: 없음. HIGH: 없음. MEDIUM: 없음.
- LOW 1(비차단): 이 스크립트가 부팅하지 못한 실패 경로(simctl boot die 1,
  MAX_BOOTED die 4 거부)에서도 cleanup이 `WARN: could not shut down simulator ...`
  한 줄을 추가로 남긴다. 이미 실패한 실행의 로그 노이즈일 뿐, 동작 영향 없음.

### 판정

**Verdict: APPROVE**

- codeQualityStatus: CLEAR
- recommendation: APPROVE
- blockers: 없음

## Delta review 3991928a

- 범위: `git diff 35c3044f..HEAD` (커밋 1개: 3991928a, +3/-1).
  **이 섹션은 dev/build..3991928a 를 커버한다** (35c3044f 이후 델타만 검토했으며,
  35c3044f 이전 분은 위의 각 섹션이 이미 커버).
- 검토자: 독립 코드 리뷰어 (omo-native-code-reviewer, 저자와 다른 신원), 날짜 2026-11-14.
  정적 검토 + `bash -n` 통과 (shellcheck 미설치 — 기재함, 생략 아님).
- 보고서 원본: `/Users/jpark/parentodoos/.omo/evidence/st_01a1d95d-code-review.md`

### 델타 내용

`verify-onboarding.sh` `cleanup_on_exit` — PREPARED_SIMULATOR 를 shutdown 하기 전에
`pgrep -f "xcodebuild.*$PREPARED_SIMULATOR"` 로 살아있는 xcodebuild(같은 기기를 쓰는
다른 레인)을 확인해, 있으면 기기를 부팅 상태로 두고 로그 한 줄 남기는 가드 하나.

### 요청 확인 항목

직접 읽고 확인했다:

1. **정확성**: if/elif 재구성이 기존 shutdown 분기를 그대로 보존한다(새 분기는
   건너뛰기 + 로그뿐). PREPARED_SIMULATOR 는 `sim-guard.sh prepare` 직전에 설정되고
   `cmd_prepare` 가 엄격한 UUID 정규식으로 검증하므로 pgrep ERE 에 들어가는 값은
   UUID(16진수+대시)라 regex-safe. `[ -n ... ]` 가드 덕에 빈 패턴으로 pgrep 이
   돌는 일은 없다.
2. **종료 코드 불변**: `cleanup_on_exit` 는 trap 진입 시 `local rc=$?` 로 저장하고
   끝에서 `return "$rc"`. 두 새 분기 모두 rc 를 건드리지 않고, pgrep 은 if 조건
   문맥이라 errexit 영향도 없다(애초에 `set -uo pipefail` 뿐). exit 2/3 경로
   그대로.
3. **pgrep -f 자기 매치 불가(정상 경로)**: pgrep 은 자기 자신을 제외한다. 스크립트
   bash 자체 명령행에는 `xcodebuild` 도 UDID 도 없다. `tee .../xcodebuild.log`
   자식은 `xcodebuild` 를 포함하지만 증거 경로(`/tmp/parentodo-onboarding-verify/
   <타임스탬프>`)에 UDID 가 없어 매치 없음. `sim-guard.sh shutdown $UDID` 자식은
   검사 이후에 시작되고 명령행에 `xcodebuild` 이 없다.
4. **스킬 관점(remove-ai-slops / programming)**: 두 스킬 파일을 런타임에서 실제로
   로드해 적용했다. 테스트 추가/삭제 없음(이 스크립트를 소유하는 테스트 스위트도
   없음), 새 추상화·파싱·검증 없음, WHY 주석은 KEEP 해당. 위반 없음.

### Findings (델타)

- CRITICAL: 없음. HIGH: 없음. MEDIUM: 없음.
- LOW 1(비차단): 시그널로 중단된 실행(SIGINT 등)에서 트랩이 자기 스크립트의
  xcodebuild 을 매치해 시뮬레이터를 부팅 상태로 남길 수 있고, 로그 문구는
  "another xcodebuild" 지만 실제론 자기 빌드다. 그 xcodebuild 이 죽으면 이
  프로세스 안에서는 아무도 shutdown 하지 않는다. 회수 경로 있음: 부트 스탬프
  소유자(이 스크립트)가 죽어 `sim-guard.sh shutdown --stale` 스윕이 처리하고,
  살아있어도 `cmd_boot` 은 no-op.
- LOW 2(비차단): 감지가 UDID 가 명령행에 있을 때만 작동한다(이름 기반 destination
  레인은 안 보임 → 종전 동작대로 shutdown, 새 회귀 아님). 오탐 방향은 "부팅 유지"
  로 보수적이며 --stale 이 회수한다.

### 판정

**Verdict: APPROVE**

- codeQualityStatus: CLEAR
- recommendation: APPROVE
- blockers: 없음

# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

## 문서 언어 규칙

- 프로젝트 공식 언어: **한국어** (`docs/` 필수, 코드/커밋은 영어 허용)

## Ubiquitous Language (DDD)

코드, UI, 문서 전체에서 동일한 용어를 사용한다. "template", "set" 등 내부 구현 용어를 사용하지 않는다.

| 도메인 용어 | 의미 | 코드 타입 |
|------------|------|----------|
| **Guide** | 육아 일정 가이드 (번들 JSON 정의) | `Guide` |
| **Todo** | 사용자에게 할당된 개별 할 일 | `Todo` |
| **Member** | 가족 구성원 (부모/아이) | `FamilyMemberInfo` |

**금지 용어**: `template`, `todoSet`, `set`, `assignee` (도메인 맥락에서)

## Project Structure

모노레포: `docs/` (기획), `scripts/` (CI/검증), `parentodo-ios/` (iOS), `parentodo-web/` (Web), `functions/` (Firebase Functions)

### 하위 AGENTS.md

더 좁은 범위의 규칙이 있으면 해당 파일을 우선한다.

| 경로 | 범위 |
|------|------|
| `docs/AGENTS.md` | 문서/Obsidian 지식 베이스 |
| `scripts/AGENTS.md` | 루트 운영·검증 스크립트 |
| `functions/AGENTS.md` | Firebase Cloud Functions |
| `parentodo-ios/AGENTS.md` | iOS 프로젝트 전체 |
| `parentodo-ios/Parentodo/Sources/AGENTS.md` | iOS 앱 소스 레이어 |
| `parentodo-ios/ParentodoTests/AGENTS.md` | iOS unit/integration/render tests |
| `parentodo-web/AGENTS.md` | Firebase Hosting 정적 웹 |

## 소프트웨어 팩토리(Software Factory) 원칙 & pstack 프로세스

이 레포지토리의 최종 지향점은 사람의 개입을 검증과 의도 정의로 국한하고, 에이전트가 높은 신뢰도로 대량의 원자적 변경을 생산·검증·배포하는 **소프트웨어 팩토리(Software Factory)**다.
(Lauren Tan & Matt Pocock의 "신뢰 사다리(Trust Ladder)", "미슐랭 주방", "가드닝(Gardening)" 철학 및 `pstack` 기반)

### 1. 신뢰 사다리(Trust Ladder)와 자가 검증(Closed-loop Verification)
- **증명(Proof) 없는 완료는 없다**: 단순히 코드를 생성했거나 빌드가 통과했다는 것만으로 작업을 완료로 간주하지 않는다. 에이전트는 반드시 실행 런타임 결과, 테스트 리포트, API 응답 등 **관측 가능한 증거(observable evidence)**를 직접 확인해야 한다.
- **Fail-Fast 피드백 루프**: 컴파일러, 엄격한 린터(SwiftLint strict), 아키텍처 규칙 체커(예: `detect-test-only-symbols.sh`), 단위/통합 테스트를 통해 에이전트가 문제를 스스로 발견하고 고칠 수 있는 피드백 루프를 제공한다.
- **테스트 격리와 계약 준수**: 전역 상태나 시뮬레이터 충돌을 방지하기 위해 테스트는 직렬(serial) 실행 계약을 준수하며, 파괴적인 전역 초기화 대신 독립된 리소스를 사용한다.

### 2. 가드닝(Gardening)과 구조적 교훈 인코딩
- **지속적 정원 가꾸기**: 대량의 PR/작업은 거대한 기능 추가가 아니라 아키텍처 정리, 데드 코드 제거, 린트 규칙 위반 해소, 테스트 보강 같은 가드닝 작업으로 구성된다.
- **구조로 실수 방지(Encode Lessons in Structure)**: 에이전트가 반복해서 범하는 실수는 프롬프트 지시사항 추가가 아니라, 린트 규칙, 타입 시스템 제약, 빌드 타임 검사 스크립트로 인코딩하여 구조적으로 불가능하게 만든다.

### 3. Ultimateinterview & 형식 검증(Formal Verification) 사전 게이트
- **기획/의도 인터뷰**: 비개발자의 새로운 기능/변경 요구사항은 `ultimateinterview`를 통해 명시적 권한 범위와 빌드 컨트랙트(Build Contract)를 먼저 확정한다.
- **코딩 전 수학적 검증**: 상태 전이, 동시성, 일정/알림 연쇄 등 버그 비용이 큰 핵심 로직은 코드를 작성하기 전에 TLA+ 모델 체커(`.agents/skills/formal-scheduler/check.sh`)로 전수 검사하여 교착(Deadlock)과 불변식 위반을 사전 차단한다.
- **모호성 정지(Stop on Ambiguity)**: 검증 실패나 비즈니스 판단 충돌 발생 시 에이전트가 임의로 넘겨짚지 않고 작업을 멈추고 사람에게 구조화된 질문을 던진다.

### 4. 작업 단위와 원자적 파이프라인
- **작은 검증 가능 단위(Sequence Verifiable Units)**: 한 번에 여러 계층을 변경하지 않고, 원자적이고 검증 가능한 작은 단위로 쪼개어 단계별로 검증을 통과시킨다.
- **독립적 다중 리뷰**: 프로덕션 코드를 바꾼 뒤 보고하기 전에 `omo-native-code-reviewer` subagent로 `git diff <base>..HEAD`를 리뷰한다. BLOCKER는 고치고, MEDIUM은 채택/기각을 근거와 함께 남긴다. 설계가 걸린 변경은 `arena`/`thermo-nuclear-review`를 추가로 쓴다.

## Firebase 배포

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: `firebase deploy --only firestore:parentodo-dev` (❌ `firestore:rules`는 default DB만 배포)
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [`docs/policies/operations/known-traps.md`](docs/policies/operations/known-traps.md))

### Firestore 데이터 직접 조회 (디버깅용)

시뮬레이터 로그 캡처(`Logger.debug` → 저장 안 됨, `print` → xclog stderr 미포함)보다 **REST API 직접 조회가 가장 빠르다.**

```bash
# 1. gcloud 인증 토큰 발급
TOKEN=$(gcloud auth print-access-token)

# 2. 컬렉션 전체 조회 (필드 타입까지 확인 가능)
curl -s "https://firestore.googleapis.com/v1/projects/parentodo-4e4c6/databases/parentodo-dev/documents/family/{familyId}/todos?pageSize=100" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "
import json, sys
data = json.load(sys.stdin)
for doc in data.get('documents', []):
    fields = doc.get('fields', {})
    print(doc['name'].split('/')[-1], {k: list(v.keys())[0] for k, v in fields.items()})
"

# 3. 특정 문서 조회
curl -s "https://firestore.googleapis.com/v1/projects/parentodo-4e4c6/databases/parentodo-dev/documents/family/{familyId}/todos/{docId}" \
  -H "Authorization: Bearer $TOKEN" | python3 -m json.tool
```

**주의**: `firebase-admin` npm은 설치 안 되어 있음. `gcloud auth` + REST API 사용할 것.

## 빌드 및 배포 (로컬 빌드 머신)

|명령|목적|
|---|---|
|`./scripts/local-build.sh`|에뮬레이터 기반 iOS 빌드·전체 테스트 및 커버리지 검증. 배포하지 않음|
|`./scripts/tf-deploy.sh`|검증된 `dev/build`에서 테스트 반복 없이 dev Firebase 및 TestFlight 빌드·배포|
|`bundle exec fastlane release`|`prod/build`에서 TestFlight prod → App Store 수동 배포|

최초 설정: `make setup` / 상세: [`docs/policies/operations/ios-distribution-pipeline.md`](docs/policies/operations/ios-distribution-pipeline.md)

### Make 타깃

|명령|용도|
|---|---|
|`make setup`|git hooks + Fastlane 의존성 설치 (1회)|

빌드·테스트와 배포는 명시적으로 분리한다. `local-build.sh`에서 TestFlight 또는 Firebase 원격 배포를 실행하지 않는다.

## VSCode 개발 환경

`Cmd+Shift+B` → xcodebuild 빌드. Run Task → `build & run` → 시뮬레이터 실행. 상세: `.vscode/tasks.json`

## 로컬 개발 (Firebase Emulator)

```bash
./scripts/local-dev.sh              # 에뮬레이터 + 빌드 + 시뮬레이터 실행
./scripts/local-dev.sh --skip-build # 에뮬레이터만 시작 (기존 빌드 사용)
./scripts/local-dev.sh --emulators-only  # 에뮬레이터만 (앱 실행 안 함)
./scripts/local-dev.sh --stop       # 에뮬레이터 종료
```

- **에뮬레이터 UI**: http://127.0.0.1:4000
- **DB 제약**: 에뮬레이터는 named database 미지원 → `--useEmulators` 시 `(default)` DB 사용
- **코드 서명**: 에뮬레이터 빌드는 `CODE_SIGN_IDENTITY=-` (ad-hoc) 필수. `CODE_SIGNING_ALLOWED=NO`이면 키체인 접근 불가 → Firebase Auth 실패
- **OAuth 불가**: Google/Apple 로그인은 에뮬레이터에서 작동 안 함. **이메일/비밀번호** 사용

### 에뮬레이터 로그인 방법

1. 이메일 입력 → "Send sign-in link" 탭
2. "Sign in with password" (회색 텍스트) 탭
3. 비밀번호 입력 → Continue
4. 계정이 없으면 자동 생성됨 (error 17011 → `createAccountWithEmail` fallback)

### 알려진 함정

- `Firestore.firestore()`와 `Firestore.firestore(database: "(default)")`는 **별도 싱글턴**일 수 있음 → 양쪽 모두 에뮬레이터 설정 필요
- DerivedData에 여러 `Parentodo-*` 폴더 존재 시 `find | head -1`은 **최신이 아닌** 폴더 선택 → `ls -td | head -1` 사용

## Worktree 규칙

피처 브랜치는 반드시 `dev/build`에서 생성한다. **절대 `main`에서 분기하지 않는다.** 코드 변경 시 항상 해당 worktree 디렉토리 안에서 작업하고, 메인 레포 디렉토리에서 직접 수정하지 않는다.

### 병렬 세션 / 에이전트 격리

- 같은 작업 디렉토리에서 **백그라운드 에이전트(Ouroboros, parallel worker 등)와 인터랙티브 세션을 동시에 돌리지 않는다.** 각 에이전트는 독립된 worktree에서 작업한다 (uncommitted 변경이 서로 덮어쓰여 작업 유실 사례 다수).
- 작업 시작 전 `git status`와 `git worktree list`로 다른 세션의 진행 중인 변경이 있는지 확인. uncommitted 변경이 있으면 **무엇이 진행 중인지 사용자에게 묻고** 임의로 stash/discard 하지 않는다.
- worktree에서 빌드/테스트할 때는 `-derivedDataPath /tmp/wt-<name>`로 DerivedData를 격리한다. 메인 레포 세션의 `xcodebuild`와 build.db 락 경합 (`database is locked`) 을 회피.
- 편집 전에 항상 현재 디렉토리가 의도한 worktree인지(`pwd`) 확인.

## 빌드 & 배포

- 코드 변경 후 커밋 전에 반드시 빌드를 실행하여 컴파일 에러를 조기에 잡는다.
- 현재 worktree 컨텍스트 밖의 파일을 수정하지 않는다.
- 빌드 실패 시 심층 디버깅 전에 DerivedData 캐시 만료 및 코드 서명 설정을 먼저 확인한다.
- **디스크 여유 10GB 이하**: 빌드·테스트를 시작하기 전에 `df -h /`로 확인한다. 여유가 10GB 이하면 불필요한 빌드 산출물(DerivedData, `/tmp/wt-*`, `*.xcresult`, 오래된 시뮬레이터 캐시)을 지워 공간을 확보한 뒤 작업을 계속한다. 실행 중인 빌드가 쓰는 경로는 건드리지 않는다. 무엇을 지워 얼마나 확보했는지(전/후 여유 공간)를 보고에 한 줄로 남긴다.

### 완료 보고 정확성

- "완료(done)"와 "환경 문제로 검증 차단(blocked)"을 명확히 구분한다. SPM/sandbox/시뮬레이터 lock 등으로 빌드/테스트 검증을 못 하면 **검증 안 됐다고 그대로 보고**하고 done으로 표시하지 않는다.
- Swift 리팩토링 시 `sed` (특히 word boundary 패턴) 금지 — 테스트 파일을 정규식으로 손상시킨 사례 있음. 항상 `Edit` 도구로 정확한 범위만 치환한다.
- Figma 데이터 필요 시 web URL fetch 대신 **Figma REST API + 설정된 토큰** 사용. URL 스크래핑은 인증 필요한 노드를 못 가져옴.

## Firebase & 에뮬레이터 주의사항

에뮬레이터 실행/로그인 방법은 위 "로컬 개발 (Firebase Emulator)" 섹션 참조.
이 섹션은 **테스트 작성/실행 시 주의사항**이다.

주요 함정:

- 테스트에서 Firestore 싱글턴 설정을 사용할 것
- 기존 데이터 구조를 파악하지 않고 `setData(merge:true)` 사용 금지
- 통합 테스트는 `clearFirestore` 대신 테스트별 고유 데이터를 사용할 것
- 통합 테스트 + 유닛 테스트 동시 실행 시 MainActor/Firebase 데드락 주의

### 테스트 실행 규칙

- **에뮬레이터 없이 테스트를 돌리지 않는다.** Integration 테스트가 에뮬레이터에 의존하며, 에뮬레이터 없이 실행하면 연결 실패로 오류가 발생한다.
- `./scripts/local-build.sh`는 에뮬레이터를 자동으로 시작/종료하므로, **테스트는 반드시 `local-build.sh`를 통해 실행한다.**
- `xcodebuild test`를 직접 실행해야 할 경우, 먼저 `firebase emulators:start --only auth,firestore --project parentodo-4e4c6`로 에뮬레이터를 시작할 것.
- 에뮬레이터 연결 실패 (`error code: -1004`, `127.0.0.1:8080`) → "에뮬레이터가 안 돌아가는 것"이지 코드 문제가 아님. **이 오류를 무시하고 넘어가지 않는다.**

## 보안 경계

- `.env`, 인증서, API 키 **절대 커밋 금지**
- Firebase Rules / 인증 플로우 / 데이터 마이그레이션 → **수동 리뷰 필수**
- `prod/build` 직접 조작 금지, prod 접근 전 반드시 dev 검증

## 스킬 라우팅 (명시 호출)

스킬은 자동으로 발동하지 않는다. 아래 작업을 시작하기 전에 해당 스킬을 명시적으로 로드한다. 위임할 때는 **브리프 첫머리에 스킬 이름을 적는다.** 이름을 적지 않으면 워커 세션은 즉석에서 흉내내고, 그 사실은 어디에도 남지 않는다.

| 작업 | 먼저 로드할 스킬 |
|------|------------------|
| 화면·시각·레이아웃·인증 흐름의 디자인 결정 | `axiom-design` |
| 접근성 판정 (VoiceOver, Dynamic Type, 대비, 터치 타깃) | `axiom-accessibility` |
| SwiftUI 뷰 구현·수정·디버깅 | `axiom-swiftui` |
| UIKit 브리징·Auto Layout·Combine | `axiom-uikit` |
| async/await, actor, `@MainActor`, 동시성 오류 | `axiom-concurrency` |
| Swift 언어·툴체인·비copyable 타입 | `axiom-swift` |
| 저장소·마이그레이션·SwiftData/Core Data/GRDB·직렬화 | `axiom-data` |
| 테스트 작성·flake·Swift Testing vs XCTest | `axiom-testing` |
| 빌드 실패·크래시 로그·시뮬레이터 문제 | `axiom-build` |
| 느린 앱·메모리 증가·배터리·프로파일링 | `axiom-performance` |
| 네트워크·URLSession·소켓 | `axiom-networking` |
| 키체인·서명·자격 증명·프롬프트 인젝션 | `axiom-security` |
| 위젯·Live Activity·Siri·App Intent·인앱 결제 | `axiom-integration` |
| 카메라·사진·오디오·햅틱 | `axiom-media` |
| 위치·지도·지오펜스 | `axiom-location` |
| HealthKit·워크아웃 | `axiom-health` |
| Apple 공식 문서나 컴파일러 진단의 근거 | `axiom-apple-docs` |
| Xcode를 MCP로 제어 | `axiom-xcode-mcp` |
| **코드 리뷰** (diff·PR 검토, 아키텍처 판정) | 변경 성격에 맞는 auditor — SwiftUI 구조/상태 소유권은 `axiom-swiftui`(`skills/swiftui-architecture-auditor.md`), 접근성은 `axiom-accessibility`, 테스트는 `axiom-testing`, 빌드·툴링은 `axiom-build`, UIKit 브리징은 `axiom-uikit` |
| 출시·심사·TestFlight 대응 | `axiom-shipping` |

**코드 리뷰 규칙**: 리뷰를 시작하면 먼저 리뷰 대상 파일의 성격을 판정하고, 위 표에서 해당하는 `.agents/skills/<skill>/skills/*-auditor.md` 를 **읽은 뒤** 그 절차대로 검토한다. auditor 파일을 로드하지 않은 리뷰는 리뷰로 인정하지 않는다. 리뷰 결과에는 어떤 스킬을 로드했는지 한 줄로 적는다.

프로젝트 전용 검증은 별도 규칙을 따른다.
| 작업 | 검증 스킬 |
|------|-----------|
| 온보딩 흐름 변경 | `verify-onboarding` (드라이브 + 증거) |
| 알림 스케줄·재조정 로직 변경 | `formal-scheduler` (TLA+ 모델 체크) |
| 빌드·테스트·커버리지 게이트 | `local-build` (preflight 포함) |
| 에뮬레이터와 앱 실행 | `local-dev` |

## 화면 증거 수집 규칙

화면 동작을 영상으로 남기는 검증은 `scripts/record-proof.sh`만 쓴다. `simctl io ... recordVideo`를 직접 부르지 않는다.

```text
scripts/record-proof.sh start --slot <name> --label "<what>" [--seconds N]
scripts/record-proof.sh stop  --slot <name>
scripts/record-proof.sh frames --slot <name> --at 1,2,3
scripts/record-proof.sh burst --slot <name> --count 20
scripts/record-proof.sh status | reap
```

- 슬롯 하나 = 시뮬레이터 하나 = recorder 하나. 같은 슬롯을 두 번 잡으면 보유자 PID를 알려주고 거절한다.
- `stop`은 SIGINT 후 **duration을 검사**해서 실제로 확정된 영상만 통과시키고 `manifest.txt`(sha256, duration, fps, bytes)를 남긴다. 매니페스트가 없는 영상은 증거로 인정하지 않는다.
- `local-build.sh`의 preflight가 recorder 위생을 검사한다. 락 없이 돌아가는 recorder가 있으면 경고가 기록되고, 두 개 이상이면 실패한다.
- `Resource busy`는 "오래된 상태"가 아니라 **살아 있는 recorder의 증거**다. `status`로 PID를 찾아 `stop`하라.

## Deep Dives

프로젝트 지식 베이스: @docs/INDEX.md

**탐색 규칙**: 아래 작업을 시작하기 전에 INDEX.md의 해당 카테고리 섹션을 먼저 읽고, 필요한 문서를 `[[wikilink]]` 로 따라가라.

| 작업 유형 | INDEX 카테고리 |
|-----------|----------------|
| 데이터 모델·도메인 변경 | 🏠 도메인 규칙 |
| 아키텍처·코드 구조 파악 | 🏗 소프트웨어 아키텍처 |
| 빌드·배포·CI | 🚀 인프라·배포 |
| Firebase·Firestore 작업 | 🔥 Firebase·Firestore |
| 빌드 오류·이상 동작 디버깅 | ⚠️ 함정·디버깅 |

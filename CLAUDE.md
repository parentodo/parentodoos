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

**금지 용어**: `template`, `todoSet`, `set` (도메인 맥락에서)

## Project Structure

모노레포: `docs/` (기획), `scripts/` (CI), `parentodo-ios/` (iOS), `parentodo-web/` (Web)

## Firebase 배포

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: `firebase deploy --only firestore:parentodo-dev` (❌ `firestore:rules`는 default DB만 배포)
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [`docs/known-traps.md`](docs/known-traps.md))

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

## CI/CD (로컬 빌드 머신)

| 브랜치 | 트리거 | 배포 대상 |
|--------|--------|-----------|
| `dev/build` | launchd 1분 폴링 | TestFlight dev (`com.2pac.parentodo.dev`) |
| `prod/build` | 수동 `git pull` | TestFlight prod → App Store |

최초 설정: `make setup` / 상세: [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md)

### Make 타깃

| 명령 | 용도 |
|------|------|
| `make setup` | git hooks + launchd 폴러 + Fastlane 의존성 설치 (1회) |
| `make uninstall-poller` | launchd 폴러 제거 |

빌드/테스트는 Make 타깃이 아님 — `./scripts/local-build.sh` 또는 `./scripts/local-dev.sh` 직접 호출.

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

## Deep Dives

| Document | Description |
| --- | --- |
| [`docs/ai-agent-rules.md`](docs/ai-agent-rules.md) | Git 규약, 멀티 에이전트 규칙, 위임 경계, worktree 규칙 |
| [`docs/known-traps.md`](docs/known-traps.md) | XcodeGen, Firebase, SwiftUI, Firestore 함정 모음 |
| [`docs/figma-validation-protocol.md`](docs/figma-validation-protocol.md) | Figma ↔ 구현 비교 절차, AXe/simctl 도구 |
| [`docs/parentodo-master-document.md`](docs/parentodo-master-document.md) | 마스터 문서 (데이터 모델, Firestore 스키마, 도메인 규칙) |
| [`docs/service-overview.md`](docs/service-overview.md) | 서비스 개요 (Figma 디자인 기반) |
| [`docs/software-architecture.md`](docs/software-architecture.md) | Firestore 접근 패턴, 인증 아키텍처 |
| [`docs/user-state-diagram.md`](docs/user-state-diagram.md) | 인증/네비게이션 상태 다이어그램 |
| [`docs/family-invite-flow.md`](docs/family-invite-flow.md) | 가족 초대 플로우 (딥링크, 코드 생성, 권한) |
| [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md) | iOS 배포 파이프라인 (빌드→설치) |
| [`docs/env-setup-guide.md`](docs/env-setup-guide.md) | CI/CD 환경 변수 설정 가이드 (.env) |
| [`docs/simulator-debugging.md`](docs/simulator-debugging.md) | 시뮬레이터 디버깅 (xclog, CrashLogger, 딥링크) |
| [`parentodo-ios/`](parentodo-ios/) | iOS 앱. `parentodo-ios/CLAUDE.md` 참조 |

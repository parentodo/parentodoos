# Known Traps (프로젝트 공유 지식)

실제 개발 중 발견된 함정들. 새 팀원이 동일한 실수를 반복하지 않도록 기록.

## XcodeGen

- **`type: folder` 금지** (asset catalog): `project.yml`에서 `.xcassets` 포함 디렉토리에 `type: folder`를 쓰면 `actool` 컴파일 대신 raw 복사 → 번들 깨짐 → `simctl install` "Missing bundle ID" 에러. 해결: bare path (`- Parentodo/Resources`)만 사용
- **Bundle ID는 base settings 필수**: `GENERATE_INFOPLIST_FILE: true`일 때 per-config override만으로는 `CFBundleIdentifier`가 생성 안 됨. `settings.base`에 `PRODUCT_BUNDLE_IDENTIFIER` 필수
- **Linter가 `bundleIdPrefix` 삭제**: hook/linter가 `project.yml`의 `bundleIdPrefix`를 자동 제거함. 이에 의존하지 말고 항상 명시적 bundle ID 사용

## Firebase / Crashlytics

- **Struct 프로퍼티 초기화 순서**: Swift struct의 프로퍼티 기본값은 `init()` **이전에** 실행됨. `FirebaseApp.configure()` 전에 `Firestore.firestore()` 호출 → crash. 반드시 `init()` 안에서 `configure()` 후 할당할 것

  ```swift
  // ❌ init() 전에 실행됨 → crash
  private let repo = UserRepository()
  // ✅ configure() 이후 할당
  private let repo: UserRepository
  init() { FirebaseApp.configure(); repo = UserRepository() }
  ```

- **Crashlytics 시작 크래시 사각지대**: Crashlytics는 다음 실행 시 리포트를 업로드. 매 실행마다 크래시하면 리포트가 영원히 전송 안 됨. 대안: TestFlight 피드백, Xcode Organizer Crashes, `~/Library/Logs/DiagnosticReports/`
- **dSYM 업로드 (SPM)**: `upload_symbols_to_crashlytics` Fastlane action은 CocoaPods 경로만 탐색. SPM에서는 DerivedData 내 `upload-symbols` 바이너리를 `sh()`로 직접 호출 필요. Debug config에서 `DEBUG_INFORMATION_FORMAT: dwarf-with-dsym` 명시 필수
- **CLI 캐시 함정**: Firebase CLI는 `~/.config/configstore/firebase-tools.json`의 `activeProjects`에 디렉토리→프로젝트 매핑을 캐시. cwd가 바뀌면 상위 디렉토리 매핑에 fallback되어 **다른 프로젝트에 배포**될 수 있음. 안전하게: `firebase deploy --project parentodo-4e4c6`

## SwiftUI

- **`.onChange` + UIViewRepresentable 신뢰 금지**: `UIViewRepresentable` Coordinator의 `Task`에서 `@Observable` 프로퍼티를 변경하면 `.onChange(of:)`가 안 발동할 수 있음. 네비게이션 등 중요 상태 변경은 같은 async 컨텍스트에서 직접 수행할 것
- **CrashLogger.debugLog() 유지**: auth/navigation 코드의 `CrashLogger.debugLog()` 호출을 커밋 시 제거하지 말 것. `#if DEBUG`로 릴리즈에서 제거됨. 시뮬레이터 디버깅에 필수
- **LazyVStack + sibling ForEach 간 요소 이동 시 stale label**: 하나의 `LazyVStack` 안에 **동일 도메인 타입**을 iterate하는 **sibling `ForEach` 2개 이상**이 있고, 소스 데이터가 바뀌면서 요소가 ForEach 간 이동할 경우 SwiftUI incremental diff가 깨져 일부 row의 body 재실행이 누락되거나 실행된 `Text` output commit이 누락됨 → UI label이 이전 값을 유지. 개별 row `.id()`, `Equatable`, `ForEach(id: \.composite)` 는 **모두 불충분**.

  ```swift
  // ❌ Todo가 rescheduleItems ↔ categoryItems 사이 이동 시 stale label 재현
  LazyVStack {
      ForEach(store.rescheduleItems) { TodoRow(todo: $0) }
      ForEach(categories) { category in
          ForEach(category.items) { TodoRow(todo: $0) }
      }
  }

  // ✅ 부모 컨테이너 전체를 revision 변경마다 nuke & rebuild
  LazyVStack { /* 동일 구조 */ }
  .id(store.todosRevision)  // store.objectsChanged 마다 증가시킬 것
  ```

  **발견 경위**: 2026-04-14 HomeView reschedule 후 label 미갱신 버그. `StatusView`/`ContentsView` audit 결과 sibling ForEach가 서로 다른 도메인 타입을 iterate하거나 LazyVStack 밖에 있어 재현 조건 성립 안 함 — 현 시점 `HomeView`만 취약.

## Notifications / Diff 기반 Reconciler

- **Firestore batch write → snapshot listener N회 방출 → instance churn 파괴 패턴**: Firestore batch write(N개 문서)는 snapshot listener에 N개의 개별 변경 이벤트를 순차 emit한다. SwiftUI `.onChange(of:)` 또는 `@Observable` 트래킹이 이에 반응해 객체를 재생성하면 N번의 재생성이 1초 이내에 연속 발생.

  이 패턴은 **"인스턴스 로컬 in-memory 상태 + 외부 큐 diff"** 구조의 reconciler를 파괴한다. 새 인스턴스는 빈 in-memory 상태로 시작 → diff 결과가 "외부에 있는 것을 모두 삭제 후 재등록"으로 계산됨 → 직전 인스턴스가 방금 등록한 항목을 즉시 삭제.

  **실제 사례** (`RescheduleCoordinator`, 2026-04-14): Guide batch shift 후 12개 todo가 한꺼번에 업데이트됨 → `todosRevision` 12회 bump → `.onChange` 콜백 12회 발화 → coordinator가 12회 재생성 → 각 인스턴스가 `removeAllPendingNotifications()` 호출 → 최종 pending notifications 0개.

  **수정 패턴**: diff reconciler의 in-memory 상태는 인스턴스 프로퍼티가 아닌 `@MainActor private static var`로 프로세스 전역에 유지.

  ```swift
  // ❌ 인스턴스 프로퍼티 — 재생성 시 초기화됨 → diff 파괴
  final class RescheduleCoordinator {
      private var hasPerformedLaunchCleanup = false
      private var scheduledIdentifiers: Set<String> = []
  }

  // ✅ static 프로퍼티 — 프로세스 수명 동안 유지
  final class RescheduleCoordinator {
      @MainActor private static var processLaunchCleanupDone = false
      @MainActor private static var scheduledIdentifiers: Set<String> = []

      // 테스트 격리용 리셋 헬퍼 (Swift Testing의 .serialized는 suite 간 race 못 막음)
      #if DEBUG
      @MainActor static func resetProcessLaunchCleanupForTesting() {
          processLaunchCleanupDone = false
          scheduledIdentifiers = []
      }
      #endif
  }
  ```

  **진단 방법**: `Documents/notif_debug.log`에 `removeAllPendingNotifications` / "launch cleanup" 로그가 연속으로 찍히고 그 횟수가 도메인 수치(todos 개수, 멤버 수)와 일치하면 이 패턴을 의심. "프로세스 N회 재시작" 가설보다 "1 프로세스 안에서 N회 트리거" 가설을 먼저 검증.

- **Swift Testing `.serialized`는 suite 내부만 직렬화**: static 상태를 공유하는 테스트는 `@Suite(.serialized)`로 충분히 격리되지 않음 (suite 경계를 넘어 병렬 실행됨). 반드시 각 테스트 시작 지점에 명시적 reset 헬퍼를 호출해야 한다. 또는 대상 코드가 static을 갖지 않도록 재설계.

## Scheduling / BriefingScheduler

- **Progressive exposure — shouldExpose 미연결 주의**: `BriefingScheduler.shouldExpose()`는 ≥21일 window todo를 exposure dates(시작/중간/끝)에만 브리핑에 포함시키는 필터다. `descriptors()` 안에서 반드시 호출해야 한다. 헬퍼만 정의하고 `descriptors()`에서 호출하지 않으면 모든 todo가 매일 노출됨 (2026-04-16 수정됨).

- **TrackClassifier 변경 시 테스트 연쇄 수정**: `TrackClassifier.classify()`의 라우팅 규칙을 변경하면 `TwoTrackReminderTests`의 기대값이 연쇄 변경된다. 특히 `nil taskType`, `guideId == nil` 케이스의 Track 결과를 검증하는 테스트가 5개 이상 존재.

## 테스트 패턴

- **필터 제거 시 기존 테스트 함께 수정**: 동작에서 필터(exclusion guard)를 제거하면, 해당 필터의 **제외 측(exclusion side)을 검증하던 기존 테스트가 실패**한다. 필터 제거 PR에는 반드시 (1) 관련 stale 테스트 업데이트, (2) "이제 포함된다"를 확인하는 regression test를 함께 포함해야 한다.

- **`Task.sleep`으로 MainActor Task 완료를 기다리지 않는다**: `Task.sleep(milliseconds: 300)`은 wall-clock 대기일 뿐, MainActor에 dispatch된 Task의 실행을 보장하지 않는다. `await Task.yield()` 반복으로 cooperative scheduler를 drain해야 한다.

## Guide 카탈로그 / 지역

- **가이드 목록은 기기 지역을 따른다**: `GuideLoader.loadAll()`은 번들 가이드를 `Locale.current.region`으로 거른다(`KoreanTemplates.swift`). US/KR/JP가 아닌 기기에서는 온보딩 가이드 목록이 비고, JP 기기에서는 일본 가이드만 보인다. 화면 비교 전에 시뮬레이터 지역을 확인한다. UI 테스트는 `-AppleLocale en_US` launch argument로 지역을 고정한다(`ParentodoUITests/LoginUITestBase.swift`).
- **지역별 가이드를 하드코딩한 테스트는 호스트 지역에서 깨진다**: 특정 `onboarding-guide-<id>`나 `contents-guide-card-<id>`를 찾는 테스트는 그 지역 가이드가 로드될 때만 통과한다.

## Siri / App Intents

- **`@AppIntent(.tool)`은 Xcode 27.3 SDK 전용이다**: `Sources/App/CaptureExactTodoToolIntent.swift`, `Sources/App/CaptureFuzzyTodoIntent.swift` 두 곳에서 쓴다. `@available(iOS 27.3, *)`는 런타임 가드일 뿐 컴파일을 막지 못하므로, 27.3 미만 툴체인에서는 그 속성 자체를 모른다. SDK를 올리는 것이 해법이고, 선언을 지우면 테스트 전용 심볼 검사(`parentodo-ios/scripts/detect-test-only-symbols.sh`)에 걸린다.

## Firestore 데이터 규칙

- **모든 문서에 타임스탬프 필수**: `created_at` (생성 시), `updated_at` (매 쓰기 시) — UserRepository, FamilyRepository 등 모든 Repository에 적용
- **단일 작성자 필드(single-writer field)**: 전용 쓰기 메서드가 있는 필드(예: ATT 동의 상태)는 범용 `createOrUpdate`에서 쓰기 금지. 초기 생성 시에만 설정, 이후는 전용 메서드만 사용
- **Invite 직접 조회 금지**: `family/{familyId}/invites`는 클라이언트 read가 거부된다. `lookupInvite`/`lookupInviteByShortCode`는 `lookupFamilyInvite` callable을 사용해야 하며, 프로덕션 요청에는 App Check와 인증 UID별 10분당 20회 한도가 적용된다.
- **Member destructive write 우회 금지**: archive/delete 계열 Member 필드는 active Parent의 일반 Firestore update로 바꿀 수 없다. `archiveMember`/`restoreMember` callable 또는 본인 Parent 탈퇴 경로를 사용해야 한다.
- **Operation peer acknowledgement 금지**: Family의 다른 active Parent라고 해서 다른 사용자의 queued operation을 acknowledge/reject할 수 없다. Rules는 `actor_uid`와 `actor_member_id`가 인증 사용자와 일치하는지 확인한다.
- **Family listener 세대 확인**: `FamilyDataStore`의 비동기 컨텍스트 로드 결과를 무조건 반영하지 않는다. Family ID·사용자 ID·generation을 확인하지 않으면 로그아웃/가족 전환 뒤 이전 listener가 새 세션의 Todo를 덮어쓸 수 있다.

## VSCode / SourceKit-LSP

- **SPM import 빨간 밑줄 (FirebaseCrashlytics 등)**: `Foundation`, `os.log` 같은 시스템 프레임워크는 정상인데 SPM 패키지만 빨간 줄이 표시되면 `xcode-build-server` 미설치가 원인. SourceKit-LSP는 인덱스 데이터(`--index-store-path`)만으로는 모듈 경로(`-I`, `-F` 플래그)를 알 수 없음 — Build Server Protocol(BSP) 브리지가 별도로 필요.

  **최초 1회 설정**:

  ```bash
  brew install xcode-build-server
  cd parentodo-ios
  xcode-build-server config -project Parentodo.xcodeproj -scheme Parentodo --build_root /path/to/parentodoos/parentodo-ios/.derivedData
  ```

  이후 VSCode 창 리로드 (`Cmd+Shift+P` → `Developer: Reload Window`). 생성된 `buildServer.json`은 커밋 대상.

- **빌드 전에는 인덱스가 없음**: `buildServer.json`이 있어도 한 번도 빌드하지 않은 상태면 인덱스 스토어가 비어 있음. `Cmd+Shift+B`로 먼저 빌드 후 창 리로드.

- **커스텀 DerivedData 경로**: 이 프로젝트는 DerivedData를 `parentodo-ios/.derivedData`에 저장. `.vscode/settings.json`의 `--index-store-path`도 이 경로를 가리킴. 기본 경로(`~/Library/Developer/Xcode/DerivedData`)로 설정하면 동작 안 함.

## Serena (AI 코드 탐색 도구)

Serena는 sourcekit-lsp 기반으로 Swift 심볼을 의미론적으로 탐색하는 MCP 도구. 파일 전체를 읽는 대신 심볼 단위로 조회해 컨텍스트 토큰을 절약.

### 최초 설정 (신규 팀원)

1. **VS Code Swift 확장 설치** — `ext install sswg.swift-lang`
   `.swift` 파일을 열면 sourcekit-lsp가 자동 실행됨.

2. **프로젝트 설정 파일 확인** — 이미 커밋되어 있음:
   `parentodo-ios/.serena/project.yml` (`languages: [swift]`)

3. **Serena 글로벌 설정에 프로젝트 등록**:

   ```bash
   # Serena가 처음 실행될 때 자동 등록됨. 수동 등록 시:
   # ~/.serena/serena_config.yml의 projects 목록에 추가
   # - /Users/<이름>/parentodoos/parentodo-ios
   ```

4. **세션 시작마다 프로젝트 활성화** — Serena는 세션 재시작 시 상태를 잃음:

   ```text
   activate_project parentodo-ios
   ```

### 함정

- **루트 디렉토리(`parentodoos`)가 아닌 `parentodo-ios`가 Swift 프로젝트 루트**: sourcekit-lsp가 `.xcodeproj`를 찾으려면 iOS 서브디렉토리를 기준으로 실행되어야 함
- **VS Code에 Swift 파일이 열려 있어야 sourcekit-lsp가 실행됨**: Serena를 쓰기 전에 `.swift` 파일을 먼저 열 것. `pgrep sourcekit-lsp`로 확인
- **소규모 조회에는 Serena가 비효율**: Serena의 도구 정의가 ~7k 토큰을 소비. 1~2개 파일 조회는 Grep/Read가 더 저렴. 여러 파일에 걸친 심볼 추적(리팩토링, 콜 체인 분석)에서 본전을 뽑음
- **"Describing Package: failed" 에러는 무시**: Swift 확장이 `swift package describe`를 시도하지만 이 프로젝트는 Xcode 프로젝트라 실패. sourcekit-lsp는 정상 실행됨

## Git Worktree (iOS 빌드)

`parentodo-ios/GoogleService-Info-dev.plist`와 `GoogleService-Info-prod.plist`는 git이 추적하므로 새 worktree에도 있다. git에서 제외된 파일은 `parentodo-ios/Parentodo/Resources/GoogleService-Info.plist` 하나다. `scripts/build/local-build.sh`(머지 게이트의 `--gate` 포함)는 xcodegen 전에 같은 체크아웃의 dev plist에서 이 파일을 복사한다(`scripts/AGENTS.md`). local-build를 거치지 않고 빌드할 때만 아래 순서를 직접 따른다:

```bash
# 1. Resources/ plist를 같은 체크아웃의 dev plist에서 먼저 복사 (아래 "xcodegen 순서" 함정 참조)
cp parentodo-ios/GoogleService-Info-dev.plist parentodo-ios/Parentodo/Resources/GoogleService-Info.plist
# 2. xcodegen (plist이 번들 리소스로 등록되도록)
cd parentodo-ios && xcodegen generate
# 3. 빌드 (CODE_SIGNING_ALLOWED=NO 사용 금지 — Google Sign-In 키체인 접근 불가)
```

- **xcodegen 순서 함정 (SIGABRT)**: `project.yml`의 pre-build script가 `$CONFIGURATION`에 따라 `GoogleService-Info-dev.plist`를 `Parentodo/Resources/GoogleService-Info.plist`로 복사한다. 그런데 xcodegen은 `Parentodo/Resources/`를 **generate 시점**에 스캔하므로, Resources/plist가 아직 없는 상태(신규 worktree 첫 빌드 전)에서 `xcodegen generate`를 실행하면 plist가 xcodeproj의 리소스 목록에서 누락됨 → 빌드는 성공하지만 런타임 `FIRApp.configure()`에서 SIGABRT (bundle에 plist 없음). 위 순서대로 Resources/plist를 먼저 복사하거나, 첫 빌드 후 `xcodegen generate`를 다시 실행해 두 번째 빌드부터 정상.

- **`.worktrees/` gitlink 함정**: `.worktrees/`는 이미 `.gitignore`에 등록되어 있지만, 활성 worktree 디렉토리 안에서 `git add -A`를 실행하면 해당 `.worktrees/<name>/`이 mode 160000 gitlink(submodule-like 엔트리)로 staging된다. git이 경고는 출력하지만 커밋은 허용됨 — 그대로 push하면 다른 clone/pull 시 subrepo 에러. **복구**: `git rm --cached .worktrees/<name>` 후 후속 커밋. `.gitignore` 항목이 있어도 이미 tracked된 경로에는 적용되지 않으므로 명시적 un-track 필요.

## Claude Code 훅

- **Stop 훅 재진입 무한 루프**: Stop 훅에서 `claude -p`를 호출하면 자식 프로세스가 새 세션을 열고 다시 Stop 훅을 발화 → 무한 루프. 반드시 `VAULT_SYNC_IN_PROGRESS=1` 환경변수 가드를 스크립트 첫 줄에 추가하고, `claude -p` 호출 전 `export VAULT_SYNC_IN_PROGRESS=1`로 설정할 것.
- **`claude -p` 파일 쓰기 조용히 실패**: `claude -p`는 기본 권한(default permissions)으로 실행되어 `Write`/`Edit` 도구가 비활성화됨. `--allowedTools "Write,Edit,Read,Bash"` 플래그 없이 vault 업데이트를 시도하면 오류 없이 아무것도 쓰지 않음. 스크립트에서 반드시 `--allowedTools` 명시 필요.

## OMC TeamCreate

- **단일-리더 불변성**: `TeamCreate`는 세션당 하나만 허용. 두 번째 호출 시 "A leader can only manage one team at a time" 에러. 진짜 병렬 2팀이 필요하면 별개 Claude Code 세션을 띄워야 함
- **Deferred tool 스키마 누락**: VSCode extension에서 `TeamCreate`를 직접 호출하면 `InputValidationError`. 반드시 `ToolSearch(query: "select:TeamCreate,TeamDelete,SendMessage,TaskOutput,TaskStop")` 로 스키마를 먼저 로드할 것
- **N=1 팀은 `Agent` 툴로 대체**: 워커 1명짜리 팀은 `Agent(subagent_type="executor", ...)` 보다 오버헤드(config 파일 생성 + shutdown protocol + TeamDelete)만 추가. 단일 작업에는 `Agent` 툴이 맞음
- **TeamCreate 수명주기 정리 필수**: 팀 종료 시 `shutdown_request` → `shutdown_response` 대기 → `TeamDelete` → orphan scan 순서를 지키지 않으면 `~/.claude/teams/`, `~/.claude/tasks/` 하위에 스테일 파일이 남음

## Ouroboros / OMC 플러그인

- **버전 업 후 `mcp.json` 수동 수정 필수**: Ouroboros v0.39.0부터 실행 방식이 로컬 바이너리(`~/.local/bin/ouroboros`)에서 `uvx ouroboros`로 변경됨. `omc update`로 플러그인 캐시를 갱신해도 `~/.claude/mcp.json`의 `command` 필드는 자동으로 바뀌지 않으므로 직접 `"uvx"`로 수정해야 MCP 서버가 기동됨.
- **`omc update`는 수동 호출**: OMC 업데이트 알림이 세션 시작 시 표시되지만 자동 적용되지 않음. 업데이트 후에는 Claude Code를 재시작해야 MCP 재연결이 이뤄짐.
- **MCP 서버 생존 확인(ping) 패턴**: MCP에 내장 ping은 없음. 아무 도구나 더미 파라미터로 호출해 응답 종류로 판단: 도메인 에러("Session not found" 등) = 서버 정상, 트랜스포트 에러(`ECONNREFUSED`, `JSON-RPC method not found`) = 서버 장애. `PostToolUseFailure` 훅은 의도적 probe 에러와 실제 장애를 구분 못 하므로 에러 메시지 내용을 직접 확인할 것.

## Related
- [[policies/operations/build-traps]]
- [[policies/operations/simulator-debugging]]

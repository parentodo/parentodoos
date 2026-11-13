# Parentodo iOS

육아 할 일 관리 앱 — iOS 클라이언트

## Firebase

- **프로젝트 콘솔**: https://console.firebase.google.com/u/0/project/parentodo-4e4c6/overview
- **프로젝트 ID**: parentodo-4e4c6
- Firestore 연동 완료 (Auth, Family, Todo, User, Geo Repository)
- **Firebase 설정 파일**: 빌드 시 `$CONFIGURATION`에 따라 자동 복사
  - Debug → `GoogleService-Info-dev.plist` (`com.2pac.parentodo.dev`)
  - Release → `GoogleService-Info-prod.plist` (`com.2pac.parentodo.prod`)

## 수동 배포 파이프라인

로컬 맥북이 빌드 머신. Fastlane 기반.

|브랜치|명령|배포|
|---|---|---|
|`dev/build`|루트 `./scripts/release/tf-deploy.sh`|앱·Functions 전체 검증 후 Firebase dev + TestFlight dev|
|`prod/build`|`bundle exec fastlane release`|TestFlight prod → App Store|

`local-build.sh`는 로컬 검증 전용이며 TestFlight 또는 Firebase 원격 배포를 수행하지 않는다.

### 환경 변수 (`parentodo-ios/.env`, gitignore됨)

```bash
MATCH_GIT_URL=git@github.com:your-org/parentodo-cert.git
MATCH_PASSWORD=xxxx
APP_STORE_CONNECT_API_KEY_ID=XXXXXXXXXX
APP_STORE_CONNECT_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
APP_STORE_CONNECT_API_KEY_CONTENT="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"
DEVELOPMENT_TEAM=XXXXXXXXXX
APPLE_ID=your@email.com
```

### Fastlane 파일

| 파일 | 역할 |
|------|------|
| `fastlane/Fastfile` | `lane :dev`, `lane :release` 정의 |
| `fastlane/Matchfile` | 인증서/프로파일 저장소 설정 |
| `fastlane/Appfile` | 번들 ID, Apple ID |
| `Gemfile` | Ruby 의존성 (fastlane) |

### 최초 설정 (1회)

```bash
# 루트에서
make setup

# iOS 디렉토리에서
bundle exec fastlane match init      # 인증서 저장소 초기화
bundle exec fastlane match appstore  # 양쪽 앱 인증서/프로파일 생성
```

상세 내용 → [`docs/policies/operations/ios-distribution-pipeline.md`](../docs/policies/operations/ios-distribution-pipeline.md)

## 빌드 & 실행

```bash
# 프로젝트 생성 (project.yml → .xcodeproj)
cd parentodo-ios
xcodegen generate

# 시뮬레이터용 빌드
xcodebuild -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  build

# 시뮬레이터에서 실행
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null; \
xcodebuild -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  build && \
xcrun simctl install booted \
  ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app && \
xcrun simctl launch booted com.2pac.parentodo.dev
```

## 아키텍처 (MVVM + Repository)

### 레이어 구조 및 의존성 흐름

```
Views → ViewModels → Repositories → Firebase
              ↑
    Models (도메인 타입) / Store (앱 상태)
```

### 레이어별 디렉토리 및 규칙

| 레이어 | 경로 | 허용 import | 금지 import | 네이밍 |
|-------|------|------------|------------|-------|
| **Models** | `Sources/Models/` | Foundation | SwiftUI, UIKit, Firebase | 자유 |
| **Store** | `Sources/Store/` | Foundation, Observation | SwiftUI, UIKit, Firebase | 자유 |
| **Repositories** | `Sources/Repositories/` | Foundation, FirebaseFirestore | SwiftUI, UIKit | 자유 |
| **ViewModels** | `Sources/ViewModels/` | Foundation, Observation | SwiftUI, UIKit, Firebase | `*ViewModel.swift` |
| **Views** | `Sources/Views/` | SwiftUI, Foundation | Firebase (직접) | 자유 |
| **App** | `Sources/App/` | 모두 허용 (DI 루트) | — | 자유 |

### 핵심 패턴

- `@Observable` 사용 (`ObservableObject`/`@Published` 금지)
- Views: `@State`(뷰 소유), `@Environment`(앱 전역), `@Bindable`(바인딩 필요), `let`(읽기만)
- 비동기: State-as-Bridge 패턴 (UI 상태 변경은 동기, async 작업은 Task에서)

### ⛔ 절대 금지 패턴 (빌드 체크 미적용 — AI가 스스로 지켜야 함)

아래 두 패턴은 빌드 단계에서 자동으로 잡히지 않는다.
**AI가 코드를 생성하거나 수정할 때 반드시 직접 검사하고 준수해야 한다. 예외는 없다.**

---

#### ❌ FORBIDDEN: View/ViewModel에서 Repository 직접 인스턴스화

View나 ViewModel에서 `XxxRepository()`를 직접 생성하지 않는다.
이 패턴은 **빌드 단계에서 자동으로 잡힌다** (`VIEW_NO_REPOSITORY_INSTANTIATION`, `VIEWMODEL_NO_REPOSITORY_INSTANTIATION`).

```swift
// ❌ 절대 금지 — View 또는 ViewModel에서 Repository 직접 생성
struct ContentsView: View {
    let repo = TodoRepository()    // ← 금지
}

@Observable final class HomeViewModel {
    let repo = TodoRepository()    // ← 금지 (init 내부도 포함)
}

// ✅ 올바른 방법 — 프로토콜로 주입
@Observable final class HomeViewModel {
    init(todoRepo: TodoRepositoryProtocol) { ... }  // 프로토콜 주입
}

// DI 루트 (Sources/App/)에서만 구체 타입 생성
HomeViewModel(todoRepo: TodoRepository())
```

**원칙**: `XxxRepository()`는 오직 `Sources/App/` (DI 루트)에서만 사용한다.

---

#### ❌ FORBIDDEN: 프로토콜 → 구체 Repository 다운캐스트

`repo as? TodoRepository` 패턴은 프로토콜이 필요한 메서드를 누락했다는 신호다.
이 패턴은 **빌드 단계에서 자동으로 잡힌다** (`MODEL_NO_REPOSITORY_DOWNCAST`).

```swift
// ❌ 절대 금지 — 프로토콜을 구체 타입으로 다운캐스트
if let concrete = todoRepo as? TodoRepository {  // ← 금지
    concrete.specialMethod()
}

// ✅ 올바른 방법 — 필요한 메서드를 프로토콜에 추가
protocol TodoRepositoryProtocol {
    func specialMethod() async throws  // 프로토콜에 추가
}
```

**원칙**: 구체 타입에만 있는 메서드가 필요하다면 프로토콜이 불완전한 것이다. 프로토콜에 추가하라.

---

#### ❌ FORBIDDEN: View body 안에 비즈니스 로직

View의 `body` 프로퍼티는 **오직 UI 선언만** 포함해야 한다.
데이터 변환, 필터링, 정렬, 계산이 `body` 안에 있으면 **즉시 ViewModel로 이동시켜라.**

```swift
// ❌ 절대 금지 — body 안에서 데이터를 변환하는 모든 코드
var body: some View {
    let sorted = items.sorted { $0.date < $1.date }        // ← 금지
    let filtered = items.filter { !$0.isCompleted }        // ← 금지
    let total = items.reduce(0) { $0 + $1.count }          // ← 금지
    let formatter = DateFormatter()                        // ← 금지
    let displayName = user.firstName + " " + user.lastName // ← 금지

    return List(sorted) { ... }
}

// ✅ 올바른 방법 — 모든 데이터 변환은 ViewModel의 프로퍼티로
@Observable final class TodoListViewModel {
    var items: [TodoItem] = []
    var sortedItems: [TodoItem] { items.sorted { $0.date < $1.date } }
    var activeItems: [TodoItem] { items.filter { !$0.isCompleted } }
}

var body: some View {
    List(viewModel.sortedItems) { ... }  // body는 UI만
}
```

**원칙**: `body` 안에 `let`/`var` 선언이 있으면 그 즉시 ViewModel로 추출 대상이다.

---

#### ❌ FORBIDDEN: ViewModel 안에서 다른 ViewModel을 직접 생성

ViewModel은 다른 ViewModel을 `init` 안에서 직접 인스턴스화하지 않는다.
이는 의존성을 숨기고, 테스트를 불가능하게 만들며, 레이어 구조를 붕괴시킨다.

```swift
// ❌ 절대 금지 — ViewModel이 다른 ViewModel을 직접 생성
@Observable final class HomeViewModel {
    let filterVM = FilterViewModel()          // ← 금지
    let statsVM = StatusViewModel()           // ← 금지
    let detailVM = TodoDetailViewModel()      // ← 금지
}

// ✅ 올바른 방법 1 — 상위 레이어(View 또는 App)에서 주입
struct HomeView: View {
    let viewModel: HomeViewModel
    let filterViewModel: FilterViewModel  // 상위에서 주입

    var body: some View {
        FilterView(viewModel: filterViewModel)
    }
}

// ✅ 올바른 방법 2 — 공통 상태는 @Observable 모델로 분리 후 양쪽에 주입
@Observable final class HomeViewModel {
    var filter: FilterState = FilterState()  // 공유 상태는 값 타입으로
}
```

**원칙**: ViewModel의 `init` 파라미터에는 Repository(프로토콜), 공유 상태 모델만 허용된다.
다른 ViewModel 타입이 `init` 파라미터나 프로퍼티에 등장하면 설계를 재검토하라.

---

#### ❌ FORBIDDEN: Models/에서 `AnyObject?` / `Any?`로 저장된 cancellable 핸들

Firestore snapshot listener, Combine subscription, Timer 등 **cancellable 리소스**를
`AnyObject?` / `Any?`로 저장하면 타입 시스템이 `.cancel()` 호출을 추적할 수 없다.
그 결과 cleanup 누락 → gRPC 채널이 계속 살아 있어 **테스트 프로세스 종료 실패**
(증상: 모든 테스트 pass 후 300s xcodebuild timeout). 실제로 발생했던 사건임.

```swift
// ❌ 절대 금지 — 타입 지운 핸들은 cleanup 추적 불가
@Observable @MainActor
final class FamilyDataStore {
    private var todosListenerHandle: AnyObject?   // ← 금지
    // deinit 없어도 컴파일됨 → 누수

    func loadIfNeeded(...) {
        todosListenerHandle = todoRepo.listenToTodos(...)  // 반환 타입도 AnyObject?
    }
}

// ✅ 올바른 방법 — Firebase-free 타입드 프로토콜 + 강제 cleanup
// (1) Sources/Models/ListenerHandle.swift
protocol ListenerHandle: AnyObject {
    func cancel()
}

// (2) Sources/Repositories/TodoRepository.swift — Firebase 래퍼
final class FirestoreListenerHandle: ListenerHandle {
    private var registration: ListenerRegistration?
    init(_ registration: ListenerRegistration) { self.registration = registration }
    func cancel() { registration?.remove(); registration = nil }
    deinit { registration?.remove() }
}

// (3) Protocol 반환 타입은 타입드 ListenerHandle?
func listenToTodos(...) -> ListenerHandle? {
    return FirestoreListenerHandle(db.collection(...).addSnapshotListener {...})
}

// (4) Models에서 타입드 저장 + 필수 deinit cleanup
@Observable @MainActor
final class FamilyDataStore {
    nonisolated private var todosListenerHandle: ListenerHandle?  // nonisolated: deinit 접근용
    deinit { todosListenerHandle?.cancel() }  // ← 필수
}
```

**자동 검사 규칙** (빌드 시 강제):

| Rule ID | 검사 내용 |
|---------|----------|
| `MODEL_NO_UNTYPED_HANDLE` | Models/에서 `AnyObject?`/`Any?` 저장 프로퍼티 이름이 `*Handle`, `*Listener`, `*Registration`, `*Subscription`, `*Cancellable` 패턴이면 fail |
| `HANDLE_REQUIRES_DEINIT_CLEANUP` | `ListenerHandle?`을 저장하는 class/actor에 `deinit`가 없거나 `deinit` 안에서 `.cancel()` 호출이 없으면 fail |
| `REPOSITORY_LISTEN_FUNC_RETURN_TYPE` | Repository에서 이름이 `listen*`로 시작하는 func의 반환 타입이 `ListenerHandle?`이 아니면 fail |

**런타임 방어**: `ParentodoTests/Integration/FirestoreShutdownObserver.swift`가
`testBundleDidFinish`에서 `EmulatorSetup.shutdown()` 완료를 최대 30초 기다린다.
기본 모드에서는 테스트 bundle이 이미 끝난 뒤 warning을 남기고 `_exit(0)`로 종료해
XCTest 0-test retry loop를 막는다. shutdown 지연을 fatal diagnostic으로 다룰 때만
`PARENTODO_STRICT_FIRESTORE_SHUTDOWN=1`을 설정한다.

---

### Custom Todo 데이터 계약

Guide에 연결되지 않은 사용자 직접 생성 할일의 필드 규칙:

| 필드 | 값 | 이유 |
|------|----|------|
| `guideId` | `nil` 또는 GuideRecord ID | Guide 미연결 시 nil, 연결 시 해당 ID |
| `guideItemId` | `nil` | 번들 GuideItem이 아닌 사용자 생성 |
| `scheduleRule` | `nil` | anchor 기반 재계산 없음 |
| `taskType` | `nil` | 미분류 → TrackClassifier가 Track 2로 라우팅 |

- **Firestore 저장**: 다중 자녀 선택 시 `WriteBatch`로 단일 원자 write.
- **TrackClassifier**: `guideId == nil` 또는 `taskType == nil`이면 Track 2 (Briefing)로 라우팅.
- **ScheduleShiftService**: `guideId`만으로 체인에 포함 — `scheduleRule` 미참조.
- **@Environment 금지**: `NewEditView`는 단일 `FamilyDataStore` 경로만 사용 (ViewModel init 주입).

---

### 빌드 시 강제 검사

매 빌드마다 실행된다. `[Lint] SwiftLint`와 `[Arch] Detect Test-Only Symbols`는 입력이 마지막 통과 이후 바뀌지 않았으면 `parentodo-ios/scripts/gate-stamp.sh`가 검사 본체를 건너뛴다. 디렉터리를 `inputFiles`로 선언하면 파일 내용을 수정해도 디렉터리 mtime이 변하지 않아 Xcode의 의존성 분석이 페이즈를 건너뛰므로, 두 페이즈는 `basedOnDependencyAnalysis: false`로 매번 실행되고 신선도 판단은 스크립트가 한다.

1. **`[Arch] Enforce Layer Boundaries (SwiftSyntax)`** — `ArchitectureRules/` Swift Package
   - SwiftSyntax AST 분석 기반 (grep이 아님) → 결정론적 보장
   - 레이어 경계 위반 시 `[ARCH:RULE_ID]` 에러 + 구체적 수정 방법 출력
   - 검사기 바이너리는 소스 내용 해시별로 `~/Library/Caches/parentodo-architecture-rules/<hash>/`에 캐시된다. 그래서 처음 빌드하는 워크트리도 SwiftSyntax를 다시 컴파일하지 않는다
   - 규칙 수정: 스키마는 `ArchitectureRules/Sources/architecture-check/LayerRule.swift`, 레이어별 적용은 `LayerConfig+Presentation.swift` / `LayerConfig+Data.swift`, 검사 술어는 `Rules/*Rules.swift`
   - **자동 검사 규칙 목록**:
     | Rule ID | 대상 레이어 | 설명 |
     |---------|------------|------|
     | `VIEW_NO_FIREBASE` | Views | Firebase 직접 import 금지 |
     | `VIEW_MUST_BE_STRUCT` | Views | View는 반드시 struct |
     | `VIEW_NO_REPOSITORY_INSTANTIATION` | Views | `XxxRepository()` 직접 생성 금지 |
     | `VIEWMODEL_NO_SWIFTUI` | ViewModels | SwiftUI import 금지 |
     | `VIEWMODEL_NO_UIKIT` | ViewModels | UIKit import 금지 |
     | `VIEWMODEL_NO_FIREBASE` | ViewModels | Firebase import 금지 |
     | `VIEWMODEL_MUST_USE_OBSERVABLE` | ViewModels | `@Observable` 필수 |
     | `VIEWMODEL_NO_VIEW_BODY` | ViewModels | `var body: some View` 금지 |
     | `VIEWMODEL_NAMING` | ViewModels | 파일명 `*ViewModel.swift` 필수 |
     | `VIEWMODEL_NO_REPOSITORY_INSTANTIATION` | ViewModels | `XxxRepository()` 직접 생성 금지 |
     | `MODEL_NO_SWIFTUI` | Models | SwiftUI import 금지 |
     | `MODEL_NO_UIKIT` | Models | UIKit import 금지 |
     | `MODEL_NO_FIREBASE` | Models | Firebase import 금지 |
     | `MODEL_NO_REPOSITORY_DOWNCAST` | Models | `as? XxxRepository` 다운캐스트 금지 |
     | `VIEW_NO_REPOSITORY_DOWNCAST` | Views | `as? XxxRepository` 다운캐스트 금지 |
     | `VIEWMODEL_NO_REPOSITORY_DOWNCAST` | ViewModels | `as? XxxRepository` 다운캐스트 금지 |
     | `MODEL_NO_UNTYPED_HANDLE` | Models | `AnyObject?`/`Any?` 타입으로 `*Handle`/`*Listener`/`*Registration`/`*Subscription`/`*Cancellable` 저장 금지 |
     | `HANDLE_REQUIRES_DEINIT_CLEANUP` | Models | `ListenerHandle?` 저장하면 `deinit`에서 `.cancel()` 호출 필수 |
     | `STORE_NO_SWIFTUI` | Store | SwiftUI import 금지 |
     | `STORE_NO_UIKIT` | Store | UIKit import 금지 |
     | `STORE_NO_FIREBASE` | Store | Firebase import 금지 |
     | `STORE_NO_UNTYPED_HANDLE` | Store | `AnyObject?`/`Any?` 핸들 저장 금지 |
     | `STORE_HANDLE_REQUIRES_DEINIT_CLEANUP` | Store | `ListenerHandle?` 저장 시 `deinit`에서 `.cancel()` 필수 |
     | `REPOSITORY_LISTEN_FUNC_RETURN_TYPE` | Repositories | `listen*` 함수는 `ListenerHandle?` 반환 필수 (`AnyObject?` 금지) |
     | `REPOSITORY_NO_SWIFTUI` | Repositories | SwiftUI import 금지 |
     | `REPOSITORY_NO_UIKIT` | Repositories | UIKit import 금지 |
     | `REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION` | Repositories | `runTransaction` 첫 인자는 `Self.make*` factory 호출만 허용 |
2. **`[Lint] SwiftLint`** — `.swiftlint.yml` (strict 모드)
   - 스타일/안전성 위반 시 `[LINT:RULE_NAME]` 에러 + 수정 방법 출력

새 레이어 디렉토리 추가 시 반드시 `xcodegen generate` 재실행.

## 테스트 구조

### Unit/Integration 분리 + MainActor/Firestore 데드락 회피

Firestore 싱글턴 상태가 unit test와 integration test 사이에서 공유되면 MainActor
데드락이 발생한다 (`../CLAUDE.md`의 "MainActor/Firebase 데드락" 경고 참조).
이를 피하기 위해 `scripts/local-build.sh`는 **세 개의 별도 xcodebuild 프로세스**로
테스트를 실행한다:

1. **Unit pass** — `-skip-testing:` 로 integration suite 모두 제외, coverage 측정
2. **Integration pass** — `-only-testing:` 로 integration suite만, coverage 측정,
   `-parallel-testing-enabled NO` **필수**
3. **UI pass** — `-only-testing:ParentodoUITests`, coverage 미측정

Integration suite는 하드코딩하지 않고 **네이밍 컨벤션 기반 자동 discovery**한다.

### ⚠️ `-parallel-testing-enabled NO` 제거 금지

Integration pass의 `-parallel-testing-enabled NO` 플래그는 **load-bearing**이다.
제거하면 `-enableCodeCoverage YES` 하에 테스트가 300초 watchdog timeout으로
행 걸린다.

**왜?** Swift Testing은 `@Suite` struct 를 **기본적으로 병렬 실행**한다.
`.serialized` trait은 suite **내부** 테스트만 직렬화할 뿐, suite들 끼리는
병렬로 돈다. 8개 integration suite가 동시에 Firestore emulator에 접근하면서
각각이 gRPC C-core 스레드를 스폰하면, LLVM 커버리지 instrumentation의
`__llvm_profile_lock` × Firestore 내부 shutdown lock 사이에서 락 경합이
발생해 ~5개 suite가 0.3s~300s 사이에 데드락 상태가 된다. 커버리지를 끄면
경합이 사라져 증상이 숨겨지지만, 이는 근본 치료가 아니다.

플래그 추가 후 full pipeline 22초 내로 수렴, `MIN_COVERAGE=80` 통과 확인
(2026-04-14). 관련 Memory: `project_coverage_split_tradeoff.md`.

### Firestore transaction actor-isolation 규칙

`TodoRepository`는 `@MainActor`이지만 Firestore `runTransaction` update block은
Firebase의 `com.google.firebase.firestore.transaction` background queue에서 실행된다.
Swift 6에서는 `@MainActor` 격리를 상속한 transaction closure가 그 queue에서 실행되면
`_swift_task_checkIsolatedSwift` / `dispatch_assert_queue` SIGTRAP으로 앱이 죽는다.

재발 방지 규칙:

- `runTransaction` block 안에서 `self`, instance helper, actor-isolated closure/property를
  직접 사용하지 않는다.
- block은 `nonisolated static` factory로 만들고, body 안에서는 static
  `*ForTransaction` helper만 호출한다.
- transaction에 필요한 `DocumentReference`, `CollectionReference`, scalar 값은 block
  생성 전에 캡처한다.
- Firebase callback 타입의 Sendable 한계 때문에 `nonisolated(unsafe)`가 필요하면,
  nonisolated static factory가 반환한 지역 `transactionBlock`에만 좁게 붙인다.
  actor isolation 오류를 숨기는 용도로 쓰지 않는다.
- batch update 테스트는 materialized Todo가 유효하도록 `window_start`와 `window_end`를
  함께 갱신한다. 입력 차단 테스트는 persistence 시작 전(preflight) reject를 선호한다.

### UI Auth/Onboarding 테스트 전제

`ParentodoUITests/LoginUITest.testFullOnboarding`은 Auth emulator, Firestore
emulator, simulator Keychain을 함께 사용한다. 재발 방지 규칙:

- 테스트 코드는 launch 전에 emulator Auth/Firestore를 reset하고
  `test@test.com / test1234` 계정을 seed한다. 수동 Auth seed를 전제로 두지 않는다.
- 시뮬레이터의 Unit, Integration, UI Auth pass는 `CODE_SIGN_IDENTITY=-`로 ad-hoc 서명한다.
  시뮬레이터에는 `DEVELOPMENT_TEAM`이나 Apple Development 인증서가 필요하지 않다.
  `CODE_SIGNING_ALLOWED=NO`는 Firebase Auth Keychain 접근 오류를 만들므로 사용하지 않는다.
- UI pass 직전 `xcrun simctl keychain <device> reset`을 best-effort로 실행한다.
  app launch의 `--resetAuth`는 앱 내부 sign-out이고, 손상/불일치한 simulator
  Keychain 자체를 복구하지는 못한다.
- XCUITest/AXe 조작은 label/좌표가 아니라 `accessibilityIdentifier`를 사용한다.
  AXe가 빈 tree를 반환하면 XCUITest `debugDescription`으로 앱 tree를 교차검증한다.

### 통합 테스트 네이밍 컨벤션 (자동화 전제)

아래 규칙을 어기면 `local-build.sh` 시작 시 **빌드가 즉시 실패**한다 (enforcement
가드 내장).

1. **모든 integration test는 `parentodo-ios/ParentodoTests/Integration/` 하위에 둔다.**
2. **최상위 선언은 `struct <이름>Tests` 또는 `class <이름>Tests`로 끝나야 한다.**
   (Swift Testing struct든 XCTest class든 무관. 접미사가 `Test`여도 허용.)
3. **Integration/ 폴더 밖의 테스트 파일은 `EmulatorSetup`, `useEmulator(` 등
   emulator helper를 참조하지 않는다.**

**예외**: `XCTestObservation`을 채택한 파일 (예: `FirestoreShutdownObserver.swift`)은
테스트 인프라로 간주되어 Integration/ 안에 있어도 `*Tests` 스위트 네이밍 요구에서
제외된다. 프로토콜 메서드 (`testBundleDidFinish` 등)의 `test*` prefix는 XCTest의
lifecycle hook이지 테스트 케이스가 아니기 때문.

**왜?** xcodebuild의 `-skip-testing` / `-only-testing`는 디렉토리가 아닌
`<TestTarget>/<TypeName>` 식별자로만 필터한다. 자동 discovery는 위 3개 규칙을
충족하는 파일만 안전하게 탐지할 수 있다. 컨벤션을 어긴 파일은 unit pass에
섞여 들어가 Firestore singleton 공유 → 데드락 → 300초 timeout이 재발한다.

**위반 시 수정 방법**:

- 테스트 함수가 있는데 `<이름>Tests` 구조체가 없으면 → 구조체를 만들고 안으로 옮긴다.
- Integration 테스트가 Integration/ 폴더 밖에 있으면 → `Integration/`으로 이동.
- 불가피하게 unit test에서 Firestore를 사용해야 한다면 → mock Repository로 대체.

## SwiftUI + UIKit 브리징 패턴

### UIViewRepresentable에서 onChange 신뢰 금지

`UIViewRepresentable`의 Coordinator에서 시작된 `Task`가 `@Observable` 저장 프로퍼티를 변경하면,
해당 변경을 감지하는 `.onChange(of: computedProperty)`가 **호출되지 않을 수 있음**.

```swift
// ❌ 위험 — onChange가 발화하지 않을 수 있음
AppleSignInButton {  // UIViewRepresentable
    Task {
        await viewModel.signIn()  // authResult 설정
        // .onChange(of: viewModel.isAuthenticated)에 의존 → 네비게이션 실패
    }
}
.onChange(of: viewModel.isAuthenticated) { _, isAuth in
    if isAuth { navigate() }  // 호출 안 됨!
}

// ✅ 안전 — 직접 네비게이션
AppleSignInButton {
    Task {
        await viewModel.signIn()
        if viewModel.isAuthenticated {
            navigate()  // 같은 async 컨텍스트에서 직접 실행
        }
    }
}
```

**원인**: UIViewRepresentable Coordinator의 클로저는 `makeCoordinator()` 시점에 캡처됨.
SwiftUI의 observation 그래프와 분리된 실행 컨텍스트에서 상태 변경이 발생하면,
렌더 사이클 간 값 전이가 coalesce되어 onChange가 변화를 감지하지 못함.

**적용 범위**:
- `UIViewRepresentable` + `@Observable` computed property + `.onChange` 조합 전체
- 일반 SwiftUI `Button`은 이 문제 없음 (렌더마다 클로저 재생성)
- 발견: Issue #45 (Apple Sign-In 재로그인 버그)

### ASAuthorizationController 수명 관리

`ASAuthorizationController`를 로컬 변수로 생성하면 `withCheckedThrowingContinuation` 클로저가
반환된 후 ARC가 해제할 수 있음. 반드시 프로퍼티로 유지할 것.

```swift
// ❌ 위험 — 컨트롤러가 delegate 콜백 전에 해제될 수 있음
func signIn() async throws -> ASAuthorization {
    let controller = ASAuthorizationController(...)
    return try await withCheckedThrowingContinuation { cont in
        controller.performRequests()  // controller는 로컬 → ARC 해제 가능
    }
}

// ✅ 안전 — 프로퍼티로 유지
private var activeController: ASAuthorizationController?

func signIn() async throws -> ASAuthorization {
    let controller = ASAuthorizationController(...)
    activeController = controller  // 강한 참조 유지
    return try await withCheckedThrowingContinuation { cont in
        controller.performRequests()
    }
}
```

## 기술 스택

| 항목 | 선택 |
|------|------|
| Firestore | Named DB (`parentodo-dev`/`parentodo-prod`). collectionGroup 쿼리 시 컴포짓 인덱스 필수 → [`docs/policies/architecture/software-architecture.md`](../docs/policies/architecture/software-architecture.md) |
| UI 프레임워크 | SwiftUI |
| 최소 지원 | iOS 17.0 |
| Swift 버전 | 6.0 |
| 프로젝트 생성 | XcodeGen (`project.yml`) |
| 상태 관리 | `@Observable` (Observation framework) |
| 데이터 | Firestore (named DB) + 번들 JSON (Guide 정의) |
| 빌드 자동화 | Fastlane (`fastlane/Fastfile`) |
| 코드 서명 | Fastlane Match (appstore type) |
| 개발 배포 | TestFlight (`com.2pac.parentodo.dev`) |
| 프로덕션 배포 | TestFlight (`com.2pac.parentodo.prod`) → App Store |

## 프로젝트 구조

```
Parentodo/Sources/
├── App/
│   ├── ParentodoApp.swift          # @main 엔트리 포인트
│   ├── RootView.swift              # 플로우 라우터 (splash→start→onboarding→tutorial→main)
│   ├── AppState.swift              # 앱 네비게이션 상태 (@Observable)
│   └── CrashLogger.swift           # 크래시 로깅 (Crashlytics 연동)
├── Models/
│   ├── ScheduleResolver.swift      # Guide 일정 resolve 로직
│   ├── ScheduleRule.swift          # 일정 규칙 정의
│   ├── ParentodoUser.swift         # 사용자 모델
│   ├── HardcodedData.swift         # 번들 Guide 정의 데이터
│   ├── DateSelection.swift         # Fuzzy Date 칩 → ResolvedWindow 변환 (순수 함수)
│   └── ...                         # AuthResult, CryptoExtensions, AttentionPolicy 등
├── Store/
│   ├── FamilyDataStore.swift       # 가족 데이터 스토어 (@Observable)
│   └── FamilyDataStore*.swift      # 리스너, 세션, 토글, 일정 시프트 확장
├── Repositories/
│   ├── AuthRepository.swift        # Firebase Auth
│   ├── FamilyRepository.swift      # 가족 CRUD (Firestore)
│   ├── TodoRepository.swift        # 할일 CRUD (Firestore)
│   ├── UserRepository.swift        # 사용자 CRUD (Firestore)
│   └── GeoRepository.swift         # 위치 기반 서비스
├── ViewModels/
│   ├── HomeViewModel.swift         # 홈 화면
│   ├── LoginViewModel.swift        # 로그인 (+ MagicLink 확장)
│   ├── OnboardingFlowViewModel.swift # 온보딩 플로우
│   ├── SettingViewModel.swift      # 설정
│   ├── StatusViewModel.swift       # 상태/통계
│   ├── InviteCodeEntryViewModel.swift # 초대 코드 입력
│   └── NewEditViewModel.swift      # 새 할일 생성 화면
└── Views/
    ├── Auth/                       # LoginView, AppleSignInCoordinator, ATTPromptView
    ├── Splash/                     # SplashView, StartView
    ├── Onboarding/                 # ChildCountView, ChildProfileView, GuideSelectionView
    ├── Tutorial/                   # TutorialView (4페이지 스와이프)
    ├── Main/                       # MainTabView, HomeView (시간 기반 할일 목록)
    ├── NewEdit/                    # NewEditView (할일 생성/수정), NewEditChips (SelectableChip)
    ├── Setting/                    # SettingView (가족, 뷰설정, 플랜)
    ├── Shared/                     # 공통 UI (BottomActionButton, FeltDoll, ImageAsset)
    ├── Status/                     # StatusView (진행률, 멤버별 통계)
    ├── Contents/                   # ContentsView (Guide 브라우징)
    └── Filter/                     # FilterView (멤버, 시간 카테고리 필터)
```

## 화면 플로우

```
Splash (2초) → Start → Onboarding
  ├── 1. 자녀 수 선택 (1~3명/쌍둥이)
  ├── 2. 자녀 프로필 입력 (반복)
  └── 3. 할일 세트 선택
→ Tutorial (4페이지) → Main (탭 바)
  ├── 홈 — 시간 카테고리별 할일 목록 (+새 할일, 필터)
  ├── 콘텐츠 — Guide 브라우징
  ├── 상태 — 진행률 & 통계
  └── 설정 — 가족, 표시, 플랜 관리
```

## Figma 디자인

- **파일**: https://www.figma.com/design/kl944gKRmxe30KATkLOQKy/2pac?node-id=1-3873

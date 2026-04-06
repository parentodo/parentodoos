# Parentodo iOS

육아 할 일 관리 앱 — iOS 클라이언트

## Firebase

- **프로젝트 콘솔**: https://console.firebase.google.com/u/0/project/parentodo-4e4c6/overview
- **프로젝트 ID**: parentodo-4e4c6
- Firestore 연동 완료 (Auth, Family, Todo, User, Geo Repository)
- **Firebase 설정 파일**: 빌드 시 `$CONFIGURATION`에 따라 자동 복사
  - Debug → `GoogleService-Info-dev.plist` (`com.2pac.parentodo.dev`)
  - Release → `GoogleService-Info-prod.plist` (`com.2pac.parentodo.prod`)

## 배포 파이프라인 (CI/CD)

로컬 맥북이 빌드 머신. Fastlane 기반.

| 브랜치 | 트리거 | 배포 |
|--------|--------|------|
| `dev/build` | launchd 1분 자동 폴링 → `parentodo-ios/` 변경 감지 시 | TestFlight dev (`com.2pac.parentodo.dev`) |
| `prod/build` | `git pull origin prod/build` 수동 | TestFlight prod (`com.2pac.parentodo.prod`) → App Store |

```bash
# 수동 실행
bundle exec fastlane dev      # dev 빌드 → TestFlight (com.2pac.parentodo.dev)
bundle exec fastlane release  # release 빌드 → TestFlight (com.2pac.parentodo.prod)
```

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

상세 내용 → [`docs/ios-distribution-pipeline.md`](../docs/ios-distribution-pipeline.md)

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
          Models (공통 도메인 타입)
```

### 레이어별 디렉토리 및 규칙

| 레이어 | 경로 | 허용 import | 금지 import | 네이밍 |
|-------|------|------------|------------|-------|
| **Models** | `Sources/Models/` | Foundation | SwiftUI, UIKit, Firebase | 자유 |
| **Repositories** | `Sources/Repositories/` | Foundation, FirebaseFirestore | SwiftUI, UIKit | `*Repository.swift` |
| **ViewModels** | `Sources/ViewModels/` | Foundation, Observation | SwiftUI, UIKit, Firebase | `*ViewModel.swift` |
| **Views** | `Sources/Views/` | SwiftUI, Foundation | Firebase (직접) | 자유 |
| **Navigation** | `Sources/Navigation/` | SwiftUI, Foundation | Firebase | 자유 |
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

### 빌드 시 강제 검사

매 빌드마다 두 페이즈가 자동 실행됨:

1. **`[Arch] Enforce Layer Boundaries (SwiftSyntax)`** — `ArchitectureRules/` Swift Package
   - SwiftSyntax AST 분석 기반 (grep이 아님) → 결정론적 보장
   - 레이어 경계 위반 시 `[ARCH:RULE_ID]` 에러 + 구체적 수정 방법 출력
   - 최초 실행 시 binary 빌드 (~2분), 이후 캐시된 binary 사용 (즉각)
   - 규칙 수정: `ArchitectureRules/Sources/architecture-check/LayerConfig.swift`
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
     | `REPOSITORY_NO_SWIFTUI` | Repositories | SwiftUI import 금지 |
     | `REPOSITORY_NO_UIKIT` | Repositories | UIKit import 금지 |
     | `REPOSITORY_NAMING` | Repositories | 파일명 `*Repository.swift` 필수 |
     | `NAVIGATION_NO_FIREBASE` | Navigation | Firebase import 금지 |
2. **`[Lint] SwiftLint`** — `.swiftlint.yml` (strict 모드)
   - 스타일/안전성 위반 시 `[LINT:RULE_NAME]` 에러 + 수정 방법 출력

새 레이어 디렉토리 추가 시 반드시 `xcodegen generate` 재실행.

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
| Firestore | Named DB (`parentodo-dev`/`parentodo-prod`). collectionGroup 쿼리 시 컴포짓 인덱스 필수 → [`docs/software-architecture.md`](../docs/software-architecture.md) |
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
│   └── CrashLogger.swift           # 크래시 로깅 (Crashlytics 연동)
├── Models/
│   ├── FamilyDataStore.swift       # 가족 데이터 스토어 (@Observable)
│   ├── ScheduleResolver.swift      # Guide 일정 resolve 로직
│   ├── ScheduleRule.swift          # 일정 규칙 정의
│   ├── ParentodoUser.swift         # 사용자 모델
│   ├── HardcodedData.swift         # 번들 Guide 정의 데이터
│   └── ...                         # AuthResult, CryptoExtensions, AttentionPolicy 등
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
│   └── InviteCodeEntryViewModel.swift # 초대 코드 입력
├── Navigation/
│   ├── AppState.swift              # 앱 네비게이션 상태 (@Observable)
│   ├── SharedComponents.swift      # 공통 UI 컴포넌트 (BottomActionButton 등)
│   ├── FeltDollViews.swift         # 펠트 인형 일러스트 컴포넌트
│   └── ImageAsset.swift            # 이미지 에셋 관리
└── Views/
    ├── Auth/                       # LoginView, AppleSignInCoordinator, ATTPromptView
    ├── Splash/                     # SplashView, StartView
    ├── Onboarding/                 # ChildCountView, ChildProfileView, GuideSelectionView
    ├── Tutorial/                   # TutorialView (4페이지 스와이프)
    ├── Main/                       # MainTabView, HomeView (시간 기반 할일 목록)
    ├── NewEdit/                    # NewEditView (할일 생성/수정)
    ├── Setting/                    # SettingView (가족, 뷰설정, 플랜)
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

# 시뮬레이터 디버깅 테크닉

[이전 문서](../../archive/superseded/2026-11-02/policies/operations/simulator-debugging.md)는 역사 자료다.

iOS 시뮬레이터에서 앱을 실행하면서 실시간 로그를 캡처하고 AI가 분석하는 디버깅 워크플로우.

## 도구

| 도구 | 용도 | 설치 |
|------|------|------|
| `CrashLogger.debugLog()` | DEBUG 빌드 전용 로그 (릴리즈에서 자동 제거) | 앱 내장 |
| `xclog` | 시뮬레이터 콘솔 로그를 JSON으로 캡처 | Axiom 플러그인 |
| `simctl` | 시뮬레이터 제어 (부팅, 설치, 딥링크) | Xcode 내장 |
| `AXe` | 시뮬레이터 UI 자동화 (탭, 스와이프, 입력) | `brew install cameroncooke/axe/axe` |

## 워크플로우

### 1. 로그 포인트 추가

주요 지점에 `CrashLogger.debugLog()`를 추가. `#if DEBUG` 내부에서만 실행되므로 프로덕션에 영향 없음.

```swift
// 화면 전환
CrashLogger.debugLog("[Nav] flow changed to \(appState.currentFlow)")

// 인증
CrashLogger.debugLog("[Auth] Google sign-in completed — auth=\(isAuthenticated)")

// 네트워크/DB
CrashLogger.debugLog("[Firestore] user created uid=\(uid)")
```

**네이밍 규칙**: `[카테고리] 메시지` 형식. 카테고리 예시: `Auth`, `Nav`, `Invite`, `Firestore`, `UI`.

### 2. 빌드 및 설치

```bash
cd parentodo-ios
xcodegen generate
xcodebuild -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -configuration Debug \
  -derivedDataPath /tmp/wt-operations \
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM=7PZY3LVVAR \
  CODE_SIGN_IDENTITY="Apple Development" \
  build

xcrun simctl boot "iPhone 17 Pro" 2>/dev/null
xcrun simctl install booted \
  /tmp/wt-operations/Build/Products/Debug-iphonesimulator/Parentodo.app
```

> **주의**: `CODE_SIGNING_ALLOWED=NO` 사용 금지. 키체인 접근이 차단되어 Google Sign-In 등 인증 기능이 동작하지 않음.

### 3. 로그 캡처

```bash
# 방법 1: xclog (앱 자동 실행 + 캡처)
xclog launch com.2pac.parentodo.dev --timeout 60s --max-lines 500

# 방법 2: 이미 실행 중인 앱의 로그 스트리밍
xcrun simctl spawn booted log stream \
  --predicate 'subsystem == "com.parentodo"' \
  --level debug --style compact
```

### 4. 딥링크 테스트

Safari나 이메일 없이 시뮬레이터에 직접 URL을 전송:

```bash
# 초대 링크 테스트
xcrun simctl openurl booted "https://parentodo-4e4c6.firebaseapp.com/dev/invite/TOKEN"

# 이메일 인증 링크 테스트
xcrun simctl openurl booted "https://parentodo-4e4c6.firebaseapp.com/__/auth/action?..."
```

### 5. AI 분석 루프

1. 로그 포인트를 추가하고 빌드
2. `xclog`로 앱 실행 + 로그 캡처
3. 시뮬레이터에서 유저가 직접 조작
4. 캡처된 로그를 Claude에게 전달 → 분석
5. 문제 발견 시 코드 수정 → 1번으로 반복

## 온보딩/Auth UI 테스트 안정화 체크리스트

온보딩 전체 플로우(`UserFlowUITests.testSignupOnboardingGuideThenTodoLifecycle`)는 Firebase Auth + Firestore
에뮬레이터와 iOS Keychain을 모두 사용한다. 다음 규칙을 어기면 `Send sign-in link`
또는 `Continue` 이후 화면이 안 넘어간 것처럼 보이지만, 실제로는 로그인 오류 상태에
머무른다.

1. **접근성 식별자로 조작한다.** AXe/XCUITest는 좌표가 아니라
   `login-send-link-button`, `login-password-fallback-button`,
   `login-password-continue-button`, `dual-next`, `onboarding-guide-next` 같은
   `accessibilityIdentifier`를 우선 사용한다. 좌표 탭은 접근성 트리가 비어 있는
   환경에서의 임시 수동 우회일 뿐, 검증 증거로 취급하지 않는다.
2. **UI Auth 패스는 simulator signing + Keychain reset이 필요하다.**
   Firebase Auth 세션은 Keychain에 저장된다. `CODE_SIGNING_ALLOWED=NO` 또는
   전체 UI Auth 패스를 no-signing 방식으로 돌리면 `Continue` 후
   `An error occurred when accessing the keychain...` 오류가 표시될 수 있다.
   `scripts/local-build.sh`는 UI pass 직전에 `simctl keychain ... reset`을 시도하고,
   UI pass만 `DEVELOPMENT_TEAM` + `CODE_SIGN_STYLE=Automatic`으로 실행한다.
3. **에뮬레이터 데이터 전제는 테스트가 소유한다.** `UserFlowUITests`는 launch 전에
   Auth/Firestore emulator를 REST API로 reset하고 `test@test.com / test1234` 계정을
   seed한다. 따라서 수동 curl seed를 테스트 전제조건으로 두지 않는다.
4. **SPM은 기존 checkout을 재사용한다.** 네트워크/서브모듈 지연을 피하려면
   로컬 반복 검증에서 `-clonedSourcePackagesDirPath /private/tmp/parentodo-derived/SourcePackages`
   와 `-skipPackageUpdates`를 함께 사용한다.
5. **디스크 여유 공간을 확인한다.** `.xcresult` 저장 중 `/tmp`가 부족하면 테스트가
   코드와 무관하게 실패한다. `df -h /tmp`로 확인하고 오래된
   `/private/tmp/parentodo-derived-*`를 정리한다.

대상 UI 테스트만 직접 재현해야 할 때는 먼저 별도 터미널에서 Auth와 Firestore 에뮬레이터를 시작하고 실행 상태를 유지한다.

```bash
firebase emulators:start --only auth,firestore --project parentodo-4e4c6
```

worktree마다 별도의 DerivedData 경로를 지정한다. 기본 테스트 경로는 `./scripts/local-build.sh`다.

```bash
cd parentodo-ios
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null || true
xcrun simctl keychain booted reset 2>/dev/null || true
HOME=/private/tmp/parentodo-home \
CLANG_MODULE_CACHE_PATH=/private/tmp/parentodo-clang-cache \
xcodebuild test -project Parentodo.xcodeproj -scheme Parentodo \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath /tmp/wt-operations \
  -clonedSourcePackagesDirPath /private/tmp/parentodo-derived/SourcePackages \
  -skipPackageUpdates \
  -only-testing:ParentodoUITests/UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_IDENTITY='Apple Development'
```

### AXe 트리가 비어 있을 때

AXe가 `describe-ui`에서 0-frame `AXApplication`만 반환하면 앱의
`accessibilityIdentifier`가 사라진 것이 아닐 수 있다. 같은 시뮬레이터에서 Safari 같은
기본 앱도 비어 있으면 AXe↔Simulator 접근성 브리지 문제로 분류한다. 이때는
XCUITest의 `app.debugDescription` 또는 xcresult attachment로 실제 AX tree를 확인하고,
AXe 결과만으로 앱 리팩토링 회귀를 단정하지 않는다.

## Firestore transaction + Swift actor 크래시 체크리스트

다음 크래시 시그니처는 Firestore transaction block이 Firebase background queue에서
실행되는데, 클로저가 `@MainActor` Repository 격리를 상속했다는 뜻이다.

- `EXC_BREAKPOINT (SIGTRAP)`
- Thread queue: `com.google.firebase.firestore.transaction`
- Stack: `_swift_task_checkIsolatedSwift` → `dispatch_assert_queue` →
  `TodoRepository.<transaction method>`

재발 방지 규칙:

1. **transaction block 안에서 `self`를 캡처하지 않는다.** `@MainActor` Repository의
   인스턴스 메서드/프로퍼티를 호출하면 Swift 6 런타임 executor assertion이 발생할 수
   있다.
2. **transaction body는 `nonisolated static` factory/helper로 분리한다.** block 생성
   전에 `DocumentReference`, `CollectionReference`, immutable scalar 값을 모두 캡처하고,
   block 안에서는 static pure helper만 호출한다.
3. **인코더/디코더도 transaction-safe helper를 사용한다.** Firestore snapshot → `Todo`
   변환, activity snapshot 생성, shift intent encode/decode는 `Self.*ForTransaction`
   형태의 static helper로 유지한다.
4. **`nonisolated(unsafe)`는 격리 우회가 아니라 SDK sendability 경계에만 제한한다.**
   Firebase `runTransaction` callback 타입이 non-Sendable이라 필요한 경우, 이미
   nonisolated static factory에서 만든 클로저를 `runTransaction`에 넘기는 지역 변수에만
   붙인다.
5. **실패 write stream을 만들지 않는 테스트를 우선한다.** 입력 검증 테스트는
   `todoId == ""` 같은 preflight reject로 persistence boundary 진입 전 차단을 증명한다.
   의도적으로 emulator write 실패를 만들면 Firestore shutdown이 지연되어 테스트 종료
   경고/재시도처럼 보일 수 있다.

## Worktree에서 디버깅할 때

worktree에서 시뮬레이터 빌드를 할 때는 추가 단계가 필요하다. dev plist는 git이 추적하므로 메인 체크아웃에서 복사하지 않는다. `scripts/build/local-build.sh`는 1단계를 스스로 한다:

```bash
# 1. xcodegen이 리소스로 등록할 수 있도록 같은 체크아웃의 dev plist를 먼저 복사
cp parentodo-ios/GoogleService-Info-dev.plist parentodo-ios/Parentodo/Resources/GoogleService-Info.plist

# 2. xcodegen 재생성
cd parentodo-ios && xcodegen generate

# 3. 빌드 시 worktree별 DerivedData와 서명 설정을 지정
xcodebuild ... -derivedDataPath /tmp/wt-operations CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=7PZY3LVVAR ...
```

## CrashLogger API

```swift
// DEBUG 전용 — 릴리즈 빌드에서 완전히 제거됨
CrashLogger.debugLog("메시지")

// Crashlytics에도 기록 (DEBUG + Release)
CrashLogger.log("중요한 브레드크럼")

// 비치명적 에러 기록
CrashLogger.recordError(error, context: ["action": "signIn"])
```

## Related
- [[policies/operations/known-traps]]
- [[policies/operations/build-traps]]

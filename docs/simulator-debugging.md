# 시뮬레이터 디버깅 테크닉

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
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM=7PZY3LVVAR \
  CODE_SIGN_IDENTITY="Apple Development" \
  build

xcrun simctl boot "iPhone 17 Pro" 2>/dev/null
xcrun simctl install booted \
  ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app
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

## Worktree에서 디버깅할 때

worktree에서 시뮬레이터 빌드를 할 때는 추가 단계가 필요:

```bash
# 1. Firebase plist 복사
cp ../parentodoos/parentodo-ios/GoogleService-Info-dev.plist ./parentodo-ios/

# 2. xcodegen 재생성 (plist가 있는 상태에서)
cd parentodo-ios && xcodegen generate

# 3. 빌드 (반드시 Automatic signing 사용)
xcodebuild ... CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=7PZY3LVVAR ...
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
- [[known-traps]]
- [[build-traps]]

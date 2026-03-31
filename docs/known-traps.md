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

## Firestore 데이터 규칙

- **모든 문서에 타임스탬프 필수**: `created_at` (생성 시), `updated_at` (매 쓰기 시) — UserRepository, FamilyRepository 등 모든 Repository에 적용
- **단일 작성자 필드(single-writer field)**: 전용 쓰기 메서드가 있는 필드(예: ATT 동의 상태)는 범용 `createOrUpdate`에서 쓰기 금지. 초기 생성 시에만 설정, 이후는 전용 메서드만 사용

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

## Git Worktree (iOS 빌드)

Firebase plist은 gitignored이므로 worktree에서 빌드하려면 추가 작업 필요:

```bash
# 1. 메인 레포에서 Firebase plist 복사
cp ../parentodoos/parentodo-ios/GoogleService-Info-dev.plist parentodo-ios/
# 2. xcodegen 재생성 (plist이 번들 리소스에 포함되도록)
cd parentodo-ios && xcodegen generate
# 3. 빌드 (CODE_SIGNING_ALLOWED=NO 사용 금지 — Google Sign-In 키체인 접근 불가)
```

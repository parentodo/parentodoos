# iOS Distribution Pipeline

[이전 문서](../../archive/superseded/2026-11-02/policies/operations/ios-distribution-pipeline.md)는 역사 자료다.

Parentodo iOS 앱의 빌드부터 고객 설치까지의 전체 배포 파이프라인을 설명합니다.

---

## 번들 ID 구조

| 환경 | 번들 ID | 표시 이름 | 용도 |
|------|---------|-----------|------|
| Dev | `com.2pac.parentodo.dev` | Parentodo Dev | 내부 테스트 (TestFlight) |
| Prod | `com.2pac.parentodo.prod` | Parentodo | QA 검증 → App Store |

두 앱은 번들 ID가 다르므로 동일 기기에 동시 설치 가능.

---

## 전체 흐름

```
개발자 코드 작성
        ↓
feature 브랜치에서 PR 오픈
        ↓
    ┌───────────────────────┬──────────────────────────┐
    │     dev/build         │       prod/build         │
    │      (수동 배포)      │       (수동 배포)       │
    └───────────┬───────────┴──────────┬───────────────┘
                ↓                      ↓
         Debug 빌드              Release 아카이브
   (com.2pac.parentodo.dev)  (com.2pac.parentodo.prod)
                ↓                      ↓
      TestFlight (dev)          TestFlight (prod)
    (내부 테스터 즉시 설치)        (QA 검증)
                                        ↓
                               App Store 심사 제출
                                        ↓
                               고객 App Store 설치
```

---

## 브랜치 전략

### `dev/build` — 개발 빌드 (수동)

- **트리거**: `local-build.sh` 검증 완료 후 개발자가 루트에서 `./scripts/release/tf-deploy.sh` 실행
- **검증**: `local-build.sh`에서 별도로 수행하며 배포 스크립트는 테스트를 반복하지 않음
- **백엔드 배포**: Cloud Functions와 `parentodo-dev` Firestore Rules
- **앱 배포**: Debug configuration 빌드, App Store 서명 (`com.2pac.parentodo.dev`) → TestFlight. Debug 구성 자체는 기기 설치를 위해 **development 서명**을 쓰므로, `lane :dev` 가 `CODE_SIGN_IDENTITY='Apple Distribution'` 과 `PROVISIONING_PROFILE_SPECIFIER='match AppStore com.2pac.parentodo.dev'` 를 `xcargs` 로 덮어쓴다. 그 두 줄을 지우면 TestFlight 업로드가 export 단계에서 실패한다.
- **실패 정책**: 백엔드 배포 또는 앱 빌드·업로드가 실패하면 즉시 중단

### `prod/build` — 프로덕션 빌드 (수동)

- **트리거**: 개발자가 `prod/build`에서 `bundle exec fastlane release` 실행
- **검증**: release lane은 빌드 전에 별도 `test` lane을 실행한다 (`parentodo-ios/fastlane/Fastfile`).
- **빌드 설정**: Release configuration, App Store 서명 (`com.2pac.parentodo.prod`)
- **배포 대상**: TestFlight (prod 앱) → (검증 후) App Store 심사 제출
- **특징**: 동일한 `.ipa`가 TestFlight 테스트 후 App Store에 제출됨

### Xcode Cloud — `Parentodo dev` 앱 (시험 도입)

- **대상**: App Store Connect의 `Parentodo dev` 앱 (`com.2pac.parentodo.dev`), 브랜치 `dev/build`
- **타깃·스킴**: `ParentodoDev` 타깃은 모든 구성에서 `com.2pac.parentodo.dev`다. `Parentodo` 타깃과 같은 소스·빌드 단계를 `project.yml`의 `targetTemplates.ParentodoApp`으로 공유한다. `Parentodo-Dev` 스킴이 이 타깃을 Debug로 Archive한다.
- **왜 별도 타깃인가**: Xcode Cloud 제품은 타깃 단위로 만들어진다. `Parentodo` 타깃 하나에 Debug=dev, Release=prod 번들 ID를 두면 Xcode가 기존 prod 제품에만 연결하므로, dev 앱용 제품을 만들 수 없다.
- **프로젝트 생성**: `Parentodo.xcodeproj/project.pbxproj`와 스킴은 git에 없다(XcodeGen 생성물). `parentodo-ios/ci_scripts/ci_post_clone.sh`가 clone 직후 XcodeGen·SwiftLint를 설치하고 `project.xcode-cloud.yml`로 프로젝트를 만든다.
- **서명**: `project.xcode-cloud.yml`이 Xcode Cloud에서만 자동 서명으로 바꾼다. 로컬 빌드와 Fastlane은 이 파일을 쓰지 않고 match 서명을 그대로 쓴다.
- **App Store Connect 워크플로 설정**: Start Condition = Manual Start (`dev/build`), Action = Archive (`Parentodo-Dev`), Post-Action = TestFlight 내부 테스트.
- **시험 기간에는 Manual Start만 쓴다**: Branch Changes 트리거는 `tf-deploy.sh`의 릴리스 검사와 Firebase 배포를 거치지 않으므로, 백엔드보다 앱이 먼저 테스터에게 갈 수 있다.
- **빌드 번호**: Fastlane은 TestFlight 최신 번호 + 1을 쓰고 Xcode Cloud는 자체 카운터를 쓴다. 첫 Cloud 업로드 전에 Xcode Cloud 설정의 Next Build Number를 TestFlight 최신 dev 빌드 번호보다 크게 맞춘다.
- **알려진 차이**: Cloud 빌드는 Crashlytics dSYM을 올리지 않는다. SwiftLint 버전이 고정되지 않아 새 릴리스가 `--strict` 린트를 깨뜨릴 수 있다.
- **범위**: 앱 빌드·업로드만. Firebase 배포와 `local-build.sh` 검증은 기존 `tf-deploy.sh` 경로에 남는다.

---

## Ad-hoc 배포를 사용하지 않는 이유

Ad-hoc 배포는 기기별 UDID 등록(최대 100대/년)이 필요하고 관리가 번거롭습니다.
양쪽 모두 **TestFlight**를 사용하여 통일된 배포 경험을 제공합니다.

---

## 배포 단계별 설명

### 1단계: 개발 (Development)

- 로컬 Simulator 또는 기기에서 개발
- `xcodegen generate` → Xcode 빌드 → 기능 확인

### 2단계: 내부 테스트 — TestFlight (dev)

- `dev/build` 브랜치에서 `./scripts/release/tf-deploy.sh`를 수동 실행
- TestFlight 내부 테스터(최대 25명) 즉시 접근 가능
- "Parentodo Dev" 앱으로 설치됨 (prod 앱과 공존)
- 빌드 유효기간: 90일

### 3단계: QA 검증 — TestFlight (prod)

- `prod/build` 브랜치에서 `bundle exec fastlane release`를 수동 실행
- "Parentodo" 앱으로 설치됨
- 내부 테스터(최대 25명) 즉시 접근 가능
- 외부 베타 테스터(최대 10,000명)는 App Store 심사 후 초대 가능
- 빌드 유효기간: 90일

### 4단계: App Store 심사

- App Store Connect에서 TestFlight에 올라간 빌드를 선택하여 심사 제출
- 새로 빌드하지 않음 — TestFlight에서 검증된 동일 `.ipa` 사용
- 심사 기간: 평균 1~2일 (초기 제출은 길어질 수 있음)

### 5단계: 고객 설치

- 심사 통과 → App Store에 공개
- 고객이 App Store에서 다운로드

---

## 로컬 빌드 머신 설정

신규 개발자 또는 새 맥에서 한 번만 실행:

```bash
git clone <repo>
cd parentodoos
make setup
```

`make setup`이 하는 일:
1. 도구 점검: Xcode, node(`functions/package.json`의 engines 이상), swiftlint, yq, xcodegen. 빠진 도구마다 설치 명령을 한 줄로 알려 준다(`make setup INSTALL=1`은 brew 도구를 설치한다. sudo는 쓰지 않는다)
2. Git hook 활성화 (`scripts/install-git-hooks.sh --ensure`)
3. 첫 커밋·푸시가 기다리는 캐시 준비: 아키텍처 검사기 빌드(약 5분), functions `npm ci` (SwiftLint 캐시는 hook이 매번 새 스냅샷 폴더에서 돌아 재사용되지 않으므로 데우지 않는다)
4. 끝에 `setup OK` 또는 남은 일 목록. 다시 실행해도 안전하고 빠르다

릴리스 작업과 VSCode용 Fastlane `bundle install`, `tf-deploy.sh` 실행 권한, xcode-build-server는 `make setup-ios-extras`가 한다.

---

## 환경 변수 설정

`parentodo-ios/.env` 파일 생성 (gitignore됨):

```bash
# Fastlane Match (인증서/프로비저닝 프로파일)
MATCH_GIT_URL=git@github.com:your-org/parentodo-certs.git
MATCH_PASSWORD=your_encryption_password

# App Store Connect (TestFlight 업로드 — dev/prod 양쪽 모두 사용)
APP_STORE_CONNECT_API_KEY_ID=XXXXXXXXXX
APP_STORE_CONNECT_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
APP_STORE_CONNECT_API_KEY_CONTENT="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"

# Apple Developer
DEVELOPMENT_TEAM=XXXXXXXXXX
APPLE_ID=your@email.com
```

---

## 실행 명령

```bash
# 전용으로 소유한 시뮬레이터 UDID를 지정한다. UI 테스트는 해당 기기의 키체인을 초기화한다.
PARENTODO_SIMULATOR_ID=<시뮬레이터-UDID> XCODEBUILD_DERIVED_DATA_PATH=/tmp/wt-parentodo-build ./scripts/local-build.sh
./scripts/release/tf-deploy.sh    # 검증된 dev/build의 Firebase 및 TestFlight 빌드·배포

cd parentodo-ios
bundle exec fastlane release  # prod TestFlight 수동 배포
```

시뮬레이터의 모든 테스트 pass와 앱 빌드는 `CODE_SIGN_IDENTITY=-`로 ad-hoc 서명한다. `DEVELOPMENT_TEAM`이나 Apple Development 인증서는 필요하지 않다. `CODE_SIGNING_ALLOWED=NO`는 Keychain 접근을 막으므로 사용하지 않는다. `Simulator.app`의 GUI가 없는 환경에서도 필수 `simctl install`과 `simctl launch`는 실행하며 실패하면 runner가 실패한다.

## Related
- [[policies/operations/env-setup-guide]]
- [[policies/operations/build-traps]]

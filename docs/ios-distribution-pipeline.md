# iOS Distribution Pipeline

Parentodo iOS 앱의 빌드부터 고객 설치까지의 전체 배포 파이프라인을 설명합니다.

---

## 전체 흐름

```
개발자 코드 작성
        ↓
feature 브랜치에서 PR 오픈
        ↓
    ┌───────────────────────┬──────────────────────────┐
    │     dev/build         │       prod/build         │
    │  (자동 - 10분마다)    │    (수동 - git pull)     │
    └───────────┬───────────┴──────────┬───────────────┘
                ↓                      ↓
         Debug 빌드              Release 아카이브
                ↓                      ↓
  Firebase App Distribution      TestFlight
  (내부 테스터 즉시 설치)        (QA 검증)
                                        ↓
                               App Store 심사 제출
                                        ↓
                               고객 App Store 설치
```

---

## 브랜치 전략

### `dev/build` — 개발 빌드 (자동)

- **트리거**: 로컬 macOS `launchd` 데몬이 10분마다 GitHub를 폴링
- **새 커밋 감지 시**: 자동으로 `git pull` → post-merge 훅 실행
- **빌드 설정**: Debug configuration, iphonesimulator SDK
- **배포 대상**: Firebase App Distribution → 내부 테스터 그룹(`internal-testers`)
- **특징**: Apple 리뷰 없음, 빌드마다 즉시 배포 가능

### `prod/build` — 프로덕션 빌드 (수동)

- **트리거**: 개발자가 직접 `git pull origin prod/build` 실행
- **빌드 설정**: Release configuration, 코드 서명 포함
- **배포 대상**: TestFlight → (검증 후) App Store 심사 제출
- **특징**: 동일한 `.ipa`가 TestFlight 테스트 후 App Store에 제출됨

---

## Ad-hoc 배포를 사용하지 않는 이유

Ad-hoc 배포는 기기별 UDID 등록(최대 100대/년)이 필요하고 관리가 번거롭습니다.
현대적 iOS 배포에서는 **Firebase App Distribution**(개발 빌드)과 **TestFlight**(프로덕션 빌드)로 대체합니다.

---

## 배포 단계별 설명

### 1단계: 개발 (Development)

- 로컬 Simulator 또는 기기에서 개발
- `xcodegen generate` → Xcode 빌드 → 기능 확인

### 2단계: 내부 테스트 — Firebase App Distribution

- `dev/build` 브랜치에 머지 → 자동 빌드 트리거
- 팀원이 Firebase 초대 링크로 앱 설치
- Apple 개발자 계정 없이도 설치 가능 (Firebase SDK 불필요)
- 빌드 만료 없음

### 3단계: QA 검증 — TestFlight

- `prod/build` 브랜치에 머지 → 수동 `git pull` → 자동 빌드 + 업로드
- App Store Connect에서 내부 테스터(최대 25명) 즉시 접근 가능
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
1. `.githooks/post-merge` 훅 활성화
2. `launchd` 폴링 데몬 등록 (10분마다 `dev/build` 감시)
3. Fastlane Ruby 의존성 설치 (`bundle install`)

---

## 환경 변수 설정

`parentodo-ios/.env` 파일 생성 (gitignore됨):

```bash
# Firebase App Distribution
FIREBASE_APP_ID=1:xxxx:ios:xxxx
FIREBASE_CLI_TOKEN=xxxx

# Fastlane Match (인증서/프로비저닝 프로파일)
MATCH_GIT_URL=git@github.com:your-org/parentodo-certs.git
MATCH_PASSWORD=your_encryption_password

# App Store Connect (TestFlight 업로드)
APP_STORE_CONNECT_API_KEY_ID=XXXXXXXXXX
APP_STORE_CONNECT_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
APP_STORE_CONNECT_API_KEY_CONTENT="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"

# Apple Developer
DEVELOPMENT_TEAM=XXXXXXXXXX
```

---

## 문제 해결

### 폴링 데몬 상태 확인
```bash
launchctl list | grep parentodo
tail -f /tmp/parentodo-dev-build-poller.log
```

### 폴링 데몬 재시작
```bash
launchctl unload ~/Library/LaunchAgents/com.parentodo.dev-build-poller.plist
launchctl load ~/Library/LaunchAgents/com.parentodo.dev-build-poller.plist
```

### 수동으로 Fastlane 실행
```bash
cd parentodo-ios
bundle exec fastlane dev      # dev 빌드
bundle exec fastlane release  # prod 빌드
```

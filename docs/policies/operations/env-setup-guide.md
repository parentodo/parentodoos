# CI/CD 환경 변수 설정 가이드

[이전 문서](../../archive/superseded/2026-11-02/policies/operations/env-setup-guide.md)는 역사 자료다.

`parentodo-ios/.env` 파일에 채워야 할 값 목록과 각각 어디서 얻는지 설명합니다.

> `.env`는 gitignore됨 — 절대 커밋하지 마세요.

---

## 현재 상태

- [ ] `APP_STORE_CONNECT_API_KEY_ID`
- [ ] `APP_STORE_CONNECT_ISSUER_ID`
- [ ] `APP_STORE_CONNECT_API_KEY_CONTENT`
- [ ] `DEVELOPMENT_TEAM`
- [ ] `APPLE_ID`
- [ ] `MATCH_GIT_URL`
- [ ] `MATCH_PASSWORD`

---

## 1. App Store Connect API Key (3개)

**경로**: App Store Connect → Users and Access → Integrations → App Store Connect API

1. `+` 버튼 → Name: `Parentodo CI`, Access: **App Manager**
2. 생성 후 화면에서:

| 변수 | 위치 |
|------|------|
| `APP_STORE_CONNECT_API_KEY_ID` | Key ID (10자리, 예: `ABC1234DEF`) |
| `APP_STORE_CONNECT_ISSUER_ID` | 페이지 상단 Issuer ID (UUID 형태) |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | `.p8` 파일 다운로드 후 내용 |

**.p8 파일 → env 형식 변환**:

```bash
cat AuthKey_XXXXXXXXXX.p8 | awk 'NF{printf "%s\\n", $0}' | sed 's/\\n$//'
```

> ⚠️ `.p8`은 **한 번만 다운로드** 가능. 지금 반드시 저장할 것.

---

## 2. Apple Developer Team ID (1개)

**경로**: [developer.apple.com](https://developer.apple.com) → Account → Membership

| 변수 | 위치 |
|------|------|
| `DEVELOPMENT_TEAM` | Team ID (10자리 영숫자, 예: `A1B2C3D4E5`) |

---

## 3. Apple ID (1개)

| 변수 | 값 |
|------|-----|
| `APPLE_ID` | App Store Connect 로그인 이메일 |

---

## 4. fastlane match (2개)

인증서를 저장할 **별도의 private git repo** 필요.

1. GitHub에서 `parentodo-cert` private repo 생성
2. 아래 채우기:

| 변수 | 값 |
|------|-----|
| `MATCH_GIT_URL` | `git@github.com:your-username/parentodo-cert.git` |
| `MATCH_PASSWORD` | 직접 정하는 암호화 비밀번호 (아무 문자열) |

---

## 완성된 .env 예시

```bash
# parentodo-ios/.env

# Fastlane Match (인증서/프로비저닝 프로파일 저장소)
MATCH_GIT_URL=git@github.com:your-username/parentodo-cert.git
MATCH_PASSWORD=my-secure-passphrase

# App Store Connect API (dev/prod 양쪽 TestFlight 업로드에 사용)
APP_STORE_CONNECT_API_KEY_ID=ABC1234DEF
APP_STORE_CONNECT_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
APP_STORE_CONNECT_API_KEY_CONTENT="-----BEGIN PRIVATE KEY-----\nMIGT...\n-----END PRIVATE KEY-----"

# Apple Developer
DEVELOPMENT_TEAM=A1B2C3D4E5
APPLE_ID=your@email.com
```

---

## .env 작성 후 다음 단계

```bash
cd parentodo-ios

# 1. match 초기화 (인증서 저장소 연결, 최초 1회)
bundle exec fastlane match init

# 2. 양쪽 앱의 인증서/프로파일 생성 및 저장
bundle exec fastlane match appstore

# 3. 수동 배포 확인
../scripts/local-build.sh         # dev 배포 전 별도 빌드·테스트 검증
../scripts/release/tf-deploy.sh           # 검증된 dev/build의 Functions, Rules 및 TestFlight 배포 (테스트 반복 안 함)
bundle exec fastlane release     # prod TestFlight 배포
```

## Related
- [[policies/operations/ios-distribution-pipeline]]
- [[policies/operations/ai-agent-rules]]

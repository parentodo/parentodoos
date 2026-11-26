# Sign in with Apple 토큰 폐기 설정 안내 (2026-11-26)

상태: 오너가 손으로 따라 하는 설정 안내. 코드 구현 전. 기준 `lead/dev-build` (`ad0508e4`).
대상 질문: 계정 삭제 조사의 오너 질문 Q5 "Apple 쪽 설정은 되어 있나?"([[research/2026-11-25-account-deletion]]).
위치: 브리프는 `docs/release/`를 요청했지만, 이 기준 커밋에는 그 폴더가 없고 INDEX에도 해당 분류가 없다. 심사 대응 규칙을 두는 `docs/policies/privacy/`에 둔다(`docs/policies/README.md` "privacy/: 개인정보·심사 대응 규칙").

> 이 문서와 저장소에는 비밀 값을 적지 않는다. `.p8` 파일 내용, client secret JWT는 어디에도 커밋하지 않는다([[policies/operations/security-boundary]]). 아래의 `<KEY_ID>`, `<TEAM_ID>`는 자리표시다.

## 0. 왜 필요한가

- App Store 심사 지침 5.1.1(v): 계정을 만들 수 있는 앱은 앱 안에서 계정 삭제를 시작할 수 있어야 한다(https://developer.apple.com/app-store/review/guidelines/).
- Sign in with Apple 앱은 삭제할 때 Apple의 REST API로 사용자 토큰을 폐기해야 한다(https://developer.apple.com/support/offering-account-deletion-in-your-app/).
- 이 앱은 Apple 로그인 때 `identityToken`만 쓰고 `authorizationCode`는 읽지 않는다(`parentodo-ios/Parentodo/Sources/Views/Auth/LoginView.swift:128-139`). Apple 토큰도 저장하지 않는다. 그래서 삭제할 때 사용자가 Apple로 다시 로그인해 새 `authorizationCode`를 받아야 한다. 어느 경로를 고르든 마찬가지다.

## 1. 코드가 필요로 하는 것

폐기 경로는 둘이다. 계정 삭제 조사 문서는 경로 A를 가정한다. 이 안내의 브리프는 경로 B를 설명한다. **어느 쪽인지는 아직 정해지지 않았다(8절 질문).** 1단계(Apple 키 만들기)는 두 경로에 공통이다.

### 1.1 경로 A: Firebase가 폐기한다

- 앱이 새 `authorizationCode`로 `Auth.auth().revokeToken(withAuthorizationCode:)`를 부른다. 그다음 사용자를 지운다.
- Firebase 문서: "Make sure you filled out the Services ID and OAuth code flow configuration section of the Sign in with Apple provider configuration"(https://firebase.google.com/docs/auth/ios/apple, Token revocation 절).
- 키를 두는 곳: **Firebase 콘솔의 Apple 제공자 설정**. Firebase 문서는 이렇게 적는다. "in the OAuth code flow configuration section, specify your Apple Team ID and the private key and key ID"(같은 문서, Enable Apple as a sign-in provider 절). Secret Manager에는 아무것도 두지 않는다.
- 우리 서버 코드에는 Apple 엔드포인트 호출이 없다. Firebase가 대신 부른다.

### 1.2 경로 B: 우리 서버가 폐기한다

- 앱이 새 `authorizationCode`를 계정 삭제 callable에 보낸다. 서버가 두 번 부른다.
  1. `POST https://appleid.apple.com/auth/token`. 보내는 값은 `client_id`, `client_secret`, `code`, `grant_type=authorization_code`다. 응답에 `refresh_token`과 `access_token`이 있다(https://developer.apple.com/documentation/signinwithapplerestapi/generate-and-validate-tokens). `redirect_uri`는 처음 요청에 넣었을 때만 보낸다(같은 문서 Note). 네이티브 앱 로그인 요청(`ASAuthorizationAppleIDRequest`)에는 그 값을 넣는 곳이 없으므로 보내지 않는다(추론).
  2. `POST https://appleid.apple.com/auth/revoke`. 보내는 값은 `client_id`, `client_secret`, `token=<refresh_token>`, `token_type_hint=refresh_token`이다. 성공하면 본문 없이 200을 돌려준다. 이미 폐기된 토큰도 200이다(https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens). 그래서 재시도해도 결과가 같다.
- **`authorization_code`와 `refresh_token`의 차이.**
  - `authorization_code`는 로그인 한 번에 앱이 받는 짧은 일회용 코드다. 폐기 엔드포인트는 이 코드를 받지 않는다. 그래서 먼저 `/auth/token`에서 토큰으로 바꾼다.
  - `refresh_token`은 그 교환으로 받는 오래 가는 토큰이다. 이것을 폐기한다.
  - 일회용 코드의 유효 시간은 이 안내가 읽은 문서에 적혀 있지 않다(미확인). 앱은 재로그인 직후 바로 서버에 보내야 한다.
- **`client_id`.** 코드를 받은 앱의 bundle id다. dev 앱은 `com.2pac.parentodo.dev`, prod 앱은 `com.2pac.parentodo.prod`이다(4절). 웹 로그인이라면 Services ID가 되지만 이 앱은 네이티브 로그인만 쓴다.
- **`client_secret`.** 서버가 매번 만들어 서명하는 JWT다. 출처는 Apple의 "Creating a client secret" 문서다. 이 안내가 받은 판은 Account and Organizational Data Sharing 쪽 판이고, Sign in with Apple 판은 같은 형식을 쓴다고 알려져 있다(미확인, https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret).
  - 헤더: `alg: ES256`, `kid: <KEY_ID>`(10자).
  - 본문: `iss: <TEAM_ID>`(10자), `iat`, `exp`(6개월 = 15777000초를 넘을 수 없다), `aud: https://appleid.apple.com`, `sub: <client_id>`(대소문자 구분).
  - 서명: P-256 곡선 ECDSA와 SHA-256으로 한다. 서명 키는 1단계에서 받는 `.p8` 개인 키다.
- 키를 두는 곳: **Google Cloud Secret Manager**(프로젝트 `parentodo-4e4c6`)의 비밀 하나에 `.p8` 내용을 둔다. Functions가 실행 중에 읽는다. Key ID와 Team ID는 비밀이 아니므로 설정값으로 둬도 된다. 이 기준 커밋의 `functions/src`에는 아직 Secret Manager 사용(`defineSecret`)이 없다(grep 0건). 첫 사례가 된다.

## 2. 콘솔 설정 단계

필요한 역할: Apple 개발자 계정의 Account Holder 또는 Admin(https://developer.apple.com/help/account/keys/create-a-private-key, "Required role"). Firebase 프로젝트 `parentodo-4e4c6`의 소유자 또는 편집자 권한도 필요하다.

### 2.0 Firebase Apple 제공자 읽기만 (공통, 먼저)

1. https://console.firebase.google.com 에서 프로젝트 `parentodo-4e4c6`를 연다. **Security > Authentication**(콘솔에 따라 **Build > Authentication**)으로 간다. **Sign-in method** 탭에서 **Apple**을 누른다.
2. 아무것도 바꾸지 않는다. **Save**를 누르지 않는다. 이 설정은 dev 앱과 prod 앱의 Apple 로그인이 함께 쓴다(4절).
3. 적어 둘 것:
   - **Enable**이 켜져 있는가.
   - **Services ID and OAuth code flow configuration** 절의 Services ID, Apple team ID, Key ID 값. 칸이 비어 있는지도 적는다.
   - private key 칸이 채워져 있는가(예/아니오만).
4. Key ID가 채워져 있으면, 그 키의 `.p8`를 내가 갖고 있는지 본다. 갖고 있으면 2.2에서 새 키를 만들지 않는다.

### 2.1 두 App ID의 Sign in with Apple과 묶음 확인 (공통)

1. https://developer.apple.com/account 에 들어간다. **Certificates, Identifiers & Profiles**를 열고 사이드바에서 **Identifiers**를 누른다.
2. `com.2pac.parentodo.prod`를 연다. **Capabilities**에서 **Sign in with Apple**이 켜져 있는지 본다(앱 entitlement에 이미 있다: `parentodo-ios/Parentodo/Parentodo.entitlements:5`의 `com.apple.developer.applesignin`).
3. **Sign in with Apple** 옆 **Configure**(또는 **Edit**)를 누른다. 두 선택지 중 하나가 골라져 있다. "Enable as a primary App ID"이거나, 다른 primary App ID와 묶음(grouped)이다(https://developer.apple.com/help/account/capabilities/group-apps-for-sign-in-with-apple).
4. `com.2pac.parentodo.dev`에도 2-3을 한다.
5. **적어 둘 것:** 각 App ID가 primary인지, 아니면 어느 primary에 묶였는지.
   - 둘이 한 묶음이면 사용자가 동의를 한 번만 한다. 키 하나로 두 앱을 다룰 수 있다(추론. 묶음 해제 안내에 "we recommend that you create a new Authentication Key for each app"라는 문장이 있다).
   - 둘 다 primary이면 키를 앱마다 따로 두어야 할 수 있다(미확인). 3절의 확인 결과를 리드에게 보낸다.
   - 묶음을 바꾸지 않는다. 바꾸면 기존 로그인 사용자의 동의 범위가 달라질 수 있다. 이번 일은 확인만 한다.

### 2.2 Sign in with Apple 키 확인 또는 만들기 (공통)

**먼저 기존 키를 확인한다.** 2.0에서 Firebase에 Key ID가 있었고 그 키의 `.p8`를 갖고 있으면 새로 만들지 않는다. Keys 목록에서 그 Key ID의 키가 Sign in with Apple을 켰는지만 본다.

새로 만들 때(https://developer.apple.com/help/account/keys/create-a-private-key, https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key):
1. **Certificates, Identifiers & Profiles**에서 사이드바의 **Keys**를 누르고, 왼쪽 위 **+**를 누른다.
2. **Key Name**에 알아볼 이름을 적는다(예: `Parentodo SIWA revoke`).
3. **Sign in with Apple** 체크박스를 켜고 옆의 **Configure**를 누른다. primary App ID를 고르는 화면이 나오면 2.1에서 확인한 primary를 고른다(이 화면은 이 안내가 직접 읽지 못했다. 미확인).
4. **Continue**, **Register**(또는 **Confirm**)를 누른다.
5. **Download**를 누른다. `AuthKey_<KEY_ID>.p8` 파일이 받아진다.
   - **경고: 한 번만 받을 수 있다.** Apple 문서: "the key is not saved in your developer account and you won't be able to download it again. If the Download button is disabled, you previously downloaded the key."
   - 파일은 비밀번호 관리자 같은 안전한 곳에 둔다. 저장소 폴더, 메신저, 메일, 이슈에 두지 않는다.
6. 키 상세 화면의 **Key ID**(10자)를 적어 둔다.

### 2.3 Team ID 확인 (공통)

- https://developer.apple.com/account 의 **Membership details**에서 **Team ID**(10자)를 본다. 앱 서명 팀과 같아야 한다(`.env`의 `DEVELOPMENT_TEAM`과 같은 값, [[policies/operations/env-setup-guide]]).

### 2.4 Firebase Apple 제공자 채우기 (8절 Q1이 경로 A로 정해진 뒤에만)

**Q1의 답이 오기 전에는 하지 않는다.** 경로 B이면 이 단계는 필요 없다. 이 설정은 prod 로그인도 쓰므로, 바꾸기 전에 2.0에서 적은 값을 옆에 둔다. 저장 뒤 문제가 생기면 그 값으로 되돌린다.

1. 2.0과 같은 화면을 연다. **Enable**은 그대로 둔다.
2. **Services ID and OAuth code flow configuration** 절을 채운다(Firebase 문서 기준 이름. 화면 이름이 다를 수 있다).
   - **Services ID**: 이 앱은 웹 로그인을 쓰지 않는다. 그래도 Firebase 문서는 폐기에 이 절이 필요하다고 한다. 비어 있으면 Services ID를 만든다. **한국 기반 개발자 계정이면 새 Services ID 등록 때 서버 간 알림 엔드포인트가 필요하다(2.5). 그 엔드포인트가 없으면 여기서 멈춘다.** 만드는 법(https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web). Identifiers에서 **+**, **Services IDs**를 고르고 식별자(예: `com.2pac.parentodo.signin`)를 적는다. **Sign in with Apple > Configure**에서 primary App ID를 고른다. 도메인에 `parentodo-4e4c6.firebaseapp.com`, Return URL에 `https://parentodo-4e4c6.firebaseapp.com/__/auth/handler`를 넣는다(Firebase 문서가 이 URL을 적으라고 한다).
   - **Apple team ID**: 2.3의 값.
   - **Key ID**: 2.2의 값.
   - **Private key**: `.p8` 파일 내용을 붙여 넣는다. 경로 A에서는 이것이 비밀을 넣는 유일한 곳이다.
3. **Save**.

### 2.5 서버 간 알림 엔드포인트 (설계에 필요, 엔드포인트가 생긴 뒤 등록)

- 지금은 등록하지 않는다. 위치: App ID 편집 화면의 **Sign in with Apple > Configure**에 있는 서버 간 알림 엔드포인트 URL 칸이다. primary App ID에만 등록할 수 있다. 묶음과 키마다 URL은 하나다. 스킴, 호스트, 경로를 모두 적은 절대 URL이어야 하고 TLS 1.2 이상이 필요하다(https://developer.apple.com/help/account/configure-app-capabilities/enabling-server-to-server-notifications).
- 오는 이벤트: `email-disabled`, `email-enabled`, `consent-revoked`, `account-deleted`. Apple이 서명한 JWS로 온다(https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts).
- **토큰 폐기에는 필요 없다.** 폐기는 1절의 호출만으로 된다. 이 알림은 사용자가 Apple 쪽에서 동의를 철회하거나 Apple 계정을 지웠을 때 우리 서버가 알게 해 준다. 계정 삭제 설계에서는 같은 삭제 단계를 이 이벤트로 돌릴 수 있다.
- **설계에 필요한가: 예.** Apple 계정 삭제 안내는 "Use server-to-server notification endpoints to process changes for Sign in with Apple accounts"라고 적는다(https://developer.apple.com/support/offering-account-deletion-in-your-app/). 폐기 호출 자체에는 필요 없지만, 계정 삭제 설계에 들어가야 한다(8절 Q2).
- **한국 기반 계정에는 조건이 붙는다.** 같은 안내: "developers based in the Republic of Korea must provide a server‑to‑server notification endpoint when registering a new Services ID." 계정 삭제 조사 문서는 이 문장을 다른 Apple 문서(Processing changes)에 출처로 달았다. 실제 출처는 이 계정 삭제 안내다. 그래서 경로 A에서 Services ID를 새로 만들어야 하면 엔드포인트가 먼저 있어야 한다.
- 받을 엔드포인트(Functions의 HTTPS 함수)가 아직 없다. 엔드포인트가 배포된 뒤에 등록한다. 등록 전에 일어난 Apple 쪽 변경은 우리 서버가 알 수 없다(추론. Apple이 재전송하는지는 문서에 없다).

## 3. 배포 없이 확인하는 법과 리드에게 보낼 것

| 단계 | 볼 곳 | 맞는 상태 |
|------|-------|-----------|
| 2.1 | Identifiers의 두 App ID | 둘 다 Sign in with Apple이 켜져 있고, primary/묶음 관계를 적었다 |
| 2.2 | Keys 목록과 키 상세 | Sign in with Apple이 켜진 키가 있고, 그 키의 `.p8`를 내가 갖고 있다(Download 버튼이 꺼져 있으면 이미 받은 것이다) |
| 2.2 | 키 상세의 primary App ID | 2.1의 primary와 같다. 두 App ID가 모두 primary이면 키가 어느 쪽에 연결됐는지 적는다(다른 쪽 앱의 폐기는 미확인, 4절) |
| 2.3 | Membership details | Team ID가 앱 서명 팀과 같다 |
| 2.0 | Firebase Apple 제공자 | Enable 켜짐. 채워진 칸의 Team ID, Key ID가 2.2-2.3의 값과 같다 |
| 2.4(경로 A만) | Firebase Apple 제공자, Services ID 상세 | 네 칸이 채워졌다. Return URL이 `https://parentodo-4e4c6.firebaseapp.com/__/auth/handler` |

- 이 확인은 설정이 **있다**는 것만 보여 준다. 폐기가 **동작한다**는 증거는 아니다. 그 증거는 구현 뒤 dev 빌드의 실제 삭제 한 번이다. 테스트 Apple 계정으로 삭제한 뒤 iPhone **설정 > Apple 계정 > 로그인 및 보안 > Apple로 로그인**에서 앱이 사라졌는지 본다(메뉴 이름은 iOS 판에 따라 다르다).
- **리드에게 보낼 것(비밀 아님):**
  - Key ID, Team ID.
  - 키가 연결된 primary App ID.
  - 두 App ID의 primary/묶음 관계.
  - Services ID 식별자(있으면).
  - Firebase Apple 제공자 각 칸이 채워져 있는지(예/아니오).
  - 2.0에서 적은 Firebase 칸의 상태(값은 Team ID, Key ID, Services ID만).
  - 개발자 계정이 한국 기반인지.
- **절대 보내지 않을 것:** `.p8` 파일이나 그 내용, 만든 client secret JWT, Firebase 콘솔 화면 중 private key 칸이 보이는 스크린샷.

## 4. dev 앱과 prod 앱

| | dev | prod |
|---|-----|------|
| bundle id | `com.2pac.parentodo.dev` | `com.2pac.parentodo.prod` |
| 출처 | `parentodo-ios/fastlane/Fastfile:58`, `GoogleService-Info-dev.plist` | `Fastfile:131`, `fastlane/Appfile:1`, `GoogleService-Info-prod.plist` |
| Firebase 프로젝트 | `parentodo-4e4c6` | `parentodo-4e4c6`(같음) |
| 경로 B의 `client_id`·JWT `sub` | dev bundle id | prod bundle id |

- **같은 것.** 두 앱은 Firebase 프로젝트 하나를 쓴다(두 plist의 `PROJECT_ID`). 그래서 Firebase Apple 제공자 설정(2.4)도 하나다. Team ID도 하나다.
- **다른 것.**
  - 경로 B에서 서버는 코드를 보낸 앱의 bundle id를 `client_id`와 `sub`로 써야 한다. 다른 bundle id를 쓰면 Apple이 교환을 거부한다(`invalid_client` 또는 `invalid_grant`로 추정, 미확인). 그래서 앱이 callable에 자기 bundle id를 함께 보낸다. 서버는 허용 목록(위 두 값)으로 확인한다.
  - 키 하나로 두 bundle id의 JWT를 서명할 수 있는지는 2.1의 묶음 관계에 달려 있다(미확인).
- **경로 A의 미확인 점.** Firebase 설정은 하나인데 코드는 두 bundle id에서 온다. Firebase가 `revokeToken`에서 어떤 `client_id`를 쓰는지 Firebase 문서에 적혀 있지 않다. dev 빌드의 실제 삭제(3절)와 prod 빌드의 실제 삭제를 **각각** 한 번씩 해야 확인된다.

## 5. 요약: 오너가 할 일

1. 2.0: Firebase Apple 제공자를 읽기만 하고 값을 적는다.
2. 2.1: 두 App ID의 Sign in with Apple과 묶음 관계를 확인하고 적는다.
3. 2.2: 기존 키와 `.p8`가 있는지 확인한다. 없으면 만들고 한 번만 받는다.
4. 2.3: Team ID와, 계정이 한국 기반인지 확인한다.
5. 3절의 비밀이 아닌 값을 리드에게 보낸다.
6. 2.4는 Q1이 경로 A로 정해진 뒤에만 한다. Services ID를 새로 만들어야 하고 계정이 한국 기반이면 엔드포인트가 먼저 있어야 하므로 멈추고 알린다. 2.5는 하지 않는다.

## 6. 출처

- Firebase, Authenticate Using Apple on Apple platforms: https://firebase.google.com/docs/auth/ios/apple
- Apple, Token validation: https://developer.apple.com/documentation/signinwithapplerestapi/generate-and-validate-tokens
- Apple, Token revocation: https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens
- Apple, Creating a client secret(Account and Organizational Data Sharing 판): https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret
- Apple, Processing changes for Sign in with Apple accounts: https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts
- Apple 도움말: Create a private key, Group apps for Sign in with Apple, Configure Sign in with Apple for the web, Enabling server-to-server notifications(각 절의 링크)
- Apple, Offering account deletion in your app: https://developer.apple.com/support/offering-account-deletion-in-your-app/

## 7. 이 안내가 확인하지 못한 것

- Sign in with Apple 키 생성의 primary App ID 선택 화면(문서 본문을 받지 못함).
- Sign in with Apple 판 client secret 문서(받은 판은 Account and Organizational Data Sharing).
- 일회용 `authorization_code`의 유효 시간.
- 개발자 계정이 한국 기반인지(Membership details에서 오너가 확인).
- Firebase `revokeToken`이 쓰는 `client_id`, 그리고 두 bundle id에서 한 설정으로 동작하는지.
- 실제 콘솔 화면 이름. Apple과 Firebase는 메뉴 이름을 바꾼다.

## 8. 리드·오너 질문

**Q1. 폐기를 어느 쪽이 할까?**
- (a) 경로 A(Firebase `revokeToken`). 서버에 비밀이 없고, 계정 삭제 조사 문서의 가정과 같다. 대신 두 bundle id에서 동작하는지는 실제 삭제로만 확인된다.
- (b) 경로 B(우리 서버). bundle id마다 `client_id`를 직접 정할 수 있고 재시도가 서버 안에서 끝난다. 대신 Secret Manager 비밀과 JWT 서명 코드가 생긴다.
- 추천 (a). 설정이 2.4 하나로 끝나고 저장소와 서버에 비밀이 없다. dev 실제 삭제에서 실패하면 (b)로 바꾼다. 1단계 키는 두 경로가 같이 쓴다. 단, Firebase에 Services ID가 비어 있고 계정이 한국 기반이면 (a)는 Q2의 엔드포인트가 먼저 있어야 한다. 그 경우 엔드포인트를 기다리지 않으려면 (b)가 빠르다.

**Q2. 서버 간 알림 엔드포인트를 계정 삭제 설계에 넣을까?**
- Apple 안내가 권하고(2.5), 한국 기반 계정의 새 Services ID에는 필수다.
- 추천: 넣는다. `consent-revoked`와 `account-deleted` 이벤트에서 같은 서버 삭제 단계를 돌린다. 이 안내의 범위 밖이므로 계정 삭제 설계 레인에 넘긴다.

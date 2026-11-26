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

결정(2026-11-26, 계정 삭제 설계 v2): **Firebase가 폐기한다.** 우리 서버가 Apple JWT를 만드는 방식(경로 B)은 지금 필요 없다. 기록으로만 부록 A에 둔다.

- 앱은 삭제 직전에 Apple로 다시 로그인하고, 받은 새 `authorizationCode`로 바로 `Auth.auth().revokeToken(withAuthorizationCode:)`를 부른다. 설계의 `revokeOnceRetrying(apple.code)`가 이것이다. 폐기가 실패해도 삭제는 기다리지 않고 진행한다.
- Firebase 문서: "Make sure you filled out the Services ID and OAuth code flow configuration section of the Sign in with Apple provider configuration"(https://firebase.google.com/docs/auth/ios/apple, Token revocation 절).
- 키를 두는 곳: **Firebase 콘솔의 Apple 제공자 설정**. Firebase 문서는 이렇게 적는다. "in the OAuth code flow configuration section, specify your Apple Team ID and the private key and key ID"(같은 문서, Enable Apple as a sign-in provider 절). Secret Manager에는 아무것도 두지 않는다.
- 그래서 오너가 할 설정은 넷이다. Services ID, Team ID, Key ID, private key(`.p8` 내용)를 Firebase 콘솔에 넣는다(2.4).
- 우리 서버 코드에는 Apple 엔드포인트 호출이 없다. Firebase가 대신 부른다.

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

### 2.4 Firebase Apple 제공자 채우기 (필수)

이 설정은 prod 로그인도 쓴다. 바꾸기 전에 2.0에서 적은 값을 옆에 둔다. 저장 뒤 Apple 로그인이 안 되면 그 값으로 되돌린다. 2.0에서 네 칸이 이미 채워져 있고 값이 2.1-2.3과 같으면 바꿀 것이 없다.

1. 2.0과 같은 화면을 연다. **Enable**은 그대로 둔다.
2. **Services ID and OAuth code flow configuration** 절을 채운다(Firebase 문서 기준 이름. 화면 이름이 다를 수 있다).
   - **Services ID**: 이 앱은 웹 로그인을 쓰지 않는다. 그래도 Firebase 문서는 폐기에 이 칸이 필요하다고 한다. 비어 있으면 Services ID를 만든다(https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web).
     - Identifiers에서 **+**, **Services IDs**를 고르고 식별자(예: `com.2pac.parentodo.signin`)를 적는다.
     - **Sign in with Apple > Configure**에서 2.1의 primary App ID를 고른다.
     - 도메인에 `parentodo-4e4c6.firebaseapp.com`, Return URL에 `https://parentodo-4e4c6.firebaseapp.com/__/auth/handler`를 넣는다(Firebase 문서가 이 URL을 적으라고 한다).
     - **멈춤 조건:** 등록 화면이 서버 간 알림 엔드포인트 URL을 필수로 요구하면 여기서 멈추고 리드에게 알린다. 한국 기반 개발자는 새 Services ID 등록 때 이 엔드포인트를 내야 한다(2.5).
   - **Apple team ID**: 2.3의 값.
   - **Key ID**: 2.2의 값.
   - **Private key**: `.p8` 파일 내용을 붙여 넣는다. 비밀을 넣는 곳은 여기 하나뿐이다.
3. **Save**.

### 2.5 서버 간 알림 엔드포인트 (선택, 지금은 하지 않는다)

- **제출에 필요 없다.** 계정 삭제 설계 v2는 `appleNotification`을 나중에 붙일 자리로만 둔다. 지금 만들지 않는다. 토큰 폐기는 1절의 호출만으로 된다.
- 이 알림이 하는 일: 사용자가 Apple 쪽에서 동의를 철회하거나(`consent-revoked`) Apple 계정 삭제를 요청하면(`account-deleted`) Apple이 우리 서버에 알린다. 메일 전달 설정 변경(`email-disabled`, `email-enabled`)도 온다. 형식은 Apple이 서명한 JWS다(https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts).
- Apple 계정 삭제 안내는 이 엔드포인트를 쓰라고 권한다. "Use server-to-server notification endpoints to process changes for Sign in with Apple accounts."(https://developer.apple.com/support/offering-account-deletion-in-your-app/)
- **예외 하나.** 같은 안내에 이 문장이 있다. "developers based in the Republic of Korea must provide a server‑to‑server notification endpoint when registering a new Services ID." 그래서 2.4에서 Services ID를 **새로** 만들어야 하고 개발자 계정이 한국 기반이면, 엔드포인트가 먼저 있어야 할 수 있다. 그때는 2.4의 멈춤 조건대로 멈춘다. 이미 Services ID가 있으면 해당하지 않는다.
- 나중에 붙일 때의 위치: App ID 편집 화면의 **Sign in with Apple > Configure**에 있는 서버 간 알림 엔드포인트 URL 칸이다. primary App ID에만 등록할 수 있고, 묶음과 키마다 URL은 하나다. 스킴, 호스트, 경로를 모두 적은 절대 URL이어야 하고 TLS 1.2 이상이 필요하다(https://developer.apple.com/help/account/configure-app-capabilities/enabling-server-to-server-notifications).

## 3. 배포 없이 확인하는 법과 리드에게 보낼 것

| 단계 | 볼 곳 | 맞는 상태 |
|------|-------|-----------|
| 2.1 | Identifiers의 두 App ID | 둘 다 Sign in with Apple이 켜져 있고, primary/묶음 관계를 적었다 |
| 2.2 | Keys 목록과 키 상세 | Sign in with Apple이 켜진 키가 있고, 그 키의 `.p8`를 내가 갖고 있다(Download 버튼이 꺼져 있으면 이미 받은 것이다) |
| 2.2 | 키 상세의 primary App ID | 2.1의 primary와 같다. 두 App ID가 모두 primary이면 키가 어느 쪽에 연결됐는지 적는다(다른 쪽 앱의 폐기는 미확인, 4절) |
| 2.3 | Membership details | Team ID가 앱 서명 팀과 같다 |
| 2.0 | Firebase Apple 제공자 | Enable 켜짐. 채워진 칸의 Team ID, Key ID가 2.2-2.3의 값과 같다 |
| 2.4 | Firebase Apple 제공자, Services ID 상세 | 네 칸이 채워졌다. Return URL이 `https://parentodo-4e4c6.firebaseapp.com/__/auth/handler` |

- 이 확인은 설정이 **있다**는 것만 보여 준다. 폐기가 **동작한다**는 증거는 아니다. 그 증거는 구현 뒤 dev 빌드의 실제 삭제 한 번이다. 테스트 Apple 계정으로 삭제한 뒤 iPhone **설정 > Apple 계정 > 로그인 및 보안 > Apple로 로그인**에서 앱이 사라졌는지 본다(메뉴 이름은 iOS 판에 따라 다르다).
- **리드에게 보낼 것(비밀 아님):**
  - Key ID, Team ID.
  - 키가 연결된 primary App ID.
  - 두 App ID의 primary/묶음 관계.
  - Services ID 식별자(있으면).
  - Firebase Apple 제공자 각 칸이 채워져 있는지(예/아니오).
  - 2.0에서 적은 Firebase 칸의 상태(값은 Team ID, Key ID, Services ID만).
  - 개발자 계정이 한국 기반인지, 그리고 2.4에서 멈췄는지.
- **절대 보내지 않을 것:** `.p8` 파일이나 그 내용, Firebase 콘솔 화면 중 private key 칸이 보이는 스크린샷.

## 4. dev 앱과 prod 앱

| | dev | prod |
|---|-----|------|
| bundle id | `com.2pac.parentodo.dev` | `com.2pac.parentodo.prod` |
| 출처 | `parentodo-ios/fastlane/Fastfile:58`, `GoogleService-Info-dev.plist` | `Fastfile:131`, `fastlane/Appfile:1`, `GoogleService-Info-prod.plist` |
| Firebase 프로젝트 | `parentodo-4e4c6` | `parentodo-4e4c6`(같음) |

- **같은 것.** 두 앱은 Firebase 프로젝트 하나를 쓴다(두 plist의 `PROJECT_ID`). 그래서 Firebase Apple 제공자 설정(2.4)도 하나이고, Services ID, Team ID, Key ID, private key도 한 벌이다.
- **다른 것.** Apple 쪽에서 두 앱은 App ID가 다르다. 두 App ID가 한 묶음인지(2.1)에 따라 키 하나가 두 앱의 코드를 다룰 수 있는지가 갈린다(미확인).
- **미확인 점.** Firebase 설정은 하나인데 코드는 두 bundle id에서 온다. Firebase가 `revokeToken`에서 어떤 `client_id`를 쓰는지 Firebase 문서에 적혀 있지 않다. dev 빌드의 실제 삭제와 prod 빌드의 실제 삭제를 **각각** 한 번씩 해야 확인된다(3절). 설계상 폐기가 실패해도 삭제는 진행되므로, 실패는 삭제 결과가 아니라 3절의 "Apple로 로그인" 목록에서만 보인다.

## 5. 요약: 오너가 할 일

1. 2.0: Firebase Apple 제공자를 읽기만 하고 값을 적는다.
2. 2.1: 두 App ID의 Sign in with Apple과 묶음 관계를 확인하고 적는다.
3. 2.2: 기존 키와 `.p8`가 있는지 확인한다. 없으면 만들고 한 번만 받는다.
4. 2.3: Team ID와, 계정이 한국 기반인지 확인한다.
5. 2.4: Firebase Apple 제공자의 네 칸을 채운다. 새 Services ID 등록이 엔드포인트를 요구하면 멈추고 알린다.
6. 3절의 비밀이 아닌 값을 리드에게 보낸다. 2.5는 하지 않는다.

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
- 개발자 계정이 한국 기반인지, 그리고 그때 새 Services ID 등록 화면이 엔드포인트를 실제로 막는지.
- Firebase `revokeToken`이 쓰는 `client_id`, 그리고 두 bundle id에서 한 설정으로 동작하는지.
- 실제 콘솔 화면 이름. Apple과 Firebase는 메뉴 이름을 바꾼다.

## 8. 결정 (2026-11-26)

리드 전달, 계정 삭제 설계 v2(imac 레인) 기준:
- 폐기는 경로 A다. 앱이 Apple 재로그인 직후 `revokeToken(withAuthorizationCode:)`를 부른다. 서버 JWT(경로 B)는 지금 필요 없다.
- 서버 간 알림은 설계에 `appleNotification` 자리로만 남고, 지금 만들지 않는다. 제출에 필요 없다(2.5의 한국 예외는 남는다).

## 부록 A. 경로 B: 우리 서버가 폐기할 때 (지금 필요 없음)

경로 A가 막히면(예: 두 bundle id 중 하나에서 Firebase 폐기가 실패) 이 방식으로 바꿀 수 있다. 2.2의 키를 그대로 쓴다.

- 서버가 두 번 부른다.
  1. `POST https://appleid.apple.com/auth/token`에 `client_id`, `client_secret`, `code`, `grant_type=authorization_code`를 보낸다. 응답에 `refresh_token`이 온다(https://developer.apple.com/documentation/signinwithapplerestapi/generate-and-validate-tokens).
  2. `POST https://appleid.apple.com/auth/revoke`에 `token=<refresh_token>`, `token_type_hint=refresh_token`을 보낸다. 성공하면 본문 없이 200이 온다. 이미 폐기된 토큰도 200이다(https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens).
- `authorization_code`는 로그인마다 받는 짧은 일회용 코드다. 폐기 엔드포인트는 받지 않으므로 먼저 토큰으로 바꾼다. 유효 시간은 문서에서 찾지 못했다(미확인).
- `client_id`와 JWT `sub`는 코드를 받은 앱의 bundle id다(4절 표). 앱이 자기 bundle id를 callable에 보내고, 서버는 두 값의 허용 목록으로 확인한다.
- `client_secret`은 ES256 JWT다. 헤더 `kid: <KEY_ID>`, 본문 `iss: <TEAM_ID>`, `iat`, `exp`(6개월 이내), `aud: https://appleid.apple.com`, `sub`. 형식 출처는 Account and Organizational Data Sharing 판 "Creating a client secret"이다(https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret). Sign in with Apple 판은 받지 못했다(미확인).
- `.p8`는 Google Cloud Secret Manager(프로젝트 `parentodo-4e4c6`)에 둔다. 이 기준 커밋의 `functions/src`에는 `defineSecret` 사용이 없다(grep 0건).

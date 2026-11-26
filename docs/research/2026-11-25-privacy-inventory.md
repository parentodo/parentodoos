# 개인정보 인벤토리: 실제 수집과 선언의 차이 (2026-11-25)

<!-- cites-at: e4752bcd537bb6360b6d17ca8b127ce7fee74f2d -->

작성일 2026-11-25. 기준 브랜치 `origin/docs/account-deletion-research` (`0d6a4782`). 대상은 미국 시장의 iPhone 앱이다. 이 문서는 리서치 기록이다. 법률 판단이나 App Store Connect 제출 결정이 아니다. 근거는 저장소 코드와 아래에 인용한 공개 문서이며, 빌드나 실기기 네트워크 캡처로는 확인하지 않았다.

전제: 계정 삭제 설계([[research/2026-11-25-account-deletion]])에서 오너가 Q7을 (a)로 결정했다. 기기 식별자만 비우고 Crashlytics는 90일 보관하며, 개인정보처리방침에 보관 기간을 적는다.

## 0. 요약

- 저장소에는 개인정보처리방침 본문도, 앱 안의 처리방침 링크도, 현재 App Store Connect "App Privacy" 답변 기록도 없다. 라벨을 다룬 문서는 둘뿐이고 둘 다 낡았다. `docs/archive/superseded/2026-11-02/policies/privacy/ip-geolocation-privacy-guide.md:22-40`은 freeipapi 시절의 Coarse Location 선언과 처리방침 문구 초안이다(역사 자료). `docs/research/product/growth-stack-research.md:125-128`은 후보 스택 기준의 Privacy Label 표다. `parentodo-web/public/`에는 초대 링크 페이지(`index.html`, `invite.html`, `dev-invite.html`)만 있다. 비교할 수 있는 선언은 `parentodo-ios/Parentodo/Resources/PrivacyInfo.xcprivacy` 하나다. 처리방침이 저장소 밖에 있는지, ASC에 무엇을 답했는지는 오너가 확인해야 한다(Q1).
- 매니페스트와 실제 수집이 다른 지점 가운데 큰 것은 넷이다.
  1. 앱은 ATT 권한을 요청하고 결과를 서버에 저장한다. 그런데 매니페스트는 `NSPrivacyTracking=false`이고, 앱에는 IDFA를 쓰는 경로가 없다.
  2. Crash Data는 `Linked=false`로 선언했지만 Crashlytics에 Firebase uid를 붙인다.
  3. Member의 이름, 성별, 생일 또는 출산 예정일과 Todo 내용을 서버에 저장하는데, 매니페스트에는 이 항목이 하나도 없다. 출산 예정일은 Apple이 "Sensitive Info"의 예로 드는 "pregnancy or childbirth information"에 해당할 수 있다.
  4. Cloud Functions는 모든 callable의 uid와 입력·출력을 Cloud Logging에 남긴다. 기본 보관 기간은 30일이다.
- 브리프가 가정한 FCM(푸시 토큰)은 없다. 알림은 로컬 알림뿐이다.

## 1. SDK 목록

근거: `parentodo-ios/project.yml`의 `dependencies`, `parentodo-ios/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.

- 링크하는 제품: FirebaseCore, FirebaseAuth, FirebaseAppCheck, FirebaseFirestore, FirebaseCrashlytics, FirebaseAnalyticsCore (firebase-ios-sdk 13.1.1), GoogleSignIn, GoogleSignInSwift (10.1.0), 시스템 프레임워크 AppTrackingTransparency.
- **FirebaseMessaging은 없다.** `project.yml`에 제품이 없고, Sources에서 `registerForRemoteNotifications|deviceToken|fcmToken|Messaging`를 grep하면 0건이다. 알림은 `UNUserNotificationCenter` 로컬 예약뿐이다(`Sources/App/LiveNotificationCenter.swift`).
- **FirebaseAnalyticsCore는 광고 식별자 지원을 뺀 변형이다.** firebase-ios-sdk 13.1.1의 `Package.swift`에서 `FirebaseAnalyticsCoreWrapper`는 `GoogleAppMeasurementCore`에 의존한다. IDFA 경로는 별도 제품 `FirebaseAnalyticsIdentitySupport`에 있다. GoogleAppMeasurement 13.0.1의 `Package.swift`에서 `GoogleAdsOnDeviceConversion`은 `GoogleAppMeasurementTarget`(전체 제품)만 의존하고 `GoogleAppMeasurementCoreTarget`은 의존하지 않는다. 그래서 `google-ads-on-device-conversion-ios-sdk`는 Package.resolved에 있지만 앱 바이너리에는 링크되지 않는다고 본다(추론, 빌드 산출물로 미확인).
  - 출처: https://raw.githubusercontent.com/firebase/firebase-ios-sdk/13.1.1/Package.swift , https://raw.githubusercontent.com/google/GoogleAppMeasurement/13.0.1/Package.swift
- 그 밖의 전이 의존성: app-check(AppCheckCore) 12.0.0, appauth-ios, gtmappauth, gtm-session-fetcher, googleutilities, googledatatransport, promises, nanopb, leveldb, grpc-binary, abseil-cpp-binary, interop-ios-for-google-sdks.

## 2. 실제 수집 인벤토리

각 항목: 데이터 · 사용자 연결(linked) 여부 · 추적(tracking) 여부 · 보관 기간 · 근거.

### 2.1 Firestore에 저장하는 사용자 데이터 (앱 기능)

- **사용자 문서 `users/{uid}`**: `uid`, `email`, `signUpDate`, `lastLoginDate`, `locale`, `onboarded`, `family_id`, `member_id`, `attConsentStatus`. 연결됨, 추적 아님. 보관 기간은 계정이 있는 동안이고, 계정 삭제 설계가 지운다. 근거: `Sources/Repositories/UserRepository.swift:69-114`, `parentodo-ios/firestore.rules:1220-1223`.
  - Apple 분류 후보: Contact Info > Email Address, Identifiers > User ID.
- **`lastLoginCity`, `lastLoginCountry`**: 2026-11-10부터 새로 쓰이지 않는다. `GeoRepository.fetchLoginCity()`가 항상 `nil`을 반환한다(`Sources/Repositories/GeoRepository.swift`). 하지만 Rules가 아직 이 필드를 허용하고, 그 전에 가입한 사용자 문서에는 값이 남아 있을 수 있다(미확인). 남아 있다면 Coarse Location이다.
- **Member 문서 `family/{fid}/members/{mid}`**: `name`, `role`, `gender`, `birth_date`, `birth_civil_date`, `is_born`, `anchors`, `user_id`. 연결됨, 추적 아님. 근거: `firestore.rules:1095-1107`, `Sources/Repositories/FamilyRepository.swift:152-180`.
  - 아직 태어나지 않은 아이는 `birth_date`에 출산 예정일을 담는다(`Sources/Models/ScheduleResolver.swift:149` "For pregnant members, birthDate stores the due date", `AnchorKind.dueDate` `Sources/Models/DataModelSchedulePolicy.swift:7`).
  - Apple 분류 후보: Contact Info > Name, Other Data(생일·성별), **Sensitive Info**(출산 예정일, 임신 상태).
- **Todo, 구독, operation 문서**: 제목, 메모(`memo`), 일정 창, 완료 기록, 행위자 uid·member id. 연결됨, 추적 아님.
  - 보관 기간: 보관(archive)된 Todo는 30일 뒤 삭제하고, 끝난 operation은 7일 뒤 삭제한다(`functions/src/lifecycle-retention.js:1-2`). 가족을 지우면 `FAMILY_HARD_DELETE_SUBCOLLECTIONS`(`lifecycle-retention.js:7-16`)를 지운다. `customTodoReceipts`와 `operationReceipts`는 이 목록에 없어 남는다(계정 삭제 문서 7절).
  - Apple 분류 후보: User Content > Other User Content.
- **초대(invite)**: 토큰, 짧은 코드, 만료 시각. 연결됨. Cloud Logging에는 `[redacted]`로 남는다(`functions/src/callable-logging.js:3-8`).

### 2.2 Firebase Authentication과 로그인 제공자

- Apple, Google, 이메일·비밀번호, 이메일 링크로 로그인한다(`Sources/Repositories/AuthRepository.swift`). Auth는 이메일과 제공자 식별자를 저장한다. `AuthResult`는 `displayName`과 `photoURL`도 매핑하지만(`Sources/Models/AuthResult.swift`), Firestore나 로그에 쓰는 코드는 찾지 못했다.
- Firebase 문서: "Collects users' email addresses as provided by the developer when using email password or email link authentication, or as contained in the response from a federated provider". 출처: https://firebase.google.com/docs/ios/app-store-data-collection
- 보관: "Firebase Authentication keeps logged IP addresses for a few weeks. It retains other authentication information until the Firebase customer initiates deletion of the associated user, after which data is removed from live and backup systems within 180 days." 출처: https://firebase.google.com/support/privacy
- Google Sign-In SDK가 Google에 보내는 데이터는 GoogleSignIn 자체 매니페스트가 선언한다(3절).

### 2.3 Firebase Analytics (FirebaseAnalyticsCore)

- 수집 경로: 화면 조회 이벤트 `screen_view`(`AnalyticsParameterScreenName`)뿐이다(`Sources/Repositories/AnalyticsRepository.swift:39-43`). 자동 화면 보고는 꺼져 있다(`Info.plist` `FirebaseAutomaticScreenReportingEnabled=false`). 기본 이벤트 파라미터는 `environment`(debug/prod)다.
- 사용자 속성: `family_id`(가족 문서 id). `setUserID`는 쓰지 않는다(`AnalyticsRepository.swift:45-47`).
- 그 밖에 SDK가 자동 수집하는 것: Google 문서 "An app instance id is automatically assigned to each instance of an app, for purposes of computing user metrics throughout Analytics. By default, this identifier is not associated with a user identifier, like screen name or account ID, or with a device's advertising identifier." 출처: https://support.google.com/analytics/answer/10285841 (Firebase 공개 문서가 Analytics 항목을 이 글로 넘긴다). 세션·first_open 같은 자동 이벤트와 기기 정보의 세부 목록은 이 글에서 뽑지 못했다(미확인). IDFA는 Core 변형이라 수집하지 않는다고 본다(1절).
- 연결 여부: `family_id`가 Firestore 가족과 바로 이어지므로 **연결됨**으로 보는 것이 안전하다. 매니페스트도 Product Interaction을 `Linked=true`로 선언했다.
- 추적: 아니다. 광고 연동이나 제3자 데이터와 결합하는 코드가 없다. 다만 GA 속성에서 Google Signals나 광고 연결을 켰는지는 콘솔 설정이라 저장소로 확인할 수 없다(Q4).
- 보관: "you can set the retention period of user-level data to: 2 months 14 months". 출처: https://support.google.com/analytics/answer/7667196 . 현재 속성의 값은 미확인이다(Q4).

### 2.4 Firebase Crashlytics

- 크래시 스택, 기기·OS 정보는 SDK가 항상 수집한다.
- 앱이 붙이는 것:
  - `setUserID(uid)`. 로그인할 때 Firebase uid 전체를 붙인다(`Sources/ViewModels/LoginViewModel.swift:114, 158`). 로그아웃할 때는 빈 문자열로 바꾼다(`AuthRepository.swift:205`).
  - 커스텀 키 `auth_provider`(`LoginViewModel.swift:115, 159`).
  - 비치명 오류(`CrashLogger.record`). `DiagnosticEvent`의 `context`에는 uid 앞 8자, 제공자, 동작 이름, `error_description`이 들어간다. SDK의 `NSError.userInfo`는 이메일이 섞일 수 있어 보내지 않는다(`Sources/Models/DiagnosticEvent.swift`).
  - breadcrumb 로그(`CrashLogger.log`). 로그인 단계, Firestore 리스너 오류 문자열, operation id, ATT 상태 같은 내용이다(`UserRepository.swift:57, 110`, `FirestoreTodoSyncStorage.swift:84, 104` 등).
- Firebase 문서: "Usage dependent: Collects any custom keys, logs, and free-text user IDs that developers attach to crash reports." 출처: https://firebase.google.com/docs/ios/app-store-data-collection
- 연결 여부: uid가 붙으므로 **연결됨**이다. Apple 기준으로 계정 식별자를 통해 사용자와 이어지는 데이터는 linked다(4절 인용).
- 보관: "Firebase Crashlytics keeps crash stack traces, extracted minidump data, and associated identifiers (including Crashlytics Installation UUIDs and Firebase installation IDs) for 90 days before starting the process of removing it". 출처: https://firebase.google.com/support/privacy

### 2.4a FirebaseSessions (Crashlytics가 끌어오는 의존성)

- firebase-ios-sdk 13.1.1의 `FirebaseCrashlytics` 타깃은 `FirebaseSessions`, `FirebaseInstallations`, `GoogleDataTransport`에 의존한다(`Package.swift`). 그래서 Crashlytics를 링크하면 Sessions도 들어온다.
- Firebase 문서: "FirebaseSessions Always collected: Collects metadata about app performance, such as the bundle ID, OS information, SDK version, and network connection type to monitor app quality. Collects usage data such as the time an app was backgrounded to group performance metrics into user sessions". 출처: https://firebase.google.com/docs/ios/app-store-data-collection
- Apple 분류 후보: Diagnostics > Performance Data 또는 Other Diagnostic Data. 매니페스트에 없다.

### 2.5 Firebase App Check

- `DeviceCheckProviderFactory`를 쓴다(`Sources/App/ParentodoApp.swift:26, 51`). Firebase 문서: "If the DeviceCheck provider is installed, collects the DCDevice token from DeviceCheck." 출처: https://firebase.google.com/docs/ios/app-store-data-collection
- 초대 조회(`lookupFamilyInvite`)에만 App Check를 강제한다(`functions/src/index-invites.js:67`. `functions/` 전체에서 `enforceAppCheck`는 이 1건이다). DeviceCheck 토큰은 기기 정품 확인용이고 사용자 계정에 저장하지 않는다. Apple 분류에서는 Device ID 후보로 검토할 수 있지만, 사기 방지(App Functionality)용 단기 토큰이라 별도 선언하지 않는 쪽이 일반적이다(판단, Q3에 포함).

### 2.6 ATT (App Tracking Transparency)

- 온보딩 뒤 `ATTPromptView`가 `requestTrackingAuthorization()`을 부르고, 결과 문자열을 `users/{uid}.attConsentStatus`에 저장한다(`Sources/Views/Auth/ATTPromptView.swift:66-67`, `Sources/App/RootView.swift:108`).
- `Info.plist` 문구: "We use this to show you relevant parenting content and offers." 화면 문구: "Used to deliver personalized content and recommendations for your child."
- 하지만 IDFA를 읽는 코드(`advertisingIdentifier`)가 없고, Analytics도 IDFA를 빼는 Core 변형이다. 저장소 전체에서 `attConsentStatus`는 쓰기(`UserRepository.swift:104-107`), Rules 값 검증(`firestore.rules:1243-1244, 1304-1305`), 모델 필드(`Sources/Models/ParentodoUser.swift:13`)에만 나온다. `functions/`에는 없다. 동의 결과로 동작을 바꾸는 코드는 없다. **추적하지 않으면서 추적 동의를 묻는 상태다.**

### 2.7 Siri, App Intents, Foundation Models

- `CaptureFuzzyTodoIntent`, `CaptureExactTodoToolIntent`, `OpenParentodoIntent`, `ParentodoAppShortcuts`가 있다. 자연어 해석은 `SystemLanguageModel.default`와 `LanguageModelSession`으로 한다(`Sources/App/FuzzyTodoModelReader.swift`). 이 API는 Apple의 기기 안 모델이므로 앱 서버로 보내지 않는다고 본다(사용한 API에서 추론).
- `IntentDonationManager`나 `INInteraction` donation 호출은 없다. grep 결과 0건이다.
- `SiriDialog.record`는 DEBUG 빌드에서만 기기 파일에 기록한다(`Sources/App/SiriDialog.swift:18-30`).
- 만들어진 Todo는 다른 Todo와 같이 Firestore에 저장된다(2.1).

### 2.8 Cloud Functions와 Cloud Logging, Cloud Trace

- `logCallable`은 모든 callable의 요청, 응답, 오류를 한 줄 JSON으로 남긴다. 필드는 `uid`, `databaseId`, `input`(=`request.data`), `output`이다(`functions/src/callable-logging.js:19-50`).
  - 가리는 키는 `token`, `inviteToken`, `shortCode`, `password` 등이다. `children`은 개수로 줄인다.
  - 그 밖의 입력은 그대로 남는다. 확인한 입력에는 family id, member id, todo id, 날짜, 보관(archive) 사유가 있다. 사용자 정의 Todo callable(`resolveCustomTodoWindow`)의 입력에는 제목이 없다(`Sources/Repositories/TodoLifecycleAPIRequests.swift:82-102`). 모든 callable의 출력을 전수 확인하지는 않았다.
- 오류 로그(`functions/src/index-shared.js:21, 38`)와 트리거 로그(`member-triggers.js`, `index-notifications.js`)는 family id, member id, uid를 남긴다.
- 앱은 FirebaseFunctions SDK를 링크하지 않는다(`project.yml`). callable은 `Endpoint.swift`를 거쳐 HTTP로 부른다. Cloud Run 요청 로그에 호출자 IP가 남는지는 확인하지 않았다(미확인).
- Cloud Trace: `functions/src/telemetry.js`가 OpenTelemetry로 HTTP·gRPC span을 보낸다. 샘플 비율 기본값은 1이다.
- 보관: Cloud Logging `_Default` 버킷의 프로젝트 기본값은 30일이고 설정할 수 있다. 출처: https://cloud.google.com/logging/quotas (표 "_Default project 30 days Configurable"). 실제 버킷 설정과 Trace 보관 기간은 미확인이다(Q5).
- 성격: 서버 운영 로그다. Apple 라벨에서는 앱이 수집한 User ID, Other Diagnostic Data에 포함된다. 처리방침에는 "서버 로그" 항목과 보관 기간으로 적는다.

### 2.9 제3자 목록

- Google(Firebase Auth, Firestore, Functions, Crashlytics, Analytics, App Check, Cloud Logging·Trace), Google Sign-In, Apple(Sign in with Apple, DeviceCheck, Foundation Models).
- freeipapi.com은 2026-11-10에 제거됐다(`GeoRepository.swift` 주석). 광고 SDK, 데이터 브로커, 다른 분석 SDK는 없다.

## 3. 프라이버시 매니페스트 (PrivacyInfo.xcprivacy)

### 3.1 앱 매니페스트 현황

- 파일 `parentodo-ios/Parentodo/Resources/PrivacyInfo.xcprivacy`가 있다.
  - `NSPrivacyTracking=false`이고 `NSPrivacyTrackingDomains`는 비어 있다.
  - 수집 데이터: Email Address(linked, App Functionality), User ID(linked, App Functionality·Analytics), Product Interaction(linked, App Functionality·Analytics), Crash Data(**not linked**, App Functionality).
  - Required reason API: UserDefaults `CA92.1`, File Timestamp `C617.1`.
- Required reason 정의(출처: https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons ):
  - `CA92.1`: "Declare this reason to access user defaults to read and write information that is only accessible to the app itself."
  - `C617.1`: "Declare this reason to access the timestamps, size, or other metadata of files inside the app container, app group container, or the app's CloudKit container."
  - 앱 코드에서 `UserDefaults`는 15곳에서 쓰고, App Group은 없으니 `CA92.1`이 맞다. 앱 코드에서 `creationDate|modificationDate|attributesOfItem|resourceValues`는 0건이다. 그래서 `C617.1`은 앱 코드가 아니라 예방 선언이거나 SDK 몫이다. SDK는 자기 매니페스트로 선언하므로 앱에 두어도 해롭지는 않다(판단).
- Apple은 required reason API를 "in code you write or included in a third-party SDK"에서 쓰면 이유를 선언하라고 한다. 출처: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api

### 3.2 SDK별 매니페스트

- firebase-ios-sdk 13.1.1의 `Package.swift`가 `Resources/PrivacyInfo.xcprivacy`를 리소스로 묶는 타깃: FirebaseCore, FirebaseCoreExtension, FirebaseCoreInternal, FirebaseAuth, FirebaseInstallations, FirebaseCrashlytics, FirebaseFirestore, FirebaseFirestoreInternalWrapper(그 밖에 앱이 쓰지 않는 ABTesting, Messaging, RemoteConfig). FirebaseSessions와 Crashlytics가 끌어오는 GoogleDataTransport는 이 목록에 없다(미확인).
  - 예: Crashlytics 매니페스트는 CrashData를 `Linked=false`로 선언한다(https://raw.githubusercontent.com/firebase/firebase-ios-sdk/13.1.1/Crashlytics/Resources/PrivacyInfo.xcprivacy ). 이 값은 SDK 기본 동작 기준이다. 앱이 uid를 붙이면 앱 쪽 선언은 linked가 된다.
- GoogleSignIn 10.1.0: `Package.swift`에 `.copy("Resources/PrivacyInfo.xcprivacy")`가 있다(https://raw.githubusercontent.com/google/GoogleSignIn-iOS/10.1.0/Package.swift ).
- 미확인: FirebaseSessions, FirebaseAppCheck, FirebaseAnalytics(바이너리 xcframework GoogleAppMeasurement), app-check(AppCheckCore), GoogleUtilities, GoogleDataTransport, GTMSessionFetcher, AppAuth, GTMAppAuth, Promises, nanopb, leveldb, grpc-binary, abseil. 바이너리 타깃은 zip 안을 열어야 하고, 나머지는 각 저장소의 `Package.swift`를 따로 읽어야 한다. Xcode의 "Generate Privacy Report"(Archive 기준)로 한 번에 확인하는 것이 가장 싸다(빌드가 필요하므로 이 기기에서는 하지 않았다).

## 4. Apple 정의 (인용)

출처: https://developer.apple.com/app-store/app-privacy-details/

- 제3자 코드: "You'll need to provide information about your app's privacy practices, including the practices of third-party partners whose code you integrate into your app".
- Linked: "You'll need to identify whether each data type is linked to the user's identity (via their account, device, or other details) by you and/or your third-party partners."
- Sensitive Info: "Such as racial or ethnic data, sexual orientation, pregnancy or childbirth information, disability, religious or philosophical beliefs, trade union membership, political opinion, genetic information, or biometric data".
- Crash Data: "Such as crash logs".
- 선택 공개(optional disclosure) 조건에는 "Collection of the data occurs only in infrequent cases that are not part of your app's primary functionality, and which are optional for the user"가 들어 있다. Member 정보와 Todo는 앱의 주 기능이라 이 예외에 해당하지 않는다.

## 5. 불일치 목록

비교 대상: `PrivacyInfo.xcprivacy`. 처리방침과 ASC 답변은 저장소에 없다.

### 5.1 수집하지만 선언하지 않음

1. **Member 이름** (Contact Info > Name, linked, App Functionality).
2. **아이 생일, 성별** (Other Data Types 또는 User Content, linked, App Functionality).
3. **출산 예정일, 임신 상태(`is_born=false`)** (Sensitive Info 후보, linked, App Functionality). Apple 정의가 "pregnancy or childbirth information"을 명시한다.
4. **Todo 제목, 메모** (User Content > Other User Content, linked, App Functionality).
5. **Firebase 앱 인스턴스 id, DeviceCheck 토큰** (Identifiers > Device ID 후보). 분류는 Q3.
6. **서버 로그의 uid와 id들**(그리고 IP 주소일 수 있음, 미확인). Apple 라벨에서는 User ID(이미 선언됨)와 Other Diagnostic Data로 덮을 수 있다. 처리방침에는 별도 항목이 필요하다.
6a. **FirebaseSessions의 성능·세션 메타데이터** (Performance Data 또는 Other Diagnostic Data, 2.4a).
7. **기존 사용자 문서의 `lastLoginCity`·`lastLoginCountry`** (Coarse Location). 값이 남아 있다면 해당한다(미확인, Q6).

### 5.2 선언이 실제와 다름

8. **Crash Data `Linked=false`**: Crashlytics에 uid를 붙이므로 linked가 맞다.
9. **`NSPrivacyTracking=false`와 ATT 요청**: 추적 선언은 실제와 맞다(추적 안 함). 그런데 ATT 프롬프트와 문구("relevant parenting content and offers")가 추적이나 광고를 암시한다. 선언과 화면이 서로 다른 말을 한다. 둘 중 하나를 고쳐야 한다(Q2).
10. **Crash Data에 Other Diagnostic Data가 빠짐**: 비치명 오류와 breadcrumb 로그는 크래시가 아닌 진단 데이터다(판단).

### 5.3 선언했지만 수집하지 않음

11. 없음. 다만 `C617.1`(File Timestamp)은 앱 코드에서 쓰지 않는다(3.1).

### 5.4 보관 기간이 어디에도 적혀 있지 않음

처리방침이 없으므로 아래 기간이 모두 미기재다.

- Crashlytics 90일(오너 결정 Q7이 처리방침 기재를 요구한다).
- GA4 사용자 수준 데이터 보관 2개월 또는 14개월(현재 값 미확인).
- Cloud Logging 기본 30일(설정 미확인).
- Auth 삭제 뒤 180일.
- 보관(archive)된 Todo 30일, 끝난 operation 7일.
- 탈퇴·가족 삭제 뒤 남는 `customTodoReceipts`와 `operationReceipts`(현재 무기한, 버그).

### 5.5 문서 쪽 낡은 기술

- `docs/policies/privacy/ip-geolocation-privacy-guide.md`는 아직 freeipapi 호출을 현재 구현으로 적는다. 2026-11-10 제거와 맞지 않는다. 같은 문서의 매니페스트 목록에는 Product Interaction이 빠져 있다. `docs/research/product/growth-stack-research.md:31`은 "현재 iOS 소스에는 `FirebaseAnalytics` 의존성이나 이벤트 로깅 호출이 없"다고 적지만, 지금은 FirebaseAnalyticsCore와 `screen_view`가 있다. 두 문서 모두 이번 범위에서 고치지 않았다.

## 6. 오너 질문

**Q1. 개인정보처리방침이 어디에 있나?**
- (a) 저장소 밖(노션, 웹)에 있다. URL과 본문을 주면 이 표와 대조한다.
- (b) 아직 없다. 새로 쓴다.
- 근거: App Review Guidelines 5.1.1(i) "All apps must include a link to their privacy policy in the App Store Connect metadata field and within the app in an easily accessible manner. The privacy policy must clearly and explicitly: Identify what data, if any, the app/service collects, how it collects that data, and all uses of that data." 출처: https://developer.apple.com/app-store/review/guidelines/ . 앱 설정 화면에는 처리방침 링크가 없다(Sources에서 외부 `URL(string:`은 `Endpoint.swift`뿐).
- 추천: (b)라면 `parentodo-web/public/privacy.html`로 Firebase Hosting에 올린다. 같은 URL을 ASC와 앱 설정 화면에 건다. 본문은 이 문서 2절의 항목과 5.4절의 보관 기간을 그대로 옮긴다.

**Q2. ATT 프롬프트를 어떻게 할까?**
- (a) 프롬프트, `NSUserTrackingUsageDescription`, `attConsentStatus`, AppTrackingTransparency 링크를 모두 뺀다.
- (b) 유지하고 실제 추적을 도입한다(IdentitySupport, 광고 연동). 그러면 매니페스트, ASC, 처리방침을 모두 "추적함"으로 바꿔야 한다.
- (c) 그대로 둔다.
- 추천 (a). 지금은 동의 결과를 쓰는 곳이 없다. 화면이 "offers"를 약속하는데 선언은 추적 안 함이라 심사와 사용자 신뢰 모두에 불리하다. (c)는 선언과 화면의 모순이 남는다.

**Q3. Member, Todo, 식별자를 Apple 라벨에서 어떻게 분류할까?**
- (a) Name, Other User Content, Other Data, Sensitive Info(출산 예정일)를 모두 linked·App Functionality로 선언한다. Device ID는 선언하지 않는다.
- (b) (a)에 더해 Device ID(앱 인스턴스 id)를 Analytics 목적으로 선언한다.
- (c) Sensitive Info는 빼고 Other Data로만 둔다.
- 추천 (b). GA는 앱 인스턴스 id를 자동으로 붙이고, 이 앱은 그 기록에 `family_id` 속성을 함께 단다(2.3). 그래서 Device ID를 linked로 보는 편이 안전하다. 과소 선언은 심사 거절과 신뢰 문제가 되지만, 과대 선언은 라벨이 조금 길어질 뿐이다. 출산 예정일은 Apple 정의 문구에 그대로 들어맞으므로 (c)는 권하지 않는다.

**Q4. GA4 속성 설정을 확인해 줄 수 있나?**
- 확인할 것: 데이터 보관 기간(2개월 또는 14개월), Google Signals, 광고 링크(Google Ads 등).
- 추천: 보관 2개월, Signals와 광고 링크는 끈다. 그래야 "추적 안 함" 선언과 맞는다. 처리방침에 그 기간을 적는다.

**Q5. 서버 로그를 어떻게 둘까?**
- (a) 지금처럼 callable 입력·출력 전체를 남기고 30일 보관을 처리방침에 적는다.
- (b) `input`과 `output`을 키 이름과 id만 남기도록 줄이고, 보관을 30일 이하로 둔다.
- 추천 (b). 현재 입력에 이름이나 제목은 없지만, 새 callable이 생기면 그대로 로그로 흘러간다. 허용 목록 방식이 앞으로도 안전하다. 코드 변경이므로 별도 이슈로 다룬다.

**Q6. 예전 사용자 문서의 `lastLoginCity`·`lastLoginCountry`를 지울까?**
- (a) 일회성 스크립트로 필드를 지우고 Rules에서 뺀다.
- (b) 그대로 두고 처리방침에 Coarse Location을 적는다.
- 추천 (a). 더 쓰지 않는 데이터를 보관할 이유가 없다. 먼저 prod에 값이 몇 건 있는지 조회한다.

**Q7. Crash Data의 linked 문제는 어느 쪽으로 풀까?**
- (a) 매니페스트와 ASC를 linked로 고친다.
- (b) `setUserID(uid)`를 빼고 not linked를 유지한다.
- 추천 (a). 오너 결정 Q7(기기 식별자만 비움)은 uid가 붙어 있다는 전제다. 지원 대응에 uid가 쓸모 있다. (b)를 고르면 breadcrumb의 uid 앞 8자도 함께 빼야 한다.

## 7. 확인하지 않은 것

- 실제 바이너리의 링크 여부(on-device conversion SDK 미링크 추론)와 SDK 전체의 매니페스트. Xcode Privacy Report로 확인해야 한다.
- 각 callable 출력 전체의 필드.
- GA4, Cloud Logging, Cloud Trace의 콘솔 설정값.
- ASC에 현재 등록된 App Privacy 답변과 처리방침 URL.

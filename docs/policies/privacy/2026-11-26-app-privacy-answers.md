# App Store Connect "App Privacy" 답변 초안 (2026-11-26)

상태: 초안. 오너 확인 뒤 App Store Connect(ASC)에 입력한다. 작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`).
근거: [[research/2026-11-25-privacy-inventory]]와 이 기준 커밋의 코드. 인벤토리는 이 브랜치에 없다. 브랜치 `docs/privacy-inventory` 커밋 `02ec7af6`의 `docs/research/2026-11-25-privacy-inventory.md`이고, 아래 "인벤토리 2.x"는 그 문서의 절이다. 그래서 이 문서는 그 레인이 들어간 뒤에 들어가야 링크가 맞는다. 5.2절의 최소 버전 게이트 설계 링크도 브랜치 `docs/min-version-gate-research`에 있다. 코드 줄 번호는 모두 이 기준 커밋에서 다시 확인했다. 빌드, Xcode Privacy Report, 실기기 네트워크 캡처는 하지 않았다.
위치: 저장소에 `docs/release/` 폴더가 없다. 개인정보·심사 대응 규칙은 `docs/policies/privacy/`에 둔다(`docs/policies/README.md` "privacy/").

## 0. 전제와 오너 결정

오너 결정(2026-11-25, 인벤토리 6절 질문):

- Q2: 추적하지 않는다. ATT 프롬프트를 뺀다.
- Q3 (b): Name, Other User Content, Other Data, Sensitive Info(출산 예정일)를 linked, App Functionality로 선언한다. Device ID(Analytics 앱 인스턴스 id)를 Analytics로 선언한다.
- Q7 (a): Crash Data를 linked로 고친다.
- FirebaseSessions는 인벤토리가 찾은 의존성이다(인벤토리 2.4a). 그것을 Performance Data로 선언하는 것은 오너 결정이 아니라 이 문서의 제안이다(Q3).

이 기준 커밋에는 **ATT 코드가 아직 있다**(`Sources/Views/Auth/ATTPromptView.swift` at b60cc66e, line 66, `Sources/App/RootView.swift` at b60cc66e, line 45, `Resources/Info.plist` at b60cc66e, line 37). 앱 안 계정 삭제도 아직 없다. 두 변경 뒤에 달라지는 점은 5절에 적는다.

## 1. ASC 질문의 순서

출처: App Store Connect Help, "Manage app privacy", https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy

1. "In the sidebar, click App Privacy. On the right, click Get Started. In the dialog that appears, indicate whether you or your third-party partners collect data from your app."
2. "If the answer is yes, select "Yes, we collect data from this app" and then click Next. Select all of the data you or your third-party partners collect from this app and click Save."
3. "In the Data Types section, click each data type and answer the questions that follow."
4. 마지막에 "Publish"를 누르면 "your responses are accurate ... and that you will promptly update your responses if your data practices change"에 동의한다.

3번에서 데이터 종류마다 묻는 세 가지는 Apple의 라벨 설명 페이지가 정의한다. 출처: "App privacy details on the App Store", https://developer.apple.com/app-store/app-privacy-details/

- **용도(purposes).** 예: App Functionality는 "Such as to authenticate the user, enable features, prevent fraud, implement security measures, ensure server up-time, minimize app crashes, improve scalability and performance, or perform customer support"다. Analytics는 "Using data to evaluate user behavior, including to understand the effectiveness of existing product features, plan new features, or measure audience size or characteristics"다.
- **사용자 연결(linked).** "You'll need to identify whether each data type is linked to the user's identity (via their account, device, or other details) by you and/or your third-party partners." 연결하지 않으려면 수집 전에 "Stripping data of any direct identifiers, such as user ID or name"같은 보호가 있어야 한다.
- **추적(tracking).** "“Tracking” refers to linking data collected from your app about a particular end-user or device, such as a user ID, device ID, or profile, with Third-Party Data for targeted advertising or advertising measurement purposes, or sharing data collected from your app about a particular end-user or device with a data broker."

ASC 화면의 질문 문구는 위 도움말 페이지에 그대로 나오지 않는다. 그래서 이 문서는 질문을 위 세 정의로 적는다(화면 문구 미확인).

## 2. 1번 질문: 데이터를 수집하는가

**답: "Yes, we collect data from this app".**

"Collect"의 정의는 "transmitting data off the device in a way that allows you and/or your third-party partners to access it for a period longer than what is necessary to service the transmitted request in real time"다(app-privacy-details). 이 앱은 Firestore에 Member와 Todo를 저장하고, Crashlytics와 Analytics로 데이터를 보낸다(인벤토리 2.1, 2.3, 2.4).

## 3. 2번 질문: 고를 데이터 종류와 3번 질문의 답

11종을 고른다. 모든 종류에서 추적은 **No**다. 근거:

- IDFA를 읽는 코드가 없다.
- Analytics는 광고 식별자를 빼는 `FirebaseAnalyticsCore`다(`parentodo-ios/project.yml:56-57`, 인벤토리 1절).
- 광고 SDK나 데이터 브로커가 없다(인벤토리 2.9).
- 남은 위험: GA 속성의 Google Signals와 광고 연결은 콘솔 설정이라 저장소로 확인할 수 없다(인벤토리 Q4). 둘 다 꺼져 있어야 "No"가 맞다.

| ASC 데이터 종류(분류) | 수집 | 용도 | Linked | 추적 | 인벤토리 | 코드 근거 |
|---|---|---|---|---|---|---|
| Name (Contact Info) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #1 | `Sources/Repositories/FamilyCreation.swift:26, 71, 109` Member `name`, `firestore.rules:1096-1097` |
| Email Address (Contact Info) | 예 | App Functionality | 예 | 아니오 | 2.1, 2.2 | `Sources/Repositories/UserRepository.swift:76` `users/{uid}.email` |
| Sensitive Info | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #3 | `Sources/Models/ScheduleResolver.swift:149` "For pregnant members, birthDate stores the due date", `FamilyCreation.swift:112` `is_born` |
| Other User Content (User Content) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #4 | 사용자가 쓴 Todo 제목: 사용자 정의 Todo 생성 `Sources/Repositories/TodoRepositoryOperationTransactions.swift:254-260`(`customTodoDocumentData`), 작업 payload의 `title`(`firestore.rules:865-868`). 메모: `Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:22-63`, 제목·메모 수정 Rules `firestore.rules:740`. Guide의 검진·접종 Todo 완료 기록도 여기에 든다(오너 Q4, Health가 아님) |
| User ID (Identifiers) | 예 | App Functionality, Analytics | 예 | 아니오 | 2.1, 2.3, 2.4, 2.8 | `UserRepository.swift:75` uid, `Sources/Store/Auth/SignInService.swift:94` Crashlytics uid, `Sources/Repositories/AnalyticsRepository.swift:46` `family_id` 사용자 속성, `functions/src/callable-logging.js:23` 서버 로그 uid |
| Device ID (Identifiers) | 예 | Analytics, App Functionality | 예 | 아니오 | 2.3, 5.1 #5 | GA가 자동으로 붙이는 앱 인스턴스 id(SDK 동작, 코드 호출 없음). `AnalyticsRepository.swift:46`가 같은 기록에 `family_id`를 붙인다. Crashlytics·FirebaseSessions의 설치 수준 id(Crashlytics Installation UUID, Firebase installation ID, 인벤토리 2.4)가 App Functionality 용도다 |
| Product Interaction (Usage Data) | 예 | Analytics | 예 | 아니오 | 2.3 | `AnalyticsRepository.swift:39-43` `screen_view` |
| Crash Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4, 5.2 #8 | `SignInService.swift:94` `CrashLogger.setUserID` |
| Performance Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4a, 5.1 #6a | Crashlytics 링크(`parentodo-ios/project.yml:54-55`)가 FirebaseSessions를 끌어온다(firebase-ios-sdk 13.1.1 `Package.swift`) |
| Other Diagnostic Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4, 2.8, 5.2 #10 | `Sources/Models/DiagnosticEvent.swift:8-27` 비치명 오류 context. 그 context에 uid 앞 8자가 들어간다(예: `UserRepository.swift:56`). `callable-logging.js:23, 39-42` callable 로그의 uid와 입력·출력. Firebase Auth가 몇 주 보관하는 로그인 IP 주소(남용 방지, 인벤토리 2.2)도 여기에 든다(오너 Q5) |
| Other Data Types (Other Data) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #2 | `FamilyCreation.swift:26, 109` `gender`, `Sources/Repositories/FamilyRepository.swift:171` `birth_date` |

결정과 제안의 구분:

- **오너 결정(2026-11-25):** Name, Other User Content, Other Data Types, Sensitive Info, Device ID(Analytics), Crash Data linked, 모든 종류 추적 No.
- **오너 결정(2026-11-26, 8절):** Product Interaction은 Analytics만(Q1). Device ID에 App Functionality를 더함(Q2). Performance Data와 Other Diagnostic Data를 linked로 선언(Q3). 검진·접종 완료는 Other User Content(Q4). 로그인 IP는 Other Diagnostic Data에 포함(Q5).
- **지금 매니페스트에 이미 있음:** Email Address, User ID, Product Interaction, Crash Data.
- 이제 표의 모든 줄이 오너 결정이다.
- **Performance Data의 linked 근거:** 출처가 없다. Sessions 이벤트가 어떤 식별자를 싣는지 문서로 확인하지 못했다. Crashlytics가 같은 설치에 uid와 Firebase installation ID를 붙이므로 linked로 답하는 쪽이 보수적이라는 판단이다.

종류별 메모:

- **Name.** Apple 정의 "Such as first or last name". 부모와 아이 Member의 이름이다. Rules가 필수로 요구한다(`firestore.rules:1102` `hasAll(['name', 'role'])`).
- **Sensitive Info.** Apple 정의에 "pregnancy or childbirth information"이 들어 있다. 아직 태어나지 않은 아이의 출산 예정일과 `is_born == false`가 여기에 해당한다.
- **Other Data Types.** Apple 정의 "Any other data types not mentioned". 태어난 아이의 생일과 성별이다. 생일은 Apple의 다른 분류에 맞는 항목이 없다(판단).
- **User ID의 Analytics 용도.** Analytics는 `setUserID`를 쓰지 않는다(인벤토리 2.3). 하지만 가족 문서 id(`family_id`)를 사용자 속성으로 단다. Apple 정의 "other user- or account-level ID"에 들어맞으므로 Analytics 용도를 남긴다. 지금 매니페스트도 같다.
- **Product Interaction의 용도.** 지금 매니페스트는 App Functionality와 Analytics다. 화면 조회 이벤트는 앱 기능에 쓰이지 않으므로 Analytics만 남긴다(오너 Q1).
- **Device ID.** 오너 결정은 Analytics 앱 인스턴스 id다. DeviceCheck 토큰(App Check, `Sources/App/ParentodoApp.swift:26, 51`)은 정품 확인용 단기 토큰이라 선언하지 않는다(인벤토리 2.5, 오너 Q3). Crashlytics도 기기 수준 id(Crashlytics Installation UUID, Firebase installation ID)를 90일 보관한다(인벤토리 2.4 인용). 이 용도로 App Functionality를 더한다(오너 Q2).
- **선언하지 않는 것.**
  - IP 주소: Apple은 "Declare the relevant data types based on how you use IP address, such as precise location, coarse location, device ID, or diagnostics."라고 한다. 또 "if an authentication token or IP address is sent on a server call and not retained ... you do not need to disclose this"라고 한다(app-privacy-details). 이 앱은 IP를 위치로 쓰지 않는다. Firebase Auth는 IP를 "a few weeks" 보관한다(인벤토리 2.2). 처리방침 초안도 이를 적는다. IP는 위치로 쓰지 않으므로 Other Diagnostic Data에 포함해 답한다(오너 Q5). Coarse Location으로 선언하지 않는다.
  - Coarse Location: 예전 사용자 문서의 `lastLoginCity`·`lastLoginCountry`는 이 버전이 수집하지 않는다(인벤토리 2.1). ASC 도움말은 "make sure your responses reflect the data collected only from that app version"이라고 한다. 남은 값 정리는 인벤토리 Q6이다.
  - Push 토큰: FCM이 없다(인벤토리 1절).
  - Siri 자연어 해석: 기기 안 모델이다(인벤토리 2.7). 만들어진 Todo는 Other User Content에 들어간다.

## 4. PrivacyInfo.xcprivacy 변경 제안 (적용하지 않음)

대상: `parentodo-ios/Parentodo/Resources/PrivacyInfo.xcprivacy`. 키 이름은 Apple 문서의 값 목록에서 가져왔다. 출처: https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatype (값 목록은 문서 JSON https://developer.apple.com/tutorials/data/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatype.json 에서 읽었다. `.md` 버전에는 값 표가 빠져 있다), 용도 값은 https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatypepurposes .

Apple: "Third-party SDKs need to provide their own privacy manifest files that record the types of data they collect. Your app's privacy manifest file doesn't need to cover data collected by third-party SDKs that your app links to."(https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests). 그래도 아래는 앱 매니페스트에 적는다. 이유는 두 가지다.

- Crash Data는 앱이 uid를 붙여서 linked가 된다. SDK 매니페스트는 `Linked=false`다(인벤토리 3.2).
- ASC 답변과 매니페스트를 한 표로 맞춰 두면 Xcode Privacy Report와 비교하기 쉽다.

```diff
 	<key>NSPrivacyCollectedDataTypes</key>
 	<array>
 		<dict>
 			<key>NSPrivacyCollectedDataType</key>
 			<string>NSPrivacyCollectedDataTypeEmailAddress</string>
 			...그대로
 		</dict>
 		<dict>
 			<key>NSPrivacyCollectedDataType</key>
 			<string>NSPrivacyCollectedDataTypeUserID</string>
 			...그대로 (AppFunctionality, Analytics)
 		</dict>
 		<dict>
 			<key>NSPrivacyCollectedDataType</key>
 			<string>NSPrivacyCollectedDataTypeProductInteraction</string>
 			<key>NSPrivacyCollectedDataTypeLinked</key>
 			<true/>
 			<key>NSPrivacyCollectedDataTypeTracking</key>
 			<false/>
 			<key>NSPrivacyCollectedDataTypePurposes</key>
 			<array>
-				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
 				<string>NSPrivacyCollectedDataTypePurposeAnalytics</string>
 			</array>
 		</dict>
 		<dict>
 			<key>NSPrivacyCollectedDataType</key>
 			<string>NSPrivacyCollectedDataTypeCrashData</string>
 			<key>NSPrivacyCollectedDataTypeLinked</key>
-			<false/>
+			<true/>
 			<key>NSPrivacyCollectedDataTypeTracking</key>
 			<false/>
 			<key>NSPrivacyCollectedDataTypePurposes</key>
 			<array>
 				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
 			</array>
 		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeName</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeSensitiveInfo</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeOtherUserContent</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeOtherDataTypes</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeDeviceID</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAnalytics</string>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypePerformanceData</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
+		<dict>
+			<key>NSPrivacyCollectedDataType</key>
+			<string>NSPrivacyCollectedDataTypeOtherDiagnosticData</string>
+			<key>NSPrivacyCollectedDataTypeLinked</key>
+			<true/>
+			<key>NSPrivacyCollectedDataTypeTracking</key>
+			<false/>
+			<key>NSPrivacyCollectedDataTypePurposes</key>
+			<array>
+				<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
+			</array>
+		</dict>
 	</array>
```

- `NSPrivacyTracking`는 `false` 그대로, `NSPrivacyTrackingDomains`는 빈 배열 그대로다.
- `NSPrivacyAccessedAPITypes`(UserDefaults `CA92.1`, File Timestamp `C617.1`)는 바꾸지 않는다(인벤토리 3.1).
- Product Interaction의 App Functionality 삭제(Q1), Device ID의 App Functionality(Q2), Performance Data·Other Diagnostic Data 추가(Q3)는 모두 2026-11-26 오너 결정이다.
- 이 블록은 읽기용이다. "...그대로"로 줄인 곳이 있어 `git apply`로 적용할 수 없다.
- 적용 뒤 확인: Xcode에서 Archive하고 "Generate Privacy Report"를 만든다. ASC 표(3절)와 한 줄씩 대조한다. Apple은 이 보고서를 "Refer to this report when you provide your app's privacy details in App Store Connect"라고 한다(describing-data-use-in-privacy-manifests). 이 기기에서는 빌드를 하지 않았다.

## 5. 이후 변경으로 달라지는 점

### 5.1 ATT 제거(오너 Q2)가 들어간 뒤

- ASC 답변: 바뀌지 않는다. 모든 종류가 이미 추적 "No"다. 제거하면 화면과 선언의 모순(인벤토리 5.2 #9)이 사라진다.
- 매니페스트: 바뀌지 않는다(`NSPrivacyTracking=false`).
- 함께 지울 것(이 기준 커밋의 위치):
  - `Resources/Info.plist` at b60cc66e, line 37 `NSUserTrackingUsageDescription`과 `en/ja/ko.lproj/InfoPlist.strings`의 같은 키.
  - `parentodo-ios/project.yml` at b60cc66e, line 62 `AppTrackingTransparency.framework`.
  - `Sources/App/RootView.swift` at b60cc66e, line 45 `ATTPromptView` 호출과 `Sources/Views/Auth/ATTPromptView.swift`.
  - `UserRepository.swift` at b60cc66e, line 107 `attConsentStatus` 쓰기, `Sources/Models/ParentodoUser.swift` at b60cc66e, line 13 필드, Rules의 값 검증(인벤토리 2.6).
  - 기존 사용자 문서에 남은 `attConsentStatus` 값(정리 스크립트 필요 여부는 별도 판단).
- 개인정보처리방침 초안(`parentodo-web/public/privacy.html`, `docs/privacy-policy` 레인)에 ATT 문구가 있으면 함께 고친다.

### 5.2 앱 안 계정 삭제가 들어간 뒤

- ASC 데이터 종류와 linked 답: 바뀌지 않는다. 삭제는 수집 종류를 바꾸지 않는다.
- 달라지는 것:
  - App Review 5.1.1(v)의 계정 삭제 요구를 채운다([[research/2026-11-25-account-deletion]]).
  - 처리방침의 보관 기간 문장. Crashlytics 90일, Auth 삭제 뒤 180일, 삭제 뒤 남는 `customTodoReceipts`·`operationReceipts` 처리(인벤토리 5.4).
  - ASC "user privacy choices URL"(선택 항목, 1절 도움말 페이지)에 삭제 안내 페이지를 걸 수 있다.
  - 최소 버전 게이트의 차단 화면에 계정 삭제 버튼이 보이기 시작한다([[plans/data-model/2026-11-26-min-version-gate-design]], 브랜치 `docs/min-version-gate-research`).
- 계정 삭제가 Crashlytics uid를 지우지 않는다면(오너 Q7은 기기 식별자만 비움), Crash Data는 계속 linked다.

## 5a. 처리방침 초안과의 대조

대상: 브랜치 `docs/privacy-inventory` 커밋 `02ec7af6`의 `parentodo-web/public/privacy.html`.

- 라벨에 있고 처리방침에도 있는 것: 11종 모두. 이름, 이메일, 사용자 ID, 아이 생일·성별, 출산 예정일(민감 정보로 명시), Todo 제목·메모, 화면 조회, 분석용 기기 식별자, 크래시 보고(사용자 ID 포함), 성능 데이터, 서버 로그.
- 처리방침에만 있는 것:
  - 로그인 IP 주소(Firebase Auth). 라벨 답은 Q5다.
  - Google 로그인의 이름과 프로필 사진 링크(Auth가 보관). 이름은 Name에 들어간다. 사진은 링크(URL)만 있고 앱이 사진을 받지 않으므로 Photos or Videos로 답하지 않는다(판단).
  - 기기 언어·지역, 가입일, 마지막 로그인일, 설정 완료 여부(`UserRepository.swift:65-66, 77-80`). Apple 분류에 맞는 항목이 없어 Other Data Types에 함께 든다고 본다(판단).
  - DeviceCheck 토큰. 라벨에서는 선언하지 않는다(오너 Q3).
  - 초대 코드. 계정과 이어진 앱 기능 데이터이고, 기존 종류(User ID, Other User Content) 밖의 운영 데이터다. 따로 답하지 않는다(판단).
- 라벨에만 있는 것: 없다.
- 처리방침의 "We do not collect ... data from Apple Health"는 HealthKit에 대해 맞다. Guide의 검진·접종 Todo는 Other User Content다(오너 Q4).
- 2026-11-26 결정에 맞춰 처리방침 초안을 고쳤다(브랜치 `docs/privacy-inventory` 커밋 `7f208846`). 크래시 보고에 설치 수준 식별자가 붙는다는 문장을 더했다(Q2). 검진·접종 Todo의 완료도 다른 Todo처럼 저장한다는 문장을 더했다(Q4). IP 문장(Q5)과 성능·진단 항목(Q3)은 이미 있어 그대로 두었다.

## 6. 확인하지 않은 것

- ASC 화면의 데이터 종류별 질문 문구(1절). 도움말 페이지와 라벨 설명 페이지에서 정의만 확인했다.
- ASC에 현재 등록된 답변. 오너만 볼 수 있다.
- GA 속성의 Google Signals, 광고 연결, 보관 기간(인벤토리 Q4).
- SDK 전체의 매니페스트와 실제 링크 여부. Xcode Privacy Report로 확인한다(4절 끝).
- FirebaseSessions가 보내는 데이터의 정확한 목록. 인벤토리 2.4a의 Firebase 문서 인용뿐이다.

## 7. 오너 질문

**Q1. Product Interaction의 용도에서 App Functionality를 뺄까?**
- (a) 뺀다. Analytics만 남긴다. (b) 지금 매니페스트대로 둘 다 둔다.
- 추천 (a). `screen_view`는 화면 조회 기록이고, 앱 기능은 그 값을 읽지 않는다(`AnalyticsRepository.swift:39-43`). 실제와 맞는 쪽이 낫다. 다만 과대 선언이라 심사 위험은 없다.

**Q2. Device ID 용도에 App Functionality를 더할까?**
- (a) 더한다. Crashlytics와 FirebaseSessions가 기기 수준 id(Crashlytics Installation UUID, Firebase installation ID)를 붙여 보관한다. (b) Analytics만 둔다(현재 오너 결정).
- 추천 (a). Firebase 개인정보 문서가 Crashlytics의 "associated identifiers (including Crashlytics Installation UUIDs and Firebase installation IDs)"를 90일 보관한다고 적는다(인벤토리 2.4). 과소 선언보다 과대 선언이 안전하다는 인벤토리 Q3의 원칙과 같다.

**Q3. Performance Data와 Other Diagnostic Data를 선언하고 linked로 답할까?**
- (a) 둘 다 선언하고 linked로 답한다. (b) 선언하지 않는다. SDK 매니페스트에 맡긴다.
- 추천 (a). 비치명 오류, breadcrumb, 서버 로그가 uid와 함께 남는다(3절 표). Sessions 데이터는 그 설치의 식별자와 함께 보관된다고 본다(근거 미확인). 처리방침 초안이 두 항목을 이미 적으므로, 라벨에서 빼면 둘이 어긋난다.

**Q4. Guide의 검진·접종 Todo를 Health로 볼까?**
- 사실: 번들 Guide에 검진·접종 항목이 있다(`vaccin|checkup|검진|접종` grep에 걸리는 파일: `Resources/guides/jp_middle_school_1.json`, `us_ca_baby_first_year.json`, `us_ca_childcare_hunt.json`, `us_ca_kindergarten_launch.json`). 부모가 그 Todo를 완료하면 "이 아이가 이 접종을 했다"는 기록이 서버에 남는다(완료 기록, 인벤토리 2.1).
- Apple 정의: Health는 "Health and medical data, including but not limited to data from the Clinical Health Records API, HealthKit API, Movement Disorder API, or health-related human subject research or any other user provided health or medical data"다.
- (a) Health를 linked, App Functionality로 더한다. (b) Other User Content로 충분하다고 본다.
- 추천 (a). "any other user provided health or medical data"에 접종 완료 기록이 들어갈 여지가 크다. 과소 선언보다 과대 선언이 안전하다(인벤토리 Q3의 원칙). 판단이 법률 해석에 가까우므로 오너가 정한다.

**Q5. 로그인 IP 주소를 라벨에서 어떻게 답할까?**
- (a) Other Diagnostic Data(남용 방지·보안, App Functionality)에 포함된다고 보고 따로 더하지 않는다. (b) Coarse Location으로 선언한다.
- 추천 (a). Apple은 IP 사용 방식에 맞는 종류로 답하라고 한다. 이 앱은 IP로 위치를 판단하지 않는다(freeipapi 제거, 인벤토리 2.1). 처리방침 초안의 문장과도 맞다.

## 8. 결정 (2026-11-26)

오너 답변(리드 전달), 2026-11-26:

- Q1 (a): Product Interaction의 용도는 Analytics만이다.
- Q2 (a): Device ID의 용도는 Analytics와 App Functionality다.
- Q3 (a): Performance Data와 Other Diagnostic Data를 선언하고 linked로 답한다.
- Q4 (b): Guide의 검진·접종 Todo 완료는 Health가 아니라 Other User Content다.
- Q5 (a)(리드 결정): 로그인 IP 주소는 Other Diagnostic Data에 포함한다.

3절 표, 4절 매니페스트 제안, 5a절 처리방침 대조를 이 결정에 맞췄다.

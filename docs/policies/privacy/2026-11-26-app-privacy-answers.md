# App Store Connect "App Privacy" 답변 초안 (2026-11-26)

상태: 초안. 오너 확인 뒤 App Store Connect(ASC)에 입력한다. 작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`).
근거: [[research/2026-11-25-privacy-inventory]](브랜치 `docs/privacy-inventory`, 아래 "인벤토리 2.x"는 그 문서의 절)와 이 기준 커밋의 코드. 코드 줄 번호는 모두 이 기준 커밋에서 다시 확인했다. 빌드, Xcode Privacy Report, 실기기 네트워크 캡처는 하지 않았다.
위치: 저장소에 `docs/release/` 폴더가 없다. 개인정보·심사 대응 규칙은 `docs/policies/privacy/`에 둔다(`docs/policies/README.md` "privacy/").

## 0. 전제와 오너 결정

오너 결정(2026-11-25, 인벤토리 6절 질문):

- Q2: 추적하지 않는다. ATT 프롬프트를 뺀다.
- Q3 (b): Name, Other User Content, Other Data, Sensitive Info(출산 예정일)를 linked, App Functionality로 선언한다. Device ID(Analytics 앱 인스턴스 id)를 Analytics로 선언한다.
- Q7 (a): Crash Data를 linked로 고친다.
- FirebaseSessions가 끌어오는 성능 데이터를 선언에 포함한다(인벤토리 2.4a).

이 기준 커밋에는 **ATT 코드가 아직 있다**(`Sources/Views/Auth/ATTPromptView.swift:66`, `Sources/App/RootView.swift:47`, `Resources/Info.plist:37`). 앱 안 계정 삭제도 아직 없다. 두 변경 뒤에 달라지는 점은 5절에 적는다.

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
| Name (Contact Info) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #1 | `Sources/Repositories/FamilyCreation.swift:26, 71, 109` Member `name`, `firestore.rules:1081` |
| Email Address (Contact Info) | 예 | App Functionality | 예 | 아니오 | 2.1, 2.2 | `Sources/Repositories/UserRepository.swift:86` `users/{uid}.email` |
| Sensitive Info | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #3 | `Sources/Models/ScheduleResolver.swift:149` "For pregnant members, birthDate stores the due date", `FamilyCreation.swift:112` `is_born` |
| Other User Content (User Content) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #4 | `Sources/Repositories/TodoMutationOperationGuideCodec.swift:88, 108` `title`, `memo` |
| User ID (Identifiers) | 예 | App Functionality, Analytics | 예 | 아니오 | 2.1, 2.3, 2.4, 2.8 | `UserRepository.swift:85` uid, `Sources/ViewModels/LoginViewModel.swift:109, 141` Crashlytics uid, `Sources/Repositories/AnalyticsRepository.swift:46` `family_id` 사용자 속성, `functions/src/callable-logging.js:23` 서버 로그 uid |
| Device ID (Identifiers) | 예 | Analytics | 예 | 아니오 | 2.3, 5.1 #5 | GA가 자동으로 붙이는 앱 인스턴스 id(SDK 동작, 코드 호출 없음). `AnalyticsRepository.swift:46`가 같은 기록에 `family_id`를 붙인다 |
| Product Interaction (Usage Data) | 예 | Analytics | 예 | 아니오 | 2.3 | `AnalyticsRepository.swift:39-43` `screen_view` |
| Crash Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4, 5.2 #8 | `LoginViewModel.swift:109, 141` `CrashLogger.setUserID` |
| Performance Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4a, 5.1 #6a | Crashlytics 링크(`project.yml:54-55`)가 FirebaseSessions를 끌어온다(firebase-ios-sdk 13.1.1 `Package.swift`) |
| Other Diagnostic Data (Diagnostics) | 예 | App Functionality | 예 | 아니오 | 2.4, 2.8, 5.2 #10 | `Sources/Models/DiagnosticEvent.swift:8-27` 비치명 오류 context, `callable-logging.js:39-42` callable 입력·출력 로그 |
| Other Data Types (Other Data) | 예 | App Functionality | 예 | 아니오 | 2.1, 5.1 #2 | `FamilyCreation.swift:26, 109` `gender`, `Sources/Repositories/FamilyRepository.swift:171` `birth_date` |

종류별 메모:

- **Name.** Apple 정의 "Such as first or last name". 부모와 아이 Member의 이름이다. Rules가 필수로 요구한다(`firestore.rules:1086` `hasAll(['name', 'role'])`).
- **Sensitive Info.** Apple 정의에 "pregnancy or childbirth information"이 들어 있다. 아직 태어나지 않은 아이의 출산 예정일과 `is_born == false`가 여기에 해당한다.
- **Other Data Types.** Apple 정의 "Any other data types not mentioned". 태어난 아이의 생일과 성별이다. 생일은 Apple의 다른 분류에 맞는 항목이 없다(판단).
- **User ID의 Analytics 용도.** Analytics는 `setUserID`를 쓰지 않는다(인벤토리 2.3). 하지만 가족 문서 id(`family_id`)를 사용자 속성으로 단다. Apple 정의 "other user- or account-level ID"에 들어맞으므로 Analytics 용도를 남긴다. 지금 매니페스트도 같다.
- **Product Interaction의 용도.** 지금 매니페스트는 App Functionality와 Analytics다. 화면 조회 이벤트는 앱 기능에 쓰이지 않으므로 Analytics만 남기는 것을 제안한다(Q1).
- **Device ID.** 오너 결정은 Analytics 앱 인스턴스 id다. DeviceCheck 토큰(App Check, `Sources/App/ParentodoApp.swift:30, 80`)은 정품 확인용 단기 토큰이라 선언하지 않는다(인벤토리 2.5, 오너 Q3). Crashlytics도 기기 수준 id(Crashlytics Installation UUID, Firebase installation ID)를 90일 보관한다(인벤토리 2.4 인용). 이 용도를 App Functionality로 더할지는 Q2다.
- **선언하지 않는 것.**
  - Coarse Location: 예전 사용자 문서의 `lastLoginCity`·`lastLoginCountry`는 이 버전이 수집하지 않는다(인벤토리 2.1). ASC 도움말은 "make sure your responses reflect the data collected only from that app version"이라고 한다. 남은 값 정리는 인벤토리 Q6이다.
  - Push 토큰: FCM이 없다(인벤토리 1절).
  - Siri 자연어 해석: 기기 안 모델이다(인벤토리 2.7). 만들어진 Todo는 Other User Content에 들어간다.

## 4. PrivacyInfo.xcprivacy 변경 제안 (적용하지 않음)

대상: `parentodo-ios/Parentodo/Resources/PrivacyInfo.xcprivacy`. 키 이름은 Apple 문서의 값 목록에서 가져왔다. 출처: https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatype (값 목록은 같은 경로의 문서 JSON에서 읽었다. `.md` 버전에는 값 표가 빠져 있다), 용도 값은 https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatypepurposes .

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
- Product Interaction의 App Functionality 삭제는 Q1의 답에 따른다.
- 적용 뒤 확인: Xcode에서 Archive하고 "Generate Privacy Report"를 만든다. ASC 표(3절)와 한 줄씩 대조한다. Apple은 이 보고서를 "Refer to this report when you provide your app's privacy details in App Store Connect"라고 한다(describing-data-use-in-privacy-manifests). 이 기기에서는 빌드를 하지 않았다.

## 5. 이후 변경으로 달라지는 점

### 5.1 ATT 제거(오너 Q2)가 들어간 뒤

- ASC 답변: 바뀌지 않는다. 모든 종류가 이미 추적 "No"다. 제거하면 화면과 선언의 모순(인벤토리 5.2 #9)이 사라진다.
- 매니페스트: 바뀌지 않는다(`NSPrivacyTracking=false`).
- 함께 지울 것(이 기준 커밋의 위치):
  - `Resources/Info.plist:37` `NSUserTrackingUsageDescription`과 `en/ja/ko.lproj/InfoPlist.strings`의 같은 키.
  - `project.yml:62` `AppTrackingTransparency.framework`.
  - `Sources/App/RootView.swift:47` `ATTPromptView` 호출과 `Sources/Views/Auth/ATTPromptView.swift`.
  - `UserRepository.swift:104` `attConsentStatus` 쓰기, `Sources/Models/ParentodoUser.swift:13` 필드, Rules의 값 검증(인벤토리 2.6).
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

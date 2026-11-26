# 최소 앱 버전 게이트 조사 (2026-11-26)

작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`). 리서치 기록이며 구현 결정이 아니다. 근거는 저장소 코드와 아래 인용한 공개 문서이고, 빌드나 에뮬레이터 실행으로 확인하지 않았다.

## 0. 왜 필요한가

Rules가 어떤 필드를 **필수**로 바꾸는 순간(첫 사례: Todo 생성의 `created_by_member_id`, phase 2), 그 필드를 모르는 예전 앱 빌드의 쓰기는 거부된다. 앱은 거부를 종료 상태로 처리하므로 부모가 만든 Todo가 사라진다. 그래서 그런 Rules 변경 전에 예전 빌드를 멈출 방법이 필요하다.

참고: 이 기준 커밋의 저장소에는 `created_by_member_id`가 어디에도 없다(`docs`, `firestore.rules`, `functions/src`, iOS Sources grep 0건). phase 2 계획 문서는 이 브랜치 밖에 있다.

## 1. 지금 저장소에 있는 것

### 1.1 버전 확인: 없음

- iOS Sources, `functions/src`, `firestore.rules`에서 `CFBundleShortVersionString|CFBundleVersion|appVersion|buildNumber|minVersion|RemoteConfig|forceUpdate`를 grep하면 0건이다.
- Firebase Remote Config SDK는 링크하지 않는다(`parentodo-ios/project.yml`의 dependencies에 없음).
- 앱 설정용 Firestore 문서도 없다. Rules에 `config` 같은 match가 없고, 마지막 `match /{document=**}`(`firestore.rules:1513`)이 나머지를 막는다.
- 쓰기에 앱 버전이나 빌드 번호를 싣지 않는다.

### 1.2 빌드 번호는 단조 증가가 아니다

- `project.yml:166-167`은 `MARKETING_VERSION: "1.0.0"`, `CURRENT_PROJECT_VERSION: 1`이다.
- 배포 레인은 `latest_testflight_build_number(app_identifier: ..., version: get_version_number(...)) + 1`로 빌드 번호를 정한다(`parentodo-ios/fastlane/Fastfile:70-75, 141-146`).
- 그래서 빌드 번호는 **마케팅 버전마다**, dev와 prod 앱마다 따로 센다(Fastfile에서 읽은 결과다. App Store Connect에서 확인하지 않았다). 버전이 1.1.0으로 오르면 빌드 번호가 다시 작아질 수 있다. 빌드 번호 하나로 "이보다 오래된 빌드"를 판정하면 틀린다.

### 1.3 App Check

- `DeviceCheckProviderFactory`를 쓰고(`Sources/App/ParentodoApp.swift:30, 80`), 강제는 `lookupFamilyInvite` callable 한 곳이다(`functions/src/index-invites.js:67`).
- App Check는 "정품 앱인가"만 증명한다. 앱 버전은 담지 않으므로 게이트로 쓸 수 없다(추론. App Check 토큰 내용은 이번에 문서로 확인하지 않았다).

### 1.4 큐가 어떻게 저장되고 앱 업데이트를 넘는가

- 작업(operation)은 `family/{fid}/operations/{oid}` Firestore 문서다(`Sources/Models/TodoMutationOperation.swift:8`). 앱은 `setData(..., completion: nil)`로 쓴다. 주석대로 Firestore 영구 캐시에 먼저 들어가고 오프라인에서도 바로 돌아온다(`Sources/Repositories/FirestoreTodoSyncStorage.swift:13-18`).
- 운영 빌드는 `PersistentCacheSettings()`를 쓴다(`Sources/App/FirestoreCachePolicy.swift:4-6`). Firebase 문서: "This optional feature caches a copy of the Cloud Firestore data that your app actively uses, which lets your app access the data while the device is offline. You can write, read, listen to, and query the cached data". 출처: https://firebase.google.com/docs/firestore/manage-data/enable-offline
- 앱 업데이트는 앱 컨테이너 데이터를 지우지 않으므로 캐시와 대기 중인 쓰기도 남는다고 본다(iOS 일반 동작에서 추론. 이번에 실기기로 확인하지 않았다).
- drain(`TodoMutationQueueRepository.swift:137-163`)은 캐시의 `queued` 작업을 읽어 순서대로 처리한다. 사용자 정의 Todo 생성은 `runTransaction`으로 Todo를 쓴다(`TodoRepositoryOperationTransactions.swift:11-34, 99`). Firebase 문서: "Transactions will fail when the client is offline." 출처: https://firebase.google.com/docs/firestore/manage-data/transactions . 그래서 Todo 문서 쓰기는 온라인일 때만 일어난다.
- 작업 문서의 Rules는 `schema_version == 1`과 닫힌 키 목록을 요구한다(`firestore.rules:977-987`, 앱 쪽 `TodoMutationOperationSchema.version = 1`).

### 1.5 거부된 작업은 어떻게 되는가

- Firestore 오류 코드 7(PERMISSION_DENIED)은 `TodoLifecycleAPIError.permissionDenied`가 된다(`TodoRepositoryClientLifecycleError.swift:56-60`). 주석은 "A code 7 here is an authority failure"라고 적는다.
- `permissionDenied`는 재시도 대상이 아니다(`TodoMutationOperation.swift:30-33`, `isRetryable`은 `network`, `server`만 true). `TodoMutationTerminalMapper`가 `.reject`로 바꾸고(`:42-45`), `persistOperationFailure`가 작업 문서를 `state: rejected`, `last_error_code: permission_denied`로 쓴다(`TodoMutationOperationFailure.swift:5-29, 66-78`). 거부된 작업은 다시 drain되지 않는다(`TodoMutationQueueRepository.swift:153`, `state == .queued`만).
- 예외는 `unauthenticated` 하나다. 로그인 중 로그아웃하면 작업을 남긴다(`TodoMutationOperationFailure.swift:11-12`).
- **두 번째 경로.** 작업 문서 자체의 생성(`setData`)이 Rules에 막히면 완료 콜백이 없으므로 앱은 모른다. Firestore SDK는 서버가 거부한 로컬 쓰기를 캐시에서 되돌린다. 그러면 작업이 `rejected` 표시도 없이 사라진다(SDK 동작에서 추론. 이 문장의 Firebase 원문은 찾지 못했다. 에뮬레이터 확인 필요). 작업 문서의 Rules를 "필수 필드 추가"로 바꾸면 이 경로가 열린다.
- Firestore Rules는 거부 사유를 구분해 돌려주지 못한다. 모든 거부는 PERMISSION_DENIED다. 그래서 앱은 "버전이 낮아서"와 "권한이 없어서"를 오류 코드로 가를 수 없다(Rules 언어의 성질. 이 결론이 2절 (c)를 좌우한다).

## 2. 선택지

각 선택지: 오프라인 동작 · 대기 작업의 운명 · 망가뜨리는 방법 · 시험 계획.

### (a) Firestore 설정 문서 + 업데이트 차단 화면 (권장 축)

- **모양.** 최상위 `appConfig/ios`(이름은 제안) 문서에 `min_write_level: Int`, `message`, `store_url`을 둔다. 로그인 사용자는 읽기만, 쓰기는 `false`(콘솔·Admin만).
- **앱.** 앱에 정수 상수 `ClientCompat.writeLevel`(제안)을 둔다. 쓰기 모양이 바뀌는 릴리스마다 1씩 올린다. 빌드 번호를 쓰지 않는 이유는 1.2절이다. 앱은 실행할 때와 포그라운드로 올 때 이 문서를 서버에서 읽고, 리스너로 변경을 받는다. `min_write_level > writeLevel`이면 다음을 한다.
  1. 업데이트 안내 화면을 띄운다(App Store 링크).
  2. **drain을 멈춘다.** 작업은 `queued`로 남는다. 이것이 핵심이다. 화면만 막고 drain을 계속하면 Todo가 그대로 사라진다.
  3. 새 쓰기(작업 생성)를 막는다. 화면이 이미 막지만, Siri 의도처럼 화면 밖 입구도 같은 판정을 거친다.
- **오프라인.** 캐시에 문서가 있으면 마지막 값으로 판정한다. 처음 실행처럼 캐시가 없으면 통과로 본다. drain은 어차피 온라인에서만 쓰므로, drain 직전에 `source: .server`로 한 번 더 읽고 실패하면 drain을 미룬다.
- **대기 작업.** 업데이트 전까지 `queued`로 캐시에 남고, 업데이트한 빌드가 drain한다. 그래서 **새 빌드는 예전 모양의 대기 작업도 처리할 수 있어야 한다.** `created_by_member_id`라면 작업의 `actor_member_id`에서 채울 수 있다.
- **비용.** 앱 쪽 판정 하나, 화면 하나, Rules match 하나. 읽기는 실행할 때마다 1회와 리스너다. 새 SDK는 없다.
- **망가뜨리는 법.**
  - 화면만 막고 drain 게이트를 빼먹는다.
  - drain 게이트를 `drainOperations` 밖(예: `replay`, Siri 경로)에 두지 않는다.
  - `writeLevel`을 올리지 않고 쓰기 모양을 바꾼다.
  - 업데이트 화면이 계정 삭제·로그아웃까지 막는다(제품 판단 필요, Q4).
  - 디자이너나 에이전트가 화면을 "닫기 가능"으로 바꾼다.
- **시험.**
  - 단위: 판정 함수(level, config) → 차단 여부. 캐시 없음, 오프라인, 같음, 낮음의 네 경우.
  - 통합(에뮬레이터): 작업을 큐에 넣고 `min_write_level`을 올린 뒤 drain했을 때 작업이 `queued`로 남는지. level을 맞춘 빌드가 같은 작업을 drain하는지.
  - UI: 차단 화면 렌더 테스트 1개.

### (b) Firebase Remote Config

- **모양.** `min_write_level` 파라미터를 Remote Config에 둔다.
- **오프라인.** Firebase 문서의 권장 전략은 "On startup, immediately activate previously fetched values"다. 출처: https://firebase.google.com/docs/remote-config/loading . 기본 fetch 간격은 12시간이다: "The default and recommended production fetch interval for Remote Config is 12 hours". 실시간 업데이트로 간격을 건너뛸 수 있다: "you can use real-time Remote Config to automatically fetch updated parameter values ... bypassing any minimum fetch interval setting". 출처: https://firebase.google.com/docs/remote-config/ios/get-started
- **대기 작업.** (a)와 같다. drain 게이트가 있어야 남는다.
- **비용.** 새 SDK(FirebaseRemoteConfig)를 링크한다. 그러면 privacy manifest, 개인정보처리방침 초안(`parentodo-web/public/privacy.html`)의 제3자 목록, App Privacy 답변을 고쳐야 한다. Rules와 Functions는 Remote Config 값을 읽지 못하므로 서버 쪽 강제에는 쓸 수 없다. 설정이 저장소 밖 콘솔에 있어 리뷰 영수증 흐름에 안 들어온다.
- **망가뜨리는 법.** (a)와 같은 실수에 더해, fetch 간격 때문에 올린 값이 최대 12시간 늦게 닿는다(실시간 리스너를 안 쓰면). 콘솔에서 기본값을 지우면 앱 기본값으로 돌아간다.
- **시험.** (a)와 같다. 에뮬레이터가 없어서 Remote Config는 단위 시험에서 주입으로 대신한다.
- **판단.** (a)보다 나은 점이 없다. 쓰지 않는 쪽을 권한다.

### (c) 모든 쓰기에 앱 수준을 싣고 Rules·Functions가 거부

- **모양.** 작업 문서와 Todo 문서에 `client_write_level`을 싣는다. Rules가 `request.resource.data.client_write_level >= get(appConfig).min_write_level`을 검사한다.
- **문제 1, 오류를 가를 수 없다.** Rules의 거부는 모두 PERMISSION_DENIED다(1.5절). 앱이 "낮은 버전이라 거부"를 비종료로 다루려면 결국 앱이 설정 문서를 읽어 자기 수준을 알아야 한다. 그러면 (a)로 돌아간다.
- **문제 2, 예전 빌드는 필드를 모른다.** 필드가 없는 쓰기를 거부하는 순간, 바로 그 예전 빌드의 Todo가 사라진다. 막으려던 일을 그대로 한다. 필드는 선택이어야 하고, 그러면 게이트가 되지 못한다.
- **문제 3, 비용.** Rules의 `get()`은 쓰기마다 읽기 1회로 과금되고, 거부돼도 과금된다: "you will be billed for reading documents even if your rules reject the request". 접근 호출 한도는 "10 for single-document requests and query requests. 20 for multi-document reads, transactions, and batched writes"다. 출처: https://firebase.google.com/docs/firestore/security/rules-conditions . 이미 `get()`을 많이 쓰는 Todo 생성 Rules가 한도에 가까워질 수 있다(미측정).
- **쓸모 있는 부분.** callable(Functions)은 `HttpsError("failed-precondition", ..., {reason: "client_too_old"})`처럼 구분되는 오류를 돌려줄 수 있다. 앱이 그 사유를 `remainQueued`로 매핑하면 비종료가 된다. 하지만 Todo 생성은 Firestore 직접 쓰기라서 이 경로를 타지 않는다.
- **판단.** 게이트로는 쓰지 않는다. `client_write_level`을 선택 필드로 실어 두면, 어떤 수준이 아직 쓰고 있는지 서버 데이터로 측정할 수 있다. 그 용도로만 권한다(Q3).

### (d) 그 밖의 선택지

- **(d1) 확장·축소(expand/contract) + 서버 보정.** "필수"를 마지막 단계로 미룬다.
  1. 새 필드를 선택으로 허용한다.
  2. 새 빌드가 필드를 쓴다.
  3. 필드가 빠진 Todo는 Functions 트리거(`onDocumentCreated`)가 작업의 `actor_member_id`로 채운다.
  4. 예전 빌드의 쓰기가 사라진 것을 측정한 뒤에만 Rules를 필수로 바꾼다.
  - 비용: 트리거 하나와 읽기 경로의 "없음" 처리.
  - **게이트가 없는 지금 이미 깔린 빌드를 보호하는 유일한 방법이다.** (a)는 게이트가 들어간 빌드부터만 멈출 수 있다.
- **(d2) App Store 단계적 출시(phased release)나 자동 업데이트.** 업데이트 속도를 바꿀 뿐 예전 빌드를 멈추지 않는다. 게이트가 아니다.
- **(d3) App Store 조회(iTunes lookup)로 스토어 최신 버전과 비교.** 오프라인에서 안 되고 스토어 반영 지연이 있다. "최신이 아니다"는 "쓰기가 안전하지 않다"와 다르다. 쓰지 않는다.
- **(d4) App Check.** 버전 정보가 없다(1.3절).

### 권장 조합

(a)와 (d1)을 함께 쓴다. (c)는 측정용 선택 필드로만 쓴다. (b)는 쓰지 않는다.

## 3. "필수로 바꾸는" Rules 변경의 순서 규칙

1. **게이트 빌드 출시.** (a)의 게이트와 `writeLevel = N`이 든 빌드를 먼저 낸다. 이 빌드는 아직 새 필드를 요구받지 않는다.
2. **확장.** Rules가 새 필드를 **선택**으로 허용하도록 배포한다(`hasOnly` 목록에 추가, `hasAll`에는 넣지 않음). 서버 보정 트리거(d1)도 함께 배포한다.
3. **새 쓰기 빌드 출시.** `writeLevel = N+1` 빌드가 새 필드를 쓰고, 예전 모양의 대기 작업도 새 모양으로 drain한다.
4. **측정.** 예전 수준(`client_write_level < N+1` 또는 필드 없음)의 쓰기와 GA의 앱 버전별 활성 사용자를 본다. 기준은 오너가 정한다(Q5).
5. **올리기.** `appConfig/ios.min_write_level = N+1`. 게이트가 있는 예전 빌드는 차단 화면을 띄우고 drain을 멈춘다.
6. **축소.** 그 뒤에만 Rules를 필수로 바꾼다(`hasAll`에 추가). 게이트 이전 빌드가 남아 있으면 이 단계에서 그 빌드의 Todo가 사라진다. 그래서 4단계 측정에 게이트 이전 빌드도 포함한다.
7. **되돌리기.** 6단계 Rules만 되돌리면 2단계 상태로 돌아간다. `min_write_level`은 내리지 않는다.

### 정적 검사 아이디어

- `scripts/verify/checks.d/`에 검사 하나(예: `47-rules-required-fields.sh`)를 둔다. 이 폴더의 검사는 pre-commit에서 staged 내용으로 돈다(`scripts/verify/checks.d/README`).
- 판정:
  1. 기준 커밋과 staged `parentodo-ios/firestore.rules`에서 함수마다 `hasAll([...])` 키 집합을 뽑는다. 현재 `hasAll(`은 18곳이다.
  2. 어떤 `create` 경로의 `hasAll`에 키가 **추가**됐으면, 같은 변경에 아래 둘이 함께 있어야 통과한다.
     - 저장소에 두는 `config/min-write-level.json`(제안. `appConfig/ios`에 배포하는 원본)의 값 증가.
     - 그 값 이상의 `ClientCompat.writeLevel`이 이미 기준 커밋에 있음. 새 수준을 쓰는 앱이 먼저 들어와 있어야 한다는 뜻이다.
  3. 실패 메시지에 3절 순서를 적는다.
- 한계: `hasAll` 말고 `'x' in data`나 `data.x is string` 같은 필수 표현도 있다. 처음에는 `hasAll` 추가만 잡고, `is` 검사 추가는 경고로 둔다.
- 검사의 증거: 검사를 넣을 때, 과거에 필수 필드를 추가한 실제 커밋 하나에서 이 검사가 실패하는지 보여 준다.

## 4. Apple 규칙

App Review Guidelines에는 **강제 업데이트를 직접 다루는 조항이 없다.** 출처: https://developer.apple.com/app-store/review/guidelines/ (본문에서 "update", "force"를 검색한 결과). 관련 조항은 다음과 같다.

- 2.5.2: "Apps should be self-contained in their bundles, and may not read or write data outside the designated container area, nor may they download, install, or execute code which introduces or changes features or functionality of the app, including other apps." 게이트는 코드를 내려받지 않고 App Store로 보낼 뿐이므로 이 조항에 걸리지 않는다(판단).
- 강제 금지 목록: "Apps must not force users to rate the app, review the app, download other apps, or other store-related actions in order to access functionality, content, or use of the app." 자기 앱 업데이트는 목록에 없다. 다만 "other store-related actions"가 넓게 읽힐 위험은 남는다(판단, Q4).
- 정상 기능 유지 의무: "even after your app has been approved, you should update your app to ensure it remains functional and engaging to new and existing customers."
- 심사 위험을 줄이는 방법(판단):
  - 차단은 쓰기 모양이 실제로 바뀌는 때에만 쓴다.
  - 차단 화면에서 App Store로 가는 버튼과 이유를 보인다.
  - 심사 빌드는 항상 최신 `writeLevel`이라 차단되지 않는다. 심사 메모에 기능을 적는다.

## 5. 오너 질문

**Q1. 지금 App Store에 공개된 빌드가 있고 실제 사용자가 있나?**
- (a) 있다. 게이트 이전 빌드가 깔려 있으므로 (d1) 확장·축소 없이는 phase 2를 못 한다.
- (b) 없다(TestFlight만). 게이트를 첫 공개 빌드에 넣으면 이후는 (a) 선택지만으로 충분하다.
- 추천: 사실 확인이다. (a)라면 phase 2 일정을 3절 1-4단계 뒤로 잡는다.

**Q2. 게이트 저장소는?**
- (a) Firestore 설정 문서. (b) Remote Config.
- 추천 (a). 새 SDK와 개인정보 문서 변경이 없고, Rules와 같은 저장소에서 리뷰된다.

**Q3. 쓰기에 `client_write_level`을 선택 필드로 실을까?**
- (a) 싣는다. 측정용이며 거부에는 쓰지 않는다. (b) 싣지 않고 GA 앱 버전만 본다.
- 추천 (a). GA는 "활성 사용자"를 세지만 "아직 예전 모양으로 쓰는 쓰기"를 세지 못한다. 3절 4단계의 판단 근거가 된다. 필드 하나라 비용이 작다.

**Q4. 차단 화면에서 무엇을 허용할까?**
- (a) App Store 버튼만. (b) App Store 버튼, 로그아웃, 계정 삭제. (c) 읽기 전용으로 앱을 쓰되 쓰기만 막기.
- 추천 (b). 계정 삭제(5.1.1(v))를 막지 않는 편이 안전하다. 다만 계정 삭제는 서버 callable이라 쓰기 모양과 무관하다. (c)는 화면마다 쓰기 입구를 막아야 해서 실수 여지가 크다.

**Q5. 6단계(필수화)로 넘어가는 기준은?**
- (a) 예전 수준 쓰기 0건, 14일 연속. (b) 예전 버전 활성 사용자 1% 미만. (c) 날짜로 정함.
- 추천 (a). 사라지는 것은 "쓰기"이므로 쓰기를 센다. Q3가 (a)여야 측정할 수 있다.

**Q6. 대기 작업을 새 모양으로 바꾸는 책임은?**
- (a) 새 빌드의 drain(앱). (b) 서버 트리거(d1)만.
- 추천 둘 다. 앱이 drain할 때 채우고, 트리거는 다른 경로로 들어온 쓰기를 보정한다.

## 6. 확인하지 않은 것

- 서버가 거부한 오프라인 `setData`가 캐시에서 되돌려져 작업이 사라지는지(1.5절). 에뮬레이터 시험으로 먼저 확인해야 한다.
- 앱 업데이트 뒤 Firestore 영구 캐시와 대기 쓰기가 남는지(실기기).
- Todo 생성 Rules의 현재 `get()` 사용 수와 한도 여유.
- phase 2 계획 문서의 정확한 필드 목록.

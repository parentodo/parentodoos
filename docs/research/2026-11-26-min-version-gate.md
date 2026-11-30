# 최소 앱 버전 게이트 조사 (2026-11-26)

<!-- cites-at: e4752bcd537bb6360b6d17ca8b127ce7fee74f2d -->

작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`). 리서치 기록이며 구현 결정이 아니다. 근거는 저장소 코드와 아래 인용한 공개 문서다. 빌드, 테스트, 에뮬레이터는 돌리지 않았다. 코드를 읽어 낸 결론과 추론은 구분해 적는다.

## 0. 요약

- 브리프의 전제는 "거부된 동기화 작업은 앱에서 종료 상태라 Todo가 사라진다"였다. **Todo 생성 두 경로(`guideCreate`, `customTodoCreate`)에서는 이 전제가 코드와 맞지 않는다.** Rules가 Todo 쓰기를 거부하면 그 작업은 `rejected`가 되지 않는다. `network`로 분류돼 `queued`로 남고, 끝없이 재시도된다(1.5절).
- 그래서 예전 빌드에서 실제로 생기는 피해는 두 가지다.
  1. **유실은 없지만 동기화가 멈춘다.** 거부된 작업이 큐 맨 앞을 막는다. 같은 사용자의 뒤 작업도 전부 서버에 가지 않는다. 사용자는 이유를 모른다.
  2. **작업 문서 자체의 Rules를 바꾸면 진짜 유실이 생길 수 있다.** 오프라인 `setData`가 거부되면 앱은 알지 못한다(1.5절 "두 번째 경로", 미확인).
- 권장: (a) Firestore 설정 문서 게이트와 (d1) 확장·축소를 함께 쓴다. (c)는 측정용 선택 필드로만 쓴다. (b)는 쓰지 않는다. 3절의 순서 규칙을 따르고, 정적 검사는 3절 끝의 설계를 쓴다.

참고: 이 기준 커밋에는 `created_by_member_id`가 어디에도 없다(`docs`, `firestore.rules`, `functions/src`, iOS Sources grep 0건). phase 2 계획 문서는 이 브랜치 밖에 있다.

## 1. 지금 저장소에 있는 것

### 1.1 버전 확인: 없음

- iOS Sources, `functions/src`, `firestore.rules`에서 `CFBundleShortVersionString|CFBundleVersion|appVersion|buildNumber|minVersion|RemoteConfig|forceUpdate`를 grep하면 0건이다.
- Firebase Remote Config SDK는 링크하지 않는다(`parentodo-ios/project.yml`의 dependencies에 없음).
- 앱 설정용 Firestore 문서도 없다. Rules에 `config` 같은 match가 없고, 마지막 `match /{document=**}`(``firestore.rules` at e4752bcd, line 1552`)이 나머지를 막는다.
- 쓰기에 앱 버전이나 빌드 번호를 싣지 않는다. callable 요청 헤더도 `Content-Type`과 `Authorization`뿐이다(`Sources/Repositories/TodoLifecycleAPIClientTransport.swift:13-14`).

### 1.2 빌드 번호는 단조 증가가 아니다

- `parentodo-ios/project.yml:169-170`은 `MARKETING_VERSION: "1.0.0"`, `CURRENT_PROJECT_VERSION: 1`이다.
- 배포 레인은 `latest_testflight_build_number(app_identifier: ..., version: get_version_number(...)) + 1`로 빌드 번호를 정한다(`parentodo-ios/fastlane/Fastfile:70-75, 141-146`).
- 그래서 빌드 번호는 마케팅 버전마다, dev와 prod 앱마다 따로 센다고 읽힌다. 버전이 1.1.0으로 오르면 빌드 번호가 다시 작아질 수 있다. 빌드 번호 하나로 "이보다 오래된 빌드"를 판정하면 틀린다(Fastfile을 읽은 결과다. App Store Connect의 실제 번호로 확인하지 않았다).

### 1.3 App Check

- `DeviceCheckProviderFactory`를 쓰고(`Sources/App/ParentodoApp.swift:26, 54`), 강제는 `lookupFamilyInvite` callable 한 곳이다(`functions/src/index-invites.js:67`).
- App Check는 "정품 앱인가"를 증명한다. 앱 버전을 담는다는 근거는 찾지 못했으므로 게이트로 쓰지 않는다(추론. 토큰 내용은 문서로 확인하지 않았다).

### 1.4 큐가 어떻게 저장되고 앱 업데이트를 넘는가

- 작업(operation)은 `family/{fid}/operations/{oid}` Firestore 문서다(`Sources/Models/TodoMutationOperation.swift:8`). 앱은 `setData(..., completion: nil)`로 쓴다. 주석대로 Firestore 영구 캐시에 먼저 들어가고 오프라인에서도 바로 돌아온다(`Sources/Repositories/FirestoreTodoSyncStorage.swift:13-18`).
- 운영 빌드는 `PersistentCacheSettings()`를 쓴다(`Sources/App/FirestoreCachePolicy.swift:4-6`). Firebase 문서: "This optional feature caches a copy of the Cloud Firestore data that your app actively uses, which lets your app access the data while the device is offline. You can write, read, listen to, and query the cached data". 출처: https://firebase.google.com/docs/firestore/manage-data/enable-offline
- 앱 업데이트는 앱 컨테이너 데이터를 지우지 않으므로 캐시와 대기 쓰기도 남는다고 본다(iOS 일반 동작에서 추론. 실기기로 확인하지 않았다).
- **새 빌드가 읽지 못하는 작업은 조용히 빠진다.** 작업 목록은 `compactMap`으로 디코드한다(`TodoMutationOperationCodec.swift:95-101`). `schema_version`이 앱의 `TodoMutationOperationSchema.version`(현재 1)과 다르거나, `type`, `actor_member_id`, `state` 같은 필드를 못 읽으면 `nil`이 되어 목록에서 사라진다(`TodoMutationOperationCodec.swift:14-25, 70-79`). 오류도 로그도 없다. 그래서 작업 문서 모양을 바꾸는 릴리스는 예전 모양도 계속 디코드해야 한다. 그렇지 않으면 업데이트 직후 대기 작업이 drain되지 않고 남는다.
- drain(`TodoMutationQueueRepository.swift:137-163`)은 캐시의 `queued` 작업을 읽어 순서대로 처리한다. Todo 생성 두 경로는 `runTransaction`으로 Todo를 쓴다(`guideCreate`: `TodoMutationQueueRepository.swift:233-248`, `customTodoCreate`: `TodoRepositoryOperationTransactions.swift:11-34, 95-107`). Firebase 문서: "Transactions will fail when the client is offline." 출처: https://firebase.google.com/docs/firestore/manage-data/transactions . 그래서 Todo 문서 쓰기는 온라인일 때만 일어난다.
- 사용자 정의 Todo 생성은 수령증(`customTodoReceipts`)이 없으면 Todo 쓰기 전에 callable `resolveCustomTodoWindow`를 먼저 부른다(`TodoRepositoryOperationTransactions.swift:21-30, 72-84`).

### 1.5 거부된 작업은 어떻게 되는가

작업 유형과 거부 지점에 따라 결과가 다르다.

| 경로 | 거부 지점 | 앱이 받는 오류 | 결과 |
|------|----------|---------------|------|
| `guideCreate` drain | Todo 쓰기 트랜잭션(Rules) | Firestore `NSError` 코드 7 그대로 | `network` → `queued` 유지, 재시도 |
| `customTodoCreate` drain | Todo 쓰기 트랜잭션(Rules) | Firestore `NSError` 코드 7 그대로 | `network` → `queued` 유지, 재시도 |
| `customTodoCreate` drain | callable `resolveCustomTodoWindow` | 분류기를 거친 `TodoLifecycleAPIError` | 상태별(아래) |
| 보관·삭제 등 client lifecycle | Firestore 트랜잭션 | `clientLifecycleError`가 코드 7을 `permissionDenied`로 변환 | `rejected`(종료) |
| 작업 문서 생성 | `setData`(Rules) | 앱은 받지 못함(완료 콜백 없음) | 미확인, 아래 "두 번째 경로" |

근거:

- 오류 코드 분류는 `operationErrorCode` 한 곳이다. `TodoLifecycleAPIError`가 아닌 오류는 모두 `.network`다: `guard let lifecycleError = error as? TodoLifecycleAPIError else { return .network }`(``TodoMutationOperationFailure.swift` at e4752bcd, line 104-105`).
- Firestore 오류 코드를 `TodoLifecycleAPIError`로 바꾸는 `clientLifecycleError`는 두 곳에서만 불린다. `TodoRepositoryClientLifecycle.swift:88`과 `TodoRepositoryCustomTodoEdit.swift:90`이다. 두 Todo 생성 drain은 `syncStorage.runTransaction`이 던진 오류를 그대로 올린다(`FirestoreTodoSyncStorage.swift:47-60`, `TodoMutationQueueRepository.swift:182-191`).
- `network`는 재시도 대상이다(`TodoMutationOperation.swift:29-34`). `TodoMutationTerminalMapper`는 `.remainQueued`를 고르고(`:42-45`), `persistOperationFailure`가 `attempt_count + 1`로 `queued`를 다시 쓴다(`TodoMutationOperationFailure.swift:28-46, 89-91`).
- 재시도 횟수에 상한이 없다. 지연만 최대 16초로 묶인다: `min(... + 1, 5)`, `Duration.seconds(1 << (attempt - 1))`(`TodoOperationDrainState.swift:30-34`). 재시도마다 Rules 평가와 문서 읽기가 다시 일어난다(비용 미측정).
- **머리 막힘(head-of-line blocking).** drain은 확인되지 않은 첫 작업에서 멈추고 나머지를 처리하지 않는다(`TodoMutationQueueRepository.swift:153-158`). 그래서 거부된 Todo 생성 하나가 같은 사용자의 뒤 작업(완료, 수정, 삭제)을 모두 막는다.
- callable 오류 분류(`TodoLifecycleAPIErrorMapping.swift` `TodoLifecycleAPIError`):
  - 401/`UNAUTHENTICATED` → `unauthenticated`(남김).
  - 403/`PERMISSION_DENIED` → `permissionDenied`(종료).
  - 404/`NOT_FOUND` → `notFound`(종료).
  - `FAILED_PRECONDITION` → `stale`(종료). 메시지가 `activity_size_exceeded`면 `activityTooLarge`, `window_end_before_today`면 `scheduleInPast`(둘 다 종료).
  - 400/`INVALID_ARGUMENT` → `invalidRequest`(종료).
  - 그 밖(예: `UNAVAILABLE`, `RESOURCE_EXHAUSTED`, 5xx) → `server(message)`(재시도).
- **두 번째 경로.** 작업 문서 생성(`setData`)이 Rules에 막히면 완료 콜백이 없으므로 앱은 모른다. Firestore SDK는 서버가 거부한 로컬 쓰기를 캐시에서 되돌린다고 알려져 있다. 그러면 작업이 `rejected` 표시도 없이 사라진다(SDK 동작에서 추론. Firebase 원문을 찾지 못했다. 에뮬레이터 시험 필요, 6절). 작업 문서 Rules(`validOperationBase`, `firestore.rules:993-1003`)에 필수 필드를 더하면 이 경로가 열린다.
- Firestore Rules는 거부 사유를 구분해 돌려주지 못한다. 모든 거부는 PERMISSION_DENIED다(Rules 언어의 성질). 그래서 앱은 "버전이 낮아서"와 "권한이 없어서"를 오류 코드로 가를 수 없다.

정리하면, 이 코드 기준으로 Todo 생성 Rules를 필수화해도 Todo는 바로 사라지지 않는다. 대신 그 사용자의 동기화가 업데이트할 때까지 멈춘다. 예전 모양 작업은 큐에 남는다. 새 빌드가 그 작업을 새 모양으로 drain하면(3절 3단계) 결국 서버에 간다. 이 결론은 "작업 문서 Rules는 그대로"일 때만 맞다.

## 2. 선택지

각 선택지: 모양 · 오프라인 동작 · 대기 작업 · 비용 · 망가뜨리는 법 · 시험 계획.

### (a) Firestore 설정 문서 + 업데이트 차단 화면 (권장 축)

- **모양.** 최상위 `appConfig/ios`(이름은 제안) 문서에 `min_write_level: Int`, `message`, `store_url`을 둔다. 로그인 사용자는 읽기만 하고, 쓰기는 `false`(콘솔·Admin만)다.
- **앱.** 앱에 정수 상수 `ClientCompat.writeLevel`(제안)을 둔다. 쓰기 모양이 바뀌는 릴리스마다 1씩 올린다. 빌드 번호를 쓰지 않는 이유는 1.2절이다. 앱은 실행할 때와 포그라운드로 올 때 이 문서를 서버에서 읽고, 리스너로 변경을 받는다. `min_write_level > writeLevel`이면 다음을 한다.
  1. 업데이트 안내 화면을 띄운다(App Store 링크).
  2. **drain을 멈춘다.** 작업은 `queued`로 남는다. 지금 코드에서는 거부돼도 남지만(1.5절), 멈추면 끝없는 재시도와 그 비용이 사라진다. 작업 문서 Rules가 바뀌는 경우에는 이것이 유실을 막는 유일한 장치다.
  3. 새 쓰기(작업 생성)를 막는다. 화면이 이미 막지만, Siri 의도처럼 화면 밖 입구도 같은 판정을 거친다.
- **오프라인.** 캐시에 문서가 있으면 마지막 값으로 판정한다. 처음 실행처럼 캐시가 없으면 통과로 본다. drain은 어차피 온라인에서만 쓰므로, drain 직전에 `source: .server`로 한 번 더 읽고 실패하면 drain을 미룬다.
- **대기 작업.** 업데이트 전까지 `queued`로 캐시에 남고, 업데이트한 빌드가 drain한다. 그래서 **새 빌드는 예전 모양의 대기 작업도 디코드하고 처리해야 한다**(1.4절의 `compactMap` 함정). `created_by_member_id`라면 작업의 `actor_member_id`에서 채울 수 있다.
- **비용.** 앱 쪽 판정 하나, 화면 하나, Rules match 하나. 읽기는 실행할 때마다 1회와 리스너다. 새 SDK는 없다.
- **망가뜨리는 법.**
  - 화면만 막고 drain 게이트를 빼먹는다.
  - drain 게이트를 `drainOperations`에만 두고 `replay`(`TodoMutationQueueRepository.swift:173-180`)나 Siri 경로에는 두지 않는다.
  - `writeLevel`을 올리지 않고 쓰기 모양을 바꾼다.
  - 작업 디코더가 예전 모양을 버리게 바꾼다.
  - 업데이트 화면이 로그아웃·계정 삭제까지 막는다(제품 판단, Q4).
  - 디자이너나 에이전트가 화면을 "닫기 가능"으로 바꾼다.
- **시험.**
  - 단위: 판정 함수(level, config) → 차단 여부. 캐시 없음, 오프라인, 같음, 낮음의 네 경우.
  - 단위: drain 진입 함수가 차단 상태에서 아무 작업도 처리하지 않는다. `replay`도 같다.
  - 통합(에뮬레이터): 작업을 큐에 넣고 `min_write_level`을 올린 뒤 drain했을 때 작업이 `queued`로 남는다. level을 맞춘 빌드가 같은 작업을 drain한다.
  - 단위: 예전 모양 작업 문서 고정값(fixture)을 새 디코더가 읽는다.
  - UI: 차단 화면 렌더 테스트 1개.

### (b) Firebase Remote Config

- **모양.** `min_write_level` 파라미터를 Remote Config에 둔다.
- **오프라인.** Firebase 문서의 권장 전략은 "On startup, immediately activate previously fetched values"다. 출처: https://firebase.google.com/docs/remote-config/loading . 기본 fetch 간격은 12시간이다: "The default and recommended production fetch interval for Remote Config is 12 hours". 실시간 업데이트로 간격을 건너뛸 수 있다: "you can use real-time Remote Config to automatically fetch updated parameter values ... bypassing any minimum fetch interval setting". 출처: https://firebase.google.com/docs/remote-config/ios/get-started
- **대기 작업.** (a)와 같다. drain 게이트가 있어야 멈춘다.
- **비용.**
  - 새 SDK(FirebaseRemoteConfig)를 링크한다. 그러면 privacy manifest, 개인정보처리방침 초안(`parentodo-web/public/privacy.html`)의 제3자 목록, App Privacy 답변을 고쳐야 한다.
  - Rules는 Remote Config 값을 읽지 못한다. Functions는 Admin SDK로 읽을 수 있다: "Firebase Remote Config supports server-side configuration using the Firebase Admin SDKs for Node.js (v12.1.0+) ... This includes serverless implementations like Cloud Functions for Firebase". 출처: https://firebase.google.com/docs/remote-config/server
  - 설정이 저장소 밖 콘솔에 있어 리뷰 영수증 흐름에 안 들어온다.
- **망가뜨리는 법.** (a)와 같은 실수에 더해, 실시간 리스너를 안 쓰면 올린 값이 최대 12시간 늦게 닿는다. 콘솔에서 파라미터를 지우면 앱 기본값으로 돌아간다.
- **시험.** (a)와 같다. Remote Config 값은 단위 시험에서 주입한다.
- **판단.** (a)보다 나은 점이 없다. 쓰지 않는 쪽을 권한다.

### (c) 모든 쓰기에 앱 수준을 싣고 Rules·Functions가 거부

- **모양.** 작업 문서와 Todo 문서에 `client_write_level`을 싣는다. Rules가 `request.resource.data.client_write_level >= get(appConfig).min_write_level`을 검사한다. callable은 같은 값을 요청 본문이나 헤더로 받는다.
- **오프라인.** 쓰기가 서버에 닿을 때 판정한다. 오프라인 동안은 아무 일도 없다.
- **대기 작업.**
  - Todo 생성 트랜잭션이 거부되면 지금 코드에서 `queued`로 남고 무한 재시도한다(1.5절). 게이트처럼 보이지만 실은 머리 막힘이다. 사용자는 이유를 모른다.
  - 작업 문서 생성이 거부되면 유실 위험이 있다(1.5절 두 번째 경로).
  - callable이 거부하면 상태에 따라 갈린다. `UNAVAILABLE`처럼 분류기가 `server`로 보내는 상태는 예전 빌드에서도 재시도다. `FAILED_PRECONDITION`은 `stale`이라 **예전 빌드에서 종료**다. 그래서 이 용도의 callable 오류에 `FAILED_PRECONDITION`을 쓰면 안 된다.
- **비용.** Rules의 `get()`은 쓰기마다 읽기로 과금되고, 거부돼도 과금된다: "you will be billed for reading documents even if your rules reject the request". 접근 호출 한도는 "10 for single-document requests and query requests. 20 for multi-document reads, transactions, and batched writes"다. 출처: https://firebase.google.com/docs/firestore/security/rules-conditions . Todo 생성 Rules의 현재 `get()` 수와 여유는 재지 않았다.
- **근본 문제.** 예전 빌드는 필드를 모른다. 필드가 없는 쓰기를 거부하면 게이트가 아니라 1.5절의 거부 그 자체가 된다. 필드를 선택으로 두면 게이트가 되지 못한다.
- **망가뜨리는 법.** 필드를 필수로 만든다. callable 거부 상태로 `FAILED_PRECONDITION`이나 `PERMISSION_DENIED`를 쓴다. `get()` 한도를 넘긴다.
- **시험.** Rules 단위 시험(에뮬레이터): 필드 있음/없음/낮음별로 허용·거부. 앱 단위 시험: 쓰기 인코더가 필드를 싣는다.
- **판단.** 게이트로는 쓰지 않는다. `client_write_level`을 선택 필드로 실으면 어떤 수준이 아직 쓰고 있는지 서버 데이터로 셀 수 있다. 그 측정 용도로만 권한다(Q3).

### (d) 그 밖의 선택지

#### (d1) 확장·축소(expand/contract) + 서버 보정

- **모양.** "필수"를 마지막 단계로 미룬다.
  1. 새 필드를 선택으로 허용한다.
  2. 새 빌드가 필드를 쓴다.
  3. 필드가 빠진 Todo는 Functions 트리거(`onDocumentCreated`)가 작업의 `actor_member_id`로 채운다.
  4. 예전 쓰기가 사라진 것을 측정한 뒤에만 Rules를 필수로 바꾼다.
- **오프라인.** 클라이언트 변화가 없다. 예전 빌드는 지금처럼 쓴다.
- **대기 작업.** 1-3단계 동안 예전 빌드의 작업은 성공한다. 4단계 뒤 남은 예전 빌드는 1.5절의 머리 막힘에 빠진다.
- **비용.** 트리거 하나, 읽기 경로의 "없음" 처리, 측정 기간.
- **망가뜨리는 법.** 측정 없이 4단계로 간다. 트리거가 실패해도 아무도 모른다(실패 지표가 없으면). 읽기 코드가 필드를 필수로 가정한다.
- **시험.** 트리거 단위 시험(`functions/test`): 필드 없는 Todo에 값을 채운다. 있는 Todo는 건드리지 않는다. Rules 시험: 1단계 Rules가 두 모양을 다 허용한다.
- **위치.** 게이트가 없는 지금 이미 깔린 빌드에는 앱 변경으로 닿을 수 없다. 서버 쪽 수단은 이것과, 재시도 상태로 돌려주는 callable(위 (c))뿐이다. 그런데 Todo 생성은 Firestore 직접 쓰기라 callable 쪽은 수령증 없는 사용자 정의 Todo에만 닿는다.

#### (d2) App Store 단계적 출시나 자동 업데이트

업데이트 속도를 바꿀 뿐 예전 빌드를 멈추지 않는다. 게이트가 아니다.

#### (d3) App Store 조회(iTunes lookup)로 스토어 최신 버전과 비교

오프라인에서 안 되고 스토어 반영 지연이 있다. "최신이 아니다"는 "쓰기가 안전하지 않다"와 다르다. 쓰지 않는다.

#### (d4) App Check

버전 정보가 없다(1.3절).

## 3. "필수로 바꾸는" Rules 변경의 순서 규칙

1. **게이트 빌드 출시.** (a)의 게이트와 `writeLevel = N`이 든 빌드를 먼저 낸다.
2. **확장.** Rules가 새 필드를 **선택**으로 허용하도록 배포한다(`hasOnly` 목록에 추가, `hasAll`에는 넣지 않음). 서버 보정 트리거(d1)도 함께 배포한다.
3. **새 쓰기 빌드 출시.** `writeLevel = N+1` 빌드가 새 필드를 쓰고, 예전 모양의 대기 작업도 디코드해 새 모양으로 drain한다.
4. **측정.** 예전 수준(`client_write_level < N+1` 또는 필드 없음)의 쓰기와 GA의 앱 버전별 활성 사용자를 본다. 기준은 오너가 정한다(Q5).
5. **올리기.** `appConfig/ios.min_write_level = N+1`. 게이트가 있는 예전 빌드는 차단 화면을 띄우고 drain을 멈춘다.
6. **축소.** 그 뒤에만 Rules를 필수로 바꾼다(`hasAll`에 추가). 게이트 이전 빌드가 남아 있으면 그 사용자의 동기화가 멈춘다(1.5절). 그래서 4단계 측정에 게이트 이전 빌드도 포함한다.
7. **되돌리기.** 6단계 Rules만 되돌리면 2단계 상태로 돌아간다. `min_write_level`은 내리지 않는다.

5단계와 6단계는 별개의 변경이고, 커밋 순서가 배포 순서를 보장하지 않는다. 그래서 배포 스크립트가 Rules 배포 전에 저장소의 설정 원본과 서버의 `appConfig/ios` 값을 비교해야 한다(아래 2번 검사).

### 정적 검사 아이디어

두 검사로 나눈다. 하나는 커밋 때, 하나는 배포 때 돈다.

1. **커밋 검사.** `scripts/verify/checks.d/`에 하나(예: `47-rules-required-fields.sh`)를 둔다. 이 폴더의 검사는 pre-commit에서 staged 내용으로 돈다(`scripts/verify/checks.d/README`).
   - 기준 커밋과 staged `parentodo-ios/firestore.rules`에서 함수마다 `hasAll([...])` 키 집합을 뽑는다. 현재 `hasAll(`은 18곳이다.
   - 어떤 `hasAll`에 키가 **추가**되면, 그 줄 근처에 `// requires-write-level: K` 표시가 있어야 한다.
   - 그리고 staged 트리의 `config/min-write-level.json`(제안. `appConfig/ios`의 저장소 원본) 값이 이미 `K` 이상이어야 한다. 값을 올리는 커밋(5단계)은 앞서 들어와 있어도 된다. 같은 커밋일 필요는 없다.
   - 실패 메시지에 3절 순서를 적는다.
2. **배포 검사.** Rules 배포 스크립트가 배포 직전에 서버의 `appConfig/ios.min_write_level`을 읽는다. 배포할 Rules의 `requires-write-level` 최댓값보다 작으면 배포를 멈춘다. 이것이 커밋으로는 못 거는 "설정 먼저, Rules 나중" 순서를 건다.

- 한계: `hasAll` 말고 `'x' in data`나 `data.x is string` 같은 필수 표현도 있다. 처음에는 `hasAll` 추가만 잡고, `is` 검사 추가는 경고로 둔다. 작업 문서의 `validOperationBase` 변경은 경고가 아니라 실패로 다룬다(유실 위험, 1.5절).
- 검사의 증거: 검사를 넣을 때, 과거에 필수 필드를 추가한 실제 커밋 하나에서 이 검사가 실패함을 보인다.

## 4. Apple 규칙

App Review Guidelines(https://developer.apple.com/app-store/review/guidelines/) 본문에서 `updat\w*|upgrad\w*|latest version|older version|obsolete|outdated|deprecated`로 찾았을 때, **강제 업데이트를 다루는 조항은 이 페이지에서 찾지 못했다.** 걸린 문장은 의료 앱 지원, 사라지는 기술, 구독 업그레이드, 방치된 앱 제거 같은 다른 주제였다. 관련 조항은 다음과 같다.

- 2.5.2: "Apps should be self-contained in their bundles, and may not read or write data outside the designated container area, nor may they download, install, or execute code which introduces or changes features or functionality of the app, including other apps." 게이트는 코드를 내려받지 않고 App Store로 보낼 뿐이므로 이 조항에 걸리지 않는다고 본다(판단).
- 3.2.2 Unacceptable (x): "Apps must not force users to rate the app, review the app, download other apps, or other store-related actions in order to access functionality, content, or use of the app." 자기 앱 업데이트는 목록에 없다. 다만 "other store-related actions"가 넓게 읽힐 위험은 남는다(판단, Q4).
- 4 Design 머리말: "And remember that even after your app has been approved, you should update your app to ensure it remains functional and engaging to new and existing customers."
- 심사 위험을 줄이는 방법(판단):
  - 차단은 쓰기 모양이 실제로 바뀌는 때에만 쓴다.
  - 차단 화면에서 이유와 App Store로 가는 버튼을 보인다.
  - 심사 빌드는 항상 최신 `writeLevel`이라 차단되지 않는다. 심사 메모에 기능을 적는다.

## 5. 오너 질문

**Q1. 지금 App Store에 공개된 빌드가 있고 실제 사용자가 있나?**
- (a) 있다. 게이트 이전 빌드가 깔려 있다. 그 빌드에 닿는 수단은 (d1)뿐이다. phase 2는 3절 2-4단계를 거친다.
- (b) 없다(TestFlight만). 게이트를 첫 공개 빌드에 넣으면 이후는 (a)만으로 충분하다.
- 추천: 사실 확인이다. (a)라면 phase 2 일정을 3절 1-4단계 뒤로 잡는다.

**Q2. 게이트 저장소는?**
- (a) Firestore 설정 문서. (b) Remote Config.
- 추천 (a). 새 SDK와 개인정보 문서 변경이 없고, Rules와 같은 저장소에서 리뷰된다.

**Q3. 쓰기에 `client_write_level`을 선택 필드로 실을까?**
- (a) 싣는다. 측정용이며 거부에는 쓰지 않는다. (b) 싣지 않고 GA 앱 버전만 본다.
- 추천 (a). GA는 활성 사용자를 세지만 아직 예전 모양으로 쓰는 쓰기를 세지 못한다. 3절 4단계의 판단 근거가 된다. 필드 하나라 비용이 작다.

**Q4. 차단 화면에서 무엇을 허용할까?**
- (a) App Store 버튼만. (b) App Store 버튼, 로그아웃, 계정 삭제. (c) 읽기 전용으로 앱을 쓰되 쓰기만 막기.
- 추천 (b). 계정 삭제(5.1.1(v))를 막지 않는 편이 안전하다. (2026-11-26 정정: 이 기준 커밋에는 앱 안 계정 삭제 흐름이 없다. iOS Sources와 `functions/src`에서 grep 0건이다. 설계는 [[plans/data-model/2026-11-26-min-version-gate-design]] 6절 Q1.) (c)는 화면마다 쓰기 입구를 막아야 해서 실수 여지가 크다.

**Q5. 6단계(필수화)로 넘어가는 기준은?**
- (a) 예전 수준 쓰기 0건, 14일 연속. (b) 예전 버전 활성 사용자 1% 미만. (c) 날짜로 정함.
- 추천 (a). 멈추는 것은 쓰기이므로 쓰기를 센다. Q3가 (a)여야 측정할 수 있다.

**Q6. 대기 작업을 새 모양으로 바꾸는 책임은?**
- (a) 새 빌드의 drain(앱). (b) 서버 트리거(d1)만.
- 추천 둘 다. 앱이 drain할 때 채우고, 트리거는 다른 경로로 들어온 쓰기를 보정한다.

**Q7. 거부된 Todo 생성이 무한 재시도하며 큐를 막는 지금 동작을 그대로 둘까?**
- (a) 둔다. 유실이 없으니 버전 게이트와 함께 쓰면 충분하다. (b) 재시도 상한을 두고 상한에 닿으면 사용자에게 알린다. (c) Todo 생성 drain에도 `clientLifecycleError`를 적용해 코드 7을 종료로 만든다.
- 추천 (a), 다만 이슈로 기록한다. (c)는 브리프가 걱정한 유실을 실제로 만든다. (b)는 별도 설계가 필요하다. 지금 동작이 의도인지 우연인지는 코드에 적혀 있지 않다(`operationErrorCode`의 기본값 `.network`).

## 6. 확인하지 않은 것과 확인 방법

| 추론 | 확인 방법 |
|------|----------|
| Todo 생성 drain에서 Rules 거부가 `network`로 남는다(코드 읽기) | 에뮬레이터 통합 시험: Rules가 거부하는 Todo 생성 작업을 drain하고 작업 상태가 `queued`, `attempt_count`가 오르는지 본다 |
| 서버가 거부한 오프라인 `setData` 작업 문서가 캐시에서 되돌려진다 | 에뮬레이터 시험: 거부되는 작업 문서를 오프라인에서 쓰고 온라인으로 바꾼 뒤 캐시 조회 |
| 앱 업데이트 뒤 영구 캐시와 대기 쓰기가 남는다 | 실기기: TestFlight 빌드 N에서 오프라인으로 작업을 만들고, N+1로 업데이트한 뒤 drain 확인 |
| App Check 토큰에 앱 버전이 없다 | Firebase App Check 문서의 토큰 클레임 확인 |
| 빌드 번호가 마케팅 버전마다 다시 센다 | App Store Connect의 빌드 목록 확인 |
| Todo 생성 Rules의 `get()` 여유 | `validCustomTodoCreate`, `validGuideTodoCreate`의 `get`/`exists` 수를 센다 |
| phase 2의 정확한 필드 목록 | phase 2 계획 문서 |

## 7. 결정 (2026-11-26)

오너 답변(리드 전달). 2026-11-26 기준이다.

- **Q1.** 공개 App Store 빌드는 없다. TestFlight만 있다. 그래서 게이트를 첫 공개 빌드에 넣으면 이후는 (a)만으로 충분하다. 게이트 이전 빌드는 TestFlight 빌드뿐이다.
- **Q2.** (a) Firestore 설정 문서(`appConfig/ios`)로 한다.
- **Q3.** (a) `client_write_level`을 싣는다. 측정에만 쓰고 거부에는 쓰지 않는다.
- **Q4.** (b) 차단 화면은 App Store 버튼, 로그아웃, 계정 삭제를 허용한다.
- **Q5.** (a) 예전 모양 쓰기가 14일 연속 0건이면 6단계(필수화)로 간다.
- **Q6.** 둘 다 한다. 앱 drain이 채우고, 서버 트리거가 보정한다(리드 결정).
- **Q7.** (a) 지금 동작(거부된 Todo 생성은 `queued`로 남아 재시도)을 유지하고 이슈로 기록한다. 에뮬레이터 시험으로 확인한다(6절 첫 줄). 다른 세션(t5h)이 코드 읽기로 같은 결론을 확인했다(``TodoMutationOperationFailure.swift` at e4752bcd, line 105`).

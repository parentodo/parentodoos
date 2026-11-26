# 최소 앱 버전 게이트 설계 (2026-11-26)

상태: 설계 초안, 구현 전. 작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`).
근거 조사와 오너 결정: [[research/2026-11-26-min-version-gate]] (7절 "결정").
위치: 이 문서는 아직 실행할 구현 계획이라 `docs/plans/` 아래에 둔다(`docs/plans/README.md`). `docs/design/` 폴더는 저장소에 없다. 구현이 끝나면 결정된 동작은 `docs/policies/`로 옮긴다.

## 0. 목표와 범위

- 목표: 쓰기 모양을 바꾸는 Rules 변경(첫 사례: phase 2의 `created_by_member_id`) 전에, 그 모양을 모르는 앱 빌드가 쓰기를 멈추게 한다. 대기 중인 작업은 잃지 않는다.
- 오너 결정(2026-11-26):
  - 앱이 실행할 때 Firestore 설정 문서를 읽는다.
  - 차단 화면은 App Store, 로그아웃, 계정 삭제를 허용한다.
  - `client_write_level`은 쓰기에 싣는 선택 필드이고, 측정에만 쓴다.
  - phase 2(필수화)는 예전 모양 쓰기가 14일 연속 0건일 때만 한다.
  - Rules가 거부한 Todo 생성은 지금처럼 `queued`로 남아 재시도한다.
- 범위 밖: Android, 서버 callable의 버전 거부, phase 2 자체.

## 1. 데이터

### 1.1 "쓰기 수준(write level)"

- 앱 안에 정수 상수 하나를 둔다. 이름은 `ClientCompat.writeLevel`(제안)이다.
- **뜻:** "이 빌드가 Firestore에 쓰는 문서 모양의 세대"다. 쓰기 모양(작업 문서, Todo 문서, 그 밖의 클라이언트 쓰기)이 바뀌는 릴리스에서만 1 올린다. 화면만 바뀌는 릴리스는 올리지 않는다.
- **마케팅 버전, 빌드 번호와의 관계:** 없다. 독립된 값이다.
  - 빌드 번호는 마케팅 버전마다 다시 센다(`parentodo-ios/fastlane/Fastfile:70-75, 141-146`, `latest_testflight_build_number(version: ...) + 1`). 그래서 "빌드 번호 < N"은 1.0.0 빌드 40과 1.1.0 빌드 3을 거꾸로 판정할 수 있다.
  - 마케팅 버전과 빌드 번호를 함께 비교하면 순서는 맞출 수 있다. 하지만 "쓰기 모양이 바뀌었는가"를 말해 주지 않는다. 모든 릴리스가 게이트 후보가 되고, 오너가 매번 "이 버전부터"를 골라야 한다.
  - 쓰기 수준은 코드와 같은 커밋에서 바뀌므로, 4절 정적 검사가 Rules와 대조할 수 있다.
- **처음 값:** 1. 게이트가 처음 들어간 빌드가 수준 1이다. 게이트 이전 빌드는 수준을 모른다. 측정에서는 "필드 없음"으로 보인다(3절).
- 타입(Swift, 제안):

```swift
enum ClientCompat {
    /// Generation of the document shapes this build writes. Raise it only when a
    /// client write changes shape. Not the build number (Fastfile restarts those).
    static let writeLevel = 1
}
```

### 1.2 설정 문서

- **경로:** 데이터베이스마다 최상위 `appConfig/ios` 한 개.
  - dev 빌드는 `parentodo-dev` 데이터베이스, prod 빌드는 `parentodo-prod` 데이터베이스를 쓴다(`Sources/Repositories/UserRepository.swift:26-28`). 에뮬레이터는 `(default)`다. 세 데이터베이스가 같은 Rules 파일을 쓴다(`firebase.json:2-18`).
  - 그래서 "빌드 종류(dev/prod)별 최소 수준"은 문서 안의 필드가 아니라 **데이터베이스별 문서**로 나뉜다. 앱은 자기 데이터베이스의 문서만 읽는다.
  - 문서 ID `ios`는 플랫폼 이름이다. Android가 생기면 `appConfig/android`를 더한다.
- **모양:**

| 필드 | 타입 | 필수 | 뜻 |
|------|------|------|----|
| `min_write_level` | int, 1 이상 | 예 | 이보다 낮은 `writeLevel` 빌드는 차단 |
| `store_url` | string | 아니오 | "업데이트" 버튼의 링크. 없으면 앱 내장 링크 |
| `updated_at` | timestamp | 예 | 마지막 변경 시각(스크립트가 씀) |
| `reason` | string | 아니오 | 운영 메모. 앱에 보이지 않음 |

- 화면 문구는 문서에 두지 않는다. 앱의 로컬라이즈된 문자열을 쓴다. 문서 문구는 번역되지 않고, 예전 빌드에 맞는 문구를 서버에서 고칠 일도 없다.
- 앱 내장 링크: prod는 App Store(`https://apps.apple.com/app/id6743187498`, `parentodo-web/public/index.html`에 있는 ID). dev는 TestFlight 앱(`itms-beta://`)이다.

### 1.3 Rules

```
match /appConfig/{platform} {
  allow read: if true;
  allow write: if false;
}
```

- 최상위 `match /databases/{database}/documents` 안, 마지막 `match /{document=**}`(`firestore.rules:1513`) 앞에 둔다.
- **로그아웃 사용자도 읽는다(결정).** 이유:
  - 로그인과 가족 생성도 쓰기다. 차단된 빌드로 새 가족을 만들면 예전 모양 문서가 생긴다. 로그인 전에 막아야 한다.
  - 문서에 비밀이 없다. 숫자 하나와 공개 App Store 링크뿐이다.
  - 대가: 누구나 읽을 수 있고 읽기는 과금된다. 문서 하나라서 비용 위험은 작다고 본다(미측정).
- **쓰기:** 클라이언트는 쓰지 못한다. 1.4의 스크립트(Admin 권한, `gcloud` 토큰)와 Firebase 콘솔만 쓴다.

### 1.4 저장소 원본과 쓰는 스크립트

- 원본: `config/app-config.json`(제안 경로).

```json
{
  "parentodo-dev":  { "min_write_level": 1 },
  "parentodo-prod": { "min_write_level": 1 }
}
```

- 스크립트: `scripts/tools/set-app-config.js`(제안). `scripts/tools/delete-activity-collection.js`와 같은 방식이다. REST와 `gcloud auth print-access-token`을 쓰고, 기본은 dry run, `--apply`에서만 쓴다, `--emulator`를 지원한다.
  - 원본 파일의 값을 데이터베이스 문서에 쓴다. 명령줄로 값을 받지 않는다. 그래야 값이 늘 리뷰된 커밋에서 나온다.
  - 서버 값보다 낮은 값은 거부한다. 낮추려면 `--allow-lower`가 필요하다(되돌리기용).
  - 쓰기 전에 서버 값과 원본 값을 출력한다.
- 콘솔 수정은 비상용이다. 콘솔로 고쳤으면 원본 파일도 같은 값으로 커밋한다. 4.3의 배포 검사가 차이를 잡는다.

### 1.5 게이트 빌드의 출시 순서

게이트 빌드 자체도 작업 문서 모양을 바꾼다(`client_write_level` 추가, 3.1). 작업 문서의 Rules는 키 목록이 닫혀 있다(`validOperationBase`의 `hasOnly`, `firestore.rules:977-981`). Rules가 이 키를 받기 전에 게이트 빌드가 쓰면 작업 문서 생성이 거부된다. 앱은 그 거부를 모른다. 조사 문서 1.5절의 "두 번째 경로", 즉 조용한 유실 위험이다.

1. `appConfig` match와 `client_write_level` 선택 허용이 든 Rules를 `parentodo-dev`와 `parentodo-prod` 둘 다에 배포한다.
2. 두 데이터베이스에 `appConfig/ios`를 `min_write_level: 1`로 쓴다(1.4 스크립트).
3. 그 뒤에만 게이트 빌드를 TestFlight에 올린다.
4. 이후 Rules를 1단계 이전 버전으로 되돌리지 않는다. 게이트 빌드가 남아 있는 동안 그 Rules는 게이트 빌드의 쓰기를 거부한다. 4절 검사가 `hasOnly`에서 키가 빠지는 변경을 잡는다.

### 1.6 함께 바뀌는 곳

작업 문서나 Todo 문서의 키 목록을 따로 들고 있는 곳이다. 구현 때 각 파일을 보고, 새 키를 더할지 그대로 둘지 정한다(grep `attempt_count`, `pending_purge_at` 결과).

- 작업 문서: `TodoMutationOperationCodec.swift`, `TodoMutationOperationFailure.swift`, `ParentodoTests/TodoOperationPayloadCodecTests.swift`, `ParentodoTests/Fixtures/FormalSyncGraph/shift-requests.json`, `scripts/verify/rules-test-lifecycle-operations.js`.
- Todo 문서: `TodoRepositoryMapping.swift`, `TodoUpdateMutationValidator.swift`, `functions/src/adapter-core.js`, `functions/src/subscriptions.js`, `scripts/verify/rules-test-todo-lifecycle.js`, `scripts/verify/verify-lifecycle-client-payloads.js`, `ParentodoTests/Integration/ProjectionFixtureSupport.swift`.
- 문서: [[policies/domain/firestore-data-model-contract]].

## 2. 앱

### 2.1 판정 타입

```swift
/// Parsed appConfig/ios. A missing or malformed document parses to nil.
struct AppConfig: Equatable, Sendable {
    let minWriteLevel: Int
    let storeURL: URL?
}

/// One read of appConfig/ios. config is nil when the document is missing or malformed.
struct AppConfigReading: Equatable, Sendable {
    enum Source: Sendable { case cache, server }
    let source: Source
    let config: AppConfig?
}

enum ClientCompatPolicy {
    /// nil reading = not loaded yet (the local cache read has not returned).
    static func writesAllowed(_ reading: AppConfigReading?, writeLevel: Int) -> Bool?
    /// Drain sends to the server, so it also needs a server-fresh reading.
    static func drainAllowed(_ reading: AppConfigReading?, writeLevel: Int) -> Bool
    static func updateRequired(_ reading: AppConfigReading?, writeLevel: Int) -> Bool
}
```

- 규칙:
  - 읽기 전(`reading == nil`): `writesAllowed`는 `nil`(아직 모름, 호출자가 기다림), `drainAllowed`는 `false`.
  - 문서 없음(`config == nil`): 쓰기 허용. 게이트를 켜기 전 상태다.
  - `writeLevel >= config.minWriteLevel`: 쓰기 허용. 아니면 차단(`updateRequired == true`).
  - `drainAllowed`는 위에 더해 `source == .server`를 요구한다. drain은 어차피 온라인에서만 서버에 닿으므로 이 조건은 오프라인 사용자를 막지 않는다.
- "네트워크가 없어서 막는" 일은 없다. 캐시 읽기는 로컬이라 네트워크를 기다리지 않는다.
- 순수 함수다. 시간, 네트워크, Firestore를 모른다.
- 파싱은 경계에서 한 번 한다: `AppConfig.init?(data: [String: Any])`. `min_write_level`이 없거나 int가 아니거나 1보다 작으면 `nil`이고, `CrashLogger`에 한 번 남긴다.

### 2.2 상태 보관과 읽기 시점

- `ClientCompatMonitor`(제안, `@MainActor @Observable`)가 마지막 `AppConfigReading?` 하나를 갖는다. 처음 값은 `nil`(읽기 전)이다.
- **실행 직후 경쟁.** 지금 앱은 화면이 active가 되자마자 drain한다(`ParentodoApp.swift:232-238`). 리스너의 첫 콜백은 그보다 늦을 수 있다. 그래서 읽기 전에는 drain을 미루고(`drainAllowed == false`), 첫 서버 읽기가 허용으로 오면 모니터가 drain을 한 번 부른다. 차단된 빌드가 실행 첫 순간에 drain하는 틈이 없다.
- 읽기 전 새 쓰기(예: 앱이 꺼진 상태에서 Siri 의도로 실행)는 `await monitor.firstReading()`으로 캐시 읽기를 기다린 뒤 판정한다. 캐시 읽기는 로컬이라 짧다(미측정).
- `appConfig/ios`에 **스냅샷 리스너**를 건다. 앱 시작 시 `ParentodoApp`의 기존 `.task`(`Sources/App/ParentodoApp.swift:239-241`)에서 시작하고 앱이 끝날 때까지 둔다.
  - **실행할 때:** 리스너의 첫 콜백이 캐시 값을 바로 준다. 영구 캐시(`PersistentCacheSettings`, `Sources/App/FirestoreCachePolicy.swift:4-6`)에 있던 마지막 값이다.
  - **포그라운드로 올 때:** 리스너가 다시 연결되어 서버 값을 받는다. 기존 `scenePhase == .active` 처리(`ParentodoApp.swift:232-238`)에 별도 읽기를 더하지 않는다. 대신 리스너가 살아 있는지 그곳에서 확인한다.
  - **로그인한 뒤:** 읽기가 공개라서 로그인 상태와 무관하다. 다시 읽을 필요가 없다.
- **오프라인:**
  - 캐시에 값이 있으면 그 값으로 판정한다. 캐시가 "차단"이면 오프라인에서도 차단한다. 이미 아는 사실이기 때문이다.
  - 캐시에 문서가 없으면(첫 실행 오프라인) 캐시 읽기는 "문서 없음"으로 돌아온다. 쓰기는 허용하고, drain은 서버 읽기가 올 때까지 미룬다. 오프라인에서는 drain할 수 없으니 사용자가 느끼는 차이는 없다.
  - 리스너 오류(권한, 네트워크)는 상태를 바꾸지 않는다. 마지막 상태를 유지한다.
- 리스너 하나의 비용: 시작할 때마다 문서 읽기 1회와 변경 시 1회다.

### 2.3 차단 중 큐

- **drain을 멈춘다. 작업은 `queued`로 남는다.** 작업 상태도 `attempt_count`도 바꾸지 않는다.
- 막는 곳은 세 군데다. 모두 `TodoRepository` 안이다. `operationActorUIDProvider`(`Sources/Repositories/TodoOperationDrainState.swift:35`)와 같은 방식으로 판정 함수를 주입한다.

```swift
// TodoRepository
var operationWriteGate: @MainActor () -> (write: Bool?, drain: Bool) = { (true, true) }
```

  1. `drainOperations(familyId:)` 맨 앞(`TodoMutationQueueRepository.swift:137`): `drain == false`면 바로 반환한다. 재시도 예약도 하지 않는다.
  2. `replay(_:)` 맨 앞(`TodoMutationQueueRepository.swift:172`): `TodoRepositoryMutationError.updateRequired`(새 case)를 던진다.
  3. 작업 문서를 쓰는 두 곳: `enqueue(_:)`(`TodoMutationQueueRepository.swift:165-170`)와 `queueGuideCreate`(`:121`, `syncStorage.writeOperation`을 직접 부름). `writeOperation(` 호출은 이 둘뿐이다(grep). 구현은 `queueGuideCreate`가 `enqueue`를 거치게 바꿔 막는 곳을 하나로 만든다. 같은 오류를 던진다. 새 작업이 캐시에 쌓이지 않는다. Siri 의도(`Sources/App/CaptureFuzzyTodoIntent.swift` 등)와 알림 동작(`Sources/App/NotificationDelegate.swift`)처럼 화면을 거치지 않는 입구도 결국 여기를 지나는지 구현 때 확인한다. 지나지 않는 입구는 같은 판정을 직접 부른다.
- 모니터의 `drainAllowed`가 `false`에서 `true`로 바뀌면 `drainOperations`를 한 번 부른다. 실행 직후 첫 서버 읽기와, 오너가 수준을 되돌렸을 때 큐가 다시 흐른다.
- 큐 밖의 직접 쓰기(가족, Member, Guide 구독 등)는 차단 화면이 막는다. 화면 밖에서 도는 직접 쓰기가 있는지 구현 때 grep으로 목록을 만든다.
- 업데이트한 빌드는 예전 모양의 대기 작업도 디코드해야 한다. 디코더는 못 읽는 작업을 조용히 버린다(`TodoMutationOperationCodec.swift:95-101`). 이 규칙은 [[research/2026-11-26-min-version-gate]] 1.4절에 있다.

### 2.4 차단 화면

- `UpdateRequiredView`(제안). `RootView`(`Sources/App/RootView.swift`) 맨 위에 덮는다. 로그인 화면과 온보딩 위에도 덮는다. 닫는 버튼과 스와이프 닫기는 없다.
- 내용: 제목, 한 줄 설명("새 버전에서만 데이터를 안전하게 저장할 수 있어요" 같은 뜻), 버튼.
- 디자인 토큰과 컴포넌트는 기존 디자인 시스템을 쓴다(문구와 배치는 디자이너 몫).

| 동작 | 보이는 조건 | 하는 일 |
|------|-----------|--------|
| 업데이트 | 항상 | `storeURL`을 연다 |
| 로그아웃 | 로그인 상태 | `AuthRepository.signOut()`(`Sources/Repositories/AuthRepository.swift:164`). 대기 작업은 캐시에 남는다. drain은 `actor_uid`가 같은 사용자만 처리하므로(`TodoMutationQueueRepository.swift:153-154`) 같은 사람이 다시 로그인하면 이어진다 |
| 계정 삭제 | 로그인 상태 | 앱 안 계정 삭제 흐름을 연다. **이 기준 커밋에는 그 흐름이 없다.** iOS Sources와 `functions/src`에서 `delet.*account|account.*delet|탈퇴` grep 0건이다. 조사는 [[research/2026-11-25-account-deletion]]. 삭제가 생기면 서버 쪽에서 처리돼야 큐 차단과 무관하게 동작한다. Q1 참고 |

- 로그아웃 뒤에도 화면은 남는다(로그인을 막기 위해서). 그때는 "업데이트"만 보인다.

### 2.5 시험

단위(`ParentodoTests`):
- `ClientCompatPolicy` 표: 읽기 전, 캐시/서버 × 문서 없음, 수준 같음, 수준 높음, 수준 낮음. 읽기 전과 캐시 읽기에서 `drainAllowed == false`, 서버 읽기에서만 허용되는지 본다.
- 실행 직후 경쟁: 읽기 전 상태로 `drainOperations`를 부르면 아무것도 하지 않고, 서버 허용 읽기가 오면 drain이 한 번 돈다.
- `queueGuideCreate`와 `enqueue` 모두 막힌 상태에서 `writeOperation`을 부르지 않는다.
- `AppConfig(data:)`: 필드 없음, 문자열 수준, 0 이하 수준 → `nil`.
- 큐: 가짜 `syncStorage`로 다음을 확인한다. 막힌 상태에서 `drainOperations`가 트랜잭션을 0번 부르고 작업 문서를 건드리지 않는다. `enqueue`와 `replay`는 `.updateRequired`를 던지고 `writeOperation`을 부르지 않는다. 풀린 상태로 바뀌면 drain이 한 번 돈다.
- 렌더 테스트 1개: 차단 화면, 로그인 상태(버튼 셋)와 로그아웃 상태(버튼 하나).

UI 흐름 1개(`ParentodoUITests`, 에뮬레이터):
1. 시드로 `(default)` 데이터베이스의 `appConfig/ios.min_write_level`을 `writeLevel + 1`로 둔다.
2. 로그인한 사용자로 앱을 연다. 차단 화면이 보이고 탭 바가 눌리지 않는다.
3. "로그아웃"을 누른다. 차단 화면이 남고 버튼은 "업데이트"만 보인다.

## 3. `client_write_level`

### 3.1 싣는 쓰기

- **모든 작업 문서**(`family/{fid}/operations/{oid}`). 인코더 한 곳(`TodoMutationOperationCodec.swift:48-62`)에 `"client_write_level": ClientCompat.writeLevel`을 더한다.
- **Todo 생성 문서 두 종류.** Guide Todo(`TodoMutationOperationGuideCodec.swift:85` `todoCreateData`)와 사용자 정의 Todo(`TodoRepositoryOperationTransactions.swift:254` `customTodoDocumentData`)다.
- Todo 수정(update)에는 싣지 않는다. 값은 생성 시점의 수준을 뜻한다.
- 작업 문서는 늘 클라이언트가 쓴다. 그래서 14일 측정은 작업 문서로 한다(3.3). Todo 문서의 값은 "이 Todo를 만든 빌드"를 알려 주는 진단용이다.

### 3.2 Rules

작업 문서(`validOperationBase`, `firestore.rules:977-1000`):
- `hasOnly` 목록에 `'client_write_level'`을 더한다. `hasAll`에는 넣지 않는다.
- 조건: `(!('client_write_level' in data) || validClientWriteLevel(data.client_write_level))`.
- `immutableOperationContent`(`firestore.rules:1023-1029`)에 `request.resource.data.get('client_write_level', null) == resource.data.get('client_write_level', null)`을 더한다. 재시도·확인 갱신이 값을 바꾸거나 지우지 못한다.

Todo 생성(`validGuideTodoFields` `:296`, `validCustomTodoFields` `:653`):
- 두 `hasOnly` 목록에 더하고, 같은 선택 조건을 둔다.
- Todo 수정 Rules는 바뀐 키(`diff(...).affectedKeys()`, 예: `:719`)로 판정하므로 값이 바뀌지 않는다. 구현 때 네 수정 경로가 모두 그런지 확인한다.

```
function maxClientWriteLevel() { return 1000; }
function validClientWriteLevel(value) {
  return value is int && value >= 1 && value <= maxClientWriteLevel();
}
```

- **상한을 넉넉히 두는 이유.** 앱이 상한보다 높은 수준으로 쓰면 그 쓰기가 거부된다. 그러면 조사 문서 1.5절의 머리 막힘이 생긴다. 4절 검사가 `ClientCompat.writeLevel <= maxClientWriteLevel()`을 확인한다.
- `get()`을 쓰지 않는다. 문서 접근 한도에 영향이 없다.

### 3.3 14일 규칙의 집계 스크립트

- `scripts/tools/count-old-shape-writes.js`(제안). 읽기 전용, REST `runAggregationQuery`, `gcloud` 토큰, 기본 데이터베이스 `parentodo-prod`, `--emulator` 지원.
- 입력: `--level N`(새 모양의 수준), `--days 14`, `--types guideCreate,customTodoCreate`(선택).
- 집계(컬렉션 그룹 `operations`):
  - A = `updated_at >= now - days`인 작업 수.
  - B_L = A 조건에 더해 `client_write_level == L`인 작업 수. L은 N부터 현재 `ClientCompat.writeLevel`까지 하나씩 센다. 범위 조건을 한 필드(`updated_at`)에만 두기 위해서다.
  - 예전 모양 쓰기 = A - ΣB_L. Firestore 쿼리는 필드가 없는 문서를 고를 수 없으므로 차이로 센다.
  - 보수적으로 센다: 예전 빌드가 남긴 작업을 새 빌드가 drain하면, 작업 문서는 예전 모양 그대로(값이 불변, 3.2) `updated_at`만 바뀐다. 그래서 예전 모양 쓰기로 셈된다. 실제로 서버에 들어간 Todo는 새 모양이지만, 이 계산은 14일을 늦출 뿐 앞당기지 않는다.
- `created_at`이 아니라 `updated_at`으로 자른다. `created_at`은 기기 시각이다(`TodoMutationOperationCodec.swift:55-57`). 오프라인으로 20일 묵었다가 오늘 올라온 작업도 오늘 쓰기로 세야 한다. `updated_at`은 서버 시각이다(`:61`).
- 필요한 인덱스: 컬렉션 그룹 `operations`의 `updated_at` 단일 필드(그룹 범위)와 `(client_write_level ==, updated_at 범위)` 복합. `firestore.indexes.json`에 더한다.
- 판정: 14일 동안 매일 돌려 A - B가 0이면 필수화 단계로 간다. 결과를 날짜와 함께 레인 보고서에 남긴다.
- 숫자의 한계(5.2): 그동안 앱을 안 연 기기는 셀 수 없다.

## 4. "필드를 필수로 만드는" Rules 변경의 정적 검사

### 4.1 찾는 것

`scripts/verify/rules-compat.js`(제안)와 그 테스트, 이를 부르는 `scripts/verify/checks.d/47-rules-compat.sh`. pre-commit에서 staged 내용으로 돈다(`scripts/verify/checks.d/README`).

1. 비교 기준은 커밋된 기준 파일 `scripts/verify/rules-compat-baseline.json`(함수별 `hasAll`, `hasOnly` 키 목록)이다. `HEAD` 대비 diff가 아니다. 그래야 `--staged`, `--commit`, `--all` 세 모드에서 같은 답을 낸다(`scripts/verify/checks.d/README`). 같은 방식의 ratchet 검사가 이미 있다(`31-arch-ratchet-raise.sh`, `46-swiftlint-ratchet.sh`). 검사 대상 트리의 `parentodo-ios/firestore.rules`를 읽어 기준 파일과 비교한다.
2. `function 이름(...) { ... }` 단위로 나누고, 각 함수에서 `hasAll([...])`와 `hasOnly([...])`의 문자열 목록을 뽑는다. 키는 (함수 이름, 몇 번째 목록)이다. 현재 `hasAll(`은 18곳이다.
3. 예전 빌드를 깨는 변화 세 가지를 찾는다.
   - **`hasAll`에 키가 추가됨.** 예전 빌드는 그 키를 쓰지 않는다.
   - **`hasOnly`에서 키가 빠짐.** 예전 빌드는 그 키를 계속 쓴다.
   - **`validOperationBase`의 어떤 변화든.** 작업 문서 생성 거부는 앱이 알지 못한다. 유실 위험이 있다.
4. 경고만 내는 변화: 새 `is` 타입 조건, `in [...]` 목록 축소, `==` 비교 추가.
5. 따로 확인: staged Swift의 `ClientCompat.writeLevel`이 Rules의 `maxClientWriteLevel()` 이하인지.

### 4.2 최소 수준과 묶는 방법

- 3번의 변화가 있으면, 바뀐 함수 안이나 바로 위에 `// requires-write-level: K` 표시가 있어야 한다.
- 그리고 staged 트리에서 둘 다 맞아야 통과한다.
  - `config/app-config.json`의 `parentodo-prod.min_write_level >= K`. dev 값도 같다.
  - `ClientCompat.writeLevel >= K`. 새 모양을 쓰는 앱 코드가 이미 들어와 있어야 한다.
- **"같은 변경"의 뜻:** 최소 수준은 이 커밋에서 올려도 되고, 앞선 커밋에서 올려 이미 트리에 있어도 된다. 검사는 커밋 하나가 아니라 결과 트리를 본다. 그래야 [[research/2026-11-26-min-version-gate]] 3절 순서(5단계 "올리기"와 6단계 "축소"가 별개 변경)를 막지 않는다.
- 실패 메시지는 무엇이 막혔는지(함수, 키), 필요한 `K`, 순서 규칙 문서 링크를 출력한다.
- Rules의 키 목록이 기준 파일과 다르면 실패한다. `node scripts/verify/rules-compat.js --update`가 기준 파일을 다시 쓴다. `--update`도 위 조건(표시와 수준)을 통과해야만 쓴다. 그래서 기준 갱신이 같은 커밋에 들어가고, 리뷰어가 키 목록 변화를 diff로 본다.

### 4.3 배포 검사

- 커밋은 배포 순서를 정하지 못한다. dev Rules는 `scripts/release/tf-deploy.sh:94`(`firebase deploy --only firestore:parentodo-dev`)에서 배포된다. prod는 이 스크립트가 배포하지 않는다(`tf-deploy.sh:10`). prod Rules는 [[policies/operations/firebase-deploy]]의 수동 명령 `firebase deploy --only firestore:parentodo-prod`로 배포한다.
- 그래서 배포 검사는 두 곳에 둔다. `tf-deploy.sh`의 94행 앞, 그리고 prod 수동 배포를 대신할 작은 스크립트(`scripts/release/deploy-firestore.sh <database>`, 제안)다. 정책 문서의 prod 명령을 그 스크립트로 바꾼다.
- 배포 직전에 서버의 `appConfig/ios.min_write_level`을 읽는다. 배포할 Rules의 `requires-write-level` 최댓값보다 작으면 배포를 멈춘다.
- 서버 값과 `config/app-config.json` 값이 다르면 경고한다(콘솔 수정 흔적).

## 5. 검증 계획과 잡지 못하는 것

### 5.1 계획

| 무엇 | 어떻게 |
|------|--------|
| 판정·파싱·큐 차단 | 2.5의 단위 테스트 |
| 차단 화면과 동작 | 렌더 테스트 1개와 UI 흐름 1개 |
| Rules: 설정 문서 | 에뮬레이터 Rules 테스트. 로그아웃 읽기 허용, 클라이언트 쓰기 거부 |
| Rules: `client_write_level` | 에뮬레이터 Rules 테스트. 없음/1/1000은 허용, 0/1001/문자열은 거부, 재시도 갱신이 값을 바꾸면 거부 |
| 정적 검사 | `rules-compat.test.js` 고정값: `hasAll` 추가, `hasOnly` 제거, `validOperationBase` 변경, 표시 누락, 수준 부족, 통과 사례. 그리고 과거에 필수 필드를 추가한 실제 커밋 하나에서 실패함을 보인다 |
| 집계 스크립트 | 에뮬레이터에 수준 있음/없음 작업을 시드하고 A, B 값 확인 |
| 거부된 Todo 생성이 `queued`로 남는지(오너 Q7) | 에뮬레이터 통합 테스트. Rules가 거부하는 Todo 생성을 drain한 뒤 작업이 `queued`이고 `attempt_count`가 오르는지. 별도 이슈로 추적 |
| 앱 업데이트 뒤 대기 작업 유지 | TestFlight 실기기. 빌드 N에서 오프라인으로 작업을 만들고 N+1로 업데이트한 뒤 drain 확인 |

### 5.2 잡지 못하는 것

- **게이트 이전 빌드.** 게이트가 없는 빌드는 설정 문서를 읽지 않는다. 지금은 TestFlight 빌드뿐이고(오너 Q1), Apple 문서는 "You can test a build for up to 90 days."라고 적는다(https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview). 그래서 게이트 빌드를 올린 뒤 90일이 지나면 게이트 이전 빌드는 남지 않는다고 본다. phase 2 날짜는 이 90일과 14일 규칙 중 늦은 쪽 뒤로 잡는다(Q3).
- **낡은 캐시로 허용된 오프라인 쓰기.** 오프라인 기기는 캐시의 "허용"으로 새 작업을 만든다. 그 사이 서버 수준이 올라갔다면 작업은 예전 모양으로 큐에 남는다. 온라인이 되면 서버 읽기가 "차단"을 주고 drain이 멈추므로 서버에 가지 않는다. 업데이트한 빌드가 디코드해 보내야 한다(2.3 마지막 줄). 작업 문서 모양을 바꾸는 변경이라면 이 작업은 디코더가 버릴 수 있다.
- **앱을 안 연 기기.** 14일 집계는 서버에 올라온 쓰기만 센다. 오래 안 연 기기의 대기 작업은 보이지 않는다. 그런 기기가 필수화 뒤에 게이트 빌드로 열리면 차단 화면이 뜨고 drain이 멈춘다. 게이트 이전 빌드라면 머리 막힘이 생긴다(오너 Q7, 허용한 동작).
- **Rules의 의미 변화.** 4절 검사는 키 목록만 본다. 새 `get()` 조건, 값 범위 축소, 도우미 함수 안의 변화, 함수 이름 변경은 경고이거나 아예 보이지 않는다.
- **Functions 쪽 거부.** callable이 새 필드를 요구하게 바뀌는 것은 4절 검사 밖이다.
- **수준을 올리지 않은 쓰기 모양 변화.** 앱 코드가 쓰기 모양을 바꾸면서 `writeLevel`을 올리지 않으면 아무 검사도 모른다. 리뷰가 막아야 한다.
- **콘솔 직접 수정.** 원본 파일을 거치지 않은 값은 4.3 배포 검사의 경고로만 보인다.

## 6. 오너 질문

**Q1. 계정 삭제 버튼은 앱 안 계정 삭제가 생기기 전에 무엇을 할까?**
- (a) 버튼을 숨긴다. 계정 삭제 기능이 들어오면 보인다.
- (b) 지원 메일이나 웹 안내로 보낸다.
- 추천 (a). 이 기준 커밋에 앱 안 삭제 흐름이 없다. 첫 공개 빌드에는 App Review 5.1.1(v) 때문에 어차피 삭제 기능이 필요하고, 그때 버튼이 함께 생긴다.

**Q2. 차단 화면을 로그인 전에도 띄울까?**
- (a) 띄운다. 로그인과 가족 생성도 쓰기라서 막는다(이 설계). (b) 로그인한 뒤에만 띄운다.
- 추천 (a). 그래서 설정 문서를 로그아웃 사용자도 읽게 했다(1.3).

**Q3. phase 2 날짜의 바닥을 "게이트 빌드 배포 + 90일"로 둘까?**
- (a) 둔다. 게이트 이전 TestFlight 빌드가 만료된 뒤에만 필수화한다. (b) 14일 규칙만 쓴다.
- 추천 (a). 14일 규칙은 앱을 안 연 테스터를 보지 못한다. 90일은 Apple 문서가 적은 테스트 기간 상한이다.

## 7. 결정 (2026-11-26)

오너 답변(리드 전달), 2026-11-26: Q1 (a) 앱 안 계정 삭제가 생길 때까지 차단 화면의 계정 삭제 버튼을 숨긴다. Q2 (a) 차단 화면은 로그인 전에도 띄운다. Q3 (a) phase 2(필수화)는 게이트 빌드를 TestFlight에 올린 날부터 90일 뒤보다 앞당기지 않으며, 14일 규칙도 함께 만족해야 한다.

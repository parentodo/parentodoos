# 최소 앱 버전 게이트 설계 v3 (2026-11-26)

상태: 설계 v3, 구현 전. 작성일 2026-11-26. 기준 `lead/dev-build` (`ad0508e4`). 이 문서의 코드 줄 번호는 모두 이 기준 커밋에서 다시 확인했다.
v1과 다른 점: 독립 설계 도전(``/work/min-version-design-challenge.md`, blocking 3, should 6, nit 4)에 답했다(v2, 8절). v3는 같은 파일의 "v2 delta"(should 5, nit 3)에 답했다(9절). v1은 이 파일의 git 기록(`27327b07`, `e514b587`, `b810434a`)에 남아 있다.
근거 조사와 오너 결정: [[research/2026-11-26-min-version-gate]] (7절 "결정"). 이 문서의 오너 결정은 7절에 있다.
위치: 아직 실행할 구현 계획이라 `docs/plans/` 아래에 둔다(`docs/plans/README.md`). 구현이 끝나면 결정된 동작은 `docs/policies/`로 옮긴다.

## 0. 목표와 범위

- 목표: 쓰기 모양을 바꾸는 Rules 변경(첫 사례: phase 2의 `created_by_member_id`) 전에, 그 모양을 모르는 앱 빌드가 Todo를 쓰지 않게 한다. 대기 중인 작업은 잃지 않는다.
- 오너 결정(2026-11-26):
  - 앱이 실행할 때 Firestore 설정 문서를 읽는다.
  - 차단 화면은 App Store, 로그아웃, 계정 삭제를 허용한다. 계정 삭제 버튼은 앱 안 삭제가 생길 때까지 숨긴다.
  - 차단 화면은 로그인 전에도 뜬다.
  - `client_write_level`은 쓰기에 싣는 선택 필드이고, 측정에만 쓴다.
  - phase 2(필수화)는 두 조건을 모두 만족한 뒤에만 한다. 하나는 예전 모양 쓰기 14일 연속 0건이고, 다른 하나는 게이트 빌드를 TestFlight에 올린 날부터 90일이 지난 것이다.
  - Rules가 거부한 Todo 생성은 지금처럼 `queued`로 남아 재시도한다.
- **게이트가 막는 것과 못 막는 것(v2에서 고침, B2).**
  - 막는 것: drain이 하는 Todo 쓰기(Guide Todo, 사용자 정의 Todo, 상태 변경 등 작업 처리), 그리고 새 작업 생성.
  - 못 막는 것: Firestore SDK가 이미 들고 있는 대기 쓰기. 작업 문서(`setData(..., completion: nil)`, `TodoMutationQueueRepository.swift:121`, `FirestoreTodoSyncStorage.swift:13-18`)와 큐 밖 직접 쓰기(예: `TodoRepository.swift:198-204` `saveBriefingConfig`의 `completion: nil`, 가족·Member·사용자 문서)는 온라인이 되면 SDK가 게이트와 상관없이 보낸다. Firebase 문서: "When the device comes back online, Cloud Firestore synchronizes any local changes made by your app to the Cloud Firestore backend."(https://firebase.google.com/docs/firestore/manage-data/enable-offline)
  - 결론: 이 게이트로 필수화할 수 있는 것은 **drain 트랜잭션만 쓰는 문서**(Todo 문서)뿐이다. 작업 문서와 큐 밖 컬렉션의 필수화는 이 게이트로 풀리지 않는다(4절에서 무조건 실패).
- 범위 밖: Android, 서버 callable의 버전 거부, phase 2 자체, 작업 문서·큐 밖 컬렉션의 필수화.

## 1. 데이터

### 1.1 쓰기 수준(write level)

- 앱 안 정수 상수 `ClientCompat.writeLevel`(제안). "이 빌드가 Firestore에 쓰는 문서 모양의 세대"다. 클라이언트 쓰기 모양이 바뀌는 릴리스에서만 1 올린다.
- 마케팅 버전, 빌드 번호와는 독립이다. 빌드 번호는 마케팅 버전마다 다시 센다(`parentodo-ios/fastlane/Fastfile:70-75, 141-146`). 모양이 바뀌었는지는 4절의 고정값 비교가 잡는다.
- 작업 문서에는 이미 세대 번호 `schema_version`이 있고 Rules가 `== 1`로 고정한다(`firestore.rules:1002-1003`). 두 번호의 관계: `TodoMutationOperationSchema.version`이 오르면 작업 문서 모양이 바뀐 것이므로 `writeLevel`도 오른다. 4절 고정값 검사가 이것을 강제한다(N1).
- 처음 값은 1이다. 게이트 이전 빌드는 수준을 싣지 않는다. 측정과 고정값에서는 `level-0`으로 다룬다.

```swift
enum ClientCompat {
    /// Generation of the document shapes this build writes. Raise it only when a
    /// client write changes shape; the fixture check (section 4) fails otherwise.
    static let writeLevel = 1
}
```

### 1.2 설정 문서

- 경로: 데이터베이스마다 최상위 `appConfig/ios` 하나. dev 빌드는 `parentodo-dev`, prod 빌드는 `parentodo-prod`, 에뮬레이터는 `(default)`(`Sources/Repositories/UserRepository.swift:29-31`). 세 데이터베이스가 같은 Rules 파일을 쓴다(`firebase.json:2-18`).
- **어느 Firestore 인스턴스로 읽는가(S5).** 앱은 `Firestore.firestore()`와 `Firestore.firestore(database: UserRepository.databaseName)` 두 인스턴스를 만든다(`Sources/Repositories/FirestoreFactory.swift:85-86`; 2026-11-26 이후 fix/account-deletion-ios는 인스턴스를 데이터베이스마다 하나만 만든다). 큐는 이름 있는 쪽을 쓴다(`Sources/Repositories/TodoRepository.swift:18`). 운영의 `(default)` 데이터베이스에는 설정 문서가 없으므로, 모니터가 기본 인스턴스를 읽으면 "문서 없음"으로 게이트가 조용히 영원히 열린다. 에뮬레이터에서는 둘이 같아서(`UserRepository.swift:29`) 시험이 잡지 못한다. 그래서 모니터는 `TodoRepository`와 같은 `UserRepository.databaseName` 인스턴스만 주입받는다. 단위 시험이 둘의 데이터베이스 이름이 같음을 고정한다.
- 모양:

| 필드 | 타입 | 필수 | 뜻 |
|------|------|------|----|
| `min_write_level` | int, 1 이상 | 예 | 이보다 낮은 `writeLevel` 빌드는 차단 |
| `store_url` | string | 아니오 | "업데이트" 버튼 링크. 없으면 앱 내장 링크 |
| `updated_at` | timestamp | 예 | 스크립트가 씀 |
| `reason` | string | 아니오 | 운영 메모 |

- 화면 문구는 앱의 로컬라이즈된 문자열이다. 앱 내장 링크: prod는 `https://apps.apple.com/app/id6743187498`, dev는 TestFlight(`itms-beta://`, 미확인).

### 1.3 Rules

```
match /appConfig/{platform} {
  allow read: if true;
  allow write: if false;
}
```

- 마지막 `match /{document=**}`(`firestore.rules:1547`) 앞에 둔다.
- 로그아웃 사용자도 읽는다(오너 결정 Q2). 로그인과 가족 생성도 쓰기이기 때문이다. 문서에는 비밀이 없다.

### 1.4 저장소 원본과 쓰는 스크립트

- 원본 `config/app-config.json`(제안).

```json
{
  "gate_build_shipped_on": null,
  "databases": {
    "parentodo-dev":  { "min_write_level": 1, "released_build": "1.0.0 (1)" },
    "parentodo-prod": { "min_write_level": 1, "released_build": "1.0.0 (1)" }
  },
  "tightenings": []
}
```

  - `gate_build_shipped_on`: 게이트 빌드가 TestFlight에 처리 완료된 날짜(오너 90일 조건의 시작점, S4).
  - `released_build`: 이 수준을 처음 담은 빌드(S3).
  - `tightenings`: 필수화 항목마다 `{ "target": "...", "level": K, "not_before": "YYYY-MM-DD" }`. `not_before`는 `gate_build_shipped_on + 90일` 이후여야 한다(S4).
- 스크립트 `scripts/tools/set-app-config.js`(제안, `scripts/tools/delete-activity-collection.js`와 같은 REST·`gcloud` 토큰 방식, 기본 dry run, `--apply`, `--emulator`):
  - 원본 파일의 값만 쓴다. 명령줄로 값을 받지 않는다.
  - 서버 값보다 낮은 값은 거부한다. 낮추려면 `--allow-lower`(되돌리기용).
  - **수준을 올릴 때 `released_build`가 바뀌어 있어야 한다(S3).** 같은 빌드로 수준만 올리면 거부한다. 값은 `<marketing> (<build>)` 모양이어야 하고, (마케팅 버전, 빌드 번호) 순서로 이전 값보다 커야 한다(N-a). 그 빌드가 TestFlight에서 처리 완료인지 fastlane(`latest_testflight_build_number`, `Fastfile:70-75`)으로 확인하는 것은 선택이다. App Store Connect API 키가 필요하므로 최소안은 리뷰에서 `released_build`를 보는 것이다.

### 1.5 게이트 빌드의 출시 순서

게이트 빌드는 작업 문서에 `client_write_level`을 더하고, 확인(ack) 갱신에 `drain_write_level`을 더한다(3절). 작업 문서 Rules는 키가 닫혀 있다(`validOperationBase` `firestore.rules:993-997`, ack의 `affectedKeys().hasOnly` `:1047-1049`). 그래서 순서는 다음과 같다.

1. 두 필드를 선택으로 허용하는 Rules와 `appConfig` match를 `parentodo-dev`, `parentodo-prod` 둘 다에 배포한다.
2. 두 데이터베이스에 `appConfig/ios`를 `min_write_level: 1`로 쓴다.
3. 그 뒤에만 게이트 빌드를 TestFlight에 올린다. 처리 완료 날짜를 `gate_build_shipped_on`에 적는다.
4. 이후 1단계 Rules를 그 이전으로 되돌리지 않는다. 4절 고정값 검사가 되돌림을 실패로 잡는다(게이트 빌드의 고정값이 거부되므로).

**순서를 강제하는 곳(v3, D2).** 순서를 어기면 피해가 크다. Guide Todo 생성과 사용자 정의 Todo 생성은 Todo 쓰기와 확인 갱신을 한 트랜잭션에서 한다(`TodoRepositoryGuidesOperation+Feature.swift:207-216`, `TodoRepositoryOperationTransactions.swift:262-268`). 주석도 "Bumping attempt_count violates validOperationAcknowledgement() and rolls the whole transaction back"이라고 적는다. 그래서 확장 Rules보다 빌드가 먼저 나가면 `drain_write_level`이 든 확인이 거부되고 Todo 쓰기도 함께 실패한다. 그 오류는 `.network`로 분류되어(`TodoMutationOperationFailure.swift:104-105`) 끝없이 재시도된다. `client_write_level`이 먼저 걸리면 작업 문서가 조용히 사라진다.

- 앱 업로드 직전, 업로드 대상 데이터베이스에 **배포된 Rules**를 내려받아 현재 수준의 고정값(4.1)으로 Rules 시험(4.2)을 돌린다. 실패하면 업로드를 멈춘다.
- dev: `scripts/release/tf-deploy.sh`는 Rules를 94행에서 배포하고 99-106행에서 앱을 올린다. 그 사이에 둔다. 같은 스크립트가 방금 배포했더라도 내려받은 것으로 본다. 배포 실패를 놓치지 않기 위해서다.
- prod: 업로드 레인(fastlane prod 레인, `Fastfile:134-146` 근처)의 맨 앞에 둔다.
- 배포된 Rules를 내려받는 방법은 Firebase Rules API의 release와 ruleset 조회로 본다. 정확한 API 경로와 이름 있는 데이터베이스의 release 이름은 확인하지 못했다(미확인). 내려받기가 불가능하면 최소안은 "배포 스크립트가 남긴 마지막 배포 기록(커밋 sha)이 업로드하는 커밋의 Rules와 같은지"다.

## 2. 앱

### 2.1 판정 (v2: 단순화, B1·S1)

v1의 세 상태(`Bool?`), `firstReading()`, `Source` 열거형을 없앤다. 판정은 두 개다.

```swift
/// Parsed appConfig/ios. A missing or malformed document parses to nil.
struct AppConfig: Equatable, Sendable {
    let minWriteLevel: Int
    let storeURL: URL?
}

enum ClientCompatPolicy {
    /// The screen and new writes follow the listener's last value. nil (no value yet,
    /// listener error, missing document) allows: blocking needs a known higher level.
    static func updateRequired(_ config: AppConfig?, writeLevel: Int) -> Bool
}

protocol AppConfigServerReader: Sendable {
    /// One read from the server (getDocument(source: .server)); throws when offline.
    func readFromServer() async throws -> AppConfig?
}
```

- **화면과 새 쓰기:** 리스너의 마지막 값으로 정한다. 값이 없거나, 리스너가 오류를 냈거나, 문서가 없으면 허용한다. 막으려면 "더 높은 수준이 필요하다"는 값을 실제로 받아야 한다. 그래서 첫 읽기 실패(예: Rules 배포 누락)로 쓰기가 멈추는 일이 없다(S1).
- **drain:** `drainOperations` 맨 앞에서 `readFromServer()`를 한 번 부른다. `updateRequired == false`면 진행한다. 던지면(오프라인, 오류) 이번 drain을 미룬다. 오프라인에서는 어차피 drain이 서버에 닿지 않는다. 이 읽기는 리스너 메타데이터 규칙에 기대지 않는다(B1). 같은 방식의 서버 읽기가 이미 drain 안에 있다(`TodoRepositoryOperationTransactions.swift:54-55`, `getDocument(source: .server)`).
- 비용: drain 한 번에 문서 읽기 1회다. 재시도는 최대 16초 간격이라(`TodoOperationDrainState.swift:30-34`) #108의 무한 재시도 동안 기기 하나가 하루 약 5,400번 읽을 수 있다(86400/16, 산술). 그래서 **서버 읽기 결과를 프로세스 안에서 60초 재사용한다(v3, N-b).** 재사용 값이 "허용"이어도, 모니터 값이 "차단"으로 바뀌면 재사용 값을 버린다. 이렇게 해도 차단이 늦어지는 최대 시간은 60초다. 60초 안에 drain된 작업은 이전 수준이 허용한 모양이므로 Rules가 받는다.
- 파싱은 경계에서 한 번: `AppConfig.init?(data:)`. `min_write_level`이 없거나 int가 아니거나 1보다 작으면 `nil`이고 `CrashLogger`에 남긴다.

### 2.2 모니터의 시작 위치 (S1)

- `ClientCompatMonitor`(제안, `@MainActor @Observable`)는 마지막 `AppConfig?` 하나를 갖는다.
- **`ParentodoApp.init`에서 시작한다.** `RootView`의 `.task`가 아니다. Siri 캡처는 화면 없이 돈다(`CaptureFuzzyTodoIntent.swift:233` `openAppWhenRun: false`). 캡처 대상은 `ParentodoApp.init`에서 정한다(`Session.swift:139` `FuzzyTodoCaptureRuntime.capture = ...`). 장면이 없는 실행에서도 모니터가 있어야 한다.
- 리스너는 `appConfig/ios`에 건다(이름 있는 데이터베이스, 1.2). 옵션은 기본값이다. 화면 판정에는 캐시 값이든 서버 값이든 마지막 값이면 충분하다. 서버 신선도가 필요한 drain은 2.1의 서버 읽기가 맡는다. 그래서 `includeMetadataChanges`가 필요 없다.
- 모니터 값이 "차단"에서 "허용"으로 바뀌면 `drainOperations`를 한 번 부른다(수준을 되돌렸을 때).

### 2.3 막는 곳

- 기준 커밋의 위치다. 도전은 다른 커밋(`8cc9691b`, 이 저장소에 없는 객체)에서 위치가 바뀌었다고 적는다(S6). **구현 전에 현재 코드에서 막는 곳을 다시 고른다.** 아래는 기준 커밋에서 확인한 것이다.
  1. `drainOperations(familyId:)` 맨 앞(`TodoMutationQueueRepository.swift:137`): 2.1의 서버 읽기. 차단이거나 읽기 실패면 바로 반환한다. 재시도를 예약하지 않는다.
  2. `replay(_:)` 맨 앞(`:172`): 같은 서버 읽기. 차단이거나 읽기가 실패하면 replay를 하지 않는다. 작업은 이미 큐에 있다.
     - **오류는 "재시도로 남김"으로 바꾼다(v3, D1).** 온라인 경로 `enqueueAndReplay`(`TodoRepositoryLifecycle.swift:78-93`)는 `enqueue` 뒤 `replay`를 부르고, `retryCode(for:)`가 `TodoLifecycleAPIError`의 `.network`·`.server`일 때만 `TodoMutationQueuedForRetry`로 바꾼다(`:86-92, 95-104`). 다른 오류는 "실패"로 올라간다. 그런데 작업은 큐에 남아 나중에 drain되므로, 사용자가 다시 추가하면 Todo가 두 개 생긴다.
     - 그래서 replay의 게이트 실패(차단, 서버 읽기 오류)는 `TodoMutationQueuedForRetry`(`TodoMutationQueueRepository.swift:14`)로 던진다. 화면은 지금의 "나중에 저장됨" 처리를 그대로 쓴다. 차단이면 곧 차단 화면이 뜬다.
     - 이 경우가 실제로 생긴다. 모니터가 캐시의 "허용"을 들고 있고 서버가 "차단"이면 `enqueue`는 지나가고 replay에서 막힌다.
  3. 작업 문서를 쓰는 두 곳: `enqueue(_:)`(`:165-170`)와 `queueGuideCreate`(`:121`). `writeOperation(` 호출은 기준 커밋에서 이 둘뿐이다. 모니터 값이 차단이면 `.updateRequired`를 던진다. `queueGuideCreate`가 `enqueue`를 거치게 바꿔 한 곳으로 모은다.
- 대기 작업은 `queued`로 남는다. 작업 문서 자체는 SDK가 서버로 보낸다(0절). 그래서 같은 계정의 업데이트된 다른 기기가 그 작업을 drain할 수 있다. 유실을 막는 쪽으로 작용한다.
- 업데이트한 빌드는 예전 모양 작업을 디코드해야 한다. 디코더는 못 읽는 작업을 버린다(`TodoMutationOperationCodec.swift:95-101`). 4절 고정값의 `level-0` 작업 문서를 새 디코더가 읽는 단위 시험을 둔다.
- 알림 "완료" 동작(`NotificationDelegate.swift`)은 앱을 연다. 차단 화면 아래에서 그 동작이 `enqueue`에 막히면 사용자가 보는 오류 문구를 정해야 한다(N4. 유실은 없다).

### 2.4 차단 화면

- `UpdateRequiredView`(제안). `RootView` 맨 위에 덮는다. 로그인 전에도 덮는다. 닫을 수 없다.

| 동작 | 보이는 조건 | 하는 일 |
|------|-----------|--------|
| 업데이트 | 항상 | `storeURL`을 연다 |
| 로그아웃 | 로그인 상태 | `AuthRepository.signOut()`(`AuthRepository.swift:200`). 대기 작업은 캐시에 남는다 |
| 계정 삭제 | 로그인 상태이고 앱 안 계정 삭제가 있을 때 | 이 기준 커밋에는 삭제 흐름이 없다. 그때까지 숨긴다(오너 결정 Q1) |

### 2.5 시험

단위(`ParentodoTests`):
- `ClientCompatPolicy.updateRequired`: 값 없음, 수준 같음, 높음, 낮음.
- `AppConfig(data:)`: 필드 없음, 문자열, 0 이하 → `nil`.
- drain 게이트(가짜 서버 읽기): 서버 읽기가 던지면 트랜잭션 0회, 차단이면 0회, 허용이면 정상 drain.
- **따뜻한 캐시(B1).** 모니터 값이 "허용"이고 서버 읽기도 "허용"인 두 번째 실행에서 drain이 돈다. v1 결함을 다시 넣으면(서버 신선도를 리스너에서 얻음) 실패하는 시험이다.
- 모니터와 `TodoRepository`의 데이터베이스 이름이 같다(S5).
- 차단일 때 `enqueue`와 `queueGuideCreate`가 `writeOperation`을 부르지 않는다.
- D1: 가짜 서버 읽기가 던지거나 차단을 줄 때 `enqueueAndReplay`가 `TodoMutationQueuedForRetry`를 던지고 작업이 `queued`로 남는다.
- N-b: 60초 안의 두 번째 drain은 서버를 다시 읽지 않는다. 모니터가 차단으로 바뀌면 다시 읽는다.
- `level-0` 작업 문서 고정값을 디코더가 읽는다.
- 렌더 테스트 1개: 차단 화면의 로그인·로그아웃 상태.

UI 흐름 1개(에뮬레이터): `appConfig/ios.min_write_level`을 `writeLevel + 1`로 시드하고, 차단 화면이 뜨는지, 로그아웃 뒤에도 남는지 본다.

에뮬레이터 통합(B2):
1. 오프라인에서 작업을 만든다.
2. 서버 수준을 올린다.
3. 온라인으로 바꾼다.
4. 작업 문서는 서버에 있고, Todo는 없고, 작업은 `queued`인지 본다.

## 3. 측정

### 3.1 싣는 필드 (v2, S2·N2)

- **작업 문서 생성:** `client_write_level`(작업을 만든 빌드). 인코더 `TodoMutationOperationCodec.swift:48-62`.
- **확인(ack) 갱신:** `drain_write_level`(Todo를 실제로 쓴 빌드). v2에서 더한다. 필수화되는 것은 Todo 문서이고, 그 모양은 drain하는 빌드가 정한다. 같은 계정의 다른 기기도 drain할 수 있다(`TodoMutationQueueRepository.swift:153-154`는 `actor_uid`만 맞으면 처리한다). 그래서 작업을 만든 빌드의 값만으로는 "예전 모양 Todo 쓰기"를 셀 수 없다.
- **Todo 문서에는 싣지 않는다(N2).** v1은 진단용으로 실었다. 측정에 쓰지 않으므로 뺀다. 두 Todo `hasOnly` 목록과 그 시험이 줄어든다.

### 3.2 Rules

- `validOperationBase`(`firestore.rules:993-1016`): `hasOnly`에 `client_write_level`, `drain_write_level`을 더한다. 둘 다 `hasAll`에는 넣지 않는다.
- 조건: 있으면 `is int && >= 1 && <= 1000`(`maxClientWriteLevel()`). 상한이 넉넉한 이유: 상한을 넘는 쓰기는 거부되고, 그러면 머리 막힘이 생긴다. 4절 고정값 시험이 현재 수준의 쓰기가 허용됨을 본다.
- `immutableOperationContent`(`:1023-1029`)에 `client_write_level` 불변을 더한다.
- `validOperationAcknowledgement`(`:1042-1050`)의 `affectedKeys().hasOnly`에 `drain_write_level`을 더한다. 재시도(`:1032-1040`)와 거부 갱신은 그대로다.

### 3.3 집계 스크립트

- `scripts/tools/count-old-shape-writes.js`(제안). 읽기 전용, REST `runAggregationQuery`, 기본 `parentodo-prod`, `--emulator`.
- 입력: `--level N`, `--days D`, `--types guideCreate,customTodoCreate`.
- **보존 기간(S2).** 확인된 작업은 `updated_at` 기준 7일 뒤 지워진다(`functions/src/lifecycle-retention.js:2` `TERMINAL_OPERATION_RETENTION_DAYS = 7`, `functions/src/maintenance.js:27-42`). 그래서 `--days`가 7보다 크면 거부한다. 14일 규칙은 **매일** 돌려 날짜별 결과를 쌓는 것으로 채운다. 결과는 `config/compat-counts/YYYY-MM-DD.json`(제안)에 커밋한다. 하루라도 빠지면 14일 연속이 다시 시작된다.
- 집계(컬렉션 그룹 `operations`, `state == "acknowledged"`, `updated_at >= now - D`):
  - A = 위 조건의 작업 수.
  - B_L = 위 조건에 더해 `drain_write_level == L`인 수. L = N부터 현재 `writeLevel`까지.
  - 예전 모양 Todo 쓰기 = A - ΣB_L.
- 인덱스: `(state, updated_at)`는 이미 있다(`firestore.indexes.json:53-58`, N3). 새로 필요한 것은 `(state, drain_write_level, updated_at)` 하나다.
- `rejected` 작업은 세지 않는다. Todo가 서버에 쓰이지 않았기 때문이다. 거부된 Todo 생성은 `queued`로 남는다(#108).

## 4. 호환 검사 (v2: 고정값 말뭉치, B3)

v1의 Rules 텍스트 파서, 기준 파일, `requires-write-level` 표시, `--update`를 모두 없앤다. 이유(B3):

- 표시 `K`를 저자가 정한다. 지금 수준은 1이므로 `// requires-write-level: 1`만 적으면 수준을 하나도 올리지 않고 통과한다.
- 필수화는 `hasAll` 말고도 생긴다. 가드 없는 `data.x == ...`나 `data.x is string`은 필드가 없을 때 평가 오류로 거부된다. 이 파일에는 그런 모양이 많다(도전 기준 172곳).
- (함수 이름, 몇 번째 목록) 키는 순서 변경, 도우미 함수 이동, 이름 변경에 약하다.

대신 **실제 앱 쓰기 모양의 고정값**을 Rules 에뮬레이터에 넣어 본다. 어떤 방식으로 필수화해도 거부가 보인다.

### 4.1 고정값 내보내기

- Swift 단위 시험이 현재 `writeLevel`의 모든 클라이언트 쓰기 모양을 JSON 고정값으로 쓴다.
  - 작업 문서: 작업 유형마다 하나(`validOperationBase`의 유형 11개, `firestore.rules:1004-1008`).
  - Todo 생성 두 종류: Guide Todo, 사용자 정의 Todo.
  - 작업 갱신: 재시도, 확인, 거부.
  - 큐 밖 직접 쓰기: 사용자 문서, 가족·Member 생성, 그 밖에 구현 때 grep으로 찾은 것.
- 위치: `scripts/verify/compat-fixtures/level-<N>/`(제안). `level-0`은 게이트 이전 모양으로, 기준 커밋의 인코더에서 한 번 만든다.
- 비교: 인코더 출력이 현재 수준의 고정값과 다르면 Swift 시험이 실패한다. **수준을 올리지 않은 모양 변화가 여기서 잡힌다**(v1 5.2가 못 잡는다고 적은 것). 수준을 올리면 새 폴더가 생기고 이전 폴더는 그대로 남는다.
- 같은 방식의 Swift↔서버 비교가 이미 있다(`scripts/verify/verify-lifecycle-client-payloads.js`).
- **서버 시각 표지(v3, N-c).** `FieldValue.serverTimestamp()`는 JSON으로 옮겨지지 않는다. 내보내기는 `{"__serverTimestamp": true}` 같은 표지로 적고, Rules 시험이 쓰기 직전에 `serverTimestamp()`로 되돌린다. Rules가 `updated_at == request.time`을 요구하기 때문이다(`firestore.rules:1049, 1059`).
- **쓰기 경로 ratchet(v3, 도전 제안 채택).** Sources의 `setData|updateData|addDocument` 호출 위치 목록을 기준 파일로 커밋한다. 목록과 고정값 목록이 맞지 않으면 실패한다. `46-swiftlint-ratchet.sh`와 같은 방식이다(`scripts/verify/checks.d/46-swiftlint-ratchet.sh`). 그래서 고정값 없는 새 쓰기 경로가 리뷰에만 기대지 않는다.

### 4.2 Rules 시험

- `scripts/verify/rules-test-compat.js`(제안). 기존 Rules 묶음 `scripts/verify/run-rules-suite.sh`에 넣는다. 이 묶음은 로컬 빌드의 `rules` 단계에서 돈다(`scripts/verify/gate-coverage.test.js:116`).
- 판정은 고정값의 종류에 따라 다르다.
  - **작업 문서와 큐 밖 쓰기의 고정값:** `min_write_level`과 상관없이 **모든 수준**(`level-0` 포함)이 허용돼야 한다. SDK가 게이트와 무관하게 보내기 때문이다(0절, B2). 이 Rules를 필수화하는 변경은 언제나 실패한다. 필요하면 별도 설계(서버 트리거 보정)로 다룬다.
  - **Todo 쓰기(drain 트랜잭션)의 고정값:** `config/app-config.json`의 prod·dev `min_write_level` 이상 수준은 모두 허용돼야 한다. 그보다 낮은 수준은 거부돼도 된다. 단, 그 필수화가 `tightenings`에 등록되고 `not_before`가 지나야 한다(4.3).
  - 현재 `writeLevel` 고정값은 항상 허용돼야 한다. 상한 1000을 넘는 실수도 여기서 잡힌다.
- **기존 문서 위의 갱신(v3, D4).** 갱신 Rules는 `resource.data`(이미 있는 문서)를 읽는다. 예전 문서에 없는 필드를 비교하는 갱신 Rules는 모든 빌드의 갱신을 거부한다. 그래서 갱신 고정값은 (기존 문서 수준 × 쓰는 빌드 수준) 행렬로 돌린다.
  - 기존 문서와 시드 세계(`get()`으로 읽는 Member, 가족, 수령증)는 `level-0`부터 현재까지 각 수준의 생성 고정값으로 만든다.
  - 기존 문서 수준은 서버에 그 모양의 문서가 남아 있는 한 지울 수 없다. `level-0` 문서는 서버 보정 트리거가 채우기 전까지 남는다. 그래서 모든 수준 폴더를 남긴다.
  - 판정: 쓰는 빌드 수준이 `min_write_level` 이상이면, 모든 기존 문서 수준 위에서 허용돼야 한다.
- **수준을 실제로 올려야만 통과한다.** Todo 생성 Rules가 `created_by_member_id`를 요구하면 `level-1` 고정값(필드 없음)이 거부된다. 그러면 `min_write_level`이 2 이상이어야 통과한다. 그 값을 올리려면 `released_build`가 바뀌어야 한다(1.4). 저자가 숫자를 적어 넘길 곳이 없다.

### 4.3 배포 검사 (S4)

- **강제 지점(v3, D3).**
  - 머지: 이미 강제된다. `scripts/verify/risk-tier.js`의 `RULES` 표는 Rules·설정·스크립트를 바꾸는 diff를 T3, `full` 게이트로 분류한다(`server`, `config`, `gate` 행). `full` 게이트의 행은 `local-build.sh --gate --phase rules,functions,unit,integration,app`이다(`scripts/verify/diff-risk.js`의 `GATES.full`). 머지 게이트는 그 기록 없이 머지를 거부한다(`scripts/verify/checks.d/74-merge-gate.sh`). 그래서 `rules-test-compat.js`를 `run-rules-suite.sh`에 넣으면 Rules나 고정값이나 `config/app-config.json`을 바꾸는 모든 머지에서 돈다. 도전의 (b)는 새로 만들 것이 없다.
  - 배포: 새로 건다. 아래 배포 검사가 **배포할 바로 그 Rules 파일**로 말뭉치 시험을 돌린다. 로컬 머지를 거치지 않은 Rules도 여기서 걸린다.
- 위치: dev는 `scripts/release/tf-deploy.sh:113`(`firebase deploy --only firestore:parentodo-dev`) 앞이다. prod는 수동이다(`tf-deploy.sh:10`, [[policies/operations/firebase-deploy]]). 그래서 prod 수동 명령을 감쌀 `scripts/release/deploy-firestore.sh <database>`(제안)를 만들고, 정책 문서의 prod 명령을 그 스크립트로 바꾼다.
- 검사:
  1. 서버 `appConfig/ios.min_write_level`이 원본 파일 값과 같다.
  2. **배포할 Rules가 실제로 무엇을 거부하는지로 판정한다(v3, D5).** v2의 "이번 배포로 처음 나가는 항목"은 무엇이 이미 배포됐는지 기록이 없어 판정할 수 없다. 대신:
     - 배포할 Rules 파일로 말뭉치 시험(4.2)을 돌린다.
     - `min_write_level` 이상 수준의 고정값이 하나라도 거부되면 멈춘다.
     - `min_write_level`보다 낮은 수준 K의 Todo 고정값이 거부되면, 그 거부를 덮는 `tightenings` 항목(`level >= K`)이 있어야 한다. 그 항목에서 세 가지를 본다. 오늘이 `not_before` 이후인지, `not_before`가 `gate_build_shipped_on + 90일` 이후인지, `config/compat-counts/`에 최근 14일 파일이 빠짐없이 있고 모두 0인지.
     - 집계 파일에는 `level`을 적는다(`count-old-shape-writes.js --level K`의 K). K와 다른 수준으로 만든 파일은 세지 않는다.
  3. 위반이면 배포를 멈춘다.
- 우회 경로:
  - `firebase deploy --only firestore`, `firebase deploy`, 콘솔 Rules 편집기는 검사를 지나간다.
  - 정책 문서가 이미 `firestore:rules`를 금지한다(`firebase-deploy.md:7`). 같은 곳에 "Rules 배포는 `deploy-firestore.sh`로만"을 더한다.
  - `firebase.json` predeploy 훅이 firestore 대상에 걸리는지는 CLI 문서로 확인하지 못했다(미확인). 지금 `firebase.json`에 predeploy는 없다.
  - 콘솔 편집은 막을 수 없다. 배포 스크립트가 서버 Rules와 저장소 Rules가 같은지 비교해 경고하는 것으로 줄인다.

## 5. 검증 계획과 잡지 못하는 것

### 5.1 계획

| 무엇 | 어떻게 |
|------|--------|
| 판정, drain 게이트, 따뜻한 캐시, 데이터베이스 이름 | 2.5 단위 시험 |
| 차단 화면 | 렌더 1개, UI 흐름 1개 |
| SDK가 작업 문서를 보내고 Todo는 막히는지 | 2.5 에뮬레이터 통합 |
| 고정값 모양 고정 | Swift 고정값 비교(4.1) |
| Rules 호환 | `rules-test-compat.js`(4.2). 증거: phase 2 모양의 필수화를 넣으면 실패하고, `min_write_level`을 올리면 통과함을 보인다 |
| 배포 검사 | `deploy-firestore.sh` 단위 시험(날짜, 14일 누락, 0이 아닌 날) |
| 집계 | 에뮬레이터에 `drain_write_level` 있음/없음 작업을 시드하고 A, B_L 확인. `--days 8` 거부 |
| 거부된 Todo 생성이 `queued`로 남는지 | 에뮬레이터 통합(#108) |
| 앱 업데이트 뒤 대기 작업 유지 | TestFlight 실기기 |

### 5.2 잡지 못하는 것

- **게이트 이전 빌드.** 설정 문서를 읽지 않는다. TestFlight 빌드는 "You can test a build for up to 90 days."(https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview). 90일 바닥(오너 결정 Q3)이 이것을 덮는다.
- **앱을 안 연 기기.** 집계는 서버에 확인된 쓰기만 센다. 필수화 뒤에 게이트 빌드로 열리면 drain이 멈추고, 게이트 이전 빌드라면 머리 막힘이 생긴다(#108, 허용한 동작).
- **고정값이 덮지 못한 쓰기.** 4.1의 쓰기 목록에서 빠진 경로는 시험되지 않는다. v3의 쓰기 경로 ratchet(4.1)이 Sources의 호출 위치를 잡는다. 호출 위치가 아닌 경로(예: 공용 도우미 안에서 경로를 바꾸는 쓰기)는 여전히 리뷰 몫이다.
- **Functions 쪽 거부.** callable이 새 필드를 요구하는 변경은 이 검사 밖이다.
- **콘솔 Rules 편집, 감싸지 않은 `firebase deploy`.** 4.3 우회 경로.
- **필수화를 작업 문서나 큐 밖 컬렉션에 하는 일.** 이 설계는 그것을 언제나 실패로 막을 뿐, 할 방법을 주지 않는다.

## 6. 오너 질문

v2는 오너 결정 안에서 움직인다. 새 질문은 하나다.

**Q4. 14일 규칙의 집계를 매일 커밋으로 남길까?**
- (a) 남긴다(`config/compat-counts/`). 보존 7일 때문에 날짜별 기록이 없으면 14일을 증명할 수 없다. (b) 레인 보고서에만 적는다.
- 추천 (a). 배포 검사(4.3)가 그 파일을 읽어 기계적으로 판정한다.

## 7. 결정

- 2026-11-26 (v1): Q1 (a) 앱 안 계정 삭제가 생길 때까지 차단 화면의 계정 삭제 버튼을 숨긴다. Q2 (a) 차단 화면은 로그인 전에도 띄운다. Q3 (a) phase 2(필수화)는 게이트 빌드를 TestFlight에 올린 날부터 90일 뒤보다 앞당기지 않으며, 14일 규칙도 함께 만족해야 한다.
- 2026-11-26 (v2): Q4 (a) 14일 규칙의 집계는 매일 `config/compat-counts/YYYY-MM-DD.json`으로 커밋한다. 배포 검사(4.3)가 이 파일들을 읽어 판정한다.

## 8. 설계 도전 대응 (2026-11-26)

| 항목 | 판정 | v2의 위치와 근거 |
|------|------|------------------|
| B1 리스너 메타데이터로 drain이 안 열림 | 채택 (b) | 2.1: drain 직전 `getDocument(source: .server)`. 기존 사례 `TodoRepositoryOperationTransactions.swift:54-55`. 시험 2.5 "따뜻한 캐시" |
| B2 SDK 쓰기 큐는 게이트와 무관 | 채택 | 0절, 2.3, 4.2: 작업 문서와 큐 밖 쓰기의 필수화는 무조건 실패. 근거 `TodoMutationQueueRepository.swift:121`, `FirestoreTodoSyncStorage.swift:13-18`(`completion: nil`). 시험 2.5 에뮬레이터 통합 |
| B3 K 자기 선언, 가드 없는 참조, 키 식별 | 채택(가장 단순한 설계 3) | 4절: 고정값 말뭉치와 Rules 시험. `requires-write-level`과 기준 파일을 없앰 |
| S1 첫 읽기 실패와 화면 없는 Siri | 채택 | 2.1: 값 없음·오류는 허용, `firstReading()` 삭제. 2.2: `ParentodoApp.init`에서 시작(`Session.swift:139`, `CaptureFuzzyTodoIntent.swift:233`) |
| S2 측정 대상과 7일 보존 | 채택 | 3.1 `drain_write_level`, 3.3 `--days <= 7`과 날짜별 커밋. 근거 `lifecycle-retention.js:2`, `maintenance.js:27-42`, `TodoMutationQueueRepository.swift:153-154` |
| S3 K 빌드 전 수준 올리기 | 채택(최소안) | 1.4 `released_build` 변경 필수. ASC 확인은 선택 |
| S4 14일·90일이 배포 검사에 없음, 우회 | 채택 | 1.4 `gate_build_shipped_on`·`tightenings`, 4.3. predeploy 훅은 미확인 |
| S5 기본 데이터베이스 혼동 | 채택 | 1.2: 모니터는 이름 있는 인스턴스만. 근거 `FirestoreFactory.swift:85-86`, `TodoRepository.swift:18` |
| S6 인용이 현재 코드와 다름 | 부분 채택 | 이 문서는 리드가 정한 기준 `ad0508e4`에서 다시 확인했다. 도전의 `8cc9691b`는 이 저장소에 객체가 없어 대조하지 못했다. 2.3에 "구현 전에 현재 코드에서 다시 고른다"를 적었다 |
| N1 `schema_version`과의 관계 | 채택 | 1.1, 4.1(고정값이 `schema_version`을 담으므로 함께 잡힘) |
| N2 Todo 문서의 필드 | 채택(뺌) | 3.1 |
| N3 기존 인덱스 | 채택 | 3.3, `firestore.indexes.json:53-58` |
| N4 알림 완료 동작 | 채택(기록) | 2.3 마지막 줄 |

기각한 항목은 없다.

## 9. v2 delta 대응 (2026-11-26)

| 항목 | 판정 | v3의 위치와 근거 |
|------|------|------------------|
| D1 replay의 게이트 실패가 "저장 실패"로 보여 중복 Todo | 채택 | 2.3 2번: `TodoMutationQueuedForRetry`로 던짐. 근거 `TodoRepositoryLifecycle.swift:78-104`. 시험 2.5 |
| D2 prod Rules가 늦으면 게이트 빌드의 Todo 생성이 멈춤 | 채택 | 1.5 "순서를 강제하는 곳": 업로드 직전 배포된 Rules로 고정값 시험. 근거 `TodoRepositoryGuidesOperation+Feature.swift:207-216`(한 트랜잭션), `firestore.rules:1066-1074`. Rules API 경로는 미확인 |
| D3 고정값 시험이 커밋·머지에서 안 돔 | 부분 채택 | 머지 쪽은 기각: 이미 강제된다(`risk-tier.js`의 `RULES`, `diff-risk.js`의 `GATES.full`, `checks.d/74-merge-gate.sh`). 배포 쪽은 채택: 4.3이 배포할 Rules로 시험 |
| D4 기존 문서 위의 갱신 | 채택 | 4.2: (기존 문서 수준 × 쓰는 빌드 수준) 행렬, 시드 세계도 수준별 |
| D5 "처음 나가는 필수화"를 알 수 없음 | 채택 | 4.3 2번: 배포할 Rules가 실제로 거부하는 고정값으로 판정, 집계 파일에 `level` |
| N-a `released_build` 문자열 | 채택 | 1.4: 모양과 증가 검사 |
| N-b 서버 읽기 횟수 | 채택 | 2.1: 60초 재사용, 차단 전환 시 폐기 |
| N-c 서버 시각 표지 | 채택 | 4.1 |
| 쓰기 경로 ratchet(도전 제안) | 채택 | 4.1 |
| S6 `8cc9691b` 대조 | 유지 | 리드가 정한 기준은 `ad0508e4`다. 2.3의 "구현 전에 현재 코드에서 다시 고른다"가 그대로 적용된다. 도전이 알려 준 `origin/fix/hooks-targeted`는 구현 레인이 대조한다 |

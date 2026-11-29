# Parentodo iOS Sources

iOS 앱 소스. MVVM + Store/서비스 + Repository. 의존 방향: Views → ViewModels → Store/서비스 → Repositories → Firebase, Models/Store는 어디서나 쓰는 순수 타입·앱 상태. UI(Views, ViewModels, `App/RootView.swift`, App Intents)는 Store와 서비스를 읽고, Repository는 `Store/`, `Repositories/`, `App/`의 조립 파일에서만 닿는다.

## 레이어

- `App/`: 앱 엔트리, DI 루트, Firebase 초기화, 전역 정책. 구체 Repository 생성(`XxxRepository()`)은 여기서만 하고 프로토콜로 주입한다.
- `Models/`: 순수 도메인/정책. Foundation 중심.
- `Store/`: `FamilyDataStore`와 공유 앱 상태.
- `Repositories/`: Firebase/외부 저장소 adapter. View/ViewModel로 SDK 타입을 새로 새지 않게 한다.
- `ViewModels/`: `@Observable` 화면 상태만 둔다. 유스케이스와 규칙은 Store·서비스에 둔다.
- `Views/`: SwiftUI 선언만.
- `DesignSystem/`: 토큰과 재사용 컴포넌트. 화면별 비즈니스 상태를 넣지 않는다.

import·인스턴스화·다운캐스트·핸들 규칙, 시계·달력 직접 읽기(`Date()`·`Calendar.current` 대신 `AppClock` 주입), `try?` 코덱·쓰기, 동시성 탈출구(`@unchecked Sendable` 등), View의 store 쓰기는 `[Arch]` 빌드 검사가 강제한다. 규칙 도입 전부터 있던 위반은 `scripts/verify/arch-ratchet-baseline.json`에 파일별 개수와 이유로만 남고, 개수가 늘거나 줄면 빌드가 실패한다. 위반을 고쳐 개수가 줄면 같은 커밋에서 그 숫자를 낮춘다(`ARCH_RATCHET_STALE`). 항목이 있는 파일의 이름을 바꾸면 `git mv`로 옮기고 같은 커밋에서 항목도 새 경로로 옮긴다(개수는 같거나 작게). View의 store 쓰기 검사(`VIEW_NO_STORE_MUTATION`)는 `store`·`familyDataStore`·`dataStore`의 멤버에 대한 `=`, 복합 대입(`+=`·`-=` 등, `==`·`<=` 같은 비교는 제외), 첨자·옵셔널 체인을 거친 대입(`store.todos[0].title = x`), 표준 변경 메서드 호출(`store.todos.append(x)`, `insert`·`remove*`·`toggle`·`sort` 등, 목록은 `ViewDriftRules.mutatingMethodNames`)을 잡는다. store 자체의 메서드 호출(`store.setHomeCategory(...)`)은 허용하므로, 바꾸는 규칙은 그런 intent 메서드에 둔다. 이 검사가 보지 못하는 것: 별칭(`let s = store`), 바인딩(`$store.x`), inout 전달(`&store.x`), 목록에 없는 이름의 변경 메서드, 함수 호출 결과를 거친 쓰기(`store.todo(for: id).title = x`), 다른 객체를 거친 store(`viewModel.store.count += 1`), store 자체의 첨자(`store[0] = x`), 튜플 대입(`(store.a, store.b) = (1, 2)`). 이런 방법으로 우회하지 않는다.

## UI 층 비즈니스 로직 금지

UI(Views, ViewModels, `App/RootView.swift`, App Intents, 새 UI 폴더)에는 비즈니스 로직을 두지 않는다. 로직은 Store 서비스, `FamilyDataStore` 의도 메서드, Model로 옮기고, UI는 표시 모델(문자열과 플래그)만 읽는다. 다음 `[Arch]` 규칙이 허용 경로 밖의 모든 파일에서 막는다. 허용 경로는 `ArchitectureRules/Sources/architecture-check/LayerConfig+UI.swift`에 있다. `.swift`로 끝나는 허용 경로는 그 파일 하나만 뜻하고(`App/AppState.swiftGuides.swift`는 허용되지 않는다), 그 밖의 항목은 폴더나 파일 이름 접두사다.

- `UI_NO_GUIDE_STATE`: Guide 타입(`GuideLoader`, `GuideItem` 등)과 Guide 상태 이름(`activeGuides`, `guideId` 등). Guide 판단은 `Store/`로 옮긴다.
- `UI_NO_DOMAIN_CALC`: 도메인 계산기(`ScheduleResolver`, `ScheduleShiftService` 등), 날짜 연산 호출, `windowStart`/`windowEnd` 읽기(key path 포함). 계산은 `Store/`·`Models/`로 옮긴다.
- `UI_NO_REPOSITORY`: Repository 타입과 이름. 호출은 서비스나 `FamilyDataStore` 메서드로 옮긴다.
- `UI_NO_STORE_EXTENSION`: `Store/` 밖의 `extension FamilyDataStore`. 의도 메서드는 `Store/`에 둔다.
- `STATE_FILE_NO_VIEW`: UI 규칙이 이름 사용을 허용하는 `App/` 파일(`AppState`, `ParentodoApp`, `Session`, `DeviceDataEraser`, `RescheduleCoordinator`·`RescheduleCoordinator+*`, `FirestoreSyncRecoveryPolicy`)에는 View를 선언하지 않고, View를 반환하는 함수·프로퍼티·첨자(`some View`, `any View`)도 두지 않는다. 상태 파일이라 일부 규칙에서 허용된다.
- `UI_TYPE_STAYS_IN_UI`: UI 타입(이름이 `View`·`ViewModel`로 끝나거나, `Models/`·`Store/`·`Repositories/`와 규칙이 허용한 `App/` 파일 밖에 선언됐거나, `View`·`App`·`AppIntent`·`AppEntity`·`AppShortcutsProvider`·다른 UI 타입을 상속·준수·별칭·`where`로 이름 붙인 타입. `extension X: P`가 붙이는 준수도 센다)을 엔진 경로에서 선언하거나, 그 이름이 헤더에 든 `extension`을 쓰거나, UI 타입이 채택한 프로토콜(선언이나 extension에서)의 `extension`에 멤버를 넣는 것(baseline 없음). `App/`은 폴더만으로는 UI 경로가 아니다: 그 안의 타입은 이름·채택으로 UI 타입이 될 때와 `App/RootView.swift`에 선언됐을 때만 UI 타입이다. 폴더는 상관없다: 별칭·프로토콜·`where` 절을 거쳐도 같고, 엔진 경로 밖의 모든 폴더는 UI 경로다. 확장 파일을 `Store/`로 옮겨도 로직은 UI 타입의 멤버로 남으므로, 로직 자체를 UI 타입 밖(Store 서비스, `FamilyDataStore` 의도 메서드, Model)으로 옮긴다.
- `UI_NO_SERVICE_CONSTRUCTION`: `Service`로 끝나는 타입의 생성(`FamilyOnboardingService(repository: r)`, `.init` 형태 포함). 서비스는 `App/ParentodoApp.swift` 같은 조립 파일이나 `Store/`에서 만들어 UI에 주입한다. UI는 받기만 한다. `UI_NO_REPOSITORY`와 같은 경로에서만 허용된다.
- `UI_NO_RAW_ERROR_FORMS`: 시스템 오류 문구가 화면에 나가는 `NO_RAW_ERROR_TEXT` 밖의 형태. 오류 이름(`error`, `err`, `...Error`)이나 오류를 묶는 이름(catch 절의 `catch let e`, `.failure(let x)` 패턴, `Error`·`any Error`·`some Error`·`NSError`·`LocalizedError`(옵셔널 포함)로 타입을 적은 매개변수·변수)의 문자열 보간(`"\(error)"`), `String(describing:)`/`String(reflecting:)`, `localizedFailureReason`·`localizedRecoverySuggestion`·`failureReason`·`recoverySuggestion`·`debugDescription` 읽기(엔진 경로 밖). 그리고 `Repositories/`와 `App/CrashLogger.swift`를 뺀 모든 곳에서 `Error`/`LocalizedError`/`NSError`/`CustomNSError` extension이 `localizedDescription`을 읽는 것. 오류 타입의 `errorDescription`이나 Store 서비스에서 현지화한 문구로 바꾼다.
- `NO_ERROR_TEXT_LAUNDERING`: 엔진 경로(`Repositories/`와 `App/CrashLogger.swift` 제외)에서 오류 타입 매개변수를 받아 그 `localizedDescription`을 읽는 함수. 오류를 현지화한 문구로 바꾸는 일은 오류 타입이나 Store 서비스가 한다.
- `UI_VIEW_OUTSIDE_VIEWS`: `View`를 따르는 타입을 `Views/`와 `DesignSystem/` 밖에 선언하는 것(baseline 없음). 예외는 `LayerConfig+UIFollowUp.swift`에 파일 이름으로 적힌 `App/RootView.swift` 하나다. 새 View는 `Views/`에 둔다.
- `UI_NO_SWALLOWED_ERROR`: 문장이 없는 `catch` 블록, 그리고 `do/catch` 밖에 `try`(또는 `for try await`)가 있는 `Task { ... }` 클로저(엔진 경로 밖). 오류를 잡아 화면 문구를 정하거나, 일을 ViewModel·Store 메서드로 옮겨 실패를 보고하게 한다.
- `NO_ENGINE_TYPEALIAS`: 위 규칙이 막는 엔진 타입, `FamilyDataStore`, `View`에 대한 `typealias`는 어느 폴더에서도 금지한다(baseline 없음). 별칭은 이름 규칙을 우회한다.
- `NO_VIEW_REFINING_PROTOCOL`: `View`를 상속하거나 `where Self: View`로 요구하는 `protocol`은 어느 폴더에서도 금지한다(baseline 없음). 그 프로토콜을 따르는 타입은 `View` 이름 규칙에 보이지 않는다.

이 규칙들이 보지 못하는 것은 리뷰 기준이다: 구체 SwiftUI 타입으로 쓴 View(`-> Text`), `UIViewRepresentable`, 저장된 View 값, `+` 연산자로 하는 날짜 계산, 함수 참조로 넘기는 날짜 호출(`map(cal.startOfDay)`), 타입을 알 수 없는 `.init(...)`.

규칙 도입 전부터 있던 위반은 `scripts/verify/arch-ratchet-baseline.json`에 남고, 개수는 줄기만 한다.

규칙이 보지 못하는 것은 리뷰 기준이다. 저장 결과 수 세기, 저장 가능 조건, 조정값 한도, 선택 초기화, 상태를 읽고 `toggle`을 부를지 정하는 코드, `scheduleLocked` 같은 판정, 도메인 타입 선언을 UI 파일에 두지 않는다. 이런 결정은 Store 의도 메서드나 Model이 내리고 UI는 결과만 그린다.

## 빌드가 잡지 않는 금지 패턴

- `View.body` 안에서 `let`/`var`로 데이터 변환·필터링·정렬·계산·포매터 생성을 하지 않는다. Store나 Model의 프로퍼티로 올리고, `body`는 UI 선언만 둔다.
- ViewModel은 상위 View/App에서 조립해 주입한다(ViewModel 안에서 다른 ViewModel을 만들면 `[Arch]`가 막는다). 공유 상태는 별도 `@Observable` 모델이나 값 타입으로 뺀다. ViewModel `init` 파라미터는 Store 서비스와 공유 상태 모델만 받고, Repository 프로토콜은 받지 않는다.
- Repository 프로토콜에 없는 기능이 필요하면 다운캐스트 대신 프로토콜에 추가한다.

## Firestore와 동시성

- named database 정책은 Debug=`parentodo-dev`, Release=`parentodo-prod`다.
- `runTransaction` update block은 Firebase transaction queue에서 돈다. block 안에서 `self`, instance helper, actor-isolated closure/property를 쓰지 않는다. block은 `nonisolated static` factory로 만들고, body는 static `*ForTransaction` helper만 부르며, 필요한 ref/scalar는 block 생성 전에 캡처한다.
- `nonisolated(unsafe)`는 nonisolated static factory가 반환한 지역 `transactionBlock`에만 좁게 붙인다. actor isolation 오류를 숨기는 용도로 쓰지 않는다.
- Custom Todo(Guide 미연결) 필드 계약은 `docs/policies/domain/firestore-data-model-contract.md`, Track 라우팅은 `docs/policies/domain/two-track-reminder-strategy.md`를 따른다.

## UI 패턴

- SwiftUI 상태 소유권: `@State`(뷰 소유), `@Environment`(앱 전역), `@Bindable`(바인딩 필요), `let`(읽기만).
- State-as-Bridge: UI 상태 변경은 동기로, async 작업은 `Task` 안에서 한다.
- `UIViewRepresentable`에서 발생한 auth/navigation 결과는 `.onChange`에만 의존하지 말고 같은 async 컨텍스트에서 처리한다(`docs/policies/operations/known-traps.md`).
- `ASAuthorizationController`는 delegate callback 전까지 프로퍼티로 강한 참조를 유지한다.

## 검증

- 시뮬레이터 부팅·화면 캡처·녹화 전에 `docs/policies/operations/simulator-operating-rules.md`를 읽는다.

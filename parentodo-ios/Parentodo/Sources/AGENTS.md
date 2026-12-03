# Parentodo iOS Sources

iOS 앱 소스. MVVM + Repository. 의존 방향: Views → ViewModels → Store → Repositories → Firebase. View/ViewModel은 Repository를 직접 부르지 않고 Store의 의도 메서드나 서비스를 거친다. Models/Store는 어디서나 쓰는 순수 타입·앱 상태.

## 레이어

- `App/`: 앱 엔트리, DI 루트, Firebase 초기화, 전역 정책. 구체 Repository 생성(`XxxRepository()`)과 프로토콜 주입은 `App/Session.swift`에서 하고 Store에 넘긴다. View/ViewModel에는 Repository를 넘기지 않는다.
- `Models/`: 순수 도메인/정책. Foundation 중심.
- `Store/`: `FamilyDataStore`와 공유 앱 상태.
- `Repositories/`: Firebase/외부 저장소 adapter. View/ViewModel로 SDK 타입을 새로 새지 않게 한다.
- `ViewModels/`: `@Observable` 상태와 유스케이스 조정.
- `Views/`: SwiftUI 선언만.
- `DesignSystem/`: 토큰과 재사용 컴포넌트. 화면별 비즈니스 상태를 넣지 않는다.

import·인스턴스화·다운캐스트·핸들 규칙, 시계·달력 직접 읽기(`Date()`·`Calendar.current` 대신 `AppClock` 주입), `try?` 코덱·쓰기, 동시성 탈출구(`@unchecked Sendable` 등), View의 store 쓰기는 `[Arch]` 빌드 검사가 강제한다. 규칙 도입 전부터 있던 위반은 `scripts/verify/arch-ratchet-baseline.json`에 파일별 개수와 이유로만 남고, 개수가 늘거나 줄면 빌드가 실패한다. 위반을 고쳐 개수가 줄면 같은 커밋에서 그 숫자를 낮춘다(`ARCH_RATCHET_STALE`). 항목이 있는 파일의 이름을 바꾸면 `git mv`로 옮기고 같은 커밋에서 항목도 새 경로로 옮긴다(개수는 같거나 작게). View의 store 쓰기 검사(`VIEW_NO_STORE_MUTATION`)는 `store`·`familyDataStore`·`dataStore`의 멤버에 대한 `=`, 복합 대입(`+=`·`-=` 등, `==`·`<=` 같은 비교는 제외), 첨자·옵셔널 체인을 거친 대입(`store.todos[0].title = x`), 표준 변경 메서드 호출(`store.todos.append(x)`, `insert`·`remove*`·`toggle`·`sort` 등, 목록은 `ViewDriftRules.mutatingMethodNames`)을 잡는다. store 자체의 메서드 호출(`store.setHomeCategory(...)`)은 허용하므로, 바꾸는 규칙은 그런 intent 메서드에 둔다. 이 검사가 보지 못하는 것: 별칭(`let s = store`), 바인딩(`$store.x`), inout 전달(`&store.x`), 목록에 없는 이름의 변경 메서드, 함수 호출 결과를 거친 쓰기(`store.todo(for: id).title = x`), 다른 객체를 거친 store(`viewModel.store.count += 1`), store 자체의 첨자(`store[0] = x`), 튜플 대입(`(store.a, store.b) = (1, 2)`). 이런 방법으로 우회하지 않는다. 아래는 빌드가 잡지 않는 규칙이다.

## 빌드와 리뷰가 막는 금지 패턴

- `View.body` 안에서 `let`/`var`로 데이터 변환·필터링·정렬·계산·포매터 생성을 하지 않는다. ViewModel(또는 Model)의 프로퍼티로 올리고, `body`는 UI 선언만 둔다. 기계적으로 잡히는 것은 `[Arch]`가 막는다: Guide 타입·상태(`UI_NO_GUIDE_STATE`), 도메인·날짜 계산(`UI_NO_DOMAIN_CALC`), Repository 타입·이름(`UI_NO_REPOSITORY`), Store 밖의 `extension FamilyDataStore`(`UI_NO_STORE_EXTENSION`), Guide 쓰기 메서드인 `createFromGuide`·`unsubscribeGuide`·`approveGuideUpgrade`·`dismissGuideEndedNotice`·`dismissGuideUpgradeNotice`를 Store/·Repositories/ 밖에서 직접 부르는 것(`GUIDE_ENTRY_ONLY`). Guide 진입은 `store.guides`(`GuideService`) 하나만 거친다. 이름이나 타입으로 구별되지 않는 "상태를 읽고 무엇을 할지 정하는" 코드는 리뷰에서 막는다.
- ViewModel은 상위 View/App에서 조립해 주입한다(ViewModel 안에서 다른 ViewModel을 만들면 `[Arch]`가 막는다). 공유 상태는 별도 `@Observable` 모델이나 값 타입으로 뺀다. ViewModel `init` 파라미터는 Repository 프로토콜을 받지 않는다(`UI_NO_REPOSITORY`). Store의 서비스나 공유 상태 모델만 받는다.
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

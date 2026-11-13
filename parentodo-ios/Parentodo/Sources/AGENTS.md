# Parentodo iOS Sources

iOS 앱 소스. 부모 `parentodo-ios/AGENTS.md`의 아키텍처 규칙을 더 좁게 적용한다.

## 레이어

- `App/`: 앱 엔트리, DI 루트, Firebase 초기화, 전역 정책. 구체 Repository 생성은 여기서만 한다.
- `Models/`: 순수 도메인/정책. Foundation 중심, Firebase/SwiftUI/UIKit 의존 금지.
- `Store/`: `FamilyDataStore`와 공유 앱 상태. SwiftUI/UIKit/Firebase import 금지.
- `Repositories/`: Firebase/외부 저장소 adapter. View/ViewModel로 SDK 타입을 새로 새지 않게 한다.
- `ViewModels/`: `@Observable` 상태와 유스케이스 조정. SwiftUI/UIKit/Firebase import 금지.
- `Views/`: SwiftUI 선언. 데이터 변환, 정렬, 필터링, 비즈니스 규칙은 ViewModel/Model로 올린다.
- `DesignSystem/`: 토큰과 재사용 컴포넌트. 화면별 비즈니스 상태를 넣지 않는다.

## 금지 패턴

- View/ViewModel에서 `XxxRepository()` 직접 생성 금지. `App/`에서 프로토콜로 주입한다.
- Repository 프로토콜을 구체 타입으로 다운캐스트하지 않는다. 필요한 기능은 프로토콜에 추가한다.
- ViewModel이 다른 ViewModel을 직접 만들지 않는다. 상위 View/App에서 조립한다.
- `View.body` 안에서 `let`/`var`로 도메인 데이터를 계산하지 않는다.
- listener/cancellable 핸들을 `Any?`/`AnyObject?`로 저장하지 않는다. `ListenerHandle`과 `deinit` cleanup을 사용한다.

## Firestore와 동시성

- named database 정책은 Debug=`parentodo-dev`, Release=`parentodo-prod`다.
- `runTransaction` update block 안에서 actor-isolated `self`나 instance helper를 캡처하지 않는다.
- transaction block은 `nonisolated static` factory/helper로 만들고 필요한 ref/scalar만 미리 캡처한다.
- custom Todo는 Guide 미연결 시 `guideId`, `guideItemId`, `scheduleRule`, `taskType` 계약을 부모 문서 규칙대로 유지한다.

## UI 패턴

- SwiftUI 상태는 `@State`, `@Environment`, `@Bindable`, `let`의 소유권을 명확히 구분한다.
- `UIViewRepresentable`에서 발생한 auth/navigation 결과는 `.onChange`에만 의존하지 말고 같은 async 컨텍스트에서 처리한다.
- `ASAuthorizationController`는 delegate callback 전까지 강한 참조로 유지한다.

## 검증

Read docs/policies/operations/simulator-operating-rules.md before booting a simulator, capturing a screen or recording one.

- 새 파일/레이어 변경 후 `xcodegen generate`가 필요할 수 있다.
- 빌드 시 `[Arch] Enforce Layer Boundaries`와 SwiftLint가 자동으로 실행된다. 수동 우회하지 않는다.

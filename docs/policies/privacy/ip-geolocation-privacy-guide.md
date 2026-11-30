# IP 기반 위치 정보의 구현과 검토

이 문서는 저장소에서 확인한 구현을 기록한다. 개인정보 처리방침이나 법률 준수의 판정은 아니다. [이전 문서](../../archive/superseded/2026-11-02/policies/privacy/ip-geolocation-privacy-guide.md)는 역사 자료다.

## 현재 구현

- 앱은 IP 기반 위치를 조회하지 않는다. `freeipapi.com` 호출은 2026-11-10에 빠졌다(`GeoRepository.fetchLoginCity()`가 항상 `nil`을 돌려주게 되었다).
- 2026-11-26(오너 결정, App Privacy 답변 `docs/policies/privacy/2026-11-26-app-privacy-answers.md`, 레인 fix/privacy-code)에 `GeoRepository`와 사용자 문서의 `lastLoginCity`·`lastLoginCountry` 쓰기가 모두 빠졌다. `UserRepository.createOrUpdateUser`는 위치 인자를 받지 않는다. `scripts/verify/privacy-code.test.js`가 앱 소스에 이 필드 이름이나 `freeipapi`가 다시 나타나면 실패한다.
- Firestore Rules(`parentodo-ios/firestore.rules` `validUserCore`, `validUserOrdinaryUpdate`)는 두 필드를 계속 받는다. 2026-11-10 이전 빌드가 로그인 쓰기에 이 필드를 보내므로, 거절하면 그 빌드의 로그인이 깨진다. 그 빌드가 사라진 뒤 Rules에서도 뺀다.
- 이미 저장된 값의 삭제(운영 데이터 정리)는 새 오너 지시가 필요하며 이 변경에 들어 있지 않다.
- 빌드된 앱 검사(`scripts/verify/privacy-code-scan.js --built`, 머지 게이트와 출시 경로의 `--shipped`)는 앱 안의 모든 Info.plist와 Mach-O 파일에서 CoreLocation, MapKit, App Tracking Transparency, AdSupport, IP 위치 서비스 이름을 찾는다. 머지 게이트(`MERGE_GATE=true`)는 테스트 실행이 앱에 남긴 `PlugIns/<T>.xctest` 중 `<T>`가 project.yml의 단위·UI 테스트 타깃인 실제 폴더만 SKIP 줄을 찍고 건너뛴다. `--shipped`는 아무것도 건너뛰지 않고 `.xctest`가 하나라도 있으면 실패한다. 알려진 빈틈은 스캐너 머리말 "Not caught by the built-product check"에 있다. CoreLocation의 값 타입(`CLLocationCoordinate2D` 등)만 쓰는 Swift 코드는 `import AppIntents`·`import Intents`가 남기는 약한 자동 링크와 같은 흔적만 남기므로 빌드된 앱 검사로는 잡지 못하고, 소스 검사가 `import CoreLocation`으로 잡는다(Siri 기능 때문에 AppIntents를 유지한다는 리드 결정, 2026-11-28). 실행 중에 이어 붙인 이름과 압축해 넣은 코드도 잡지 못한다.
- `Parentodo/Resources/PrivacyInfo.xcprivacy`에는 Coarse Location 항목이 없다. 수집 목록은 App Privacy 답변 4절을 따른다.

## 제출 전 수동 검토

- 서비스 제공자의 IP 수신, 보관, 삭제, 이용 및 국외 처리 조건을 최신 계약과 정책으로 확인한다. 앱 소스만으로 제3자의 즉시 폐기를 보장할 수 없다.
- 실제 데이터 흐름과 목적을 확인하고 개인정보 처리방침, App Store Connect의 공개 항목, Privacy Manifest에 필요한 내용은 담당자가 Apple 지침과 적용 법률을 검토해 결정한다.
- 외부 서비스의 가용성, 이용 조건, 제한과 실제 제출 상태는 이 문서에서 확인하지 않았다. 위치 추정 실패 시 전체 사용자 흐름의 결과도 별도 검증이 필요하다.

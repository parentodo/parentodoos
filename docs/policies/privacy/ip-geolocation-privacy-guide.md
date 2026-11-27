# IP 기반 위치 정보의 구현과 검토

이 문서는 저장소에서 확인한 구현을 기록한다. 개인정보 처리방침이나 법률 준수의 판정은 아니다. [이전 문서](../../archive/superseded/2026-11-02/policies/privacy/ip-geolocation-privacy-guide.md)는 역사 자료다.

## 현재 구현

- `parentodo-ios/Parentodo/Sources/Repositories/GeoRepository.swift`는 `https://freeipapi.com/api/json`에 요청하며 제한 시간은 5초다. 응답의 `cityName`과 `countryName`이 모두 비어 있지 않을 때만 결과를 해당 repository 인스턴스의 메모리에 캐시한다.
- 실패하거나 도시 또는 국가가 비어 있으면 `nil`을 반환한다. 실패 결과는 캐시하지 않으므로 이후 호출에서 다시 요청할 수 있다. HTTP 상태를 별도로 검사하거나 429에 대한 지수 백오프를 수행하지 않는다.
- `Store/Auth/SignInService.swift`의 `finalize`는 위치 조회 결과를 `UserRepository`에 전달한다. 기존 세션 확인(`resumeSession`)에서도 이 함수를 호출한다.
- `Repositories/UserRepository.swift`는 값이 있으면 사용자 문서의 `lastLoginCity`와 `lastLoginCountry`에 저장한다. 값이 없는 경우 기존 사용자의 해당 필드를 갱신하지 않는다.
- `Parentodo/Resources/PrivacyInfo.xcprivacy`의 수집 데이터 목록에는 Email Address, User ID, Crash Data가 있다. Coarse Location 항목은 없다. 이 사실만으로 선언 의무나 준수 여부를 판단할 수 없다.

## 제출 전 수동 검토

- 서비스 제공자의 IP 수신, 보관, 삭제, 이용 및 국외 처리 조건을 최신 계약과 정책으로 확인한다. 앱 소스만으로 제3자의 즉시 폐기를 보장할 수 없다.
- 실제 데이터 흐름과 목적을 확인하고 개인정보 처리방침, App Store Connect의 공개 항목, Privacy Manifest에 필요한 내용은 담당자가 Apple 지침과 적용 법률을 검토해 결정한다.
- 외부 서비스의 가용성, 이용 조건, 제한과 실제 제출 상태는 이 문서에서 확인하지 않았다. 위치 추정 실패 시 전체 사용자 흐름의 결과도 별도 검증이 필요하다.

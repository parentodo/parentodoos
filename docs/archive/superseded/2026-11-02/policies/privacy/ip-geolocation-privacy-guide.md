# IP Geolocation 도입 시 Apple 심사 대비 가이드

> 작성일: 2026-03-28
> 구현 상태 메모(2026-07-03 source audit): `GeoRepository.fetchLoginCity()`는 `https://freeipapi.com/api/json`을 호출하고, 응답의 `cityName`/`countryName`만 앱 세션 메모리에 캐시한 뒤 `UserRepository.createOrUpdateUser(... loginCity:loginCountry:)`로 저장한다. 현재 `PrivacyInfo.xcprivacy`에는 Email/UserID/CrashData/UserDefaults만 있고 Coarse Location 항목은 아직 확인되지 않았다.
> 관련 조사: `claudedocs/research_ip_geolocation_20260328.md`

## 선택한 서비스

**[freeipapi.com](https://freeipapi.com)** — API key 불필요, HTTPS 지원, 상업적 사용 허용

```
GET https://freeipapi.com/api/json
→ { "cityName": "Seoul", "countryName": "South Korea", ... }
```

> 특정 IP를 경로에 넣는 예시는 사용하지 않는다. 현재 앱 구현은 클라이언트 요청의 IP를 freeipapi가 판별하는 `/api/json` 엔드포인트를 사용한다.

---

## App Store 심사 체크리스트

### 1. Privacy Nutrition Label (App Store Connect)

App Store Connect → App Privacy → Data Types에서 아래를 선언:

| 항목 | 값 |
|------|-----|
| Data Type | **Coarse Location** |
| Usage | App Functionality |
| Linked to User | 용도에 따라 Yes/No 선택 |
| Tracking | No (광고 추적 아니면) |

> Apple 기준: IP 주소로 도시/국가를 파악하는 것은 "Coarse Location" 수집에 해당

### 2. Privacy Policy 추가 문구

개인정보 처리방침에 아래 내용 포함:

```
본 앱은 사용자의 IP 주소를 이용하여 대략적인 위치 정보(도시, 국가)를
파악합니다. 이 정보는 서비스 제공 목적으로만 사용되며, IP 주소는
서버에 보관하지 않고 즉시 폐기합니다. 위치 정보 수집에는 제3자 서비스
(freeipapi.com)가 사용됩니다.
```

영문 버전:

```
This app uses your IP address to determine your approximate location
(city, country). This information is used solely for service functionality.
Your IP address is not retained and is discarded immediately after
processing. A third-party service (freeipapi.com) is used for geolocation.
```

### 3. ATS (App Transport Security)

freeipapi.com은 HTTPS를 지원하므로 **ATS 예외 설정 불필요**. Info.plist 수정 없이 사용 가능.

### 4. Privacy Manifest (PrivacyInfo.xcprivacy)

현재 리포지토리의 `Parentodo/Resources/PrivacyInfo.xcprivacy`에는 Coarse Location 선언이 아직 없으므로, IP geolocation을 유지한 채 App Store 제출 전에는 아래 항목 추가 여부를 수동 검토해야 한다.

iOS 17+ 앱은 Privacy Manifest에 수집 데이터를 선언해야 함:

```xml
<key>NSPrivacyCollectedDataTypes</key>
<array>
    <dict>
        <key>NSPrivacyCollectedDataType</key>
        <string>NSPrivacyCollectedDataTypeCoarseLocation</string>
        <key>NSPrivacyCollectedDataTypeLinked</key>
        <false/>
        <key>NSPrivacyCollectedDataTypeTracking</key>
        <false/>
        <key>NSPrivacyCollectedDataTypePurposes</key>
        <array>
            <string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>
        </array>
    </dict>
</array>
```

### 5. 심사 노트 (Review Notes)

App Store Connect 제출 시 Review Notes에 아래 설명 추가 권장:

```
This app uses IP-based geolocation (via freeipapi.com) to determine the
user's approximate city and country for [목적 설명, 예: content localization /
regional feature availability]. No precise GPS location is requested.
The IP address is not stored on our servers.
```

---

## 구현 시 주의사항

### IP 데이터 비보관 원칙

Apple 문서에 따르면, IP 주소를 서버에 전송하되 **보관(retain)하지 않고 즉시 폐기**하는 경우 App Store Connect에서 공개하지 않아도 됨. 그러나 보수적으로 선언하는 것을 권장.

### 캐싱 전략

- 앱 세션당 1회만 호출 후 메모리 캐시
- 결과(city, country)만 캐시하고 IP 주소 자체는 저장하지 않음
- 디스크에 IP 주소 기록 금지

### Fallback 처리

- API 호출 실패 시 앱이 정상 동작해야 함 (graceful degradation)
- 위치 정보 없이도 핵심 기능은 사용 가능하도록 설계

### Rate Limit 대응

- freeipapi.com: 60 req/min
- 모바일 앱에서는 문제 없으나, 서버 사이드에서 다수 사용자 대신 호출 시 초과 가능
- 429 응답 시 재시도 로직 (exponential backoff) 구현


### Privacy Manifest 업데이트 필수 

---

## 참고 자료

- [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Apple User Privacy and Data Use](https://developer.apple.com/app-store/user-privacy-and-data-use/)
- [Apple App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/)
- [freeipapi.com](https://freeipapi.com/)

## Related
- [[research/domain/firestore-region-strategy]]
- [[policies/architecture/software-architecture]]

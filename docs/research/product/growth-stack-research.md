# Parentodo 그로스 스택 리서치 요약

> **날짜**: 2026-03-28
> **범위**: 가족 초대 링크 (Deferred Deep Link) + 위치 기반 기능 (IP Geolocation) + 데이터 분석 후보(GA4 + MS Clarity)
> **구현 상태 메모(2026-07-03 source audit)**: `project.yml`에는 FirebaseCore/Auth/Firestore/Crashlytics와 GoogleSignIn만 연결되어 있으며, FirebaseAnalytics/MS Clarity SDK 또는 `Analytics.logEvent` 호출은 현재 소스에서 확인되지 않는다. `GeoRepository`는 `https://freeipapi.com/api/json`을 호출해 로그인 시 city/country만 메모리 캐시한다.
> **원본**: `claudedocs/research_ip_geolocation_20260328.md`, `claudedocs/research_deferred_deeplink_20260328.md`

---

## 한눈에 보는 추천 스택

| 기능 | 추천 솔루션 | 비용 | 구현 난이도 |
|------|-----------|------|:----------:|
| 가족 초대 링크 (Deferred Deep Link) | **DIY (Firebase Hosting + Firestore)** | 무료 (기존 인프라) | 보통 (4~6h) |
| IP 기반 위치 파악 | **freeipapi.com** | 무료 (60 req/min) | 쉬움 (1~2h) |
| 정량 분석 (이벤트/퍼널/코호트) | **GA4 (Firebase Analytics)** | 무료 | 보통 (후보, 현재 iOS 소스 미연동) |
| 정성 분석 (세션 녹화/히트맵) | **MS Clarity** | 무료 | 쉬움 (후보, 현재 iOS 소스 미연동) |

**총 월 비용: $0** — 초기 단계에서 4개 도구 모두 무료 운영 가능.

---

## 핵심 인사이트

### 1. Deferred Deep Link는 직접 구현이 최선

Firebase Dynamic Links 종료(2025.08.25)로 deep link 서비스 교체가 필수. 서드파티(Smler.io, Branch.io) 대신 **기존 Firebase 인프라 위에 직접 구현**하는 것이 가장 합리적:

- 이미 사용 중인 Firebase Hosting + Firestore로 추가 비용 $0
- 서드파티 의존성 제거 → 서비스 종료 리스크 원천 차단
- Firebase Analytics(GA4)는 후보 스택이다. 현재 iOS 소스에는 `FirebaseAnalytics` 의존성이나 이벤트 로깅 호출이 없으므로 도입 전 이벤트 계약을 별도 확정해야 한다.
- MS Clarity도 후보 스택이다. 현재 iOS 소스에는 Clarity SDK 의존성이 없으므로 Privacy Manifest/개인정보 처리방침 검토 후 추가해야 한다.

### 2. "신생 서비스" 리스크는 IP Geolocation에만 해당

Deep Link를 직접 구현하므로, 서드파티 의존은 freeipapi.com 하나로 축소됨.

| 솔루션 | 설립/공개 | 리스크 |
|--------|----------|--------|
| freeipapi.com | 최근 | 서비스 지속성 불확실 |

**대응 전략**: GeoLocation 서비스에 **추상화 레이어**를 두고 구현하여, 서비스 종료 시 빠르게 교체할 수 있도록 설계.

```
// 추상화 예시
protocol GeoLocationService { func getLocation(ip: String) -> Location }

// 현재: FreeIPAPIGeoService
// 교체 시: IPWhoisGeoService, CountryIsGeoService
```

### 3. DIY Deferred Deep Link 아키텍처

서드파티 없이, Firebase 인프라만으로 **심리스한 deferred deep link**를 구현하는 3단계 폴백 전략. 2026-06 source 기준으로는 Universal Link/커스텀 URL과 6자리 코드가 구현되어 있고, 클립보드 기반 전달은 금지한다.

```text
초대 링크 클릭 (parentodo.app/invite/{token})
    │
    ├─ 앱 설치됨 → Universal Link → 바로 가족 합류 ✅
    │
    └─ 앱 미설치 → Firebase Hosting 웹페이지 로드
                    ├─ ① 6자리 short_code 표시
                    ├─ ② App Store 링크 제공
                    └─ ③ (예정) 서버 핑거프린트 매칭용 클릭 컨텍스트 저장
                        │
                        설치 후 첫 실행
                        │
                        ├─ 시도 1: (예정) 서버 핑거프린트 매칭 (무음, UI 없음)
                        │   IP + UA + 30분 윈도우 → 매칭 성공 → 자동 합류 ✅
                        │
                        └─ 시도 2: 온보딩에서 6자리 초대 코드 입력 → 합류 ✅
```

> `UIPasteboard`/클립보드 읽기는 App Store Required Reasons API 리스크 때문에 현재 정책상 제외한다. iOS `Sources/` 내 `UIPasteboard` 참조는 커밋 훅 검사 `scripts/verify/check-ios-source-scans.js`의 `PASTEBOARD` 규칙이 차단한다.

**핑거프린트 매칭이 여기서 괜찮은 이유:**
- 광고 어트리뷰션(Apple이 싫어하는 것)이 아닌, **사용자가 의도적으로 클릭한 초대의 컨텍스트 복원**
- 매칭 윈도우 30분 (광고는 7~30일)
- 특정 토큰 1개에 대한 1:1 매칭 (대량 트래킹 아님)
- 같은 초대 링크를 같은 IP에서 30분 내 2명이 클릭할 확률은 극히 낮음
- 예상 매칭 성공률: **90%+**

**필요한 컴포넌트:**

| 컴포넌트 | 상태 | 비용 |
|----------|:----:|:----:|
| Firebase Hosting (리다이렉트 웹페이지) | 이미 있음 | $0 |
| Firestore `family/{familyId}/invites/{token}` + `short_code` | 구현됨 | $0 |
| `apple-app-site-association` 파일 | 구현됨 | $0 |
| iOS URL 수신/토큰 해석/6자리 코드 조회 | 구현됨 | $0 |
| 서버 핑거프린트 매칭(`pending_invites` 등) | 예정 / 확인 필요 | $0 |

### 4. 초대 링크 → 설치 → 가입 전체 퍼널을 $0으로 추적 가능

```text
[사용자 여정 — 분석 도구 도입 후 측정안]
초대 링크 공유 (카카오톡/문자/인스타)
    ↓ Firebase Hosting: 웹페이지 로드 로그
앱스토어 이동 + 앱 설치
    ↓ DIY 핑거프린트 매칭 → 설치 어트리뷰션
앱 첫 실행 → 가족 가입 화면
    ↓ (후보) GA4: family_invite_opened 이벤트
    ↓ (후보) Clarity: 세션 녹화 (UX 병목 발견)
가족 가입 완료
    ↓ (후보) GA4: family_joined 이벤트

[측정 가능한 지표]
- 초대 링크 클릭 수 (Hosting 로그 또는 향후 `pending_invites`)
- 설치 전환율 (향후 `pending_invites` → GA4 first_open; 현재 source 근거 부족)
- 가입 완료율 (GA4 퍼널 — 현재 source 근거 부족)
- 이탈 원인 (Clarity 세션 녹화 — 현재 source 근거 부족)
- 초대받은 사용자 리텐션 (GA4 코호트 — 현재 source 근거 부족)
```

### 5. IP Geolocation + Deep Link 시너지

IP 위치 정보를 초대 링크와 결합하면:

- **지역별 초대 성과 분석**: UTM에 `utm_content={inviter_city}` 추가 → 어떤 도시에서 초대가 활발한지 파악
- **언어 자동 감지**: IP 위치 기반으로 앱 첫 실행 시 적절한 언어 제안 (글로벌 타깃 앱)
- **지역 맞춤 온보딩**: 국가별 육아 문화에 맞는 온보딩 메시지 분기

### 6. 프라이버시 고려사항 — App Store 심사 대비

| 데이터 | Privacy Label 선언 | 비고 |
|--------|-------------------|------|
| IP → 도시/국가 | **Coarse Location** | freeipapi.com에 IP 전송 |
| 초대 링크 클릭 | **Analytics** | 현재는 Firebase Hosting 정적 페이지/서버 로그 또는 향후 `pending_invites`; Smler.io 사용 근거 없음 |
| 앱 사용 이벤트 | **Analytics** | GA4 도입 시 해당. 현재 iOS 소스 근거 부족 |
| 세션 녹화 | **Analytics** | Clarity 도입 시 해당. 현재 iOS 소스 근거 부족 |

실제로 도입한/도입할 서드파티 서비스(freeipapi, 향후 GA4/Clarity 등)에 대해:
- Privacy Manifest (`PrivacyInfo.xcprivacy`) 업데이트 필요
- Privacy Policy에 각 서비스 데이터 전송 명시
- GDPR/CCPA 지역 사용자에게는 동의 UI 필요할 수 있음

---

## 구현 우선순위

| 순서 | 작업 | 이유 | 예상 소요 |
|:----:|------|------|:---------:|
| 1 | GA4 이벤트 설계 | 후보 분석 인프라. 현재 앱 타깃에는 FirebaseAnalytics 미연동 | 2~4h |
| 2 | DIY Deferred Deep Link 구현 | 핵심 기능 (가족 초대), 서드파티 의존 없음 | 4~6h |
| 3 | MS Clarity SDK 추가 | 낮은 리스크, 높은 가치 | 1~2h |
| 4 | freeipapi.com 연동 | 부가 기능, 독립적 | 1~2h |
| 5 | Privacy Manifest + Privacy Policy 업데이트 | App Store 제출 전 필수 | 2~4h |

**총 예상 소요: 10~18시간**

---

## 리스크 & 대안 매트릭스

| 리스크 | 확률 | 영향 | 대안 |
|--------|:----:|:----:|------|
| iOS 핑거프린트 매칭 정확도 저하 | 낮음 | 중 | 6자리 수동 입력 fallback 보장 |
| Apple이 클립보드 읽기 정책 강화 | 낮음 | 낮음 | 클립보드 기반 전달은 정책상 제외 |
| freeipapi.com 서비스 종료 | 중 | 낮음 | ipwhois.io 또는 country.is로 교체 |
| GA4 → GA5 마이그레이션 | 낮음 | 중 | Google이 마이그레이션 경로 제공할 것 |
| Clarity 모바일 SDK 버그 | 낮음 | 낮음 | SDK 제거해도 핵심 기능에 영향 없음 |

---

## Sources

### Deep Link (DIY)
- [Firebase Dynamic Links Deprecation FAQ](https://firebase.google.com/support/dynamic-links-faq)
- [Apple Universal Links 문서](https://developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content)
- [apple-app-site-association 설정](https://developer.apple.com/documentation/bundleresources/applinks)
- [Firebase Hosting Custom Domain 설정](https://firebase.google.com/docs/hosting/custom-domain)

### IP Geolocation
- [FreeIPAPI.com](https://freeipapi.com/)
- [IPWHOIS.io](https://ipwhois.io/)
- [Apple User Privacy and Data Use](https://developer.apple.com/app-store/user-privacy-and-data-use/)

### 분석 도구
- [MS Clarity Mobile SDK](https://learn.microsoft.com/en-us/clarity/mobile-sdk/mobile-sdk-overview)
- [Clarity + GA Integration](https://learn.microsoft.com/en-us/clarity/ga-integration/ga-integration)
- [GA4 App Install Attribution](https://infotrust.com/articles/app-install-attribution-in-google-analytics-4/)
- [Campaign Attribution for Deep Linking](https://developers.google.com/analytics/solutions/mobile-campaign-deep-link)

## Related
- [[policies/product/service-overview]]
- [[research/monetization/isoapp-ad-architecture]]

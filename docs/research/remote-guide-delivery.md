# iOS 원격 Guide 배포 방식 조사

> 작성일: 2026-11-14
> 티켓: parentodo/parentodoos#84 (맵 #79 "Parentodo Admin: 콘텐츠 운영")
> 기준: `dev/build` `4d4cb199`
> 전제: 맵 #79의 확정 전제("Guide는 원격으로 배포한다. 앱 번들에 넣지 않는다")를 따른다. 이 문서는 조사 결과이며 동작 계약이 아니다. 가격·한도는 조사일 기준 공식 문서 값이다.

## 질문

앱 릴리스 없이 iOS 앱이 Guide를 내려받으려면 Firestore 컬렉션, Firebase Remote Config, Firebase Hosting(CDN)의 정적 JSON 중 무엇이 맞는가. 비교 기준은 오프라인 동작과 캐시, 번들 fallback, 앱 버전과 스키마 호환성, 비용, 현재 Firebase 구성(named DB `parentodo-dev` / `parentodo-prod`)과의 적합성이다.

## 결론 요약

**Firestore 루트 `guides/{guideId}` 컬렉션을 원격 배포 경로로 쓴다.** 서버(Functions)가 이미 이 경로를 Guide의 진실 원천으로 읽고 있고, named DB별로 dev/prod가 자연스럽게 나뉘며, iOS 앱에 이미 오프라인 영속 캐시가 켜진 Firestore SDK가 들어 있다. Hosting 정적 JSON은 비용과 단순성에서 앞서지만 서버와 진실 원천이 둘로 갈라진다. Remote Config는 용량·갱신 주기·dev/prod 분리 모두에서 맞지 않는다.

| 기준 | Firestore `guides` | Remote Config | Hosting 정적 JSON |
|------|-------------------|---------------|-------------------|
| 오프라인·캐시 | SDK 영속 캐시 기본 켜짐(100 MB). 캐시에 없으면 컬렉션은 빈 결과 | 활성화된 값이 실행 간 유지. 기본 fetch 간격 12시간 | 직접 구현(URLSession + 파일 캐시, ETag) |
| 번들 fallback | 직접 구현(캐시 비었을 때 seed 사용) | `setDefaults(fromPlist:)`로 기본 제공 | 직접 구현 |
| 스키마 호환 | 문서 필드로 `schema_version` 표시, 클라이언트 필터 | 조건(앱 버전)으로 값 분기 가능 | 경로에 스키마 버전(`/guides/v1/...`) |
| 비용 | 문서 읽기 과금. 무료 DB는 프로젝트당 1개 | 일 10만 fetch 무료, 2026-09-01부터 초과 과금 | 360 MB/일 무료 전송, 초과 $0.15/GB |
| 현재 구성 적합성 | 서버가 이미 읽음. named DB별 분리. 트리거 존재 | 프로젝트 단위(DB 구분 없음). iOS SDK 미도입 | 프로젝트 단위. 웹 Hosting과 배포 단위 공유 |
| 용량 한도 | 문서당 1 MiB | 전체 값 합계 1,000,000자 | 사실상 없음 |

## 현재 코드 사실

### 앱의 Guide 로딩

- `GuideLoader`(`parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift`)는 하드코딩된 파일명 20개를 `Bundle.main.url(forResource:withExtension:)`로 읽어 동기적으로 디코딩한다. `loadAll(region:)`은 파일명 접두사(`kr`/`jp`/`us`)로 기기 지역을 필터링한다.
- 호출 지점은 `Sources/` 안에 10곳이다(`GuideLoader.`, `loadAll(`, `.load(id` grep 기준). 모두 동기 정적 호출이므로 원격 배포로 바꾸면 비동기 저장소(예: `GuideCatalog` 같은 관찰 가능한 상태)로 바꿔야 한다.
- `TodoTitleResolver.displayTitle(for:guides:locale:)`는 Guide 항목의 `localized_title`로 Todo 제목을 현지화한다. 즉 **Guide를 구독한 뒤에도 Todo 제목 표시에 Guide 본문이 로컬에 있어야 한다.** 없으면 저장된 `todo.title`로 내려가므로 깨지지는 않지만 현지화가 사라진다. 오프라인 요구는 "Guide 고르기 화면"보다 이쪽이 더 넓다.
- 디코딩: `JSONDecoder` + `.convertFromSnakeCase`, 합성 `Codable`.
  - 모르는 키는 무시된다(구버전 앱이 새 필드를 받아도 괜찮다).
  - 모르는 enum 값(`AnchorType`, `TaskType`의 새 raw value)이나 필수 필드 누락은 디코딩 오류다. `loadAll`은 오류 난 **Guide 전체를 버리고** `CrashLogger.debugLog`만 남긴다. `TaskType?`도 optional이지만 값이 있고 모르는 값이면 실패한다.
- 크기: Guide 20개 JSON 합계 126,621자(들여쓰기 포함), 공백 제거 시 88,312자, 전체를 gzip -9 하면 16,014바이트. 가장 큰 파일은 8.5 KB 정도다.
- iOS Firebase 의존성은 Analytics, Auth, Crashlytics, Firestore 네 가지다(`parentodo-ios/project.yml`). Remote Config SDK는 없다. Firestore 캐시는 `FirestoreCachePolicy.productionCacheSettings()`의 `PersistentCacheSettings()`를 쓴다.

### 서버는 이미 Firestore `guides`를 읽는다

맵 #79는 "Guide에 버전 개념은 없다"고 적었지만, 이는 **iOS 번들 JSON에 한해** 맞다. 서버 쪽에는 이미 버전 모델이 있다.

- `functions/src/guide-upgrade.js`의 `upgradeGuide`는 루트 `db.collection("guides").doc(guideId)`를 트랜잭션으로 읽고, `approvedGuideVersion`(`functions/src/subscriptions.js`)으로 `active_version`(또는 `version`/`guide_version`)과 `active_hash`(또는 `hash`/`guide_hash`)를 꺼낸다. 승인된 버전이 없으면 `guide_not_approved`, 요청 버전과 다르면 `guide_version_not_approved`를 던진다.
- `functions/src/index-notifications.js`는 `onGuideUpdatedParentodoDevCallable` / `onGuideUpdatedParentodoProdCallable`을 `guides/{guideId}` 문서 업데이트에 named DB별로 건다. `update_policy == "critical"`이고 버전이 오르면 구독과 Todo를 서버에서 갱신한다(`functions/src/guide-upgrade-trigger.js`, `docs/policies/domain/firestore-data-model-contract.md`).
- Todo와 구독은 `guide_version` 스냅샷을 가진다(`docs/data-model-decisions.md` §2.6, §2.8.2).
- 즉 Guide 업그레이드 경로의 진실 원천은 이미 Firestore 루트 `guides`다. 앱은 번들 JSON을, 서버는 Firestore를 보는 이중 원천 상태다.

### Rules 공백

- `parentodo-ios/firestore.rules`의 최상위 `match`는 `/users/{userId}`와 `/family/{familyId}` 둘뿐이다. 루트 `guides`에는 규칙이 없으므로 **클라이언트는 지금 읽을 수 없다**(기본 거부). 서버는 Admin SDK라 Rules를 거치지 않는다.
- Rules에 있는 `match /guides/{guideId}`(1408행 부근)는 `family/{familyId}/guides`라는 다른 하위 컬렉션이며 `isFamilyMember` 읽기만 허용한다. `functions/src/lifecycle-retention.js`의 Family 하드 삭제 대상 목록에도 이 하위 컬렉션이 들어 있다. 이 하위 컬렉션을 무엇이 쓰는지는 이번 조사에서 확인하지 않았다.
- 온보딩에서 Guide 선택은 로그인 뒤에 온다(`verify-onboarding` 스킬의 흐름: 로그인 → 초대 → 아이 수 → 아이 프로필 → Guide 선택). Family 문서 생성 시점과의 선후는 확인하지 않았다. Guide는 Family와 무관한 공개 콘텐츠이므로 루트 `guides`는 `isFamilyMember`가 아니라 `signedIn()` 수준의 읽기 규칙이 맞다. `docs/data-model-decisions.md`의 옛 초안은 `allow read: if true`를 제안했다.

### 현재 Firebase 구성

- 프로젝트 `parentodo-4e4c6`, Firestore named DB `parentodo-dev`(Debug), `parentodo-prod`(Release)(`docs/policies/operations/firebase-deploy.md`). `firebase.json`은 `(default)`까지 세 DB에 같은 Rules를 배포한다.
- Hosting은 사이트 하나이며 `parentodo-web/public`을 배포하고 초대 링크 rewrite와 `apple-app-site-association`을 서빙한다(`firebase.json`).

## 방식별 분석

### A. Firestore 컬렉션

**오프라인·캐시.** Apple 플랫폼에서 오프라인 영속성은 기본으로 켜져 있고 기본 캐시 한도는 100 MB다. 오프라인이면 캐시에서 돌려주고, 캐시에 없는 컬렉션 조회는 빈 결과, 없는 단일 문서는 오류다. 리스너는 캐시가 바뀔 때도 이벤트를 받으며 `metadata.fromCache`로 출처를 구분할 수 있다. [Access data offline](https://firebase.google.com/docs/firestore/manage-data/enable-offline)
→ 한 번이라도 받은 Guide는 오프라인에서도 계속 보인다. 첫 실행이 오프라인이면 빈 목록이다. 100 MB를 넘으면 오래 안 쓴 문서가 정리될 수 있으므로 "구독 중인 Guide 본문"은 별도 파일로 보관하는 편이 안전하다(`TodoTitleResolver` 요구).

**번들 fallback.** SDK가 제공하지 않는다. 직접 구현해야 한다(아래 "번들 fallback" 절).

**스키마 호환.** 문서 필드는 클라이언트가 고르는 대로 읽을 수 있다. Guide 문서에 `schema_version`(또는 `min_app_schema`)을 두고, 앱은 자기가 아는 스키마 이하만 표시하도록 쿼리하거나 거른다. 같은 Guide를 스키마별로 병행 게시해야 하면 `guides/{guideId}/versions/{n}`처럼 버전별 불변 문서를 두고 상위 문서가 `active_version`을 가리키게 하면 된다. 서버의 `active_version`/`active_hash` 모델과 그대로 맞는다.

**비용.** 문서 읽기 과금이다. Standard edition 무료 할당은 일 50,000 읽기이며 "Cloud Firestore allows exactly one free database per project"다. 첫 번째로 만든 DB가 ID와 무관하게 무료 대상이다. [Firestore pricing](https://firebase.google.com/docs/firestore/pricing), [Firebase pricing](https://firebase.google.com/pricing)
- 세 DB(`(default)`, `parentodo-dev`, `parentodo-prod`) 중 어느 것이 무료 대상인지는 프로젝트에서 확인이 필요하다(미확인). `parentodo-prod`가 무료 대상이 아니면 첫 읽기부터 과금된다.
- 쿼리는 결과가 없어도 최소 1 읽기로 과금된다. 영속성이 켜진 리스너가 30분 넘게 끊겼다 붙으면 새 쿼리처럼 전부 다시 과금된다. [Firestore pricing](https://firebase.google.com/docs/firestore/pricing)
- 읽기 수를 줄이는 패턴: 지역별 카탈로그 문서 하나(`guide_catalog/{region}`에 Guide id → `active_version`/`active_hash` 목록)를 실행 때 1회 읽고, 해시가 바뀐 Guide만 내려받는다. 이러면 실행당 대략 1 읽기 + 변경분이다. 예: DAU 1만 × 하루 3회 실행 = 일 3만 읽기로 무료 할당 안이다(무료 DB일 때). 과금 DB여도 읽기 단가는 10만 건당 수 센트 수준이다. 정확한 지역 단가는 [Google Cloud Firestore pricing](https://cloud.google.com/firestore/pricing)에서 `parentodo-prod` 위치 기준으로 확인해야 한다(이번 조사에서 단가는 검증하지 못했다).

**용량.** 문서 최대 1 MiB(1,048,576 bytes)다. [Usage and limits](https://firebase.google.com/docs/firestore/quotas) 현재 가장 큰 Guide가 8.5 KB라 Guide당 문서 하나로 충분하다.

**구성 적합성.** 가장 좋다.
- named DB가 dev/prod를 그대로 나눈다. 앱은 이미 빌드 구성별로 DB를 고른다.
- 서버의 `upgradeGuide`와 `onGuideUpdated*` 트리거가 같은 문서를 본다. Admin 툴이 `guides/{guideId}`에 게시하면 critical 업그레이드 트리거까지 한 번에 이어진다.
- 앱에 SDK 추가가 없다. Rules에 루트 `guides` 읽기 규칙만 더하면 된다.

### B. Firebase Remote Config

**오프라인·캐시.** 활성화된 값은 실행 간 유지되고, 받아둔 값은 다음 실행 때 활성화하는 전략을 권장한다. 문서는 "Don't rely on network connectivity to obtain Remote Config values"라고 한다. [Config loading strategies](https://firebase.google.com/docs/remote-config/loading)
기본·권장 프로덕션 fetch 간격은 12시간이고, 자주 fetch하면 throttle된다. 실시간 갱신은 `addOnConfigUpdateListener`(Apple SDK 10.7.0+)로 가능하다. [Get started (Apple)](https://firebase.google.com/docs/remote-config/ios/get-started)

**번들 fallback.** `setDefaults(fromPlist:)`로 앱 내 기본값을 둘 수 있어 세 방식 중 유일하게 기본 제공된다. 다만 맵 전제("번들에 넣지 않는다")와 부딪히는 점은 다른 방식과 같다.

**스키마 호환.** 조건(앱 버전 등)으로 값을 나눌 수 있어 구버전 앱에 옛 스키마를 줄 수 있다. 다만 조건은 프로젝트 전체 2,000개 한도 안에서 운영해야 한다. [Parameters and conditions](https://firebase.google.com/docs/remote-config/parameters)

**비용.** 2026-09-01부터 Blaze에서 "No-cost up to 100,000 per day per project", 초과분은 $0.06 / 10K 요청(1,000만 이하 구간)이다. Spark는 일 10만 fetch 상한이다. [Firebase pricing](https://firebase.google.com/pricing)

**용량.** 파라미터 3,000개, 조건 2,000개, 모든 파라미터 값 합계 1,000,000자다. [Parameters and conditions](https://firebase.google.com/docs/remote-config/parameters) 템플릿 버전은 300개까지 저장된다. [Remote Config](https://firebase.google.com/docs/remote-config)
- 현재 Guide 20개는 공백 제거 88,312자로 한도의 약 9%다. 하지만 이 값은 언어가 늘수록(번역이 `localized_title`에 인라인), Guide가 늘수록, 스키마 병행 게시를 할수록 곱으로 커진다. dev/prod 값까지 같은 템플릿에 두면 두 배다. Guide 콘텐츠 저장소로 쓰기에는 상한이 너무 가깝다.

**구성 적합성.** 나쁘다.
- Remote Config는 프로젝트 단위다. `parentodo-dev`/`parentodo-prod` 구분이 없으므로 키 접두사나 조건으로 dev/prod를 흉내 내야 한다.
- iOS에 SDK를 새로 넣어야 한다.
- 서버의 `guides` 문서와 별개 원천이 된다.
- 공식 가이드는 "사용자 승인이 필요한 앱 업데이트"에 Remote Config를 쓰지 말라고 한다. [Remote Config](https://firebase.google.com/docs/remote-config) Guide 콘텐츠 자체가 그 경우는 아니지만, flexible 업그레이드의 사용자 승인 흐름과 섞이지 않게 해야 한다.
- 적합한 용도: Guide 본문이 아니라 작은 플래그(예: 원격 Guide 기능 킬 스위치, 최소 지원 스키마 버전).

### C. Firebase Hosting(CDN) 정적 JSON

**오프라인·캐시.** SDK가 없으므로 전부 직접 만든다. URLSession으로 받아 앱 컨테이너에 파일로 저장하고, `ETag`/`If-None-Match`로 조건부 요청을 한다. 정적 콘텐츠는 별도 설정 없이 CDN에 캐시되고, 재배포하면 CDN 캐시가 전부 비워진다. `Cache-Control`로 브라우저/CDN 수명을 나눌 수 있다. 없는 URL의 404는 CDN에 10분 캐시된다. [Manage cache behavior](https://firebase.google.com/docs/hosting/manage-cache)

**번들 fallback.** 직접 구현.

**스키마 호환.** 경로에 스키마 버전을 넣으면(`/guides/v1/catalog.json`, `/guides/v2/...`) 구버전 앱은 옛 경로를 계속 받는다. 가장 단순하고 확실한 분리다.

**비용.** 가장 싸다. Blaze 기준 저장 10 GB까지 무료 후 $0.026/GB, 전송 일 360 MB까지 무료 후 $0.15/GB. [Firebase pricing](https://firebase.google.com/pricing) 전체 카탈로그 gzip 16 KB 기준으로 DAU 1만이 하루 한 번 전부 받아도 일 160 MB로 무료 안이고, ETag로 304를 받으면 훨씬 적다.

**구성 적합성.** 중간 이하.
- Hosting 사이트는 프로젝트 단위이고, 지금 사이트 하나가 웹 초대 페이지와 AASA를 서빙한다. Hosting 배포는 사이트 전체 버전 단위라, Admin 툴이 Guide를 게시하는 배포와 웹 배포가 서로를 덮어쓸 수 있다. Guide 전용 사이트를 따로 두면 해결된다(Hosting은 프로젝트당 여러 사이트를 지원한다).
- dev/prod는 경로나 사이트로 나눠야 한다.
- 서버 `upgradeGuide`/트리거는 Firestore를 보므로, Hosting을 쓰면 Admin 툴이 Hosting과 Firestore 두 곳에 같은 내용을 게시해야 한다. 이중 원천과 불일치 위험이 생긴다.
- 공개 URL이라 인증 없이 누구나 Guide를 받을 수 있다. Guide가 공개 콘텐츠라면 문제는 아니다.

## 번들 fallback과 "번들에 넣지 않는다" 전제의 긴장

세 방식 모두 첫 실행이 오프라인이면 원격 Guide가 없다. 선택지는 두 가지다.

1. **seed 스냅샷을 번들에 둔다.** 릴리스 시점의 카탈로그를 읽기 전용 초기값으로만 넣고, 원격 값이 하나라도 들어오면 원격이 이긴다. 진실 원천은 원격이고 번들은 캐시 초기값이다. 첫 실행 오프라인 온보딩이 동작한다. 대신 번들의 옛 버전 Guide로 구독이 생길 수 있으므로, 구독 생성 때 `guide_version`이 서버 `active_version`과 다르면 서버가 거절하거나 업그레이드 경로로 보내야 한다.
2. **번들을 완전히 뺀다.** 맵 전제와 정확히 맞는다. 첫 실행 오프라인이면 Guide 선택 단계가 "연결 후 다시 시도" 상태가 된다. 온보딩 자체가 로그인(네트워크 필요) 뒤에 Guide를 고르므로 실제로 이 경우는 드물다.

이 선택은 결정 티켓에서 다룰 트레이드오프로 남긴다. 어느 쪽이든 **구독한 Guide 본문은 기기에 오래 보관**해야 한다(`TodoTitleResolver`의 현지화 제목). Firestore 캐시 정리에 맡기지 말고, 받은 Guide를 파일로 저장하는 편이 안전하다.

## 구버전 앱이 새 스키마를 받을 때

현재 디코더 동작(합성 `Codable`)에서:

- 새 필드 추가: 무시된다. 안전.
- 새 enum 값(`anchor_type`, `task_type`, `schedule_rule` 내부 등): Guide 전체가 디코딩 실패로 사라진다. 로그는 `debugLog`뿐이다.
- 필수 필드 제거·타입 변경: 같은 실패.

원격 배포에서 필요한 장치:

1. Guide 문서(또는 경로)에 `schema_version`을 둔다. 앱은 지원하는 최대 스키마를 상수로 갖고, 그보다 높은 Guide는 목록에서 숨긴다(또는 Firestore 쿼리 조건으로 거른다).
2. 하위 호환이 깨지는 변경은 `schema_version`을 올리고, 구버전 앱용 이전 스키마 문서를 일정 기간 병행 게시한다. Firestore면 `versions/{n}` 하위 문서, Hosting이면 버전 경로다.
3. 디코딩 실패는 `debugLog`가 아니라 원격 측정(Crashlytics non-fatal 등)으로 올려 운영자가 볼 수 있게 한다.
4. 구독한 Guide가 새 스키마로만 존재하게 되면 구버전 앱은 기기에 저장해 둔 마지막 호환 본문을 계속 쓴다.

## 권장안

**Firestore 루트 `guides/{guideId}`(named DB별)를 원격 배포 경로로 쓴다.**

- 구조 초안: `guides/{guideId}`에 `active_version`, `active_hash`, `update_policy`, `schema_version`, 지역, 표시용 메타를 두고, 본문은 `guides/{guideId}/versions/{n}`의 불변 문서에 둔다. 앱은 지역별 카탈로그(또는 `guides` 쿼리)로 바뀐 것만 받는다. 필드명은 서버 코드(`active_version`, `active_hash`, `update_policy`, `guide_version`)에 맞춘다.
- Rules: 루트 `guides`와 하위 `versions`에 `signedIn()` 읽기, 쓰기 금지. 게시는 Admin 툴이 Admin SDK나 서버 함수로 한다.
- iOS: `GuideLoader`의 동기 번들 읽기를 비동기 Guide 저장소로 바꾸고, 구독한 Guide 본문을 파일로 영속화한다. 디코딩은 Guide 단위 실패를 원격 측정으로 보낸다.
- Remote Config는 필요해지면 작은 플래그(최소 스키마, 킬 스위치)에만 쓴다.

**트레이드오프**

- 얻는 것: 서버와 앱이 같은 원천을 본다. Admin 게시가 곧 critical 업그레이드 트리거다. dev/prod가 named DB로 자연 분리된다. SDK 추가 없음. 오프라인 캐시 기본 제공.
- 잃는 것: Hosting보다 비용이 높고 예측이 덜 쉽다(읽기 수 과금, 리스너 30분 재과금, 무료 DB가 하나뿐). 카탈로그 문서 패턴으로 읽기를 실행당 1회 근처로 묶어야 한다. 번들 fallback과 장기 보관은 직접 만들어야 한다.
- Hosting 정적 JSON을 고르는 경우: 비용과 CDN 성능, 경로 기반 스키마 분리가 가장 깔끔하다. 대가는 Firestore와의 이중 게시, 웹과 공유하는 Hosting 배포 단위(전용 사이트 필요), dev/prod 분리 수작업이다.

## 확인이 더 필요한 것

- `parentodo-4e4c6`에서 무료 할당을 받는 DB가 어느 것인지(`(default)`일 가능성이 높지만 미확인).
- `parentodo-prod` 위치의 문서 읽기 단가.
- `parentodo-prod`/`parentodo-dev`의 루트 `guides`에 현재 문서가 실제로 있는지. 서버 코드는 있다고 가정하지만 이번 조사에서는 데이터를 조회하지 않았다.
- `family/{familyId}/guides` 하위 컬렉션의 용도와 쓰는 주체.

## 출처

- 로컬 코드: `parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift`, `parentodo-ios/Parentodo/Sources/Models/TodoTitleResolver.swift`, `parentodo-ios/Parentodo/Sources/App/FirestoreCachePolicy.swift`, `parentodo-ios/project.yml`, `parentodo-ios/firestore.rules`, `functions/src/guide-upgrade.js`, `functions/src/guide-upgrade-trigger.js`, `functions/src/subscriptions.js`, `functions/src/index-shared.js`, `functions/src/index-notifications.js`, `functions/src/lifecycle-retention.js`, `firebase.json`
- 로컬 문서: [[policies/operations/firebase-deploy]], [[policies/domain/firestore-data-model-contract]], `docs/data-model-decisions.md` §2.6·§2.8.2
- Firestore 오프라인: https://firebase.google.com/docs/firestore/manage-data/enable-offline
- Firestore 과금: https://firebase.google.com/docs/firestore/pricing
- Firestore 한도: https://firebase.google.com/docs/firestore/quotas
- Firebase 가격표: https://firebase.google.com/pricing
- Remote Config 개요·정책: https://firebase.google.com/docs/remote-config
- Remote Config 한도: https://firebase.google.com/docs/remote-config/parameters
- Remote Config 로딩 전략: https://firebase.google.com/docs/remote-config/loading
- Remote Config Apple 시작하기: https://firebase.google.com/docs/remote-config/ios/get-started
- Hosting 캐시: https://firebase.google.com/docs/hosting/manage-cache

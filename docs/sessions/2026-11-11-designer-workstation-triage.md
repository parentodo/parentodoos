# 디자이너 작업 환경 점검 기록 (2026-11-11)

형이 별도 Mac에서 디자인 작업 환경을 만들며 보고한 내용을 현재 소스와 대조한 기록이다. 기준 커밋은 `e52a884`(`dev/build`)다. 이 문서는 빌드·테스트 전체 실행의 증거가 아니다. 아래에서 "확인"은 소스 읽기 또는 해당 명령 실행 결과이고, 실행하지 않은 항목은 그렇게 적었다.

## 보고 요약 (형 메시지)

- 이 Mac의 Xcode 27.2에 없는 Siri 선언 두 곳 때문에 저장소가 빌드되지 않았다. 임시 사본에서 그 줄만 빼고 빌드했다.
- 테스트 전용 심볼 검사 때문에 선언을 통째로 빼는 방식은 2차 시도에서 막혔다.
- `scripts/seed-emulator-data.js`의 필드명이 최신 앱과 달라(`started_at` ↔ `subscribed_at`, `member_id` ↔ `owner_member_id`) 그 계정으로 "Could not load your todos"가 떴다.
- 온보딩 UI 테스트(`testFullOnboarding`)가 실패했다. 테스트가 찾는 미국 유치원 가이드 대신 일본 가이드만 목록에 나왔다.
- `local-dev.sh --stop`이 에뮬레이터 정지 명령이다.
- 에뮬레이터 샘플 데이터는 앱 온보딩으로 직접 만들었다.

## 주장별 확인과 조치

| 보고 | 소스 확인 | 조치 |
|---|---|---|
| Xcode 27.2에서 Siri 선언 두 곳 빌드 실패 | `Sources/App/CaptureExactTodoToolIntent.swift:6`, `Sources/App/CaptureFuzzyTodoIntent.swift:260`의 `@AppIntent(.tool)`. 두 선언 모두 `@available(iOS 27.3, *)`이고, 이 속성은 런타임 가드가 아니라 SDK가 알아야 컴파일되는 선언이다 | 코드 변경 없음. Xcode 27.3 베타 업그레이드로 해결(오너 지시). 27.3 미만 툴체인에서는 저장소 빌드가 되지 않는 것이 현재 상태다 |
| 테스트 전용 심볼 검사에 걸려 선언 제거 시도 | `parentodo-ios/scripts/detect-test-only-symbols.sh`가 빌드 페이즈로 실행되고, 테스트가 그 intent 타입을 참조한다 | 우리 저장소에는 영향 없음. 선언을 지우지 말고 SDK를 올린다 |
| 시드 스크립트 필드명 불일치 | 앱은 `anchor_ref.owner_member_id`, `guideSubscriptions.subscribed_at`, Todo `updated_by`를 읽는다(`TodoRepositoryMapping+Feature.swift`, `TodoRepositoryGuides.swift`). 필드 이름만 틀린 것이 아니라 **Firestore 규칙을 전혀 통과하지 못한다** | 스크립트 재작성. 아래 "시드 스크립트" 참고 |
| `testFullOnboarding` 실패 | `GuideLoader.loadAll()`이 `Locale.current.region`으로 번들 가이드를 거른다(`KoreanTemplates.swift`). 형 Mac의 시뮬레이터 지역이 JP라 일본 가이드만 남았다. 테스트는 `onboarding-guide-us_ca_kindergarten_launch`를 하드코딩한다 | 테스트가 `-AppleLocale en_US`를 launch argument로 넘겨 지역을 고정(`ParentodoUITests/LoginUITestBase.swift`). 단언 문자열은 바꾸지 않았다 |
| `local-dev.sh --stop` | `scripts/local-dev.sh`의 `--stop` 분기 확인 | 변경 없음 |
| 이 Mac에 Node가 없다는 옛 메모 | 현재 저장소는 Node 18+ 시드를 전제로 하고, 형 Mac에는 Node 26이 설치됐다 | 저장소 문서에는 해당 내용 없음. 메모는 로컬 기록이었다 |

## 시드 스크립트

`scripts/seed-emulator-data.js`는 이름과 달리 규칙을 통과하지 못하는 상태였다. 수정 전 실행 결과는 첫 쓰기에서 실패다.

```
PATCH .../documents/users/<uid> failed (403): false for 'create' @ L1319 ...
```

구조적인 원인은 세 가지다.

1. `users` 생성은 `family_id`/`member_id`가 `null`이어야 하고(`validUserCore`), 가족·부모 Member·User 링크는 **한 번의 원자적 쓰기**로만 부트스트랩할 수 있다(`validFamilyCreate`의 `getAfter` 검사).
2. `guideSubscriptions` 문서 ID는 `guide_id + '__' + member_id`, Todo 문서 ID는 `subscription_id + '__' + source_guide_item_id`로 고정이다.
3. Todo는 `updated_by`(현재 사용자 Member ID), `schedule_rule`, `shift_intent`가 필수이고 `anchor_ref`는 `owner_member_id` 형식이어야 한다.

수정한 스크립트는 이 순서로 쓴다: 사용자 문서 → 가족·부모 Member·사용자 링크(한 커밋) → 자녀 Member → 가이드 구독·Todo(한 커밋). Todo의 항목 ID·제목·`schedule_rule`·`task_type`은 번들 가이드 `us_ca_baby_first_year`의 첫 항목에서 읽으므로 가이드 JSON과 어긋날 수 없다. `schedule_rule`은 저장 시 camelCase(`windowDuration`)로 정규화한다. 앱은 가이드 JSON을 `.convertFromSnakeCase`로 읽고 Firestore에서는 기본 디코더로 읽기 때문이다.

검증: 에뮬레이터(Firestore 규칙 활성)에서 수정 전 403 실패, 수정 후 `Created policy-aligned emulator seed data`로 통과. 저장된 Todo 문서는 `owner_member_id`/`updated_by`/`windowDuration`/`pending` 상태로 기록됐고 문서 ID는 `us_ca_baby_first_year__child-1__us_ca_bfy_01`이다. 앱 전체 빌드와 UI 실행은 하지 않았다(빌드 금지 지시).

## 디자인 작업 시 조심할 것

- 번들 가이드 목록은 **기기 지역**을 따른다. `Locale.current.region`이 US/KR/JP가 아니면 온보딩 가이드 목록이 비고, 다른 지역이면 그 지역 가이드만 보인다. 화면 캡처를 비교할 때 어느 지역 빌드인지 먼저 확인한다.
- Xcode 27.3 미만에서는 `@AppIntent(.tool)` 두 곳 때문에 빌드가 안 된다. 우회는 임시 사본에서 그 두 줄과 `@available(iOS 27.3, *)`만 빼는 방식이고, 그 사본의 화면은 저장소 소스와 같다고 볼 수 없다(선언이 빠진 빌드다).
- `local-dev.sh --seed`가 만드는 데이터는 `us_ca_baby_first_year` 구독과 Todo 1개다. 다른 가이드 화면을 보려면 앱에서 직접 구독한다.
- 에뮬레이터를 끄면 시드 데이터는 사라진다.

## 남은 위험과 미검증

- UI 테스트 전체를 실행하지 않았다. 지역 고정은 Foundation에서 `-AppleLocale ja_JP`가 `Locale.current.region`을 JP로 바꾸는 것까지 확인했고, 앱 프로세스에서의 동작은 실행으로 확인하지 않았다.
- 시드 데이터로 앱을 띄워 홈 화면을 확인하지 않았다. 문서 필드가 앱 디코더의 필수 조건과 일치하는 것은 코드로만 확인했다.
- `LoginUITestBase.swift`의 SwiftLint 경고 8건은 이번 변경 이전부터 있던 것이다. 이번에 추가한 줄에서 새 경고는 나오지 않았다.

## 관련 문서

- [[policies/domain/firestore-data-model-contract]] — 시드가 만드는 문서와 필드 계약
- [[policies/operations/known-traps]] — 지역 필터·27.3 SDK 함정

# Siri·Apple Intelligence로 fuzzy date Todo 받기

> 문서 분류: 조사 기록(2026-11-08). 앱 동작 계약이 아니다. OS 표면은 27.3 베타에서 계속 움직인다.
> 근거 표기: **[1차]** Apple 문서·뉴스 직접 확인, **[측정]** 이 Mac에서 실행한 결과, **[2차]** 보도·블로그, **[미검증]** 근거 없음.

## 1. 판정 요약

| 질문 | 판정 |
|---|---|
| 앱과 함께 fuzzy 기간 해석 스킬을 제공할 수 있는가 | 가능 [1차] |
| 스킬 이름 없이 description으로 자동 활성화되는가 | 지원 [1차] |
| "중순"을 단일 날짜가 아닌 기간으로 전달할 수 있는가 | `GenerableEntity` 도구 경로에서만 가능 [1차] |
| 부족한 값(연도 등)을 Siri가 되물은 뒤 저장하는가 | 가능 [1차] |
| 앱 이름 없는 백그라운드 요청에서 Parentodo가 선택되는가 | **보장 없음. 실험으로만 확인 가능** |
| Siri 플래너의 온디바이스 실행을 앱이 강제할 수 있는가 | 공개 수단 없음 [1차] |

목표 문장을 그대로 옮기면 이렇다. 경쟁 일정 앱 3개가 설치된 상태에서 "10월 중순에 태석이 만나고 싶으니까 일정 등록해줘"라고 말했을 때, 앱 이름 없이 Parentodo가 선택되고 fuzzy 기간이 보존되어 custom Todo로 저장되는가. **구성 요소는 모두 있으나, 마지막 선택 단계가 문서화되어 있지 않다.**

## 2. 확인된 Apple 계약

| 사실 | 근거 | 성격 |
|---|---|---|
| Siri AI Developer Preview는 27.3 베타(2026-11-03)부터. 개발 서명 빌드와 내부 TestFlight만 지원하고, 외부 TestFlight와 App Store 배포판에는 제공되지 않는다. App Store 제출은 "봄"으로 예고됐다 | [Siri AI Developer Preview](https://developer.apple.com/documentation/appintents/siri-ai-developer-preview) | [1차] |
| "While your app is in the background, requests need to mention your app." 백그라운드 앱의 커스텀 동작은 앱 이름이 필요하다. 예외는 포그라운드, Live Activity, 앱이 언급된 대화 연속이다 | 같은 문서 | [1차] |
| 시스템은 앱·확장·내장 프레임워크의 컴파일된 스킬을 인덱싱하고, `description`(1,024자)으로 요청 적합성을 판단한 뒤 본문(10,000자)을 읽는다 | [Orchestrating complex actions with app skills](https://developer.apple.com/documentation/appintents/orchestrating-complex-actions-with-app-skills) | [1차] |
| "You can't use app skills to enforce deterministic behavior." 스킬은 지침이며 순서를 강제하지 않는다 | 같은 문서 | [1차] |
| 스킬 검증 절차는 앱을 포그라운드에 두거나, 백그라운드라면 요청에 앱 이름을 넣도록 안내한다 | 같은 문서 | [1차] |
| `GenerableEntity`(iOS 27.3+)는 모델이 엔티티 인스턴스를 만들고 속성 값을 직접 채우게 한다. `ToolIntent`의 파라미터 타입으로 쓰라고 명시한다 | [GenerableEntity](https://developer.apple.com/documentation/appintents/generableentity) | [1차] |
| `ToolIntent`(iOS 27.3+) 호출 조건은 앱 이름 언급, 포그라운드, 검색 결과에 관련 엔티티가 나타난 경우다. Siri가 이미 지원하는 스키마에 `tool` trait를 더하면 빌드 오류다 | [ToolIntent](https://developer.apple.com/documentation/appintents/toolintent) | [1차] |
| 스키마 인텐트에 추가한 optional 속성은 "only the Shortcuts app recognizes" | [Making actions and content discoverable](https://developer.apple.com/documentation/appintents/making-actions-and-content-discoverable-by-apple-intelligence) | [1차] |
| 한국어가 Siri AI 지원 언어에 포함된다. EU는 iOS에서 제공되지 않고, 13세 미만은 사용할 수 없다. 서버 모델 기반 기능(Siri AI 포함)에는 일일 한도가 있다 | [Apple Developer News 2026-11-03](https://developer.apple.com/news/?id=gdk2umrf) | [1차] |
| Xcode 27.3 beta `27C5020n`, iOS 27.3 beta `24C5037i`가 2026-11-03에 배포됐다 | [Releases](https://developer.apple.com/news/releases/) | [1차] |
| Siri AI는 iOS 27.2에서도 베타이고, 한국어를 포함한 6개 언어를 지원하며, EU의 iOS에서는 제공되지 않고 서버 모델 기능에 일일 한도가 있다 | [Apple Newsroom 2026-10-26](https://www.apple.com/newsroom/2026/10/siri-ai-is-available-in-more-languages-starting-today/) | [1차] |
| Siri AI 요구 기기는 iPhone 15 Pro·16 이후, iPhone Duo, iPhone Air다. 기기 언어와 Siri 언어가 같은 지원 언어여야 하고, 중국 본토와 EU(iOS)는 제외된다 | [Requirements for Siri AI](https://support.apple.com/en-ca/148218) | [1차] |
| Foundation Models 커스텀 어댑터의 27 이후 호환 여부는 배포 페이지에서 확인하지 못했다. 27 대응 경로로 쓰지 않는다는 결론만 유지한다 | [Foundation Models Adapter](https://developer.apple.com/apple-intelligence/foundation-models-adapter/) | [미검증] |

## 3. 구현 전 조사 시점의 Parentodo 상태 (2026-11-08)

아래 표는 이 조사 기록을 작성할 당시의 구현 전 스냅샷이다. 후속 구현과 현재 검증 상태는
[[siri-fuzzy-capture-decision-2026-11-08]] 및 [[siri-capture-simulator-automation]]을 기준으로 한다.

| 항목 | 값 | 근거 |
|---|---|---|
| App Intents 코드 | 0건. `AppIntent`·`AppShortcutsProvider`·SiriKit 확장 없음 | 소스 grep [측정] |
| 배포 타깃 | iOS 17.0 | `parentodo-ios/project.yml` |
| fuzzy 기간 모델 | `TodoDateSelection { kind, year, month, portion, day }` | `Sources/Models/TodoMutationOperation+Persistence.swift:241` |
| "10월 중순" 표현 | `{kind: .month, year, month: 10, portion: .mid}` → 서버가 11~20일 계산 | `docs/policies/domain/fuzzy-date-algorithm.md` |
| 생성 진입점 | `FamilyDataStore.createCustomTodos(request:)` | `Sources/Store/FamilyDataStoreCustomTodoCreation.swift:104` |
| `dueAt` 제약 | `precision == .day`일 때만 허용 | `Sources/Models/TodoCreateMutationValidator.swift` |
| 제목 제약 | 200자 이하, `guideId`는 반드시 nil | 같은 파일 |
| 언어 | 한국어 UI. 바인딩된 Guide 제목 외에는 문자열 카탈로그 기반 | `LocalizationSupport.swift` |

## 4. 생성에 필요한 값과 Siri가 주는 값

| 필수 필드 | 출처 | 판정 |
|---|---|---|
| `title` | 발화에서 추출 | 충분 |
| `actorMemberId` | 현재 로그인 부모로 파생 | 충분 |
| `subjectKind` / `memberIds` | 없음 → `.member` + 현재 부모 기본값 | 기본값으로 해결 |
| `selection` | 표준 스키마는 `dueDate: DateComponents?` 단일 값. `GenerableEntity`는 연도·월·구간을 구조화해 전달 | 표준 스키마 **부족**, generable 도구 **충분** |
| `year` | "10월"에 연도가 없다. 11월 8일 기준 과거/다음 해가 갈린다 | **부족 → 질문** |
| `today` / `firstWeekday` | 클라이언트 생성 | 충분 |
| `guideId` | nil 고정 | 충족 |

**후속 구현 상태 (2026-11-09)**: `CaptureFuzzyTodoIntent`와 고정 App Shortcut이 구현되었고, iOS 27.3+에는
같은 캡처 흐름(`FuzzyTodoCaptureFlow`)을 쓰는 `.tool` App Intent가 추가됐다. 발화 해석은 이후 온디바이스
Foundation Models 리더로 교체됐다([[siri-fuzzy-capture-decision-2026-11-08]] §9). 저장은 `FamilyDataStore.createCustomTodos`를 거쳐 작업 큐에
들어가며, 서버 `resolveCustomTodoWindow`가 window 영수증을 발급하고 클라이언트가 Rules 아래 Todo를 쓴다.
실기기 Siri가 어떤 인텐트를 고르는지와 실제 음성 전달은 여전히 검증되지 않았다.

표준 Reminders 스키마만 쓰면 `dueDate`가 단일 날짜이므로 기간이 소실된다. `dueAt`은 day 정밀도에서만 허용되므로, 이 경로는 monthPortion 계약과도 맞지 않는다. 그래서 fuzzy 기간 전달은 `GenerableEntity` 도구가 필요하다.

## 5. 실험 설계

같은 발화 묶음(N≥5, 표현 변형)을 세 빌드에 교차 적용한다.

| 변형 | 구성 | 확인할 것 |
|---|---|---|
| V-A | `.reminders.createReminder`만 | 앱 이름 없이 Parentodo에 도달하는지, "중순"이 어떤 `dueDate`로 바인딩되는지 |
| V-B | V-A + `@AppIntent(.tool)` 생성 도구 + `@AppEntity(.generable)` `{year, month, portion or day}` | 도구가 추가되면 선택이 바뀌는지 |
| V-C | V-B + `Skills.skillsbundle` (기간 표현이면 fuzzy 도구 사용, 부족하면 질문) | 스킬이 실제 로드되고 선택·추출을 바꾸는지 |

먼저 통과해야 하는 대조군은 **앱 이름 요청**과 **포그라운드 요청**이다. 이 층이 실패하면 위층 실패가 환경 문제인지 가설 반증인지 구분할 수 없다.

최종 합격 셀은 하나다. 새 Siri 대화, 홈 화면, 경쟁 앱 3개 설치, 앱 이름 없음, Live Activity 없음. 같은 빌드에 고정 구절 App Shortcut이 있으면 구절 매칭으로 잡혀 측정이 오염되므로 제외한다.

증거 층.

| 층 | 확인 내용 | 합격 기준 |
|---|---|---|
| L1 | 빌드 산출물에 메타데이터가 실렸는가 | `extract.actionsdata`와 `Skills.skillsc` 존재, `sirimetadataanalyzer` exit 0. 실패하면 이후 전부 차단 |
| L2 | 스킬이 해당 요청에 로드됐는가 | SiriEvaluations의 skill load 기록 |
| L3 | 어느 인텐트가 호출됐는가 | 스키마 인텐트와 fuzzy 도구 중 실제 호출 |
| L4 | 기간이 보존됐는가 | 호출 인자에 `month=10`, `portion=mid` |
| L5 | Todo가 저장됐는가 | `windowStart/windowEnd/precision` 값 |

L1이 통과한 뒤의 반복 가능한 전면 실패는 그 OS 빌드에 대한 반증이다. 환경 오류 문구가 섞인 실행은 증거로 쓰지 않는다.

## 6. 환경

| 항목 | 값 | 근거 |
|---|---|---|
| macOS | 27.2 (26B123) | [측정] |
| Xcode | 27.2 (27B52), iphoneos SDK 27.2 → 2026-11-08에 27.3을 설치하고 기본으로 전환 | [측정] |
| Xcode 27.3 | `/Applications/Xcode-27.3.app`, 27.3 (27C5020n), iPhoneOS 27.3 SDK, 첫 실행 구성 완료. 기존 `Xcode.app`(27.2) 유지 | [측정] |
| 27.2 SDK의 App Intents | `AppSchemaIntent` 207건, `RemindersIntent` 5건. `ToolIntent`·`GenerableEntity`·`AppIntentTraits` 0건 | swiftinterface grep [측정] |
| 27.3 SDK의 App Intents | `ToolIntent` 3건, `GenerableEntity` 3건, `AppIntentTraits` 17건, `AppSchemaIntent` 213건 | swiftinterface grep [측정] |
| 실기기 | iPhone 16 Plus, iOS 27.0.1 (24A446), Developer Mode 켜짐, 연결됨 | [측정] |
| 디스크 | 44 GiB 여유 | [측정] |

27.3 전용 심볼은 27.2 SDK에 없다. V-B와 V-C는 Xcode 27.3이 필요하고, 이제 설치되어 있다. 시뮬레이터 런타임은 iOS 26.3만 있어 Siri AI 실행은 실기기(iOS 27.3)에서만 가능하다.

## 7. 미검증 항목

1. 서드파티 앱이 표준 스키마를 채택했을 때, 앱 이름 없는 백그라운드 요청이 그 앱에 도달하는지. Apple 문서에 없다.
2. 스키마 적격성이 커스텀 도구·스킬 선택으로 이어지는 과정. 두 기능의 결합은 문서화되지 않았다.
3. 한국어 스킬 description의 매칭 유효성. Apple이 제시한 검증 사례는 영어다.
4. Siri가 "10월 중순"을 범위로 해석하는지 단일 날짜로 접는지.
5. Siri 플래너의 실행 위치를 앱이 지정할 수 있는지. 공개 수단은 확인되지 않았다.

## 8. 철회한 주장

이 조사에서 다음 주장은 근거가 없어 철회한다.

- "스킬은 파서가 아니다"라는 단정. 스킬 본문은 자연어 지침을 담을 수 있고, fuzzy 해석 규칙을 넣는 것은 가능하다. 정확성 보장이 없을 뿐이다.
- "자유 문자열 파라미터가 원문을 100% 보존한다"는 서술. 측정한 적이 없다.
- "표준 스키마에 optional `portion`을 더하면 Siri가 채운다"는 설계. Apple 문서와 반대된다.
- 순서 보장을 스킬에 맡기는 설계. Apple은 강제할 수 없다고 명시한다.

## 9. 권고

실험은 만들 수 있다. 순서는 V-A로 스키마 적격성과 날짜 바인딩을 먼저 기록하고, V-B와 V-C로 도구·스킬의 효과를 분리하는 것이다. 전제는 Xcode 27.3, iOS 27.3 기기, 개발 서명 빌드다.

합격 판정은 "홈 화면에서 앱 이름 없이 Parentodo로 들어와 11~20일 구간이 저장됐다" 한 가지다. 실패하면 그 OS 빌드에서 자동 선택이 성립하지 않는다는 기록으로 남기고, 앱 이름 유도나 고정 구절 경로로 대체한다. 실패를 "모든 버전에서 불가능"으로 확대 해석하지 않는다.

## 10. 출처

### 1차 자료 (직접 열어 확인)

| 무엇을 확인했나 | URL |
|---|---|
| 커스텀 액션의 백그라운드 도달 조건, 프리뷰 배포 제한, 단계별 검증 | https://developer.apple.com/documentation/appintents/siri-ai-developer-preview |
| 스킬 인덱싱, description 매칭, 결정론 미보장, 스킬 번들 구조 | https://developer.apple.com/documentation/appintents/orchestrating-complex-actions-with-app-skills |
| 도구 전환(`@AppIntent(.tool)`), 엔티티 노출, 온스크린 컨텍스트 | https://developer.apple.com/documentation/appintents/bringing-custom-actions-and-content-to-siri |
| `GenerableEntity`(27.3+), 모델이 속성 값을 직접 생성 | https://developer.apple.com/documentation/appintents/generableentity |
| `ToolIntent`(27.3+), 호출 조건, 스키마와 `tool` 병용 시 빌드 오류 | https://developer.apple.com/documentation/appintents/toolintent |
| 추가 optional 속성은 Shortcuts만 인식 | https://developer.apple.com/documentation/appintents/making-actions-and-content-discoverable-by-apple-intelligence |
| Apple Intelligence가 앱의 액션·엔티티·스킬로 Siri AI를 굴리는 구조 | https://developer.apple.com/documentation/appintents/apple-intelligence-and-siri-ai |
| 스키마 도메인 목록과 용도 | https://developer.apple.com/documentation/appintents/app-schema-domains |
| `.reminders` 도메인이 Apple Intelligence와 Siri에 노출되는 방식 | https://developer.apple.com/documentation/appintents/app-schema-domain-reminders |
| `createReminder` 스키마와 `dueDate` 파라미터 | https://developer.apple.com/documentation/appintents/appschema/remindersintent/createreminder |
| 27.3 프리뷰 개방 발표(2026-11-03), 한국어 지원, EU 제외, 일일 한도, 봄 제출 계획 | https://developer.apple.com/news/?id=gdk2umrf |
| Xcode 27.3 beta `27C5020n`, iOS 27.3 beta `24C5037i`, Xcode 27.2 `27B52`, iOS 27.2 `24B119` 배포일 | https://developer.apple.com/news/releases/ |
| Siri AI 지원 기기·언어·지역 요건 | https://support.apple.com/en-ca/148218 |
| Siri AI 27.2 베타, 한국어 포함 6개 언어, EU 미제공, 13세 미만 제외 | https://www.apple.com/newsroom/2026/10/siri-ai-is-available-in-more-languages-starting-today/ |
| 현재 OS·Xcode 배포 목록 | https://support.apple.com/en-us/100100 |
| 기본 앱 설정에 Reminders·Calendar 항목이 없음 | https://support.apple.com/en-us/121430 |
| 온디바이스 시스템 모델과 `SystemLanguageModel` | https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel |
| `@Generable` 구조화 생성과 constrained sampling | https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation |
| Foundation Models 커스텀 어댑터 | https://developer.apple.com/apple-intelligence/foundation-models-adapter/ |

### 2차 자료 (보도·블로그 · 교차 확인용)

| 무엇을 참고했나 | URL | 비고 |
|---|---|---|
| 개발자 랩에서 나온 도구 호출 4조건, 스키마 앱 선택은 사용 습관 | https://www.geekynews.org/blog/0601/apple-siri-is-about-to-open-every-app-here-is-what-apple-told-developers | [2차] |
| 스킬 파일 형식·길이 제한·프리뷰 제약 | https://www.parasmadan.in/blog/siri-ai-app-skills-ios-27-3-preview | [2차] |
| 실앱에서 Siri가 원문을 완벽히 해석하지 않고 앱에 넘기는 사례 | https://speechcentral.net/2026/09/17/speech-centrals-siri-ai-support-is-now-live-heres-what-we-learned/ | [2차] |
| 캘린더 앱 스키마 채택 사례와 `IndexedEntity` 기부 | https://blakecrosley.com/blog/app-schemas-siri-ios-27 | [2차] |
| iOS 27에서 Reminders 대신 서드파티 앱이 선택된 사용자 보고 | https://www.reddit.com/r/Siri/comments/1wgz330/siri_allowed_me_to_choose_a_3rd_party_app_as/ | [2차·미열람] 검색 결과 요약만 확인 |
| Things·OmniFocus로 무명 요청이 라우팅된 보고 | https://www.reddit.com/r/omnifocus/comments/1wj1m5u/siri_defaults_to_omnifocus_instead_of_apple/ | [2차·미열람] 검색 결과 요약만 확인 |
| Xcode 베타 빌드 번호와 SDK 목록 | https://xcodereleases.com/alpha.html | [2차·미열람] 검색 결과 요약만 확인 |

### 저장소 근거

- `parentodo-ios/project.yml` (배포 타깃 iOS 17.0)
- `parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation+Persistence.swift:241` (`TodoDateSelection`)
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreCustomTodoCreation.swift:104` (`createCustomTodos`)
- `parentodo-ios/Parentodo/Sources/Models/TodoCreateMutationValidator.swift`
- `parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift:15` (`SubjectKind`)
- `docs/policies/domain/fuzzy-date-algorithm.md`

관련 정책: [[policies/domain/fuzzy-date-algorithm]], [[policies/domain/two-track-reminder-strategy]]

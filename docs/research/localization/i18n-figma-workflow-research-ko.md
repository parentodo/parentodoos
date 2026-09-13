# Figma 디자인 조직을 위한 Parentodo i18n 워크플로 리서치

작성일: 2026-06-04  
상태: 리서치 완료  
대상: Parentodo iOS 앱, SwiftUI, Xcode, Figma 디자인 파일, 향후 번역 운영

## 1. 질문

디자이너가 Figma를 사용하고 있고, 앱 UI 디자인이 i18n을 지원해야 한다. 이 조합에서 가장 검증되고 흔한 패턴은 무엇인가?

## 2. 최종 답변

가장 검증된 패턴은 **코드 레포/Xcode String Catalog를 실제 앱 문자열의 소스 오브 트루스로 두고, Figma는 동일한 문자열 키를 연결한 디자인 검증·번역 미리보기·번역자 문맥 제공 도구로 사용하는 방식**이다.

번역 규모가 작을 때는 Xcode의 localization export/import만으로 시작할 수 있다. 번역이 반복되고 디자이너·번역자·개발자가 동시에 움직여야 한다면 Lokalise, Phrase, Crowdin 같은 TMS와 Figma 플러그인을 연결하는 것이 일반적이다.

## 3. 로컬 앱 상태 관찰

현재 Parentodo iOS 프로젝트는 아직 i18n 토대가 완성되어 있지 않다.

- Xcode project의 `developmentRegion`은 `en`이다.
- `knownRegions`는 `Base`, `en`만 존재한다.
- `Localizable.xcstrings`가 없다.
- `Parentodo/Resources/en.lproj/InfoPlist.strings`만 확인된다.
- SwiftUI 화면에는 `Text("All Todos")`, `Text("Please sign in")` 같은 영어와 `Text("확인")`, `Text("일시 편집")` 같은 한국어 하드코딩 문자열이 섞여 있다.
- `Parentodo/Resources/guides/*.json`에는 Guide 제목·부제·항목 제목이 별도 콘텐츠로 들어 있다. 이 문자열은 앱 chrome 문자열과 다른 수명주기를 가진다.

따라서 Parentodo는 단순히 “Figma에서 번역한다”가 아니라, **앱 UI 문자열**, **Guide 콘텐츠 문자열**, **App Store/마케팅 문자열**을 분리해서 설계해야 한다.

## 4. 비교한 접근 방식

### A. Xcode/String Catalog만 사용하는 방식

장점:

- iOS 런타임과 가장 잘 맞는다.
- SwiftUI 문자열 추출, plural/device variation, XLIFF export/import 등 Apple 기본 흐름을 사용할 수 있다.
- 레포에 번역 상태가 남아 CI와 리뷰가 쉽다.

단점:

- 디자이너가 Figma에서 번역 길이와 레이아웃 깨짐을 미리 보기 어렵다.
- 번역자에게 화면 문맥을 전달하려면 별도 스크린샷·설명이 필요하다.

적합도: 앱 개발의 기본 토대로는 필수. 단, Figma 디자이너 협업에는 이것만으로 부족하다.

### B. Figma 변수/mode만 사용하는 방식

장점:

- 디자이너가 언어별 copy 길이와 Auto Layout 반응을 빠르게 확인할 수 있다.
- Figma 공식 기능만으로도 string variable과 language mode를 구성할 수 있다.

단점:

- 앱 런타임의 실제 문자열 원본이 아니다.
- plural, placeholder, Apple String Catalog와의 동기화가 약하다.
- 코드와 키 연결 규칙이 없으면 디자인과 구현이 쉽게 어긋난다.

적합도: 디자인 검증에는 유용하지만, 단독 source of truth로 쓰면 위험하다.

### C. TMS + Figma plugin + repo 연동 방식

장점:

- Figma 텍스트와 번역 키를 연결할 수 있다.
- 번역자는 screenshot/context를 보고 번역할 수 있다.
- Figma에서 번역 preview나 duplicate page를 만들 수 있다.
- GitHub/Xcode 파일과 연동하면 개발 워크플로에 맞는다.

단점:

- 도구 비용과 운영 규칙이 필요하다.
- 키 네이밍, ownership, branch/release 정책을 먼저 정해야 한다.

적합도: 반복 번역, 여러 locale, 디자이너·번역자·개발자 협업이 필요한 제품에서는 가장 흔한 확장 패턴이다.

## 5. 권장 아키텍처

```text
Figma design
  ├─ Text layer names / annotations: home.title.allTodos
  ├─ String variables or TMS-linked keys
  ├─ Language modes / duplicate pages for preview
  └─ Screenshots for translator context

Translation Management System (optional at first)
  ├─ Keys and translations
  ├─ Screenshots/context
  ├─ QA checks for placeholders/plurals/length
  └─ GitHub/Xcode String Catalog sync

Parentodo iOS repo
  ├─ Localizable.xcstrings       # app UI chrome strings
  ├─ InfoPlist.strings           # app name/permission strings if needed
  ├─ localized guide JSON/Firestore content
  └─ UI tests / pseudo-language checks
```

핵심 원칙은 “앱에서 실제로 ship되는 문자열은 레포에서 관리하고, Figma는 그 키와 번역을 보여주는 협업 레이어가 된다”는 것이다.

## 6. 키 네이밍 규칙 제안

Parentodo에는 screen/component/semantic-action 구조가 적합하다.

예시:

```text
home.title.allTodos
home.action.clearFilters
home.alert.guideUpdate.title
home.alert.guideUpdate.message
filter.title.allTodos
filter.action.apply
activity.filter.done
activity.filter.shifted
activity.filter.guideUpdate
onboarding.invite.title
onboarding.childCount.title
settings.familyDeletion.description
notification.action.done
notification.action.snooze
```

규칙:

- 같은 영어 단어라도 문맥이 다르면 키를 분리한다. 예: `Done`이 완료 상태인지 버튼인지 notification action인지 구분한다.
- 동적 문자열은 placeholder를 명시한다. 예: `login.emailSent.message = "A link was sent to %@"`.
- plural이 필요한 문자열은 단순 interpolation 대신 String Catalog plural variation으로 관리한다.
- Figma text layer 또는 plugin metadata에 동일 키를 남긴다.

## 7. Parentodo 적용 로드맵

### 1단계 — 기준 언어와 파일 구조 결정

결정해야 할 것:

- 개발 기준 언어: English 또는 Korean
- 초기 지원 locale: 예) `en`, `ko`
- `Localizable.xcstrings` 위치
- Guide 콘텐츠 현지화 방식: per-locale JSON 또는 다국어 필드

추천:

- 앱 UI는 `Localizable.xcstrings`로 시작한다.
- Guide 콘텐츠는 `Resources/guides/{locale}/...json` 또는 title/subtitle/item title을 locale map으로 분리한다.

### 2단계 — SwiftUI 문자열 추출 준비

- `Localizable.xcstrings` 추가
- SwiftUI view의 사용자 표시 문자열에 comment 추가
- ViewModel/Repository/Notification 문자열은 `String(localized:comment:)`로 전환
- `Text(verbatim:)`는 브랜드명, 코드, 숫자 등 번역하지 않을 문자열에만 사용

예시:

```swift
Text("All Todos", comment: "Home screen title showing all todo items")

String(
    localized: "notification.action.done",
    defaultValue: "Done",
    comment: "Notification action button that marks a todo as done"
)
```

### 3단계 — Figma 키 연결

디자이너 작업 규칙:

- 모든 사용자 표시 텍스트는 키를 가진다.
- Figma Auto Layout을 사용해 긴 번역을 허용한다.
- 언어별 mode 또는 TMS plugin preview로 Korean/English/긴 pseudo 문자열을 확인한다.
- 개발 핸드오프에는 key-name page 또는 plugin metadata를 포함한다.

### 4단계 — 번역 플로우 선택

초기 MVP:

```text
Xcode String Catalog → Export localization catalog/XLIFF → 번역 → Import → 앱 빌드 검증
```

운영 단계:

```text
Figma plugin + TMS + GitHub sync → PR로 Localizable.xcstrings 변경 → CI/build → TestFlight 검증
```

### 5단계 — 검증

- Xcode pseudo-language로 긴 문자열과 RTL 레이아웃 확인
- UI test screenshot을 locale별로 생성해 번역자 문맥으로 전달
- Figma에서도 long text mode를 만들어 주요 화면 overflow 확인
- 최소 검증 화면:
  - Splash/Login
  - Onboarding
  - Home
  - Filter
  - Activity Feed
  - Settings
  - Guide selection/content

## 8. Guide 콘텐츠 현지화 설계

Parentodo는 guide가 제품 핵심 콘텐츠이므로 앱 UI와 분리해야 한다.

선택지 1: locale별 guide 파일

```text
Resources/guides/en/kr_birth_preparation.json
Resources/guides/ko/kr_birth_preparation.json
Resources/guides/ja/jp_high_school_2.json
```

장점: 번역 파일이 깔끔하고 locale별 감수에 좋다.  
단점: schedule_rule 같은 구조 데이터가 중복된다.

선택지 2: 다국어 필드 map

```json
{
  "id": "kr_birth_preparation",
  "title": {
    "en": "Birth Preparation",
    "ko": "출산 준비"
  },
  "subtitle": {
    "en": "Things to prepare before and after birth",
    "ko": "출산 전후 준비할 일"
  },
  "items": [
    {
      "id": "prepare-diapers",
      "title": {
        "en": "Prepare swaddles & diapers",
        "ko": "속싸개와 기저귀 준비하기"
      }
    }
  ]
}
```

장점: schedule_rule 중복이 적다.  
단점: 파일이 커지고 번역 리뷰가 복잡할 수 있다.

추천: 초기에는 **다국어 필드 map**이 데이터 일관성에 유리하다. 나중에 번역량이 커지면 TMS export/import에 맞춰 locale별 파일로 전환할 수 있다.

## 9. Figma 디자이너에게 줄 실무 가이드

- 텍스트는 고정 width/height보다 Auto Layout + flexible wrapping으로 둔다.
- 버튼은 최소 30~50% 긴 문자열을 버틴다고 가정한다.
- 아이콘만으로 의미가 전달되는 요소도 accessibility label 키가 필요하다.
- “짧은 영어” 기준으로만 디자인하지 않는다. 한국어·독일어·일본어·RTL pseudo를 최소 한 번씩 본다.
- Figma page를 다음처럼 나눈다.

```text
01 Source - EN
02 Preview - KO
03 Preview - Long Pseudo
04 Key Names
05 Screenshots for Translators
```

## 10. 도구별 평가

### Apple Xcode String Catalog

역할: iOS 앱 문자열의 최종 저장소  
채택 여부: 필수

장점:

- SwiftUI/Xcode와 네이티브 통합
- plural/device variation 지원
- export/import 가능

### Figma Variables / Modes

역할: 디자인 preview와 레이아웃 검증  
채택 여부: 권장

장점:

- 언어별 context switching 가능
- text layer에 string variable 적용 가능

### Lokalise / Phrase / Crowdin

역할: 반복 번역 운영과 Figma-code 연결  
채택 여부: locale 수와 번역 빈도가 늘면 도입

공통 장점:

- Figma text와 translation key 연결
- push/pull translation
- screenshot/context 제공
- repo/TMS sync 가능

## 11. 위험과 완화책

| 위험 | 설명 | 완화책 |
| --- | --- | --- |
| Figma와 코드 키 불일치 | 디자인 copy와 앱 문자열이 따로 논다 | 키 네이밍 규칙, key-name page, PR 리뷰 |
| 긴 번역으로 레이아웃 깨짐 | 영어 기준 디자인이 한국어/독일어/RTL에서 깨짐 | Figma mode, pseudo-language, UI screenshot test |
| Guide 콘텐츠 누락 | 앱 chrome만 번역되고 실제 todo/guide는 영어로 남음 | Guide 콘텐츠 현지화 모델 별도 설계 |
| plural/placeholder 오류 | 단순 문자열 치환으로 문법 오류 | String Catalog plural variation, TMS QA |
| source language 혼재 | 현재처럼 English/Korean 하드코딩이 섞임 | 기준 언어와 fallback 정책 확정 |

## 12. 즉시 실행 체크리스트

- [ ] 기준 언어 결정: English 또는 Korean
- [ ] `Localizable.xcstrings` 추가
- [ ] `knownRegions`에 `ko` 추가
- [ ] SwiftUI 하드코딩 문자열 inventory 생성
- [ ] notification/action/error 문자열부터 지역화
- [ ] Figma 텍스트 키 네이밍 규칙 문서화
- [ ] Figma key-name duplicate page 생성
- [ ] Guide 콘텐츠 현지화 모델 결정
- [ ] pseudo-long/RTL 빌드 검증 추가
- [ ] 번역량이 반복되면 Lokalise/Phrase/Crowdin 중 하나 파일럿

## 13. 결론

Parentodo는 SwiftUI 앱이고 Figma를 디자인 소스로 쓰므로, 가장 안전한 방식은 **Apple String Catalog를 앱 문자열의 배포 기준으로 삼고, Figma에는 같은 키와 번역 preview를 연결하는 방식**이다. 작은 팀이라면 Xcode export/import로 시작하고, 번역이 제품 운영의 일부가 되는 순간 TMS + Figma plugin + Git sync로 확장하는 것이 가장 흔하고 검증된 흐름이다.

## 14. 출처

- Apple, Localizing and varying text with a string catalog: https://developer.apple.com/documentation/Xcode/localizing-and-varying-text-with-a-string-catalog
- Apple, Preparing views for localization: https://developer.apple.com/documentation/SwiftUI/Preparing-views-for-localization
- Apple, Preparing your app’s text for translation: https://developer.apple.com/documentation/xcode/preparing-your-apps-text-for-translation
- Apple, Exporting localizations: https://developer.apple.com/documentation/Xcode/exporting-localizations
- Apple, Creating screenshots of your app for localizers: https://developer.apple.com/documentation/xcode/creating-screenshots-of-your-app-for-localizers
- Apple, Preparing your interface for localization: https://developer.apple.com/documentation/xcode/preparing-your-interface-for-localization
- Figma, Overview of variables, collections, and modes: https://help.figma.com/hc/en-us/articles/14506821864087-Overview-of-variables-collections-and-modes
- Figma, Modes for variables: https://help.figma.com/hc/en-us/articles/15343816063383-Modes-for-variables
- Figma, Apply variables to designs: https://help.figma.com/hc/en-us/articles/15343107263511-Apply-variables-to-designs
- Lokalise, Figma plugin docs: https://docs.lokalise.com/en/articles/3732824-figma
- Phrase, Figma Strings docs: https://support.phrase.com/hc/en-us/articles/5819515701916-Figma-Strings
- Crowdin, Figma localization plugin docs: https://store.crowdin.com/figma

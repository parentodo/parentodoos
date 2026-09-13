# Figma 기반 i18n 도입 요약 보고서

작성일: 2026-06-04  
대상: Parentodo iOS 앱, SwiftUI, Figma 디자인 워크플로

## 결론

Parentodo의 i18n은 **Xcode/레포가 배포 소스 오브 트루스(source of truth)** 가 되고, **Figma는 디자인 검증·문맥 제공·번역 미리보기 표면** 으로 쓰는 방식이 가장 검증되고 흔한 패턴이다.

권장 조합은 다음과 같다.

1. iOS 앱 문자열은 `Localizable.xcstrings` 중심으로 관리한다.
2. Figma 텍스트 레이어와 코드가 같은 의미론적 키를 공유한다.
3. Figma에서는 문자열 변수와 언어별 mode, 또는 Lokalise/Phrase/Crowdin 같은 TMS 플러그인으로 다국어 레이아웃을 미리 검증한다.
4. 번역은 초기에는 Xcode export/import, 반복 작업이 많아지면 TMS + Figma 플러그인 + Git 연동으로 운영한다.
5. 앱 UI 문자열과 Guide 콘텐츠 JSON/Firestore 문자열은 분리해서 현지화한다.

## 왜 이 패턴인가

Apple의 현재 표준은 String Catalog다. Apple 문서는 String Catalog가 앱 텍스트를 한곳에서 추적·번역하고, SwiftUI 문자열 리터럴을 자동으로 지역화 대상으로 다룰 수 있다고 설명한다. Xcode는 localization catalog/XLIFF export/import도 지원한다.

Figma는 배포 런타임이 아니므로 앱 문자열의 최종 소스가 되기에는 약하다. 대신 Figma 변수의 mode는 언어별 카피 흐름을 확인하는 데 적합하고, 문자열 변수를 텍스트 레이어에 적용할 수 있다.

팀 규모가 커지면 Lokalise, Phrase, Crowdin 같은 TMS가 가장 흔한 접착층이다. 이들은 Figma에서 키를 연결하고, 번역을 다시 가져오며, 스크린샷 문맥을 번역자에게 제공하는 흐름을 지원한다.

## Parentodo 현재 상태

로컬 코드 기준:

- `parentodo-ios/Parentodo.xcodeproj/project.pbxproj`의 `developmentRegion`은 `en`이고 `knownRegions`는 `Base`, `en`만 존재한다.
- `Localizable.xcstrings`는 아직 없다.
- SwiftUI 화면에는 English/Korean 하드코딩 문자열이 섞여 있다.
- `Resources/guides/*.json`의 Guide title/subtitle/item title은 앱 UI 문자열과 별도의 콘텐츠 현지화 대상이다.

## 추천 실행 순서

### 1단계: iOS 기본 토대

- `Localizable.xcstrings` 추가
- `Text`, `Button`, `Alert`, `Label`, notification action, error message를 지역화 대상으로 정리
- 의미론적 키 규칙 결정: 예) `home.title.allTodos`, `activity.filter.guideUpdate`
- 기본 개발 언어를 English 또는 Korean 중 하나로 확정

### 2단계: Figma 운영 규칙

- 텍스트 레이어에 같은 키를 기록한다.
- Auto Layout을 기본으로 사용한다.
- 언어별 mode 또는 TMS 플러그인으로 긴 문자열·Korean·English·RTL/pseudo-long 레이아웃을 검토한다.
- key-name duplicate page를 만들어 개발자가 Figma에서 키를 확인할 수 있게 한다.

### 3단계: 번역 운영

작게 시작할 경우:

- Xcode localization export/import 사용
- 번역 파일과 스크린샷 문맥을 번역자에게 전달

반복 번역이 많아질 경우:

- Lokalise/Phrase/Crowdin 중 하나 도입
- Figma plugin으로 키·스크린샷·번역 preview 연결
- GitHub/Xcode String Catalog 연동으로 레포에 번역 결과 반영

### 4단계: Guide 콘텐츠 분리 현지화

Guide JSON/Firestore 콘텐츠는 앱 UI catalog와 별도로 관리한다. 예:

```json
{
  "title": {
    "en": "Birth Preparation",
    "ko": "출산 준비"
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

또는 locale별 guide 파일을 분리한다.

## 피해야 할 방식

- Figma만을 문자열 원본으로 삼는 방식
- 코드에는 literal, Figma에는 임의 copy만 두어 키 연결이 없는 방식
- 개발 완료 후 마지막에 번역만 붙이는 방식
- Guide 콘텐츠와 앱 UI 문자열을 같은 파일에서 억지로 관리하는 방식

## 출처

- Apple, Localizing and varying text with a string catalog: https://developer.apple.com/documentation/Xcode/localizing-and-varying-text-with-a-string-catalog
- Apple, Exporting localizations: https://developer.apple.com/documentation/Xcode/exporting-localizations
- Apple, Preparing views for localization: https://developer.apple.com/documentation/SwiftUI/Preparing-views-for-localization
- Apple, Creating screenshots of your app for localizers: https://developer.apple.com/documentation/xcode/creating-screenshots-of-your-app-for-localizers
- Figma, Overview of variables, collections, and modes: https://help.figma.com/hc/en-us/articles/14506821864087-Overview-of-variables-collections-and-modes
- Figma, Apply variables to designs: https://help.figma.com/hc/en-us/articles/15343107263511-Apply-variables-to-designs
- Lokalise Figma docs: https://docs.lokalise.com/en/articles/3732824-figma
- Phrase Figma Strings docs: https://support.phrase.com/hc/en-us/articles/5819515701916-Figma-Strings
- Crowdin Figma plugin docs: https://store.crowdin.com/figma

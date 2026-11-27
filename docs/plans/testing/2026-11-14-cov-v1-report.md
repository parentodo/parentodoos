# V1 캡처 게시 목록 통합 검증 보고서 (2026-11-14)

> 레인: cov-v1
> 상태: DONE-VERIFIED
> 테스트 커밋: `16ce8e2`
> 이 보고서를 포함한 커밋이 레인 head다.

## DONE-VERIFIED

Siri 모호한 날짜 캡처가 실제 Store를 통해 제출되고 서버 drain이 Todo를 쓴 뒤,
그 Todo가 Home이 읽는 게시 목록에 나타나는 것을 통합 테스트로 확인했다.

- 새 테스트: `parentodo-ios/ParentodoTests/Integration/SiriCapturePublishedListTests.swift`
- 단언: `store.todos`에 제목·기간이 맞는 Todo가 정확히 1건,
  `store.authoritativeTodos`에도 같은 ID, `store.todosFor(category)`에도 같은 ID.
- Home 근거: `parentodo-ios/Parentodo/Sources/Views/Main/HomeView+Sections.swift:62`이
  `store.todosFor(category)`를 렌더한다. `todosFor`는 `recompute()`가 `todos`에서 만든
  `groupedTodos`를 읽는다 (`FamilyDataStoreLifecycle.swift:242-244`, `FamilyDataStore.swift:245`).

## 실행

- 명령: `./scripts/build/xcodebuild-test.sh -destination "platform=iOS Simulator,id=2CE37C3E-84A9-4D78-BDDD-1DB249192B50" -derivedDataPath /Volumes/Build/DerivedData/wt-cov-v1-slot2 -only-testing:ParentodoTests/SiriCapturePublishedListTests -parallel-testing-enabled NO --`
- 슬롯: 2, emulator offset 10, DerivedData `wt-cov-v1-slot2`
- 시뮬레이터: `2CE37C3E-84A9-4D78-BDDD-1DB249192B50`
- 원시 xcodebuild 종료 코드: 0 (`xcodebuild-test: ... xcodebuild exit 0`)

로그의 결과 줄을 그대로 옮긴다.

```
✔ Test "an ambiguous-date capture publishes the created Todo into the Store list Home reads" passed after 5.678 seconds.
✔ Test run with 1 test in 1 suite passed after 5.729 seconds.
** TEST SUCCEEDED **
```

## 래퍼 카운트 주의

`xcodebuild-test.sh`는 종료 코드 5를 냈다. 이유는 카운트 추출이 로그의 마지막
`Executed N tests` 줄을 고르는데, Swift Testing 요약 뒤에 XCTest 옵서버의
`Executed 0 tests` 줄이 더 남기 때문이다. 원시 xcodebuild는 exit 0이고 위 요약은
1 test 통과를 말한다. 이 레인은 `scripts/`를 수정하지 않았고, 이 래퍼 추출 결함은
별도 작업 대상으로 남긴다. 테스트 실패가 아니다.

## 첫 시도 실패와 수정

첫 실행은 테스트 연결 전에 앱이 죽었다. 앱 번들에 `GoogleService-Info.plist`가 없었다.
워크트리에 dev plist가 생기기 전에 `xcodegen generate`를 실행해, 생성된 프로젝트의
Copy Bundle Resources에 plist가 들어가지 않은 것이 원인이다. plist가 있는 상태에서
`xcodegen generate`를 다시 실행하고 재시도해 통과했다. 인증 정보 파일은 커밋하지 않았다.

## 범위

- 이번 라운드는 시뮬레이터에서 Store 게시 목록 연결만 증명한다.
- Siri 발화, 온디바이스 모델, 실기기는 실행하지 않았다.
  `docs/plans/testing/2026-11-14-V1-evidence-table.md`의 모든 행은 UNRUN 참고 자료로 남는다.
- 기존 `SiriCaptureServerWriteTests`와 `SiriFuzzyCaptureIntegrationTests`의 receipt·문서 단언은
  그대로 두었고, 이 테스트는 그 뒤의 게시 단계를 추가로 닫는다.

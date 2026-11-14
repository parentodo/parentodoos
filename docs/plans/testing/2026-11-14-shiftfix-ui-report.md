# shiftfix-ui 레인 보고서 — 연쇄 이동은 지난 Todo를 만들지 않는다

- 브랜치: `shiftfix-ui` (base `dev/build` d74b6e3c)
- 코드 tip: `0aadf2d1` (테스트 `06eb895d`, 수정 `0aadf2d1`; 이 보고서 커밋이 그 뒤에 온다)
- 범위: `ScheduleEditViewModel+Execution.swift`, `ScheduleEditShiftPastWindowTests.swift`

## DONE-VERIFIED

연쇄(`.withChain`) 이동이 후속 Todo 하나를 통째로 과거로 옮겨도, 대상의 끝날짜만 보던 가드가 통과시켰다. 월 단위 이동은 `windowEnd`를 클램프해 옮기는데 가드는 `시작 + 일수`로 끝을 다시 계산해 실제로 쓰는 끝과 달랐다. 가드를 "이동 결과의 모든 행이 오늘 이후에 끝난다"로 바꿨다. 대상과 후속 행의 위치는 `ScheduleShiftService.shiftWithChain`/`shiftSolo`가 정한 그대로 읽는다. 하나라도 과거면 이동 전체를 거부하고 `schedule.error.invalid_target_date`를 시트에 보여준다. 쓰기는 일어나지 않는다. 단독 모드는 대상만 검사하고(플래너가 계산한 실제 끝), 커스텀 Todo는 하루 단위 이동이라 기존 대상-전용 계산을 유지한다. 이미 지난 기존 행은 이동 대상이 아니면 그대로 둔다.

## 원인

- `liveTodoAndTargetDate`의 `resolvedWindowEndsOnOrAfterToday`가 대상 행만 검사했다.
- 같은 함수가 끝날짜를 `targetStart + daysBetween(windowStart, windowEnd)`로 다시 계산했다. 실제 쓰기는 `DateComponents`를 원래 `windowEnd`에 적용하므로 월 클램프에서 값이 갈린다.
- 체인 후속 행은 어떤 검사도 받지 않았다.

## 수정

- `shiftedRowsEndOnOrAfterToday(target:offset:mode:)`가 모드별 플래너를 `store.todos`에 돌려 나온 모든 행의 `windowEnd`를 `now().isoDateString`과 비교한다.
- 플래너가 던지는 오류는 기존처럼 메시지로 보여주고 쓰기를 건너뛴다.
- `executeCustomShift`는 커스텀 경로의 하루 단위 계산을 유지한다.
- `validateGuideIntervalSelection`도 플래너가 돌려준 행의 끝을 읽어 과거 날짜 선택을 시트에서 막는다.

## Red → green (실행 출력 그대로)

1차 red, 수정 전 코드 (`EXECUTED=3 RESULT=fail`):

```text
✘ Test "chain shift refuses when a successor would move wholly into the past" recorded an issue at ScheduleEditShiftPastWindowTests.swift:42:9: Expectation failed: vm.errorMessage == invalidTargetMessage
✘ Test "chain shift refuses when a successor would move wholly into the past" recorded an issue at ScheduleEditShiftPastWindowTests.swift:46:9: Expectation failed: !repo.chainShiftTransactionCalled
✘ Test "solo month shift refuses when the clamped end lands before today" recorded an issue at ScheduleEditShiftPastWindowTests.swift:70:9: Expectation failed: vm.errorMessage == invalidTargetMessage
✘ Test "solo month shift refuses when the clamped end lands before today" recorded an issue at ScheduleEditShiftPastWindowTests.swift:73:9: Expectation failed: !repo.chainShiftTransactionCalled
✘ Test run with 3 tests in 1 suite failed after 0.696 seconds with 4 issues.
EXECUTED=3 RESULT=fail
```

수정 후 (`EXECUTED=3 RESULT=pass`):

```text
✔ Test run with 3 tests in 1 suite passed after 0.063 seconds.
EXECUTED=3 RESULT=pass
```

수정만 되돌린 red (`git checkout HEAD~1 -- ScheduleEditViewModel+Execution.swift`, `EXECUTED=3 RESULT=fail`): 같은 4개 실패가 재현됐다.

```text
✘ Test "solo month shift refuses when the clamped end lands before today" failed after 0.176 seconds with 2 issues.
✘ Test "chain shift refuses when a successor would move wholly into the past" recorded an issue at ScheduleEditShiftPastWindowTests.swift:42:9: Expectation failed: vm.errorMessage == invalidTargetMessage
✘ Test "chain shift refuses when a successor would move wholly into the past" recorded an issue at ScheduleEditShiftPastWindowTests.swift:46:9: Expectation failed: !repo.chainShiftTransactionCalled
✘ Test run with 3 tests in 1 suite failed after 0.277 seconds with 4 issues.
EXECUTED=3 RESULT=fail
```

ScheduleEdit 전체 (`EXECUTED=65 RESULT=pass`, 9 suites):

```text
✔ Test run with 65 tests in 9 suites passed after 1.044 seconds.
EXECUTED=65 RESULT=pass
```

Suite 목록: `ScheduleEditConfirmCloseTests`, `ScheduleEditDatePickerTests`, `ScheduleEditResolvedWindowTests`, `ScheduleEditShiftExecutionTests`, `ScheduleEditShiftPastWindowTests`, `ScheduleEditStepperTests`, `ScheduleEditTextTests`, `ScheduleEditSheetLayoutTests`, `ScheduleEditSheetRenderTests`.

`node scripts/verify/check-modularity.js` → exit 0 (`every file is inside its domain budget`).

## 시트 거부 화면

`/tmp/shiftfix-ui-sheet-refusal.png` (27648 bytes). 다크 모드 + `accessibility3`에서 실제 `ScheduleEditSheet`를 `ImageRenderer`로 렌더했다. 거부 메시지 "The selected schedule date is invalid."와 비활성 Confirm이 보인다. 캡처 하네스(`EXECUTED=1 RESULT=pass`)는 증거 수집 후 삭제했다.

한계: 오프스크린 렌더라 이동 모드 선택 행은 래스터화되지 않았고, 제목·오류·버튼만 보인다. 실제 시뮬레이터 UI 플로우는 드라이브하지 않았다.

## 검증하지 않은 것

- 전체 `./scripts/local-build.sh` (unit+integration+UI, coverage)는 실행하지 않았다. 빌드 슬롯이 다른 레인과 경쟁했고 이 레인은 대상 suite로 검증했다.
- 실제 시뮬레이터에서 시트를 탭해 거부 문구를 확인하는 UI 플로우는 실행하지 않았다. 위 렌더 캡처가 그 자리를 대신한다.
- Firestore 에뮬레이터 통합 테스트는 이 변경에 필요하지 않아 돌리지 않았다.
- `ScheduleShiftService` 내부 변경은 병렬 레인(shiftfix-api) 소유라 건드리지 않았고, 그쪽 동작은 이 레인의 검증 범위가 아니다.

## 위험

- 가드는 플래너를 한 번 더 호출한다(쓰기 전 계산). 순수 함수라 부작용은 없고, 저장 경로의 플래너 호출과 입력이 같다.
- 체인 모드에서 `subscriptionId`가 없는 Guide Todo는 예전처럼 오류를 보여주되, 이제 낙관적 쓰기 전에 멈춘다(사용자에게 보이는 메시지는 동일).

# 코드 리뷰 보고서 — shiftfix-ui 레인 (연쇄 이동 과거 진입 거부)

**판정: APPROVE**
blockers: 없음. CRITICAL/HIGH/MEDIUM 없음, LOW 3건은 이번 레인 범위 밖이거나 기존 관습.

## 무엇을 읽었는가

- 루트 `AGENTS.md`, `docs/policies/operations/skill-routing.md`, `parentodo-ios/AGENTS.md`, `parentodo-ios/Parentodo/Sources/AGENTS.md`, `parentodo-ios/ParentodoTests/AGENTS.md`.
- 전체 레인 diff `git diff d74b6e3c..HEAD` (커밋 06eb895d 테스트, 0aadf2d1 수정, cb2b049f 레인 보고서 — 3 파일, +272/−19).
- `docs/plans/testing/2026-11-14-shiftfix-ui-report.md` 전문.
- 프로덕션: `ScheduleEditViewModel+Execution.swift` 전문, `ScheduleEditViewModel+Selection.swift`, `ScheduleShiftService.swift` 전문, `FamilyDataStoreScheduleShift.swift` 전문, `ScheduleEditSheet.swift`와 Selection 호출 지점.
- 테스트: `ScheduleEditShiftPastWindowTests.swift` 전문, `MockTodoRepository.swift`의 `chainShiftTransaction*` 스텁, `ScheduleEditViewModelTestSupport.swift`의 `fixedNow`/`makeScheduleEditTodo`/`seedActor`, 기존 `ScheduleEditResolvedWindowTests`/`ScheduleEditShiftExecutionTests`.

## 로드한 auditor 스킬

- **axiom-testing — `skills/testing-auditor.md`**: flaky 패턴, shared mutable state, assertion 유무, 결정론을 점검.
- **axiom-swiftui — `skills/swiftui-architecture-auditor.md`**: 로직 위치, 테스트 가능성 점검. 변경 전부 ViewModel 레이어, View/body 로직 없음.

## 등급별 소견

### LOW

1. **플래너 이중 호출** — `shiftedRowsEndOnOrAfterToday`(ScheduleEditViewModel+Execution.swift:104)가 거부 판정에 플래너를 한 번, 통과 후 Store가 같은 순수 함수를 다시 돌린다. 단일 출처는 `ScheduleShiftService`라 로직 중복은 아니며, Store/Service는 병렬 레인 소유라 최소 변경은 이 형태다. 가드 직후 리스너가 `store.todos`를 바꾸는 밀리초 창은 단일 사용자 액션 범위에서 무시할 수준.
2. **빈 결과 경로** — `guideId == nil` 또는 offset 0이면 플래너가 `[]`를 반환하고 `allSatisfy`가 공집합에서 true다. 이때 쓰기는 Store의 `changed.isEmpty` 가드가 막고 기존 오류 문구가 나간다(FamilyDataStoreScheduleShift.swift:40, 96 부근). 기존 동작과 같다.
3. **ISO 문자열 날짜 비교** — `$0.windowEnd >= today`(ScheduleEditViewModel+Execution.swift:138)는 `CivilDatePolicy` 정규 YYYY-MM-DD 전제의 문자열 비교다. overdue 질의와 기존 가드가 쓰는 프로젝트 관습과 같다.

## 목표 체크리스트

1. **withChain이 모든 이동 행의 과거 진입을 잡는가** — 예. `store.todos` 기반 `shiftWithChain` 결과 전체의 `windowEnd`를 검사하고 하나라도 오늘 이전이면 전체 거부한다. 오늘 종료는 허용(기존 계약 유지).
2. **solo가 해석된 offset으로 검사하는가** — 예. 가드와 `applyShift`가 같은 `offset`을 받고, `shiftSolo`는 `DateComponents`를 `windowEnd`에 직접 적용하므로 월 클램프 끝값이 가드·쓰기에서 같다.
3. **커스텀 이동이 일 기반 대상 검사를 유지하는가** — 예. `executeCustomShift`가 `resolvedWindowEndsOnOrAfterToday`를 유지한다(ScheduleEditViewModel+Execution.swift:46).
4. **픽커 과거 날짜 거부가 유지되는가** — 예. `validateGuideIntervalSelection`이 이제 플래너 결과 행의 `windowEnd`를 검사해 이전보다 강하다.
5. **거부 시 쓰기 없음, 기존 overdue 행 불변** — 예. 거부 시 `abandonApply()`만 실행되고 Store 호출이 없다. 이동 대상 아닌 과거 행은 플래너가 반환하지 않는다.
6. **테스트가 결정론적인가** — 예. `fixedNow` 주입, sleep 없음, `ProcessWideStateSerialized`, 관측 가능한 결과(오류 문구/시트 잔류/쓰기 미호출/스토어 불변) 단언. 월 클램프 시나리오는 수정 전 가드가 통과시켰을 정확한 경우를 고정한다. 파일 117줄 < 400줄, `check-modularity.js` exit 0 — 리뷰어가 직접 재실행해 확인.

## 검증한 것 vs 가정한 것

**직접 검증**: diff 전문, 변경·주변 소스 전문, 테스트 파일·스텁·헬퍼, 호출 경로, 모듈러티 재실행, 보고서가 인용한 테스트 행 번호(42/46/70/73) 일치, 커밋 구성(테스트→수정→보고서).

**가정(레인 보고서 인용)**: 실행 카운트(red `EXECUTED=3 RESULT=fail` 2회, green `EXECUTED=3 RESULT=pass`, 전체 `EXECUTED=65 RESULT=pass`). 리뷰어의 재실행은 운영 중단 지시로 관측 전에 중단했다. `/tmp/shiftfix-ui-sheet-refusal.png`는 열어보지 못했다. 전체 `local-build.sh` 미실행은 레인 보고서가 한계로 명시했다. 소스·테스트·보고서 편집, 커밋/머지/푸시는 하지 않았다.

**결론**: 지시된 6개 항목이 모두 diff에서 확인됐고, 회귀를 고정하는 결정론적 테스트가 red→green 증거와 정합한다. **APPROVE**.

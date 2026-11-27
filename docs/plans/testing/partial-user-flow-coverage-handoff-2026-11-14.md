# 중요 사용자 흐름의 부분 검증 공백과 후속 작업

> 문서 분류: 구현 계획 / 다음 세션 인계
> 작성일: 2026-11-14
> 조사 기준: `dev/build`의 `20880bb83e03a98d83c60f7c632d161391017244`
> 상태: 테스트 보강 전. 이번 조사는 소스와 단언을 읽었으며 빌드·테스트·기기 조작은 실행하지 않았다.

## 1. 다음 세션이 먼저 알아야 할 내용

2026-11-12 조사에서 부분 검증으로 분류한 8개 흐름을 다시 조사했다.
테스트의 존재와 실행 통과는 다르다. 아래의 “기존 검증”은 **현재 소스에 있는 단언의 범위**이며,
이번 세션에서 통과를 확인했다는 뜻이 아니다.

제품 출처는 [[policies/product/service-overview]]다. 이 문서 자체도 Figma 기반 요약의 일부가
현행 구현 검증을 거치지 않았다고 명시한다. 화면 예시를 그대로 새 기능 요구로 바꾸지 않는다.
데이터 계약은 [[policies/domain/firestore-data-model-contract]],
일정 계약은 [[policies/domain/schedule-shift-rules]]을 먼저 확인한다.

| ID | 흐름 | 현재 확인한 공백 | 우선순위 |
|---|---|---|---|
| G1 | 온보딩 뒤 Guide 추가 | UI가 저장 직전에서 종료 | P1 |
| V1 | 모호한 날짜 음성 입력 | 모델 결과 주입 이후는 있으나 실제 Siri·모델·목록 연결 증거 부족 | P1 |
| S1 | Guide 일정 이동 | 단일 상대 이동 UI는 추가됨. 고정·연쇄·역방향과 알림 자동 연결은 별도 필요 | P0 |
| C1 | 두 아이 대상 Custom Todo | ViewModel의 두 ID 전달 단언만으로는 두 문서 저장·표시를 증명하지 못함 | P0 |
| R1 | 기한 지난 Todo 처리 | 조회 조건과 이미지 생성은 있으나 Reschedule에서 완료·복구하는 UI 연결 부족 | P1 |
| P1 | 진행률 화면 | 기간별 산술은 있으나 실제 탭·기간 전환·표시 수치 연결 부족 | P1 |
| U1 | Guide 구독 해제·재구독 | 재구독 테스트가 해지를 직접 patch하므로 실제 왕복 부족 | P1 |
| G2 | Guide 업그레이드 | 서버 적용 로직과 결과 읽기는 있으나 클라이언트 승인·트리거 조건 연결 부족 | P1 |

P0는 핵심 일정 무결성·사용자 데이터 손실 위험, P1은 일상 흐름 연결, P2는 운영 시점 검증이다.
번호는 테스트 이름이 아니라 이 인계 문서의 작업 ID다.
새 기기 로그인과 장기 미접속 복귀는 원래 “검증 없음” 분류였으므로 이번 8개 작업 범위에서 제외한다.

## 2. G1 — 온보딩 후 Guide 추가

**사용자 결과:** Contents에서 Guide를 고르고 자녀·기준일을 확인한 뒤 저장하면,
해당 자녀의 Todo가 Home에 나타나고 재시작 후에도 유지된다.

기존 근거:

- `parentodo-ios/ParentodoUITests/LoginUITestBase.swift:226`
  `verifyContentsGuidePreviewBoundary`: 미리보기 열기·취소·다시 열기·확인 후
  `contents-guide-assignment-save`와 닫기 버튼의 존재까지만 단언한다. Save를 누르지 않는다.
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideCreationIntegrationTests.swift:149`
  `TodoRepositoryGuideCreationEmulatorIntegrationTests.createFromGuideCreatesAndRetriesDeterministically`:
  실제 Repository 생성, 인증된 가족, 서버 문서와 Store의 authoritative Todo 반영,
  같은 구독 재시도 시 구독 1개·항목 수 유지와 필드 보존을 단언한다.
  동일 파일 앞쪽 `TodoRepositoryGuideCreationIntegrationTests`는 이름과 달리 구독 해제 Mock 테스트다.
- `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:157`:
  `saveGuide()`가 `GuideService.add`(그 안에서 `store.createFromGuide`)를 호출하고 성공 수·오류 상태를 표시한다.

**더할 것:**

1. 기존 `UserFlowUITests.testSignupOnboardingGuideThenTodoLifecycle`의 마지막 미리보기 단계를 연장한다.
2. 기존 자녀를 `contents-guide-child-<memberId>`로 고른다. 기준일이 필요한 Guide라면
   `contents-birthdate-picker`와 확인 버튼으로 입력한다. 다른 Guide/기존 Todo ID를 미리 기록한다.
3. `contents-guide-assignment-save`를 누르고 성공 확인을 닫는다.
   확인 버튼에 ID가 없으면 앱에 ID를 붙인다. 좌표나 번역 문구로 우회하지 않는다.
4. Home에서 새 Guide·자녀의 결정적 Todo ID와 제목·기간을 확인한다.
   단순히 “행 하나가 있다”로 끝내지 않는다. 기존 Guide 행도 유지돼야 한다.
5. 같은 가족으로 재실행한 뒤 같은 Todo가 한 번만 보여야 한다.

하위 테스트의 멱등성·문서 필드 단언은 유지한다. UI에는 선택→저장→표시 연결만 추가한다.
저장 오류·재시도 메시지는 `GuideSaveState`를 사용하는 기존 테스트를 먼저 확인해 중복을 피한다.

## 3. V1 — 모호한 날짜 음성 입력

**사용자 결과:** 실제 발화의 제목·기간이 손실 없이 Todo로 저장되고 Home에 나타난다.
정보가 없으면 질문하고, 로컬 대기 상태를 서버 저장 완료라고 말하지 않는다.

기존 근거:

- `parentodo-ios/ParentodoTests/Integration/SiriFuzzyCaptureIntegrationTests.swift:18`
  `intentQueuesMonthPortionThroughTheRealStore`: 실제 Store와 Firestore 로컬 operations를 읽지만
  `resolve: { ... .success(plan) }`으로 모델 결과를 주입한다. 실제 Siri 호출도 하지 않는다.
- `parentodo-ios/ParentodoTests/Integration/SiriCaptureServerWriteTests.swift:18`
  `drainProducesReceiptAndTodoDocument`: 동일 주입 이후 operation acknowledged,
  서버 receipt와 Todo의 다음 달 중순 기간·제목·family 대상을 단언한다. Home 렌더링은 다루지 않는다.
- `parentodo-ios/ParentodoTests/FuzzyCaptureDialogTests.swift:40`:
  queued/saved/failed의 결과와 문구 차이를 검증한다. 이 역시 resolver와 capture 대역을 사용한다.
- `parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:71`:
  실제 경로는 `resolvePlan` → `FuzzyTodoModelReader.read` → plan 변환 → 제출이다.
- [[research/siri/siri-capture-eval-2026-11-09]]: 발화 표가 있으나 실행 기록은 미실행이다.
  과거 빌드·고정 날짜·파서라는 표현을 현재 모델 경로와 구분해야 한다.

**더할 것:**

1. 현재 빌드·기기·Siri 언어·Apple Intelligence 준비 상태를 기록한 수동 평가표를 만든다.
   위 평가 문서의 오래된 기대 날짜와 실패 분류를 현행 모델 기준으로 갱신한다.
2. 최소 발화: 제목+다음 달 중순, 제목만 입력 후 기간 응답, 기간만 입력 후 제목 응답,
   명시적 연도, 미지원 반복 요청. 한국어·영어 Siri를 각각 기록한다.
3. 발화마다 인텐트 진입과 `model=primary/question/unsupported` 로그, operation ID,
   receipt/Todo ID, Home 제목·시작일·종료일을 연결한다. 실제 저장 경로가 탄 로그를 남긴다.
4. 온라인 저장은 acknowledged와 서버 문서를 확인한다. 오프라인은 queued 안내,
   재연결 뒤 한 번만 저장되는 것을 확인한다. 질문·미지원 경로는 Todo 생성 0건이어야 한다.
5. 모델 출력은 비결정적이므로 고정 문자열 단위 테스트만으로 정확도를 주장하지 않는다.
   하위 매핑·에러·Rules 검증은 유지하고 실제 모델과 Siri 연결 증거를 추가한다.

가능하면 실기기를 우선한다. 잠금 화면 알림 도착은 이 입력 테스트의 통과 조건과 분리한다.

## 4. S1 — Guide 일정 밀기·당기기

**이전 조사에서 바뀐 점:** “일정 편집 UI를 열지 않는다”는 판정은 이제 낡았다.
`parentodo-ios/ParentodoUITests/UserFlowUITests.swift` at 670d041a, lines 98,198은 Guide Todo의 날짜를 눌러
주 +1 → `soloRelative` 선택 → 확인 후 같은 ID·제목 유지와 날짜 문자열 변화를 단언한다.
Custom Todo는 같은 파일에서 +1일·+1주·+1개월의 합산 기간도 확인한다.

그러나 Guide UI 단언은 정확한 +7일 계산, 다른 행의 비변경, 고정·연쇄·역방향을 확인하지 않는다.

기존 하위 근거:

- `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift:202,257`:
  Mock Repository를 통한 coordinator 연결 예와 soloPinned의 optimistic 기간·pinned intent가 있다.
  따라서 “고정 모드 클라이언트 테스트 없음”이라는 과거 판정도 그대로 쓰면 안 된다.
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift:199,245`:
  실제 lifecycle 경계로 Custom Todo 한 달 이동, Guide 단일 상대 이동 누적·서버 필드·재디코딩을 검증한다.
- `parentodo-ios/ParentodoTests/Integration/GuideShiftNotificationEmulatorTests.swift:29`:
  E2E라는 이름이지만 이동 쓰기는 Mock 응답과 `fixture.merge`로 구성한다.
  coordinator 입력도 수동으로 교체한다. 실제 서버 이동→listener→앱 자동 알림 연결의 증거는 아니다.
- `parentodo-ios/ParentodoTests/Integration/ScheduleShiftCrossScenarioTests.swift:6`:
  `#expect(Bool(true))`만 있는 폐기된 불변식 기록이다. 실제 일정 검증 수에 포함하지 않는다.

**더할 것:**

1. 기존 통합 테스트를 확장해 한 가족에 target·같은 연쇄의 successor·다른 Member·다른 Guide·
   pinned·done Todo를 만든다. 대상 집합은 현행 일정 계약(SR-045, SR-060~SR-064)으로 먼저 확정한다.
2. 실제 Repository의 soloRelative/soloPinned/chain 이동을 각각 앞·뒤 방향으로 실행한다.
   정확한 기간과 intent 누적, 대상 외 행의 모든 일정 필드 불변, done·pinned 처리 계약을 단언한다.
   기존 저수준 케이스와 중복이면 새 순수 계산 테스트를 추가하지 않는다.
3. 실제 Store listener의 authoritative 상태 도달을 기다린다.
   Firestore Todo를 손으로 고친 결과를 실제 이동의 결과로 사용하지 않는다.
4. 알림 전용 통합 검증은 실제 이동 결과를 받은 앱 연결을 통해 coordinator를 갱신한다.
   이전 예약 제거, 새 identifier·날짜, 중복 0건을 확인한다.
   수동 coordinator 갱신만 썼다면 증거 범위를 그렇게 명시한다.
5. 기존 UI 흐름에서는 Guide 이동의 날짜 단언을 정확한 기대 기간으로 강화하고,
   역방향 한 단계와 대표 연쇄 선택 연결을 추가한다. 모든 조합을 UI로 옮기지 않는다.

실제 알림 도착은 MockNotificationCenter의 add 호출과 다르다.
`formal-scheduler`는 예약 불변식을, UI 단계는 선택·저장·표시 연결을 증명하며 서로 대체하지 않는다.

## 5. C1 — 두 아이 대상 Custom Todo

기존 근거:

- `parentodo-ios/ParentodoTests/NewEditPersistenceTests.swift:64`
  `saveBatchesMultipleChildren`: 자녀 2명의 ID를 직접 선택 상태에 넣고 Mock 호출 인자를 단언한다.
  실제 선택 컨트롤, 두 문서 저장, listener, Home은 거치지 않는다.
- `parentodo-ios/ParentodoTests/CustomTodoCreationSubjectPersistenceTests.swift:7`:
  Member/가족 대상 필드 전달을 Mock으로 확인한다.
- `parentodo-ios/ParentodoUITests/UserFlowUITests.swift:63,133`:
  Custom Todo 생성·편집·이동은 있지만 두 아이를 선택하지 않는다.
- `functions/test/custom-todos.test.js:24,43`:
  대상별 결정적 ID와 단일 대상·중복 대상 거부를 검증한다.
  두 아이의 실제 저장 결과를 확인하는 테스트는 아니다.
- `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoCreation.swift:10`:
  실제 경로는 operation enqueue 후 drain이다. 폼 닫힘은 서버 저장 완료의 증거가 아니다.

**더할 것:**

1. 인증된 가족과 아이 2명을 준비한 에뮬레이터 통합 테스트에서 실제 NewEditViewModel → Store →
   Repository로 저장한다. Mock payload 검증으로 끝내지 않는다.
2. operation acknowledged 후 서버 Todo가 정확히 2개인지 확인한다.
   ID가 서로 다르고 각 `subject_member_id`가 아이 1/2에 대응해야 한다.
   제목·기간·precision이 같고 `subject_kind=member`이며 Guide 소유권은 없어야 한다.
3. 같은 operation 재처리 후에도 2개여야 한다. Store의 authoritative Todo도 같은 두 ID여야 한다.
4. UI 흐름의 가족 fixture를 아이 2명으로 확장하고 실제 두 대상 컨트롤을 선택해 생성한다.
   각 아이 이름을 가진 행 2개와 Member 필터별 해당 행 1개를 확인한다.
5. 한 아이의 행 완료가 다른 아이 행을 완료하지 않는 것을 하위 통합 테스트로 확인한다.

Rules 허용·거부와 codec 필드 테스트는 유지한다.
특히 `selection`, `today`, `first_weekday`를 테스트가 손으로 재조립하지 말고 실제 encoder에서 받아야 한다.

## 6. R1 — 기한 지난 Todo를 Reschedule에서 처리

기존 근거:

- `parentodo-ios/ParentodoTests/TodoRepositoryOverdueQueryTests.swift:9,25,46`:
  `pending && window_end < today`, 종료일이 오늘인 경우 제외(SR-015), 종료일순 정렬과 인덱스 조회 모양.
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryIntegrationTests.swift:98`:
  서버 조회가 직접 시드한 overdue pending만 반환하는지 확인한다.
- `parentodo-ios/ParentodoTests/RenderTests/HomeViewExtendedRenderTests.swift:115`:
  overdue 데이터로 렌더한 이미지가 nil이 아닌지만 확인한다.
  섹션 텍스트·건수·행 위치·탭 동작의 단언은 아니다.
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycle.swift:246,285`:
  현재 날짜의 overdue 조회와 Home 필터를 적용한다.
- `parentodo-ios/Parentodo/Sources/Views/Main/HomeView+Sections.swift:73`:
  접이식 Reschedule 섹션에 완료·일정 편집 동작을 연결한다.
  헤더 ID는 `HomeViewComponents.swift:172`의 `home-reschedule-header`다.

**더할 것:**

1. 실행일 기준 어제 종료 pending 1개, 오늘 종료 pending 1개, 과거 done/archived 각 1개를 시드한다.
   과거 Todo는 기존 데이터 fixture로 넣는다. 새 일정의 과거 입력 제한(SR-080, Custom Todo는 소유자 결정 Q-01)을 해제하지 않는다.
2. 기존 UI 흐름에서 헤더 건수 1과 정확한 overdue ID를 확인하고,
   필요하면 헤더를 펴서 완료 → 수행일 저장 → 해당 섹션에서 제거를 확인한다.
3. Undo 뒤 같은 ID가 Reschedule로 돌아오고 건수가 복원돼야 한다.
   오늘 종료와 done/archived는 이 섹션에 없어야 한다.
4. 실제 lifecycle 통합 테스트에서 완료/Undo 후 status와 occurred_on 계약을 확인한다.
   기존 완료 테스트가 같은 필드를 다루면 재사용하고 UI에는 섹션 연결만 추가한다.

## 7. P1 — 진행률 화면

**사용자 결과:** Todo를 완료한 뒤 Status에서 기간을 바꾸면 전체·Member·Guide 수치가
같은 기준으로 바뀐다. 과거 일정도 오늘 수행했다고 기록하면 오늘의 완료 실적에 반영된다.

기존 근거:

- `parentodo-ios/ParentodoTests/StatusPeriodTests.swift:41,71`:
  기간별 포함 여부와 완료 비율을 단언한다.
- `parentodo-ios/ParentodoTests/StatusPeriodPastWindowCompletionTests.swift:53`:
  과거 창 Todo를 오늘 완료하면 Reschedule에서 빠지고, 이번 주 전체·Member·Guide 통계가
  1/1·100%가 되는 것을 Mock 저장 경로로 검증한다. 수행일 생략 시 원래 창 기준도 다룬다.
- `parentodo-ios/Parentodo/Sources/Views/Status/StatusView.swift:5,57,93,110`:
  기본 이번 달, Store의 퍼센트·Member 통계·전체 availableGuides의 Guide 통계를 직접 사용한다.
  별도 StatusViewModel 테스트를 이 화면 연결의 증거로 세지 않는다.
- `parentodo-ios/ParentodoTests/RenderTests/HomeRenderTests.swift:150`:
  Status 화면의 이미지 생성 테스트이며 실제 수치·칩 조작 검증과 구분한다.

**더할 것:**

1. 기존 사용자 흐름의 Todo 완료 단계 직후 `tab-status`로 이동한다.
   수행일이 이번 주인 완료 1건과 이전 기간 완료 1건을 준비해 기간 전환 전후 분자·분모·퍼센트를
   고정 기대값으로 확인한다. 현재 날짜에서 계산한 fixture를 사용한다.
2. 기간 칩 ID는 rawValue 변환으로 생성한다. 하드코딩하기 전에 실제 `StatusPeriod` 값을 확인한다.
   진행률·통계 행에 조회용 ID가 없으면 앱에 추가한다.
   Member 행 수는 가족 인원수가 아니라 **통계 대상 Todo의 그룹 수**를 기준으로 기대한다.
3. Undo 후 Home뿐 아니라 Status 수치도 복구돼야 한다.
   `occurredOn`의 산술은 기존 테스트를 재사용하고 UI에서는 실제 화면 반영만 확인한다.
4. 빈 데이터 0/0, 1/3, 전부 완료를 하위 수치 테스트에서 대조한다.
   접근성 값도 표시 퍼센트와 같아야 한다.

**제품 확인이 필요한 항목:** 화면은 현재 구독하지 않은 available Guide도 0/0으로 그린다.
“활성 Guide만 표시”는 이번 조사로 확정한 요구가 아니다.
현행 계약·디자인을 확인한 뒤 계약이 불명확하면 사용자에게 결정받고 테스트를 쓴다.
이 결정을 기다리는 동안 위 수치·화면 연결 테스트는 진행할 수 있다.

## 8. U1 — Guide 구독 해제·재구독

**사용자 결과:** 구독 해제가 서버에 반영되고 Settings에서 사라지며,
같은 자녀로 다시 추가할 수 있다. 기존 Todo와 완료 기록은 현행 보존 계약을 따른다.

기존 근거:

- `parentodo-ios/ParentodoTests/FamilyDataStoreMemberMutationTests.swift:35`:
  Store의 해제 표시와 pending upgrade 제거를 Mock으로 검증한다.
  테스트 이름은 “archives active todos”이나 실제 단언은 pending/done Todo **유지**다.
  이름을 근거로 해제 시 전체 Todo를 archive하도록 바꾸면 안 된다.
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideCreationIntegrationTests.swift:9,22,39,54`:
  member 없는 요청 거부, 여러 구독의 실패 격리, stale 사후조건과 API 부재를 fake API로 검증한다.
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideResubscribeIntegrationTests.swift:16,109`:
  실제 생성 후 `ProjectionFixtureSupport.patch`로 해제 상태를 직접 만들고 재생성한다.
  구독 1개, 누락 Todo 보충, v2 버전 유지의 단언이 있다.
  앱 해제 operation의 실제 실행은 이 테스트가 증명하지 않는다.
- `parentodo-ios/Parentodo/Sources/Store/Guide/GuideService.swift:54`:
  `GuideService.eligibleChildren`이 활성 구독이 없는 자녀를 다시 고를 수 있게 하는 경계다.

**더할 것:**

1. 재구독 통합 테스트에 실제 `repo.unsubscribeGuide` 실행을 연결한다.
   해제 상태 자체를 patch하는 코드는 이 왕복 케이스에서 제거한다.
   서버의 `unsubscribed_at`, active 상태와 기존 Todo status·ID 보존을 확인한다.
2. 같은 Guide·Member를 재구독하고 구독 1개·같은 Todo 집합·완료 기록 보존을 확인한다.
   누락 Todo 보충 시나리오는 별도 fixture로 유지한다. 정상 해제가 Todo를 삭제한다고 가정하지 않는다.
3. Store와 listener까지 연결해 늦은 스냅샷이 해제한 행을 다시 노출하지 않는지 확인한다.
4. UI는 기존 흐름 끝에 Settings 해제 → 행 소멸 → Contents에서 같은 자녀 선택 가능 →
   재구독 저장 → 중복 없는 Todo 표시를 추가한다.
   Todo는 해제 때 유지될 수 있으므로 “모든 Todo가 사라졌다 재등장”을 기대하지 않는다.
5. 위 Mock 테스트 이름을 실제 보존 단언에 맞춘다. 표시 행 필터·배지는 기존 표시 함수의
   순수 테스트로 확인하고 화면 테스트에 모든 문구 조합을 넣지 않는다.

해제 전 확인 다이얼로그 추가는 별도 UX 변경이다. 현재 즉시 해제 동작을 조사 결과만으로 바꾸지 않는다.

## 9. G2 — Guide 업그레이드와 Cloud 트리거

**사용자 결과:** 승인 가능한 새 Guide 버전을 적용하면 구독·Todo가 일치하고,
재시도나 실패 후에도 혼합 버전이 사용자에게 잘못 표시되지 않는다.

기존 근거:

- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideUpgradeIntegrationTests.swift:16`:
  `approvedGuideUpgradeProjectionIsReadable`은 v2 결과를 직접 patch한 뒤 읽기·정렬·디코딩을 검증한다.
  `approveGuideUpgrade` 실행 테스트가 아니다.
- `parentodo-ios/ParentodoTests/FamilyDataStoreMemberMutationTests.swift:57`:
  Mock 승인 뒤 로컬 버전과 배지 제거를 확인한다.
- `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuideLifecycle.swift:61`:
  실제 승인 operation, 구독별 처리와 사후조건 검증이 있는 클라이언트 경계다.
- `functions/test/dmv2-emulator.integration.test.js`:
  서버 적용·재실행·제거 항목·재도입·청크 finalization의 기존 테스트가 있다.
  다음 세션은 이 파일의 관련 테스트를 재사용하고 앱 연결만 별도로 보강한다.
- `functions/src/index-notifications.js:136`:
  `guideUpdatedHandler`는 critical이고 버전이 증가할 때만 적용 함수를 호출한다.
  dev/prod 등록은 있지만, 같은 파일의 에뮬레이터 전용 등록에는 Member 트리거만 있다.
  적용 함수를 직접 호출한 테스트는 이 이벤트 경로를 증명하지 않는다.

**더할 것:**

1. 인증된 에뮬레이터 가족에 v1 구독과 승인 대상 v2 Guide를 준비한다.
   실제 `repo.approveGuideUpgrade` → operation 처리 → authoritative listener까지 연결한다.
2. 구독·Todo 버전, pending 표시 제거, 기간·대상·기존 완료/고정 intent 보존을 계약대로 단언한다.
   부분 실패, stale 뒤 재조회, 같은 요청 재시도도 실제 경계와 fake API 테스트로 나누어 확인한다.
3. Functions에서 이벤트 handler의 비critical·동일/감소 버전은 적용 0회,
   critical 증가만 적용 1회인지 검증한다. `version`/`guide_version` 입력도 다룬다.
   테스트할 최소 export/경계만 열고 새 프레임워크를 만들지 않는다.
4. 실제 이벤트 전달 검증은 로컬 Guide 트리거 등록 가능성을 먼저 확인한다.
   등록을 추가하면 자동 데이터 변경 경로가 늘어나므로 함수 호출 테스트와 구분해 리뷰한다.
   로컬 연결을 못 증명했으면 미검증으로 남긴다. 조사만으로 dev/prod에 배포하지 않는다.
5. Settings 승인 UI는 기존 흐름에 하나의 대표 단계만 추가한다.
   pending 배지가 실제로 노출되는 조건을 먼저 fixture로 증명한 뒤 승인→배지 제거→해당 Todo
   새 버전 기간 표시를 확인한다. 일정 이동 helper를 호출해 업그레이드 성공을 대신하지 않는다.

배지의 수명과 critical 자동 적용/수동 승인 관계가 계약과 다르면 이를 먼저 분리해 보고한다.
단순히 v2 결과를 시드해 승인 버튼 검증까지 했다고 쓰지 않는다.

## 10. 권장 작업 순서와 분담

1. S1·C1의 실제 저장/무결성 경계를 서로 다른 테스트 파일의 독립 작업으로 맡긴다.
2. U1 실제 왕복과 G2 승인·트리거를 보강한다. 같은 lifecycle 파일을 고칠 때는 순차 작업한다.
3. G1·R1·P1·U1 대표 단계를 **한 UI 작성자**가 기존 UserFlowUITests에 통합한다.
   아이 2명 fixture와 Todo ID를 공유하고 한 흐름의 길이·파일 예산을 확인한다.
4. V1의 실제 기기 발화는 자동 테스트와 별도 증거표로 수집한다.
5. 변경을 모은 뒤 한 번의 gate, 각 작업의 독립 리뷰와 미검증 목록을 남긴다.

UI 단계를 무조건 모두 한 번에 붙여 실행 시간을 늘리지 않는다.
하위 통합 테스트로 이미 닫은 조합을 표시 연결의 대표 단계로 줄인다.
새 테스트 이름은 구현할 때 정하고, 위 기존 Suite 이름을 신규 테스트의 존재로 오인하지 않는다.

## 11. 실행·증거 규칙

- 다음 세션 시작 시 기준 SHA와 새 HEAD 차이를 확인하고 이 문서의 공백이 이미 닫혔는지 먼저 확인한다.
- 새 worktree는 `dev/build`에서 만든다. 현재 문서 worktree는
  `/Volumes/Build/Worktrees/partial-flow-coverage-20261114`다.
- Swift 편집 전에 해당 `AGENTS.md`, `axiom-testing`, UI 변경이면 `axiom-swiftui`를 읽는다.
- 빌드 전 `df -h /`와 빌드 볼륨을 확인한다. 새 worktree의 dev plist 준비 후 xcodegen,
  functions 의존성, 에뮬레이터 포트와 디바이스 소유권을 확인한다.
- UI는 화면별 테스트 묶음을 새로 만들지 말고 기존 사용자 흐름을 확장한다.
  모든 탭은 accessibilityIdentifier를 사용한다. 없는 ID는 앱 결함으로 처리한다.
- 최종 전체 검증 진입점은 `./scripts/local-build.sh`다. 변경을 모아 컴파일·검증한다.
  UI 실행은 GUI와 녹화를 포함해야 한다. 테스트 로그·실행 개수·xcresult·녹화 경로를 기록한다.
- 표적 진단이 필요하면 `scripts/build/xcodebuild-test.sh`를 사용한다.
  선택자는 파일명이 아닌 `ParentodoTests/<실제 Suite 타입>`이며,
  `-derivedDataPath`를 인자로 전달한다. 에뮬레이터가 살아 있는지 먼저 확인한다.
  이 문서는 표적 명령이나 전체 gate를 실행한 기록이 아니다.
- 결함을 수정할 때는 같은 회귀 테스트의 수정 전 실패와 수정 후 통과를 보관한다.
  새 테스트의 실패를 곧바로 제품 결함이라고 하지 말고 fixture·인증·경로부터 구분한다.
- 하위 테스트가 Rules 거부·서버 필드·에러 매핑을 증명하면 UI 추가를 이유로 삭제하지 않는다.
- `verify-custom-todo`, `verify-todo-lifecycle`, `verify-onboarding`의 실제 적용 범위를 기록한다.
  실기기/배포 백엔드 검증이 필요한 부분을 에뮬레이터 통과로 대신하지 않는다.

## 12. 다음 세션의 완료 기록 형식

작업마다 다음 정보를 이 문서에 추가한다.

| 작업 ID | 새 단언과 기존 테스트 재사용 | 수정 파일 | 실제 실행 Suite·개수 | 결과·증거 경로 | 남은 미검증 |
|---|---|---|---|---|---|
| 예시 | 입력→저장→표시 중 새로 닫은 경계 | 실제 경로 | 실행 로그 기준 | red/green, xcresult, 녹화 | 모델·실기기 등 |

소스에 있는 테스트 수, 실행한 테스트 수, 실제 사용자 흐름 통과를 분리해서 보고한다.
독립 리뷰 후에도 위 미검증 열이 남으면 전체 흐름 검증 완료라고 쓰지 않는다.

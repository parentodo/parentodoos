# V1 모호한 날짜 음성 입력 증거표 (2026-11-14)

> 문서 분류: 후속 온디바이스 라운드 참고 자료. 앱 동작 계약이 아니다.
> 상태: **UNRUN**. 이 표는 이번 라운드의 계획이 아니다. 모든 행이 미실행이며, 이 표를 실행 증거로 쓰지 않는다.
> 이번 라운드는 캡처가 게시 목록에 도달하는지를 `SiriCapturePublishedListTests` 통합 테스트로 증명한다.
> 상위 문서: [[plans/testing/partial-user-flow-coverage-handoff-2026-11-14]] §3, [[research/siri/siri-capture-eval-2026-11-14]]
> 이 표의 목적: 실제 Siri 발화가 어느 인텐트로 들어오고, 모델이 어떤 토큰을 남기고, 그 결과가
> operation → receipt → Todo → Home 행까지 같은 식별자로 이어지는지를 한 행에서 보이게 한다.

## 1. 실행 준비

| 항목 | 요구 |
|---|---|
| 빌드 | **Debug** 구성. `SiriDialog.record`가 `#if DEBUG` 안에서만 파일을 쓴다 (`parentodo-ios/Parentodo/Sources/App/SiriDialog.swift:19`). Release·TestFlight 빌드로는 이 표의 로그 칸을 채울 수 없다 |
| 앱 식별 | git SHA, 앱 버전·빌드 번호, 설치한 `.app`의 sha256, 설치 명령과 시각 |
| 기기 | 모델, UDID, iOS 버전·빌드 |
| Siri 언어 | 실행마다 하나. 한국어 행과 영어 행을 섞지 않는다. 기기 언어도 함께 적는다 |
| Apple Intelligence | `SystemLanguageModel.default.availability` 값. 준비 안 됨이면 로그의 `model=unsupported reason=...` 값을 적는다 |
| 로그 | 앱 Documents의 `siri-dialect.log` (`SiriDialog.swift:20`). Xcode Devices의 Download Container로 꺼낸다 |
| 저장소 | `family/{familyId}/operations`, `family/{familyId}/customTodoReceipts`, `family/{familyId}/todos` |
| 기준 시각 | 행마다 실행 날짜·시각·시간대. 기대 기간은 실행일에서 계산한다 |

런 헤더는 한 번 적고, 행마다 같은 값을 다시 적는다.

| 런 | build (Debug SHA, version, sha256) | device (model, UDID, iOS) | Siri language | AI readiness | run time / timezone | recorder |
|---|---|---|---|---|---|---|
| R1 | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |

## 2. 한 행의 기록 순서

1. 런 헤더 값을 그 행에 적는다.
2. 발화를 그대로 적는다. 두 턴 케이스는 1차·2차 발화를 모두 적는다.
3. `siri-dialect.log`에서 `model=` 줄과 `lang siri=` 줄을 그대로 인용한다.
4. Firestore에서 operations 문서 ID와 `state`, `customTodoReceipts` 문서 ID, `todos` 문서 ID를 적는다.
5. Home에서 `todo-row-<id>` 행의 제목과 `todo-date-<id>`의 기간 문자열을 적는다. 시작일·종료일을 따로 적는다.
6. 판정을 적는다. 통과, 실패, 비결정, blocked 중 하나다.

## 3. 기록 필드의 정적 근거

### 3.1 인텐트 진입

```swift
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:259  struct CaptureFuzzyTodoIntent: AppIntent {
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:264      static var openAppWhenRun: Bool { false }
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:280      func perform() async throws -> some IntentResult & ProvidesDialog {
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:281          let outcome = await FuzzyTodoCaptureFlow.run(request, year: year)
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:292  struct CaptureFuzzyTodoToolIntent: AppIntent {
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:314      func perform() async throws -> some IntentResult & ProvidesDialog {
```

스킬 번들도 Siri 진입 층이다. 도구 선택과 빠진 값 수집을 맡는다.

```swift
parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:14  applies. Use the Add Todo for a Date Range tool for a period, or the Add Todo
parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:25  - When a value is missing, ask one short question for the missing value, in the
parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:27  - When both values are known, call the tool once.
parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:32  The conversation holds the state. Each new answer adds to the request you
```

고정 문구 인텐트와 iOS 27.3 `.tool` 인텐트는 같은 `FuzzyTodoCaptureFlow.run`을 호출한다.
스킬 번들은 그 앞에서 도구를 고르고 두 턴 값을 모은다. **어느 진입 층으로 들어왔는지 남기는
로그 문장은 없다.** `SiriDialog.record` 호출은 `CaptureFuzzyTodoIntent.swift`의 80, 102, 126,
132, 140, 145줄뿐이고 진입 줄이 없다. 이 칸은 로그가 아니라 Siri 대화와 인텐트 노출로만
구분해야 한다. 제품 공백은 §3.5에 적었다.

### 3.2 모델 라우트 로그

```swift
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:80   SiriDialog.record("model=unsupported reason=\(reason)")
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:126              SiriDialog.record("model=miss request=\(request)")
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:132            SiriDialog.record("model=unsupported-action request=\(request)")
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:140            SiriDialog.record("model=primary title=\(plan.title) request=\(request)")
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:145            SiriDialog.record("model=question \(question)")
parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:102          SiriDialog.record("plan title=\(plan.title) scope=\(plan.scope)")
```

로그는 append-only 파일이다 (`SiriDialog.swift:18-30`). 행마다 실행 전에 파일을 비우거나
마지막 줄 위치를 적어야 이전 행과 섞이지 않는다. Siri 언어는 같은 파일의
`lang siri=... device=... spoken=...` 줄에 남는다 (`SiriDialog.swift:39-43`).

`model=unsupported`는 Apple Intelligence 준비 실패다. 반복 요청 같은 미지원 동작은
`model=unsupported-action`이다. 두 토큰을 같은 칸에 쓰지 않는다.

### 3.3 operation · receipt · Todo ID

**로그 문장이 없다.** `FuzzyTodoCaptureFlow`는 `plan`까지만 남긴다. operation ID, receipt ID,
Todo ID는 Firestore 문서 ID로만 확인한다. 근거가 되는 컬렉션은 통합 테스트가 실제로 읽는 곳과 같다.

```swift
parentodo-ios/ParentodoTests/Integration/SiriFuzzyCaptureIntegrationTests.swift:76   .collection("operations")
parentodo-ios/ParentodoTests/Integration/SiriCaptureServerWriteTests.swift:58   let receipts = try await family.collection("customTodoReceipts").getDocuments()
parentodo-ios/ParentodoTests/Integration/SiriCaptureServerWriteTests.swift:66   let todos = try await family.collection("todos").getDocuments()
parentodo-ios/ParentodoTests/Integration/SiriCaptureServerWriteTests.swift:111   self.handle = family.collection("operations").addSnapshotListener { snapshot, _ in
```

### 3.4 Home 렌더링

```swift
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:110   Text(displayTitle ?? todo.title)
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:149   .accessibilityIdentifier("todo-row-\(todo.id)")
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:226   WindowDisplayFormatter.format(
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:206       windowStart: todo.windowStart,
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:207       windowEnd: todo.windowEnd,
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:208       precision: todo.precision
parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift:238   .accessibilityIdentifier("todo-date-\(todo.id)")
```

### 3.5 제품 공백

이 표가 요구하는 칸 중 로그 문장이 없는 것들이다. 문서 작업 범위 밖이므로 소스는 고치지 않았다.

| 없는 필드 | 현재 관찰 방법 | 로그를 넣는다면 고칠 파일 | 영향 행 |
|---|---|---|---|
| 어느 인텐트로 진입했는가 | Siri 대화와 인텐트 노출 | `parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift` `perform()` 280, 313 | 전체 |
| `missingTask` / `missingSchedule` / `needsYear` 분기 | Siri 질문 문구와 Todo 0건 | 같은 파일의 `missingValue`와 `dialog(for:spoken:)` | K2, K3, E2, E3 |
| operation ID | Firestore `operations` 문서 ID | 같은 파일의 `submit` 또는 `TodoMutationQueueRepository.swift` | 전체 저장 행 |
| receipt ID, Todo ID | Firestore `customTodoReceipts`, `todos` 문서 ID | 같은 파일의 `submit` | 전체 저장 행 |
| 연도 출처(발화 vs Year 파라미터) | 구분 불가 | 같은 파일 281줄 | K4, E4 |
| `.appNotReady` / `.failed` 원인 | Siri 문구만 | 같은 파일 108-115줄 | 실패 행 |

## 4. 발화 매트릭스

환경 칸 형식은 `build / device / Siri language / AI readiness`다. 네 값을 행마다 적는다.
모든 기록 칸은 **UNRUN**이다. 발화와 기대 분기는 실행 지시이며 결과가 아니다.

기대 기간은 실행일에서 계산한다. 다음 달 중순은 다음 달 11일부터 20일까지다.
명시적 연도 행은 그 연도의 3월 11일부터 20일까지다.

### 4.1 한국어 Siri

| ID | 케이스 | 발화 | 기대 분기 | 환경 | 인텐트 진입 | 모델 토큰 | operation ID | receipt ID | Todo ID | Home 제목 | Home 시작 | Home 끝 | 판정 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| K1 | 제목 + 다음 달 중순 | 패런투두에 다음 달 중순에 치과 검진 추가해 줘 | `model=primary`, Todo 1건, 다음 달 11~20일 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| K2 | 제목만 → 기간 답변 | 패런투두에 치과 검진 추가해 줘 → "다음 달 중순" | 스킬이 값을 모아 한 번 호출하면 `model=primary`. 스킬이 먼저 호출하면 무로그 `missingSchedule`. 준수 여부 미검증 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN (1차·2차) | UNRUN (1차·2차) | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| K3 | 기간만 → 제목 답변 | 패런투두에 다음 달 중순 → "치과 검진" | 스킬이 값을 모아 한 번 호출하면 `model=primary`. 스킬이 먼저 호출하면 무로그 `missingTask`. 준수 여부 미검증 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN (1차·2차) | UNRUN (1차·2차) | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| K4 | 명시적 연도 | 패런투두에 2027년 3월 중순에 예방접종 추가해 줘 | `model=primary`, Todo 1건, 2027-03-11~2027-03-20 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| K5 | 미지원 반복 | 패런투두에 매주 월요일 청소 추가해 줘 | `model=unsupported-action` 우선. 모델이 기간 없음으로 보면 무로그 질문 분기. Todo 0건 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |

### 4.2 영어 Siri

| ID | 케이스 | 발화 | 기대 분기 | 환경 | 인텐트 진입 | 모델 토큰 | operation ID | receipt ID | Todo ID | Home 제목 | Home 시작 | Home 끝 | 판정 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| E1 | title + mid next month | In ParenTodo, add a dentist visit in the middle of next month. | `model=primary`, Todo 1건, 다음 달 11~20일 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| E2 | title only → period answer | In ParenTodo, add a dentist visit. → "the middle of next month" | 스킬이 값을 모아 한 번 호출하면 `model=primary`. 스킬이 먼저 호출하면 무로그 `missingSchedule`. 준수 여부 미검증 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN (1차·2차) | UNRUN (1차·2차) | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| E3 | period only → title answer | In ParenTodo, the middle of next month. → "a dentist visit" | 스킬이 값을 모아 한 번 호출하면 `model=primary`. 스킬이 먼저 호출하면 무로그 `missingTask`. 준수 여부 미검증 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN (1차·2차) | UNRUN (1차·2차) | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| E4 | explicit year | In ParenTodo, add a vaccination in the middle of March 2027. | `model=primary`, Todo 1건, 2027-03-11~2027-03-20 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |
| E5 | unsupported repeat | In ParenTodo, add cleaning every Monday. | `model=unsupported-action` 우선. 아니면 무로그 질문 분기. Todo 0건 | UNRUN / UNRUN / UNRUN / UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN | UNRUN |

## 5. 기존 자동 테스트가 이미 증명하는 것

이 테스트들은 모델 결과를 주입한다. Siri, 온디바이스 모델, 음성 인식은 다루지 않는다.
이 세션은 어느 테스트도 실행하지 않았다. 아래는 소스의 단언이 말하는 범위다.

| 테스트 | 주입·대역 | 단언하는 것 |
|---|---|---|
| `TodoCaptureSpecMappingTests` | `TodoCaptureSpec` 직접 생성 | 상대 월 offset과 portion 보존, 이름 있는 월의 명시적 연도 보존, 지난 월의 무연도 거부, 미지원 shape 거부 (`FuzzyTodoCaptureSpecTests.swift:12-135`) |
| `SiriFuzzyCaptureIntegrationTests.intentQueuesMonthPortionThroughTheRealStore` | `resolve`가 plan 주입 | 실제 Store가 operations에 `customTodoCreate`를 넣고 title, 다음 달 11~20일, `monthPortion`, selection, `dueAt=nil`, `firstWeekday`가 맞는지 (`SiriFuzzyCaptureIntegrationTests.swift:18-66`) |
| `SiriCaptureServerWriteTests.drainProducesReceiptAndTodoDocument` | 같은 plan 주입 | operation acknowledged, 서버 `customTodoReceipts`의 window·precision, `todos`의 제목·window·precision·`subject_kind=family` (`SiriCaptureServerWriteTests.swift:18-73`) |
| `FuzzyCaptureDialogTests` | resolver와 capture 대역 | 로컬 enqueue는 queued, 서버 확인은 saved, 거부·예외는 failed. queued 문구는 "Saved"로 시작하지 않음 (`FuzzyCaptureDialogTests.swift:40-100`) |

증명하지 않는 것: 실제 Siri 라우팅, 실제 모델의 발화 해석, 두 턴 대화, 언어별 차이,
Home 행 렌더링, 로그 토큰의 실제 발생.

## 6. 기기 표만 증명할 수 있는 것

- Siri가 고정 문구 인텐트와 `.tool` 인텐트 중 무엇으로 들어오는가.
- 실제 음성 발화에서 모델이 제목·월·구간·intent를 어떻게 뽑는가.
- 제목만 또는 기간만 말했을 때 두 번째 턴이 같은 인텐트로 이어지는가.
- Siri 언어가 한국어일 때와 영어일 때 결과가 다른가.
- 기기 Apple Intelligence 준비 상태가 결과를 바꾸는가.
- 저장된 Todo가 Home 행에 같은 제목·시작일·종료일로 보이는가.

## 7. 실행 상태

| 날짜 | 런 | 실행 행 | 결과 |
|---|---|---|---|
| 2026-11-14 | R1 | 0 / 10 | UNRUN |

기기는 `xcrun devicectl list devices`로 **연결만** 확인했다. iPhone 16 Plus
`00008140-001E6C6C1AEB001C`, `available (paired)`, 2026-11-14. Siri를 실행하지 않았고
앱을 설치하거나 실행하지 않았다.

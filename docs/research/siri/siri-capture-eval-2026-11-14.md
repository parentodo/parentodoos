# Siri 모호한 날짜 Todo 캡처 평가 (2026-11-14)

> 문서 분류: 평가 데이터셋. 앱 동작 계약이 아니다.
> 상태: 미실행. 이 문서는 발화 세트와 기록 필드만 정한다. 이 세션은 빌드·시뮬레이터·기기 조작을 실행하지 않았다.
> 대체 대상: [[research/siri/siri-capture-eval-2026-11-09]]. 그 표의 파서 기대값과 고정 날짜는 현행 코드에 없다.
> 참고 표(후속 온디바이스 라운드): [[plans/testing/2026-11-14-V1-evidence-table]]

## 1. 2026-11-09 표에서 버린 것

| 버린 항목 | 이유 | 현행 근거 |
|---|---|---|
| "파서가 발화를 못 읽음" 실패 분류 | 발화 해석은 온디바이스 Foundation Models가 한다. 문자열 파서 경로가 없다 | `parentodo-ios/Parentodo/Sources/App/FuzzyTodoModelReader.swift:44` |
| 고정 기대 날짜 `2026-12-11 ~ 2026-12-20` | 실행일 기준으로 계산해야 한다. 표를 쓴 날의 다음 달이 아니다 | `parentodo-ios/Parentodo/Sources/Models/FuzzyTodoCaptureSpec.swift:79` |
| "스킬이 발화를 해석한다"는 기대 | 스킬은 도구 선택과 값 수집·대화 상태를 맡는다. 발화 해석은 앱의 온디바이스 모델이 한다. 스킬 번들은 현행 코드에 있다 | `parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:14-32`, `parentodo-ios/project.yml:38` |
| "저장 인텐트도 `openAppWhenRun = true`" | 지금은 `false`다. 앱이 열리는 것을 성공 신호로 쓰지 않는다 | `parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:264` |
| "앱만 열리고 질문이 없음"을 목표 증상으로 둠 | 앱을 열지 않으므로 이 증상 자체가 재현되지 않는다. 판정은 로그와 저장 문서로 한다 | 같은 줄 |

## 2. 현재 경로

```
Siri
 ├─ fuzzy-period-capture 스킬         도구 선택, 빠진 값 질문, 대화 상태 유지
 ├─ CaptureFuzzyTodoIntent            고정 문구, Year 파라미터로 재질문
 └─ CaptureFuzzyTodoToolIntent        iOS 27.3+, .tool
        ↓
FuzzyTodoCaptureFlow.run
        ↓ Apple Intelligence 준비 확인
FuzzyTodoModelReader.read             온디바이스 LanguageModelSession
        ↓ TodoCaptureSpec (title, scope, question, intent)
TodoCaptureSpecMapping.plan           상대 월 / 이름 있는 월 / 주
        ↓ FuzzyTodoCapturePlan
FamilyDataStore.createCustomTodos     operations 큐
        ↓
서버 receipt + Todo                   Home 행
```

인텐트 진입은 `CaptureFuzzyTodoIntent.swift:259`(고정 문구)와 `:291`(`.tool`)이다.
실행 본문은 `:280`과 `:313`에서 같은 `FuzzyTodoCaptureFlow.run`을 호출한다.
모델 리더는 iOS 26.0 이상에서만 동작하고, 모델이 없으면 `nil`을 돌려준다
(`FuzzyTodoModelReader.swift:44-45`).

스킬 번들은 Siri 쪽에서 도구를 고르고 빠진 값을 묻는다. "When a value is missing, ask one
short question ... call the tool once"와 "The conversation holds the state"가 그 계약이다
(`parentodo-ios/Parentodo/Resources/Skills.skillsbundle/Skills/fuzzy-period-capture/SKILL.md:25-33`).
앱은 완성된 요청 한 번을 받는다고 가정하지만, 스킬이 먼저 도구를 호출하면 앱의 고정 질문이 나온다.
그래서 두 턴 행은 스킬 계약이 실제로 지켜지는지를 본다.

앱 수준의 질문은 두 곳에서 나온다. 모델이 `question`을 채우면 그 문장을 그대로 쓴다
(`CaptureFuzzyTodoIntent.swift:143-146`). 모델이 빈 질문을 주면 `missingValue`가 값을 가리고
(`:164-168`), `dialog(for:)`의 고정 문구가 나온다 (`:184-199`). 앱이 대화를 잇는 경로는
연도 하나뿐이다 (`:282-284`). 제목이나 기간을 되묻는 앱 다이얼로그는 인텐트를 끝낸다.
두 턴으로 나눈 발화가 실제로 완성되는지는 이 표가 기기에서 관찰할 항목이다.

## 3. 행마다 기록할 환경

각 행은 아래 값을 자기 행에 적는다. 런 하나로 묶어도 행마다 다시 적는다.

| 필드 | 기록할 값 | 이유 |
|---|---|---|
| build | **Debug** 구성, git SHA, 앱 버전·빌드 번호, `.app` sha256, 설치 명령과 시각 | `SiriDialog.record`가 `#if DEBUG` 안에서만 쓴다. Release/TestFlight 빌드는 로그 증거를 만들 수 없다 (`SiriDialog.swift:19`) |
| device | 기기 모델, UDID, iOS 버전·빌드 | 모델 가용성과 Siri AI 요구 기기가 다르다 |
| Siri language | 로그의 `lang siri=...`, 기기 언어 | 한국어와 영어는 별도 행이다. 기기 언어와 Siri 언어가 같아야 Siri AI 요구를 만족한다 |
| Apple Intelligence readiness | `SystemLanguageModel.default.availability` 결과, 준비 안 됨이면 `model=unsupported reason=...` 값 | 준비 실패를 모델 해석 실패로 오분류하지 않는다 |
| run time | 날짜, 시각, 시간대 | 기대 기간이 실행일 기준이다 |

빌드 sha256은 설치한 `.app` 번들을 대상으로 잰다. 로그 파일은 앱 Documents의
`siri-dialect.log`다 (`SiriDialog.swift:20`).

## 4. 판정 규칙

1. 로그 순서를 그대로 읽는다. `model=...` 줄이 먼저, `plan ...` 줄이 다음, `lang ...` 줄이 마지막이다.
   `model=` 줄이 하나도 없으면 인텐트가 실행되지 않은 것이다. 모델 실패로 분류하지 않는다.
2. 앱이 앞으로 나오는 것은 판정 신호가 아니다. `openAppWhenRun`은 `false`다.
3. 질문 행은 operation 0건, receipt 0건, Todo 0건이어야 한다.
4. 미지원 행은 Todo 0건이어야 한다. 질문 문구만으로 저장 성공을 판정하지 않는다.
5. 저장 행은 Home 행의 제목·시작일·종료일을 직접 읽는다. Siri 응답 문장은 근거가 아니다.
6. 같은 행을 두 번 실행한다. 두 실행이 다르면 그 행은 **비결정**이며 통과로 세지 않는다.
7. `model=primary`인데 저장이 없으면 모델 문제가 아니라 큐·인증·렌더 문제다. 실패 분류를 나눈다.

## 5. 모델 라우트 토큰

| 토큰 | 의미 | 출처 |
|---|---|---|
| `model=primary title=...` | 모델이 제목과 기간을 모두 냈다 | `CaptureFuzzyTodoIntent.swift:140` |
| `model=question <문장>` | 모델이 질문을 냈다. 저장하지 않는다 | `:145` |
| `model=unsupported-action` | 모델이 이 동작을 지원하지 않는다고 판정했다 | `:132` |
| `model=unsupported reason=...` | Apple Intelligence가 준비되지 않았다 | `:80` |
| `model=miss` | 모델이 구조화 결과를 내지 못했다 | `:126` |

`model=unsupported`는 준비 상태 토큰이고, 반복 요청 같은 미지원 동작은
`model=unsupported-action`이다. 두 토큰을 같은 칸에 쓰지 않는다.

고정 질문 분기(`missingTask`, `missingSchedule`, `needsYear`)는 로그를 남기지 않는다.
이 행들은 `model=` 줄이 없을 수 있고, 그때는 Siri 대화 문구와 operation 0건으로 판정한다.
로그 공백은 [[plans/testing/2026-11-14-V1-evidence-table]] §3에 제품 공백으로 적었다.

## 6. 실패 분류

| 관찰 | 분류 | 다음 조치 |
|---|---|---|
| 로그 파일이 비었거나 `model=` 줄 없음 | 인텐트 미진입 또는 Debug 빌드 아님 | 빌드 구성과 Siri 라우팅을 먼저 확인한다 |
| `model=unsupported reason=...` | Apple Intelligence 준비 실패 | 기기 설정과 모델 상태를 기록하고 그 행을 blocked로 둔다 |
| `model=miss` | 모델이 구조화 결과를 못 냄 | 발화를 바꾸지 말고 같은 발화를 한 번 더 실행해 비결정 여부를 본다 |
| `model=unsupported-action` | 모델이 동작을 거부 | 미지원 행이면 정상이다. 지원 행이면 발화를 기록한다 |
| `model=question` 뒤 저장 없음 | 질문 분기 | 질문 문장과 Todo 0건을 기록한다. 실패가 아니다 |
| `model=primary` 뒤 operation 없음 | 큐·인증·제출 실패 | 로그인 상태와 operations 컬렉션을 확인한다 |
| operation acknowledged 뒤 Home 행 없음 | Store 반영 또는 렌더 문제 | receipt·Todo 문서와 Home 필터를 나눠 확인한다 |
| 같은 발화가 매번 다름 | 비결정 | 통과로 세지 않고 그 행을 비결정으로 남긴다 |

## 7. 실행 기록

| 날짜 | build | device | 실행 행 | 비고 |
|---|---|---|---|---|
| 2026-11-14 | 없음 | iPhone 16 Plus, `00008140-001E6C6C1AEB001C` | 0 | 기기 연결만 확인했다. Siri를 실행하지 않았다 |

기기 확인은 `xcrun devicectl list devices`의 `available (paired)` 한 줄이다.
이 세션은 Siri 발화, 앱 설치, 앱 실행을 하지 않았다.

## 8. 이 문서가 주장하지 않는 것

- 어떤 행의 통과·실패도 주장하지 않는다.
- 모델이 날짜를 정확히 해석한다고 주장하지 않는다.
- Siri가 어느 인텐트를 고른다고 주장하지 않는다. 그 값은 표의 "인텐트 진입" 칸에 기록한다.
- 자동 테스트가 이미 증명한 범위는 [[plans/testing/2026-11-14-V1-evidence-table]] §5에 따로 적었다.

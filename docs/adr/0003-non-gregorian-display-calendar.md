# ADR-0003: 비그레고리력 기기에서도 날짜는 그레고리력으로 보여 준다

- 상태: 채택 (2026-11-15, parent session 결정)
- 날짜: 2026-11-15
- 관련: fuzzy date thermo review F2, 브랜치 `fix/fuzzy-f2-gregorian-selection`
- 현재 규칙: [[policies/domain/schedule-shift-rules]] SR-004(표시), SR-002(산술)

## 배경

Todo 기간(`window_start`/`window_end`)과 `selection.year/month/day`는 그레고리력이다. 서버도 그레고리력 UTC로 계산한다. F2 수정으로 New Todo 시트의 월 칩, 미리보기, 저장, 수정 prefill, 학교 Guide 입학 연도가 기기 달력과 상관없이 그레고리력을 쓴다. 이 부분은 데이터 계약이라 결정할 거리가 아니다.

남은 질문은 **표시**다. 기기 달력이 태국 불기, 일본 연호, 이슬람력, 히브리력, 페르시아력, 중국력일 때 사용자에게 어떤 달력으로 보여 줄까.

F2 수정 직후, 이 결정 전의 동작:

| 화면 | 불기(th_TH) | 일본 연호 | 이슬람력 |
|---|---|---|---|
| 월 칩 라벨 (`DateChipCategory.displayName`) | 그레고리력과 같은 월 이름 (월 경계가 같음) | 같음 | **이슬람력 월 이름**. 그레고리력 11월 칩이 "جمادى الأولى"이고, 12개 칩 중 두 칩이 같은 이름이다 |
| 시트 헤더 (`headerMonthFormatter` "MMM", "Md") | 월은 같고 연도는 표시하지 않음 | 같음 | **이슬람력 월 이름과 일자** (칩, 헤더, 저장 기간이 서로 다른 달) |
| 날짜 선택기 (`DatePicker`) | 기기 달력 | 기기 달력 | 이슬람력으로 표시되고, 범위는 그레고리력 한 달 |
| 목록 연도 접두사 (`WindowDisplayFormatter`) | 그레고리력 숫자 ("2027. ") | 같음 | 같음 |
| Guide 입학 연도 (`GuideDetailView`) | 그레고리력 숫자 (2031) | 같음 | 같음 |
| Guide 입학 월 이름 (`GuideDetailView`) | 그레고리력과 같은 월 이름 | 같음 | **이슬람력 월 이름** ("2030 Jumada II", 1월과 12월이 모두 "Ramadan") |
| 목록 정확한 날짜, 홈 날짜 라벨, Siri 날짜 | 불기 연도 ("5/3/2570") | 연호 연도 | **이슬람력 날짜** ("9/26/1448 AH") |

히브리력(칩 "Heshvan"), 페르시아력("Aban"), 중국력("Mo9", "Mo7"이 빠짐)도 이슬람력과 같다. 불기와 일본 연호는 월 경계가 그레고리력과 같아서 연도 숫자만 다르다. 이슬람력, 히브리력, 페르시아력, 중국력은 월 경계가 달라서 칩, 헤더, 저장 기간이 서로 다른 달을 가리킨다.

같은 원인으로 상태 탭의 This Year, This Month, This Week 필터(`FamilyDataStore.filteredTodos`)가 기기 달력 연도("2569", "0008")로 그레고리력 저장 날짜를 찾아 항상 비어 있었다. 온보딩은 그레고리력으로 쓴 아이 생일 문자열("2024/03/05")을 기기 달력으로 다시 읽어 불기 1481년, 일본 4042년, 이슬람력 2585년 날짜로 저장했다. 이 둘은 표시가 아니라 데이터 오류라서 결정 없이 고친다.

## 선택지

1. **표시도 그레고리력으로 통일한다.** 헤더 포매터와 `DatePicker`에 `Calendar.gregorian(matching: .current)`를 쓴다. 칩, 헤더, 선택기, 목록이 모두 같은 달을 가리킨다. 이슬람력 사용자는 앱 안에서 자기 달력을 볼 수 없다.
2. **연도만 기기 달력으로 보여 준다.** 불기 사용자에게 "2570. 1월"처럼 연도를 기기 달력 숫자로 바꿔 보여 준다. 월 경계가 같은 불기와 일본 연호에서만 의미가 있고, 이슬람력에는 1번이 필요하다.
3. **기기 달력의 월 단위로 퍼지 기간을 정한다.** "이슬람력 6월" 같은 칩을 둔다. 서버 계약(`selection`)과 저장된 그레고리력 기간, 다른 모든 클라이언트 로직을 바꿔야 한다.

## 결정

**1번을 채택한다.** 모든 기기 달력에서 앱의 날짜 표시를 기기 로캘과 시간대를 쓴 그레고리력으로 보여 준다. 월 이름은 기기 언어로 쓴다(예: 아랍어 "نوفمبر").

근거:
- 저장 데이터와 서버가 그레고리력이다.
- Siri 경로(`CaptureFuzzyTodoIntent.captureCalendar`)가 이미 같은 방식이다.
- 칩, 헤더, 선택기, 목록이 같은 달을 가리키는 가장 작은 변경이다. 저장 데이터는 바뀌지 않는다.

구현: 모든 표시가 기기 달력의 그레고리력 사본(`Calendar.gregorian(matching:)`)으로 포맷한다.

- New Todo 시트: 헤더 포매터, 월 칩 라벨(`DateChipCategory.displayName(in:)`), `DatePicker`(`.environment(\.calendar, viewModel.calendar)`)가 시트의 그레고리력을 쓴다.
- Guide: 입학 월 이름(`Calendar.gregorianMonthName(_:)`)과 아이 생일 표시(`GuideChildSelectionView.formatDate`).
- 목록 정확한 날짜(`WindowDisplayFormatter.formatExactDate`), 홈 날짜 라벨(`TimeCategory.dateLabelFormatter`), Siri 날짜(`SiriDialog.spokenDate`).

테스트: `NewEditNonGregorianCalendarTests`, `GregorianDisplayCalendarTests`, `StatusPeriodDeviceCalendarTests`, `OnboardingBirthdayCalendarTests`.

## 보류한 대안

- 2번(연도만 기기 달력)과 3번(기기 달력 월 단위 퍼지 기간)은 채택하지 않는다.
- 기기 달력으로 날짜를 보여 주는 현지화는 나중에 별도 i18n 결정으로 다룬다. 그때도 저장 형식과 `selection` 계약은 그레고리력으로 둔다.

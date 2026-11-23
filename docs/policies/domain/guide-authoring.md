# Guide JSON 작성 가이드

> 최종 업데이트: 2026-10-26
> 대상: 가이드 콘텐츠 작성자 (개발자 + 기획자)
> 2026-11-02 `53bec87` 정적 확인: 날짜 종료값, 학제 fallback, 알림 분류만 아래 코드와 대조했다. 나머지 스키마와 UI 표시 결과는 전수 검증하지 않았다. [이전 원문](../../archive/superseded/2026-11-02/policies/domain/guide-authoring.md)은 역사 기록이다.

---

## 개요

Guide는 "특정 시점에 부모가 해야 할 일"을 정의하는 JSON 파일이다. 각 Guide는 **기준일(anchor)**로부터의 **상대 거리(distance)**와 **표시 구간(window)**으로 일정을 표현한다.

핵심 원리: **의도(ScheduleRule)와 결과(ResolvedWindow)의 분리**

- 의도: "입학 후 2년 7개월째에 운동회가 있다" (JSON에 기록)
- 결과: 시작이 2029년 10월 1일이고 `window_duration`이 `{ "month": 1 }`이면 계산된 `windowEnd`는 2029년 11월 1일이다. 종료일의 UI 포괄 여부는 확인하지 않았다.

기준일이 바뀌면 의도는 그대로, 결과만 재계산된다.

---

## 파일 위치 및 네이밍

현재 `Resources/guides/`에는 Guide JSON 파일이 20개 있으며, `GuideLoader`의 번들 파일명 목록에도 20개가 등록되어 있다. `loadAll()`은 이 목록을 기기 지역으로 필터링해 로드하며, `us_ca_grade_8.json`도 등록 대상이다.

```
parentodo-ios/Parentodo/Resources/guides/
├── kr_birth_preparation.json
├── kr_grade3_events.json
├── jp_middle_school_1.json
├── jp_high_school_2.json
├── us_ca_baby_first_year.json
├── us_ca_back_to_school.json
├── us_ca_childcare_hunt.json
├── us_ca_grade_8.json                 # GuideLoader 등록
├── us_ca_kindergarten_launch.json
├── us_ca_summer_coverage.json
├── us_ny_baby_first_year.json
├── us_ny_back_to_school.json
├── us_ny_childcare_hunt.json
├── us_ny_kindergarten_launch.json
├── us_ny_summer_coverage.json
├── us_tx_baby_first_year.json
├── us_tx_back_to_school.json
├── us_tx_childcare_hunt.json
├── us_tx_kindergarten_launch.json
└── us_tx_summer_coverage.json
```

**네이밍 규칙**: `{국가코드}_{카테고리}_{세부}.json`

| 접두사 | 국가 |
|--------|------|
| `kr_`  | 한국 |
| `jp_`  | 일본 |
| `us_`  | 미국 (주 코드 포함: `us_ca_`) |

새 파일 추가 후 반드시 `GuideLoader`의 번들 Guide 파일명 목록에 파일명을 등록해야 한다.
→ [KoreanTemplates.swift](../../../parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift)

---

## JSON 스키마

### 최상위 구조

```json
{
  "id": "kr_grade3_events",
  "anchor_type": "school_entry_date",
  "school_system": {
    "entry_month": 3,
    "entry_day": 1,
    "birth_year_offset": 7
  },
  "title": "Elementary Grade 3 (Korea)",
  "subtitle": "Major events for 3rd grade",
  "icon": "🏫",
  "items": [ ... ]
}
```

| 필드 | 타입 | 필수 | 설명 |
|------|------|------|------|
| `id` | string | ✅ | 고유 식별자. 파일명과 동일하게 |
| `anchor_type` | string | ✅ | 기준일 유형 (아래 참조) |
| `school_system` | object\|null | 선택 | `school_entry_date`에 사용. `null` 또는 누락이면 한국 초등(3월 1일, 출생연도 +7) 기본값 적용 |
| `title` | string | ✅ | 기본/폴백 가이드 제목. 현재 번들 Guide는 영어 기본값을 사용한다. |
| `subtitle` | string | ✅ | 기본/폴백 가이드 부제목 |
| `localized_title` | object\|null | 권장 | 언어별 표시 제목 맵. `Guide.localizedTitle`로 디코딩된다. |
| `localized_subtitle` | object\|null | 권장 | 언어별 표시 부제목 맵. `Guide.localizedSubtitle`로 디코딩된다. |
| `icon` | string | ✅ | 이모지 아이콘 |
| `items` | array | ✅ | 할 일 항목 배열 |

### 표시 언어 필드

앱은 `LocalizedTextResolver`를 통해 `localized_title` / `localized_subtitle`에서 현재 `Locale`에 맞는 값을 찾고, 없으면 `title` / `subtitle`로 fallback한다. 후보 순서는 언어-스크립트-지역(`zh-Hant-TW`) → 언어-지역(`ko-KR`, `ja-JP`) → 언어-스크립트(`zh-Hant`) → 언어(`ko`, `ja`) → 영어(`en`) → 기본 문자열이다.

현재 번들 기준 및 작성 규약:

- 현재 번들 20개 Guide와 163개 item은 Guide/Item 표시 맵에 최소 `en`, `ko`, `ja`를 포함한다.
- 새로 추가하거나 수정하는 미국 주별 시장 Guide(`us_ca_*`, `us_tx_*`, `us_ny_*`)는 `en`, `es`, `zh`, `zh-Hant`, `vi`, `ko`, `tl`, `ja`를 포함해야 한다. 단, 현재 `us_ca_grade_8`은 이 확장 키가 없어 현지화 보완이 확인 필요 상태다.
- `title`, `subtitle`, item `title`은 호환성용 fallback으로 계속 필수다.

```json
{
  "title": "Baby First Year Admin & Health (California)",
  "subtitle": "Health visits, records, insurance, and care setup for the first year",
  "localized_title": {
    "en": "Baby First Year Admin & Health (California)",
    "ko": "아기 첫해 행정·건강 준비 (캘리포니아)",
    "ja": "赤ちゃんの1年目の手続きと健康（カリフォルニア）"
  },
  "localized_subtitle": {
    "en": "Health visits, records, insurance, and care setup for the first year",
    "ko": "첫해 건강검진, 기록, 보험, 돌봄 준비",
    "ja": "1年目の健診、記録、保険、ケア準備"
  }
}
```

### anchor_type — 기준일 유형

| 값 | 의미 | 사용 예 |
|----|------|---------|
| `birth_date` | 아이의 생년월일 | 기념일, 예방접종 |
| `due_date` | 출산예정일 | 출산 준비물 |
| `school_entry_date` | 입학일 | 학교 행사 |
| `wedding_date` | 결혼일 | enum과 스케줄 해석 코드에 존재하는 Phase 2 스키마 전용 anchor. 현재 번들 Guide 및 자녀 대상 적용 로직에서 사용할 수 있는 기능으로 간주하지 않는다. |

`wedding_date`는 `AnchorType`/스케줄 해석에만 정의된 스키마 전용 값이다. `Guide.isApplicable`은 이 유형을 자녀에게 적용하지 않으며 현재 번들에도 없다.

### school_system — 학제 정보

`anchor_type`이 `school_entry_date`일 때 학제 명시를 권장한다. `ScheduleResolver.resolveAnchorDate`는 `schoolSystem`이 nil이면 한국 초등 기본값을 사용한다. 다른 호출 경로의 fallback은 확인하지 않았다. 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift`.

```json
{
  "entry_month": 4,
  "entry_day": 1,
  "birth_year_offset": 13
}
```

| 필드 | 의미 | 예시 |
|------|------|------|
| `entry_month` | 입학월 | 한국: 3, 일본: 4, 미국: 9 |
| `entry_day` | 입학일 | 대부분 1 |
| `birth_year_offset` | 출생연도 + 이 값 = 입학연도 | 한국초등: 7, 일본중학: 13, 미국: 6 |

**입학일 계산 예시**:
- 2020년생 아이, 한국 초등: 2020 + 7 = **2027년 3월 1일** 입학
- 2020년생 아이, 일본 중학: 2020 + 13 = **2033년 4월 1일** 입학
- 2020년생 아이, 미국 CA: 2020 + 6 = **2026년 9월 1일** 입학

---

## schedule_rule — 일정 규칙 (핵심)

각 항목의 일정을 정의하는 객체. 5개 필드로 구성되며, `min_interval_from_previous`는 선택 필드다.

```json
{
  "calendar": "gregorian",
  "distance": { "year": 2, "month": 7 },
  "target": { "weekOfMonth": 2 },
  "window_duration": { "day": 7 },
  "min_interval_from_previous": null
}
```

### 1. calendar — 달력 체계

현재 실제 생성 가능한 번들 Guide Todo는 **`"gregorian"`만 사용**해야 한다. `ScheduleRule` 디코더는 아래 문자열을 `Calendar.Identifier`로 해석할 수 있지만, `TodoCreateMutationValidator.validateGuideCreate`가 Guide Todo 생성 전 `rule.calendar == .gregorian`을 강제하므로 비그레고리안 값은 현재 프로덕션 Guide 작성 대상이 아니다.

| 값 | 현재 상태 |
|----|-----------|
| `"gregorian"` | ✅ 번들 Guide Todo 생성 허용 |
| `"chinese"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"islamic"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"japanese"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"hebrew"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"persian"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"buddhist"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |
| `"iso8601"` | 디코딩만 가능, Guide Todo 생성 전 검증에서 거부 |

> 코드 근거: `ScheduleRule.calendarMap`은 여러 identifier를 디코딩하지만, `TodoCreateMutationValidator.validateGuideItemSchedule`은 "Guide Todo schedule calendar must be Gregorian." 오류로 비그레고리안 Guide Todo 생성을 막는다. 2026-09-27 점검 기준 20개 번들 Guide의 163개 item은 모두 `"gregorian"`을 사용한다.

### 2. distance — anchor로부터의 상대 거리

**가장 중요한 필드.** anchor 날짜에서 얼마나 떨어진 시점인지를 나타낸다.

사용 가능한 키:

| 키 | 의미 | 예시 |
|----|------|------|
| `year` | 연 단위 거리 | `"year": 2` → 2년 후 |
| `month` | 월 단위 거리 | `"month": 3` → 3개월 후 |
| `weekOfYear` | 주 단위 거리 | `"weekOfYear": -9` → 9주 전 |

**distance의 의미는 anchor_type에 따라 다르다:**

#### anchor_type: `school_entry_date` — 입학일 기준

distance는 **입학일로부터의 상대 거리**다.

```
입학일 = 2027년 3월 1일 (한국 초등)

distance: { "year": 0 }           → 2027-03-01 (입학년도 = 1학년)
distance: { "year": 2 }           → 2029-03-01 (입학 후 2년 = 3학년)
distance: { "year": 2, "month": 7 } → 2029-10-01 (3학년 10월 = 운동회)
distance: { "year": 0, "month": -1 } → 2027-02-01 (입학 1개월 전 = 준비)
```

> **month는 상대 거리**: `year: 2, month: 7` = 입학일에서 2년 7개월 후.
> 한국 초등은 입학월이 3월이므로, 3월 + 7개월 = **10월**이 된다.

#### anchor_type: `due_date` — 출산예정일 기준

distance는 **출산예정일로부터의 상대 거리**다. 음수 = 출산 전.

```
출산예정일 = 2027년 7월 15일

distance: { "weekOfYear": -9 }  → 출산 9주 전 (5월 중순)
distance: { "weekOfYear": -6 }  → 출산 6주 전 (6월 초)
distance: { "weekOfYear": -2 }  → 출산 2주 전 (7월 초)
distance: { "weekOfYear": 3 }   → 출산 3주 후 (8월 초)
distance: { "weekOfYear": 17 }  → 출산 17주 후 (11월 중순)
```

#### anchor_type: `birth_date` — 생년월일 기준

distance는 **생년월일로부터의 상대 거리**다.

```
생년월일 = 2020년 5월 10일

distance: { "year": 3 }  → 2023-05-10 (만 3세)
distance: { "year": 7 }  → 2027-05-10 (만 7세)
```

### 3. target — 월 내 위치 정렬 (선택)

distance로 이동한 달 안에서 **정확한 위치**를 지정한다. `null`이면 distance 계산 결과 그대로 사용.

| 키 | 의미 | 예시 |
|----|------|------|
| `day` | 특정 일자 | `"day": 15` → 해당 월 15일 |
| `weekOfMonth` | 특정 주차 | `"weekOfMonth": 2` → 해당 월 2째주 |

```json
// 10월 25일 (추수감사절)
"distance": { "year": 8, "month": 2 },
"target": { "day": 25 }

// 5월 2째주 (Field Day)
"distance": { "year": 8, "month": 8 },
"target": { "weekOfMonth": 2 }
```

> **주의**: target은 distance가 가리키는 달 안에서 forward search로 찾는다.
> distance가 이미 올바른 달을 가리키도록 설정해야 한다.

> **결정 2026-11-22**: `month`만 있는 target(`{ "month": 5 }`)은 잘못된 규칙이다. 번들 검증에서 거부한다. `weekOfMonth`의 1주차는 1일이 든 주이고, base 날이 이미 목표 주 안이면 base 날부터 시작한다([[policies/domain/schedule-shift-rules]] SR-013, SR-016).
> 코드 미반영: 번들 검증에 `{month}` 거부가 없고, 서버 `nextWeekOfMonthStart`(`functions/src/lifecycle-dates.js:69`)는 base 날이 목표 주 중간이면 다음 달로 넘어간다.

### 4. window_duration — 표시 구간 (선택)

이벤트가 표시될 **시간 범위의 길이**를 정의한다. `null`이면 정확한 하루(exact day).

#### DateComponents 기반 구간

`ScheduleResolver.resolveDateRange`는 components를 시작일에 더해 종료값을 계산한다. 종료일의 UI 포괄 여부는 확인하지 않았다. 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift`.

```json
"window_duration": { "day": 7 }      // 7일간 (약 1주)
"window_duration": { "day": 14 }     // 14일간 (약 2주)
"window_duration": { "month": 1 }    // 1개월간
```

#### 월 분할(MonthPortion) 문자열

```json
"window_duration": "early"     // 해당 월 초순 (1일~10일)
"window_duration": "mid"       // 해당 월 중순 (11일~20일)
"window_duration": "late"      // 해당 월 하순 (21일~말일)
```

#### window_duration과 Precision 매핑

| window_duration 값 | 도출되는 Precision | UI 표시 예 |
|---------------------|-------------------|------------|
| `null` | `day` | `4/7 (월)` |
| `{ "day": 7 }` | `week` | `10월 2째주` |
| `{ "day": 5 }`, `{ "day": 14 }` | `period` | `3/1부터 5일간` |
| `{ "month": 1 }` | `month` | `6월중` |
| `"early"`, `"mid"`, `"late"` | `monthPortion` | `4월 초` / `11월 말` |
| `{ "year": 1 }` | `year` | `2029년` |

> **Precision 결정 규칙**: day=7 또는 weekOfMonth/weekOfYear 키가 있으면 `week`, month 키가 있으면 `month`, year 키가 있으면 `year`, 그 외 day 값이 있으면 `period`.

> **결정 2026-11-22**: `window_duration`의 주(`weekOfYear`) 성분은 7일로 계산한다. `window_duration`에 `weekOfMonth`를 쓰면 번들 검증에서 거부한다. 2월 29일 입학일 anchor에 연·월 거리를 더할 때는 연·월을 함께 더한 뒤 말일 자르기를 한 번만 한다([[policies/domain/schedule-shift-rules]] SR-014, SR-016). 코드 미반영: 이 거부를 하는 번들 검증이 아직 없다.

### 5. min_interval_from_previous — 이전 규칙과의 최소 간격 (선택)

같은 Guide 구독의 이전 규칙 Todo와 다음 Todo 사이에 필요한 최소 간격을 `DateComponents`로 표현한다. 생략하거나 `null`이면 최소 간격 제약이 없다. 저장 시 지원되는 일정 단위는 `year`, `month`, `weekOfYear`, `day`다.

### 6. item 표시/분류 필드

각 `items[]` 항목은 다음 표시/분류 필드를 함께 가진다.

| 필드 | 타입 | 필수 | 설명 |
|------|------|------|------|
| `id` | string | ✅ | Guide 내 고유 항목 ID |
| `title` | string | ✅ | 기본/폴백 Todo 제목 |
| `localized_title` | object\|null | 권장 | 언어별 Todo 제목 맵. `GuideItem.localizedTitle`로 디코딩된다. |
| `schedule_rule` | object | ✅ | 위 일정 규칙 |
| `sort_order` | number | ✅ | 시간순 정렬 키 |
| `task_type` | string\|null | 권장 | 알림 트랙 분류용 불변 타입. 필드가 누락되면 `taskType == nil`로 Track 2(Briefing)에 분류된다. enum에 없는 raw 값은 Guide JSON 디코딩과 Firestore Todo 매핑에서 유효하지 않다. |

현재 `TaskType` 값은 `hard_legal_deadline`, `daily_recurring_habit`, `true_fuzzy_window`, `pre_event_countdown`, `annual_calendar_event`, `calendar_month_anchor`다.

Guide JSON에 현재 enum에 없는 `task_type` 문자열을 추가하지 않는다. 새 타입을 도입할 때는 Swift enum, 분류기, 저장 매핑, 테스트를 함께 변경해야 한다.

---

## 완전한 예제

### 예제 1: 출산 준비물 (due_date 기반)

```json
{
  "id": "kr_birth_preparation",
  "anchor_type": "due_date",
  "school_system": null,
  "title": "Birth Preparation",
  "subtitle": "Things to prepare before and after birth",
  "icon": "🍼",
  "items": [
    {
      "id": "kr_bp_01",
      "title": "Prepare swaddles & diapers",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "weekOfYear": -9 },
        "target": null,
        "window_duration": null
      },
      "sort_order": 1
    },
    {
      "id": "kr_bp_03",
      "title": "Pack hospital bag",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "weekOfYear": -6 },
        "target": null,
        "window_duration": null
      },
      "sort_order": 3
    }
  ]
}
```

**해석**: 출산예정일 9주 전에 "배냇저고리 & 기저귀 준비", 6주 전에 "입원 가방 싸기". `window_duration: null`이므로 정확한 날짜(precision: day)로 표시.

### 예제 2: 학교 행사 (school_entry_date 기반, 한국)

```json
{
  "id": "kr_grade3_events",
  "anchor_type": "school_entry_date",
  "school_system": {
    "entry_month": 3,
    "entry_day": 1,
    "birth_year_offset": 7
  },
  "title": "Elementary Grade 3 (Korea)",
  "subtitle": "Major events for 3rd grade",
  "icon": "🏫",
  "items": [
    {
      "id": "kr_g3_01",
      "title": "First day of school",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2 },
        "target": null,
        "window_duration": "early"
      },
      "sort_order": 1
    },
    {
      "id": "kr_g3_03",
      "title": "Spring field trip",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2, "month": 2 },
        "target": { "weekOfMonth": 2 },
        "window_duration": { "day": 7 }
      },
      "sort_order": 3
    },
    {
      "id": "kr_g3_07",
      "title": "Sports day",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2, "month": 7 },
        "target": null,
        "window_duration": { "month": 1 }
      },
      "sort_order": 7
    }
  ]
}
```

**해석** (2020년생 아이 기준, 입학일 = 2027-03-01):

| 항목 | distance 계산 | 결과 날짜 | Precision |
|------|--------------|-----------|-----------|
| 개학일 | 2027-03 + 2년 = 2029-03 | 2029-03-01~10 (초순) | monthPortion |
| 봄 소풍 | 2027-03 + 2년 2개월 = 2029-05, 2째주 | 2029-05 2째주 (7일간) | week |
| 운동회 | 2027-03 + 2년 7개월 = 2029-10 | 2029-10 한달간 | month |

### 예제 3: 미국 학교 행사 (school_entry_date, 9월 입학)

```json
{
  "id": "us_ca_grade_8",
  "anchor_type": "school_entry_date",
  "school_system": {
    "entry_month": 9,
    "entry_day": 1,
    "birth_year_offset": 6
  },
  "title": "8th Grade (California)",
  "subtitle": "Major events for 8th grade in California",
  "icon": "🇺🇸",
  "items": [
    {
      "id": "us_ca_g8_01",
      "title": "First day of school",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 8, "month": -1 },
        "target": null,
        "window_duration": "mid"
      },
      "sort_order": 1
    },
    {
      "id": "us_ca_g8_10",
      "title": "Field Day / Spring event",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 8, "month": 8 },
        "target": { "weekOfMonth": 2 },
        "window_duration": { "day": 7 }
      },
      "sort_order": 10
    }
  ]
}
```

**해석** (2020년생 아이, 입학일 = 2026-09-01):

| 항목 | distance 계산 | 결과 | Precision |
|------|--------------|------|-----------|
| 개학일 | 2026-09 + 8년 - 1개월 = 2034-08 | 2034-08 중순 | monthPortion |
| Field Day | 2026-09 + 8년 8개월 = 2035-05, 2째주 | 2035-05 2째주 (7일간) | week |

> **미국 학제 주의**: `birth_year_offset: 6`이므로 초등 1학년 입학. 8학년은 `distance.year: 8`이 아니라, 입학 후 7년 경과 시점이므로 `year: 7`이 맞을 수도 있다. 실제 학년 체계에 맞게 조정 필요.

### 예제 4: 일본 학교 행사 (school_entry_date, 4월 입학)

```json
{
  "id": "jp_middle_school_1",
  "anchor_type": "school_entry_date",
  "school_system": {
    "entry_month": 4,
    "entry_day": 1,
    "birth_year_offset": 13
  },
  "title": "Middle School 1st Year (Japan)",
  "items": [
    {
      "id": "jp_ms1_02",
      "title": "Buy school uniform & supplies",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 0, "month": -1 },
        "target": { "day": 1 },
        "window_duration": { "day": 20 }
      },
      "sort_order": 2
    },
    {
      "id": "jp_ms1_06",
      "title": "Summer break starts (夏休み)",
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 0, "month": 3 },
        "target": { "day": 20 },
        "window_duration": null
      },
      "sort_order": 6
    }
  ]
}
```

**해석** (2020년생, 입학일 = 2033-04-01):

| 항목 | distance 계산 | 결과 | Precision |
|------|--------------|------|-----------|
| 교복 구매 | 2033-04 + 0년 - 1개월 = 2033-03, 1일부터 | `windowStart` 2033-03-01, `windowEnd` 2033-03-21 | period |
| 여름방학 | 2033-04 + 0년 3개월 = 2033-07, 20일 | 2033-07-20 (정확한 날) | day |

---

## 새 가이드 추가 체크리스트

### 1. JSON 파일 작성

- [ ] `guides/` 디렉토리에 `{국가}_{카테고리}.json` 생성
- [ ] `id`가 파일명과 동일한지 확인
- [ ] `anchor_type` 설정 (`school_entry_date`에서 한국 초등 기본값을 쓰지 않으면 `school_system` 명시)
- [ ] 각 item의 `id`가 가이드 내에서 고유한지 확인
- [ ] `sort_order`가 시간순으로 정렬되어 있는지 확인
- [ ] 각 item의 `schedule_rule.calendar`가 `"gregorian"`인지 확인 (현재 Guide Todo 생성 검증은 비그레고리안 calendar를 거부)
- [ ] `target`이 `month`만 갖지 않는지, `window_duration`에 `weekOfMonth`가 없는지 확인 (결정 2026-11-22, SR-016)
- [ ] 계산되는 날짜가 1900–2100년 안인지 확인 (결정 2026-11-22, SR-008)

### 2. 코드 등록

- [ ] `GuideLoader`의 번들 Guide 파일명 목록에 파일명 추가
- [ ] `GuideLoader.prefixToRegion`에 국가 접두사 매핑 추가 (새 국가인 경우)

### 2.5. 표시 언어 검증

- [ ] Guide 최상위 `localized_title`, `localized_subtitle`에 지원 언어 키 추가
- [ ] 모든 item의 `localized_title`에 지원 언어 키 추가
- [ ] `title` / `subtitle` / item `title` fallback 값 유지
- [ ] 미국 주별 Guide인 경우 `en`, `es`, `zh`, `zh-Hant`, `vi`, `ko`, `tl`, `ja` 모두 포함

### 3. 검증

- [ ] 표준 로컬 검증 성공 확인 (`./scripts/local-build.sh`, 빠른 컴파일 확인만 필요하면 `./scripts/local-build.sh --skip-tests`)
- [ ] 앱에서 해당 가이드가 콘텐츠 탭에 표시되는지 확인
- [ ] 아이 프로필에 적용 시 날짜가 올바르게 계산되는지 확인

---

## 자주 하는 실수

### ❌ distance에 target 역할의 값을 넣는 경우

```json
// ❌ 잘못 — 10월 15일을 distance에 직접 지정
"distance": { "year": 2, "month": 10, "day": 15 }

// ✅ 올바름 — month는 상대 거리, day는 target으로 분리
"distance": { "year": 2, "month": 7 },
"target": { "day": 15 }
```

`distance.month: 7`은 입학월(3월)에서 7개월 후 = 10월을 의미한다.

### ❌ 한국 외 학제 Guide에서 school_system을 null로 둔 경우

```json
// ❌ 한국 외 학제에서 school_system이 null → 한국 초등 기본값 적용됨
{
  "anchor_type": "school_entry_date",
  "school_system": null,
  ...
}

// ✅ 명시적으로 학제 지정
{
  "anchor_type": "school_entry_date",
  "school_system": { "entry_month": 9, "entry_day": 1, "birth_year_offset": 6 },
  ...
}
```

### ❌ window_duration 문자열과 객체 혼동

```json
// ❌ 잘못 — "early"는 문자열이지 객체가 아님
"window_duration": { "early": true }

// ✅ MonthPortion은 문자열로
"window_duration": "early"

// ✅ DateComponents는 객체로
"window_duration": { "day": 10 }
```

### ❌ sort_order 중복 또는 누락

`sort_order`는 UI에서의 표시 순서를 결정한다. 시간순으로 1부터 순차 부여한다.

---

## UI 표시 포맷 (참고)

`WindowDisplayFormatter`가 precision에 따라 로케일별로 다르게 표시한다:

| Precision | 한국어 (ko) | 영어 (en) | 일본어 (ja) |
|-----------|------------|-----------|------------|
| `day` | `3/1 (토)` | `Sat, Mar 1` | `3/1 (土)` |
| `week` | `5월 2째주` | `2nd week of May` | `5月第2週` |
| `period` | `3/1부터 10일간` | `Mar 1, ~10 days` | `3/1〜10日間` |
| `month` | `6월중` | `June` | `6月頃` |
| `monthPortion` | `3월 초` | `early Mar` | `3月上旬` |
| `year` | `2029년` | `2029` | `2029` |

현재 연도와 같으면 연도를 생략한다 (예: `3/1 (토)`). 다른 연도면 접두사로 표시 (예: `2030. 3/1 (토)`).

---

## 알고리즘 요약

```
1. anchor 결정
   - birth_date → member.birthDate
   - due_date → member.birthDate (태아일 때 = 예정일)
   - school_entry_date → birthYear + birth_year_offset, entry_month/entry_day

2. base = anchor + distance
   (DateComponents 덧셈: Calendar.date(byAdding:to:))

3. start = target이 있으면 base 근처에서 forward search
   (Calendar.nextDate(after: base-1day, matching: target))

4. end = start + window_duration
   - null → end = start (exact day)
   - components → Calendar.date(byAdding:to:)
   - "early"/"mid"/"late" → 해당 월 분할 구간

5. precision = window_duration에서 도출
   - nil → day
   - "early"/"mid"/"late" → monthPortion
   - month ≥ 1 → month
   - year ≥ 1 → year
   - day == 7 또는 weekOfMonth/weekOfYear → week
   - 그 외 day > 0 → period
```

## Related
- [[archive/data-model/legacy/parentodo-master-document]]
- [[architecture/Guide]]

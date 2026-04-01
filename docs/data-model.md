# ParenTodo 데이터 모델

> Seed: [`docs/seed-firestore-data-model.yaml`](seed-firestore-data-model.yaml) 기반
> 최종 업데이트: 2026-04-01 (DateComponents 기반 v2 모델, 3자 AI 토론 반영)

## 설계 원칙

1. **authored intent와 resolved result 분리** — 템플릿이 의미한 것(ScheduleRule)과 계산 결과(ResolvedWindow)를 분리
2. **Apple Foundation Calendar 활용** — DateComponents + Calendar로 fuzzy date, 비그레고리안, 윤년/짧은달 자동 처리
3. **Fuzzy date는 구간(window)** — exact date = start==end인 window의 특수 케이스
4. **ScheduleRule은 immutable** — 유저 조정은 `user_delta_days`로만
5. **놓치지 않음 보장** — precision별 단계적 attention (단일 notify_at 아님)

---

## ER 다이어그램

```mermaid
erDiagram
    users ||..o| family : "family_id"
    users ||..o| members : "member_id"
    family ||--o{ members : "subcollection"
    family ||--o{ invites : "subcollection"
    family ||--o{ todoSets : "subcollection (planned)"
    family ||--o{ todos : "subcollection (planned)"
    todoSets ||--o{ todos : "set_id"

    users {
      string uid "Firebase Auth UID = doc ID"
      string email
      string family_id
      string member_id "연결된 members doc ID"
      string attConsentStatus "authorized|denied|notDetermined"
      string locale "en_US|ko_KR|ja_JP"
      boolean onboarded
      int first_weekday "1=일요일, 2=월요일. null=로케일 기본값 (planned)"
      string lastLoginCity
      string lastLoginCountry
      datetime lastLoginDate
      datetime signUpDate
      datetime created_at
      datetime updated_at
    }

    family {
      string family_id "doc ID"
      string created_by "uid"
      string[] user_ids
      datetime created_at
      datetime updated_at
    }

    members {
      string member_id "doc ID"
      string name
      string gender
      string role "parent|child"
      datetime birth_date "null=태아, 출생 후 실제 생일로 업데이트"
      boolean is_born "false=태아, true=출생아 (planned)"
      string user_id "null=아이, parent만 uid 있음"
      string avatar_url "planned"
      int sort_order "planned"
      int school_entry_year_override "null=자동계산, 값=부모 수동 지정 (planned)"
      datetime created_at
      datetime updated_at
    }

    invites {
      string invite_id "doc ID"
      string family_id
      string created_by "uid"
      string short_code "6자리 숫자"
      string token "doc ID와 동일"
      boolean used
      string used_by "uid"
      datetime expires_at
      datetime created_at
      datetime updated_at
    }

    todoSets {
      string set_id "doc ID (planned)"
      string template_set_id "앱 번들 식별자"
      string anchor_type "birth_date|due_date|school_entry_date"
      string[] assigned_member_ids
      datetime created_at
      datetime updated_at
    }

    todos {
      string todo_id "doc ID (planned)"
      string set_id "null=커스텀"
      string template_item_id "null=커스텀"
      string title "커스텀만"
      string assigned_member_id
      object schedule_rule "{calendar, offset, target, windowDuration} immutable, 커스텀은 null"
      int user_delta_days "유저 수동 조정 일수. 초기값 0"
      int sort_order "window_start 기준 정렬 순서. 이동 시 재계산"
      string window_start "civil date string YYYY-MM-DD"
      string window_end "civil date string YYYY-MM-DD"
      string precision "day|week|period|month|year"
      timestamp due_at "진짜 마감일. precision=day일 때만 값, fuzzy면 null"
      timestamp notify_at "planned"
      string memo
      object reminder "notify_at, timezone (planned)"
      string status "open|done|deleted"
      datetime completed_at
      datetime deleted_at
      datetime created_at
      datetime updated_at
    }
```

---

## 핵심 타입 정의

### ScheduleRule — 템플릿 규칙 (immutable, DateComponents 기반)

> 참고: [DateComponents 공식 문서](https://developer.apple.com/documentation/foundation/datecomponents)

```swift
struct ScheduleRule: Codable {
    let calendar: Calendar.Identifier   // .gregorian, .chinese, .islamic 등
    let offset: DateComponents          // anchor에서 이동 (e.g., month: -9, year: 3)
    let target: DateComponents?         // 달력 위치 정렬 (e.g., month: 11, day: 15)
    let windowDuration: DateComponents? // fuzzy 범위 (nil = exact day)
}
```

DateComponents의 nil 필드가 곧 fuzzy:

- `DateComponents(month: 10)` → "10월 어딘가"
- `DateComponents(month: 11, day: 15)` → "11월 15일 정확히"
- `DateComponents(month: 5, weekOfMonth: 2)` → "5월 2주차"

### ResolvedWindow — 계산 결과

```swift
struct ResolvedWindow {
    let windowStart: String      // civil date "YYYY-MM-DD" (timezone 무관)
    let windowEnd: String        // civil date "YYYY-MM-DD"
    let precision: Precision     // windowDuration에서 유도
    let dueAt: Date?             // precision == .day일 때만 absolute instant
}
```

### 날짜 저장 정책: civil date vs absolute instant

| 필드 | 의미 | 저장 형식 | 이유 |
| --- | --- | --- | --- |
| `window_start`, `window_end` | 사람이 인식하는 달력 날짜 | ISO string `"2029-11-15"` | timezone 이동 시 날짜 밀림 방지 |
| `due_at`, `notify_at` | 알림/마감의 절대 시각 | Firestore Timestamp (UTC) | 정확한 시각 필요 |
| `created_at`, `updated_at` | 시스템 타임스탬프 | Firestore Timestamp (UTC) | 표준 |

> Firestore 문자열 정렬은 zero-padded ISO date에서 시간순과 일치한다. 쿼리 정렬에 문제없음.

---

## 샘플 데이터

### 출산준비물 (`anchor_type: due_date`, `calendar: .gregorian`)

| todo 이름 | offset | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| 肌着・紙おむつ | `week: -9` | nil | nil | day |
| チャイルドシート | `week: -9` | nil | nil | day |
| 入院バッグ | `week: -6` | nil | nil | day |
| 哺乳瓶・消毒グッズ | `week: -6` | nil | nil | day |
| 産後パッド・退院着 | `week: -2` | nil | nil | day |
| 抱っこひも | `week: 3` | nil | nil | day |
| ベビーカー | `week: 4` | nil | nil | day |
| 離乳食用品 | `week: 17` | nil | nil | day |

### 아이 기념일 (`anchor_type: birth_date`, `calendar: .gregorian`)

| todo 이름 | offset | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| 七五三 (3세) | `year: 3` | `month:11, day:15` | nil | day |
| 七五三 (5세) | `year: 5` | `month:11, day:15` | nil | day |
| 七五三 (7세) | `year: 7` | `month:11, day:15` | nil | day |
| 초등학교 입학 | `year: 6` | `month:4, day:1` | nil | day |

### 초등3학년 행사 (`anchor_type: school_entry_date`, `calendar: .gregorian`)

> offset `year: 2` = 입학 후 2년 = 3학년.
> `Calendar.nextDate(after:matching:matchingPolicy: .nextTime)`이 year boundary 자동 처리.

| todo 이름 | offset | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| 개학일 | `year: 2` | `month:3, day:1` | `day: 10` | period |
| 학부모 상담 | `year: 2` | `month:4, day:11` | `day: 10` | period |
| 봄 소풍 | `year: 2` | `month:5, weekOfMonth:2` | `day: 7` | week |
| 수영 수업 | `year: 2` | `month:6` | `month: 1` | month |
| 여름방학 시작 | `year: 2` | `month:7, day:20` | nil | day |
| 2학기 개학 | `year: 2` | `month:9, day:1` | `day: 10` | period |
| 운동회 | `year: 2` | `month:10` | `month: 1` | month |
| 학예회 | `year: 2` | `month:11, day:21` | `day: 10` | period |
| 겨울방학 | `year: 2` | `month:12, day:21` | `day: 11` | period |
| 종업식 | `year: 2` | `month:2, day:11` | `day: 10` | period |

### 비그레고리안 예시

| todo 이름 | calendar | offset | target | windowDuration | precision |
| --- | --- | --- | --- | --- | --- |
| 추석 (음력 8/15) | `.chinese` | `year: 0` | `month:8, day:15` | nil | day |
| 설날 (음력 1/1) | `.chinese` | `year: 1` | `month:1, day:1` | `day: 3` | period |
| 라마단 시작 | `.islamic` | `year: 0` | `month:9, day:1` | `month: 1` | month |

> `Calendar(identifier: .chinese)` + `DateComponents(month:8, day:15)` → 매년 다른 그레고리안 날짜로 resolve.

---

## Q3 날짜 계산 로직 (Pseudocode)

### 0. Anchor resolver

```swift
func resolveAnchorDate(todoSet: TodoSet, member: Member) -> Date {
    switch todoSet.anchorType {
    case .birthDate:
        return member.birthDate

    case .dueDate:
        return member.birthDate   // 태아일 때 birthDate = 출산예정일

    case .schoolEntryDate:
        if let override = member.schoolEntryYearOverride {
            // 부모가 수동 지정한 입학 연도
            return DateComponents(year: override, month: 4, day: 1).date!
        } else {
            return resolveSchoolEntryDate(member.birthDate, locale: member.locale)
            // 로케일별 입학 커트오프 (일본: 4/1, 한국: 출생연도 기준)
        }
    }
}
```

### 1. resolve — 핵심 알고리즘

```swift
func resolve(anchor: Date, rule: ScheduleRule, deltaDays: Int = 0,
             firstWeekday: Int = 2) -> ResolvedWindow {
    var cal = Calendar(identifier: rule.calendar)
    cal.firstWeekday = firstWeekday  // 유저 설정: 1=일요일, 2=월요일

    // Step 1: offset 적용
    let base = cal.date(byAdding: rule.offset, to: anchor)!

    // Step 2: target 정렬 (있으면)
    let start: Date
    if let target = rule.target {
        // nextDate가 year boundary 자동 처리 (2월 target이 4월 base 이전이면 → 다음 해)
        start = cal.nextDate(after: base, matching: target, matchingPolicy: .nextTime)!
    } else {
        start = base
    }

    // Step 3: window 계산
    let end: Date
    if let dur = rule.windowDuration {
        end = cal.date(byAdding: dur, to: start)!
    } else {
        end = start  // exact day: window_start == window_end
    }

    // Step 4: user_delta_days 적용
    let adjustedStart = cal.date(byAdding: .day, value: deltaDays, to: start)!
    let adjustedEnd = cal.date(byAdding: .day, value: deltaDays, to: end)!

    // Step 5: precision 유도
    let precision = derivePrecision(windowDuration: rule.windowDuration)
    let dueAt = (precision == .day) ? adjustedStart : nil

    return ResolvedWindow(
        windowStart: adjustedStart.isoDateString,  // "YYYY-MM-DD"
        windowEnd: adjustedEnd.isoDateString,
        precision: precision,
        dueAt: dueAt
    )
}
```

> **Year boundary**: `Calendar.nextDate(after:matching:matchingPolicy: .nextTime)`이 자동 처리.
> `base = 2029-04-01`, `target = month:2` → **2030-02-01** (다음 해 2월).
> 커스텀 yearOffset 공식 불필요.
>
> **주 시작일**: `cal.firstWeekday` 설정으로 `weekOfMonth` 계산이 자동 반영.
> 같은 "5월 2주차"가 월요일 시작이면 5/5~5/11, 일요일 시작이면 5/4~5/10.
>
> **비그레고리안**: `Calendar(identifier: .chinese)` 사용 시 음력 → 양력 변환 자동.

---

### 2. 세트 → TODO 일괄 생성

```swift
func createTodosFromSet(templateSet: TemplateSet, member: Member, user: User) {
    let anchor = resolveAnchorDate(todoSet: templateSet, member: member)

    for item in templateSet.items.sorted(by: \.sortOrder) {
        let window = resolve(
            anchor: anchor,
            rule: item.scheduleRule,
            firstWeekday: user.firstWeekday ?? locale.firstWeekday
        )

        create Todo {
            setId:            todoSet.id
            templateItemId:   item.id
            assignedMemberId: member.id
            sortOrder:        item.sortOrder
            scheduleRule:     item.scheduleRule  // immutable
            userDeltaDays:    0
            windowStart:      window.windowStart
            windowEnd:        window.windowEnd
            precision:        window.precision
            dueAt:            window.dueAt
            status:           .open
        }
    }
}
```

---

### 3a. 연동 이동: `shiftWithChain(todo, deltaDays)`

```swift
func shiftWithChain(todo: Todo, deltaDays: Int) {
    let subsequent = todos
        .filter { $0.setId == todo.setId && $0.sortOrder >= todo.sortOrder }

    for t in subsequent {
        t.windowStart  = t.windowStart.addingDays(deltaDays)
        t.windowEnd    = t.windowEnd.addingDays(deltaDays)
        if t.dueAt != nil { t.dueAt! += deltaDays }
        t.userDeltaDays += deltaDays
    }
}
```

---

### 3b. 단독 이동 (순서 변경): `shiftSolo(todo, deltaDays)`

```swift
func shiftSolo(todo: Todo, newStartDate: String) {
    let anchor = resolveAnchorDate(todo)
    let original = resolve(anchor: anchor, rule: todo.scheduleRule, deltaDays: 0)

    todo.userDeltaDays = daysBetween(original.windowStart, newStartDate)
    let updated = resolve(anchor: anchor, rule: todo.scheduleRule, deltaDays: todo.userDeltaDays)

    todo.windowStart = updated.windowStart
    todo.windowEnd   = updated.windowEnd
    todo.dueAt       = updated.dueAt

    // 세트 내 모든 todo를 window_start 순으로 재정렬
    let allInSet = todos.filter { $0.setId == todo.setId }
        .sorted(by: \.windowStart)
    for (i, t) in allInSet.enumerated() {
        t.sortOrder = i + 1
    }
}
```

---

### 4. 기준일 변경 시 재계산

```swift
func recalculateOnAnchorChange(member: Member, newAnchor: Date, user: User) {
    let affected = todos.filter {
        $0.assignedMemberId == member.id && $0.status == .open
    }

    for todo in affected {
        // scheduleRule 불변, userDeltaDays 보존
        let updated = resolve(
            anchor: newAnchor,
            rule: todo.scheduleRule,
            deltaDays: todo.userDeltaDays,
            firstWeekday: user.firstWeekday ?? locale.firstWeekday
        )
        todo.windowStart = updated.windowStart
        todo.windowEnd   = updated.windowEnd
        todo.dueAt       = updated.dueAt
    }

    // sort_order 재정렬
    for set in affectedSets {
        resortByWindowStart(set)
    }
}
```

---

### 5. AttentionPolicy — "놓치지 않음" 보장

단일 `notify_at` 대신, precision별 단계적 surfacing.
정책은 precision에서 유도하므로 **todo별 저장 불필요**, 런타임 계산.

```swift
func attentionEvents(todo: Todo) -> [AttentionEvent] {
    let start = todo.windowStart
    let end   = todo.windowEnd
    let days  = daysBetween(start, end)

    if days == 0 {
        // exact day: 단일 알림
        return [.remind(at: start, priority: .high)]
    }

    // fuzzy: 단계적 escalation
    return [
        .preview(at: start.addingDays(-2),  priority: .low),    // "곧 해야 해요"
        .windowOpen(at: start,              priority: .medium),  // "이번 달/주에 해야 해요"
        .nudge(at: midpoint(start, end),    priority: .medium),  // 미완료 시 리마인더
        .closingSoon(at: end.addingDays(-2), priority: .high),   // "마감 임박"
        .overdue(at: end,                   priority: .urgent)   // "놓쳤어요"
    ]
}
```

| precision | window 예시 | preview | open | nudge | closing | overdue |
| --- | --- | --- | --- | --- | --- | --- |
| day | 11/15 ~ 11/15 | 11/13 | 11/15 | - | - | 11/16 |
| week | 5/5 ~ 5/11 | 5/3 | 5/5 | 5/8 | 5/9 | 5/12 |
| period | 3/1 ~ 3/10 | 2/27 | 3/1 | 3/5 | 3/8 | 3/11 |
| month | 10/1 ~ 10/31 | 9/29 | 10/1 | 10/16 | 10/29 | 11/1 |

---

### 6. UI에서 전후 간격 표시

```swift
// client-side 계산, Firestore에 저장하지 않음
let sorted = todos
    .filter { $0.status == .open }
    .sorted(by: \.windowStart)

for i in 1..<sorted.count {
    let gap = daysBetween(sorted[i-1].windowStart, sorted[i].windowStart)
    display(gap)  // "+2주", "+4일" etc
}
```

---

## 이전 결정 보존 사항

- `interval_from_prev`는 저장하지 않음 — client에서 `window_start` 정렬 후 계산
- `user_delta_days` 분리 원칙 유지 — scheduleRule은 immutable
- Firestore 정렬: `[window_start ASC, created_at ASC]` (동점 시 보조 키)
- `window_start`는 항상 non-null (완료 상태에서도 정렬 가능하도록)

## 참고 자료

- [DateComponents](https://developer.apple.com/documentation/foundation/datecomponents) — Apple 공식 문서
- [Calendar.Identifier](https://developer.apple.com/documentation/foundation/calendar/identifier) — 지원 달력 목록
- [DateComponents.Specification](https://developer.apple.com/documentation/foundation/datecomponents/specification) — iOS 26 Foundation Models용
- [Foundation Models](https://developer.apple.com/documentation/FoundationModels) — iOS 26 on-device AI (NLP 파싱 후보)

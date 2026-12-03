# 일정 알림의 현행 동작

> 문서 분류: 현재 구현 참조. 2026-11-03 감사 수정 소스와 사용자가 승인한 일회성 브리핑 정책을 반영한다. 실행 검증 결과와 정책을 구분한다.
> 기존 설계 원문은 [[archive/superseded/2026-11-02/policies/domain/two-track-reminder-strategy]]에 보존한다.

## 범위와 데이터 흐름

기간·이동 규칙은 [[policies/domain/schedule-shift-rules]], 구현 참조는 [[policies/domain/fuzzy-date-algorithm]]을 따른다. 이 문서는 이미 계산된 Todo의 `windowStart`, `windowEnd`, `taskType`, `status`를 알림 요청으로 바꾸는 경로를 설명한다. 개별 알림과 브리핑은 원격 서버 push가 아니라 iOS 로컬 알림이다.

> **v1 보류 (2026-12-03):** Track 1은 Guide 항목의 `taskType`이 `hard_legal_deadline` 또는 `daily_recurring_habit`일 때만 나온다. v1에는 신규 Guide Todo의 도달 경로가 없으므로 v1 신규 가족은 브리핑(Track 2) 알림만 받는다. Track 1 경로는 이미 있는 legacy Guide Todo에만 남는다. 결정 기록은 [[figma-sync/decisions/D-37-guide-parked-v1]]에 있다.

`RescheduleCoordinator.performReschedule`은 활성 Todo를 선택하고 유형 분류와 승격 판정을 수행한다. 각 스케줄러가 만든 `NotificationDescriptor`를 `SlotAllocator`에 전달한 뒤, `NotificationScheduling` 경계에서 추가·제거한다. 실제 OS 연결은 `LiveNotificationCenter`가 담당한다. descriptor 생성은 화면 표시나 잠금 화면 전달 성공과 같지 않다.

소스는 `parentodo-ios/Parentodo/Sources/` 기준이다.

This 2-track model dramatically simplifies the original 5-mode system (Fuzzy Window,
Hard Countdown, Habit Streak, Hybrid Funnel, Calendar Anchor) while preserving the
classification rules for all 6 task types defined by the app. The current bundled
Guide JSON uses 5 of those types; `daily_recurring_habit` exists in the enum,
scheduler, and tests but has no current bundled item.

## 유형 분류

## The 6 Task Types (unchanged from research)

| # | Task Type | Example Guides | Date Pattern |
|---|---|---|---|
| 1 | **True Fuzzy Window** | Vaccinations, Growth & Development | `+5 months` (range: 5–8 mo) |
| 2 | **Hard Legal Deadline** | Birth registration (+14 days), Health insurance | `+14 days` (legal penalty) |
| 3 | **Daily Recurring Habit** | Depression management (daily breathing), Postpartum recovery | `daily` recurrence |
| 4 | **Pre-Event Countdown** | Baby supplies (−9 wk), Elementary enrollment (−48 wk) | `-N weeks` before event |
| 5 | **Annual Calendar Event** | School sports day, Recitals | Fixed calendar date, yearly |
| 6 | **Calendar Month Anchor** | Randoseru purchase (−10月), Mixed offsets | Calendar-month offset |

---

## Auto-Classification Rules

Track assignment is **automatic** based on the task type field in the guide bundle
JSON. Parents never choose a track — the system classifies every todo at generation
time.

```
┌─────────────────────────────┐
│  Guide Bundle JSON          │
│  (contains task_type field) │
└──────────┬──────────────────┘
           ▼
   ┌───────────────┐
   │ Auto-Classifier│
   └───┬───────┬───┘
       │       │
       ▼       ▼
   Track 1   Track 2
  (Reminder) (Briefing)
```

### Classification Table

| Task Type | Default Track | Rationale |
|---|---|---|
| **Hard Legal Deadline** | **Track 1** (Individual Reminder) | Missing a legal deadline causes real harm (fines, loss of benefits). Must never be buried in a digest. |
| **Daily Recurring Habit** | **Track 1** (Individual Reminder) | Daily habits need a consistent, per-todo trigger at the user's preferred time. Batching would break the streak rhythm. |
| **True Fuzzy Window** | **Track 2** (Briefing) | Fuzzy windows span weeks/months — gentle periodic briefings match the relaxed urgency. No single "right moment" to ping. |
| **Pre-Event Countdown** | **Track 2** (Briefing) | Long preparation arcs (weeks to months) benefit from "upcoming items" batching. Reduces notification fatigue during busy prep seasons. |
| **Annual Calendar Event** | **Track 2** (Briefing) | Known-date events surface naturally in "this week" briefings. Sub-tasks (pack lunch, check uniform) appear in the same briefing. |
| **Calendar Month Anchor** | **Track 2** (Briefing) | Month-level anchoring is inherently fuzzy — briefing windows align well with the imprecise timing. |

### Classification Pseudocode

```
function classifyTrack(todo):
  if todo.task_type == "hard_legal_deadline":
      return TRACK_1
  if todo.task_type == "daily_recurring_habit":
      return TRACK_1
  // All other types default to Track 2
  return TRACK_2
```

### `task_type` 누락과 유효하지 않은 raw 값

`task_type` 필드가 **누락**되면 `TaskType? == nil`이 되어 현재 구현은
**Track 2**(Briefing)로 분류한다. `guideId == nil`인 커스텀 Todo도 `taskType` 값과
관계없이 Track 2로 분류한다. 반면 `TaskType` enum에 없는 raw 문자열은 Guide JSON
디코딩과 Firestore Todo canonical mapping에서 유효하지 않으며, Track 2로 조용히
fallback하지 않는다. 이 동작은 `GuideLoader`, `TodoRepository`의 canonical mapping,
`TrackClassifier`, `TwoTrackReminderTests`가 정의하는 현재 구현 계약이다.

---

## Track 1 — Individual Reminder (Detail)

**Assigned to**: Hard Legal Deadline, Daily Recurring Habit

Individual reminders fire as **standalone push notifications** tied to a specific todo.
They are never batched into briefings. Each notification represents exactly one task
requiring the parent's attention.

### Why these two task types — and only these two

Track 1 exists for tasks where **batching into a briefing would cause real harm**.
The Agent Council research unanimously identified two failure modes that justify
individual reminders:

1. **Legal/financial harm** (Hard Legal Deadline): "Birth registration in a weekly
   briefing → parent skims Monday, forgets by Wednesday, deadline passes Friday →
   fine of up to 50,000 JPY." Individual push is the only safe channel.

2. **Therapeutic failure** (Daily Recurring Habit): "Weekly push budget of 4 →
   7 daily depression-management tasks → 3 get suppressed → missing breathing
   exercises for 3 days defeats the therapeutic purpose entirely." Daily habits
   are fundamentally incompatible with batched briefings because their value is
   per-day, not per-week.

All other task types (4 of 6) are safe for briefing batching because they have
longer windows, flexible timing, or no per-day urgency.

---

### Hard Legal Deadline behavior

Tasks with legal penalties, financial loss, or loss of government benefits if the
deadline passes. These are the highest-priority notifications in the entire system.

**Guide bundle examples**:
- 出生届の提出期限 — birth registration, +14 days, fine up to 50,000 JPY
- 健康保険加入手続き — health insurance enrollment, +7 days, full out-of-pocket costs if late
- 児童手当申請 — child allowance application, end of birth month, lost month of benefits
- 住民票登録確認 — residence registration, +14 days

#### Notification schedule

| Timing | Notification | Tone |
|---|---|---|
| **T-7 days** (or task creation if <7 days remain) | "Birth registration: 7 days left. You'll need: birth certificate, family seal, ID, insurance card. Go to your ward office." | HOW-first: documents, location, steps |
| **T-3 days** | "Birth registration: 3 days left. Checklist: ☐ birth certificate ☐ seal ☐ ID" | Concrete checklist |
| **T-1 day** | "Birth registration: tomorrow is the deadline." | Urgent but not panic |
| **T-0 (morning, 08:00)** | "Birth registration: today is the last day. Ward office hours: 8:30–17:00" | Final, actionable |

#### Rules

- **Framing**: Always **HOW-first** — what documents, which office, what steps. No
  gradual WHY→WHAT→HOW progression. Legal deadlines need actionable info from the
  first notification.
- **Budget exemption (policy target)**: Hard Legal Deadline reminders should not be
  suppressed by the global notification budget. **현재 구현은 이 목표를 보장하지 않는다.**
  `SlotAllocator`는 총 64개 슬롯으로 결과를 제한하며, 고정 알림이 슬롯을 모두
  차지하면 동적 알림(법적 기한 알림 포함)이 제외될 수 있다. T-0/T-1은 동적 알림
  중 높은 우선순위로 먼저 배정되지만 예산 예외는 아니다.
- **Quiet hours override**: T-1 and T-0 reminders fire at 08:00 regardless of user
  quiet-hours settings. For deadlines expiring today, the parent must be informed
  in the morning.
- **Snooze limit**: Maximum 1 snooze. Within final 3 days (T-3 and beyond), snooze
  is capped at 24 hours. The notification body includes: "⚠️ Legal deadline."
- **Completion acknowledgment**: The user must select a resolution from:
  - "Done" / "Submitted" — task completed
  - "Scheduled" — appointment or visit booked
  - "Need help" — surfaces support resources
  - "Not applicable" — removes task with confirmation
  The system **does not silently assume completion** and will continue reminding
  until an explicit acknowledgment is received.

현재 소스 근거: `HardLegalScheduler.isSnoozeable`은 T-7/T-3만 허용하지만 이를 호출하는
경로는 확인되지 않았다. `NotificationDelegate`는 모든 hard-legal 알림 카테고리에
Snooze 액션을 등록한다. 따라서 T-1/T-0의 실제 비활성화와 1회·24시간 제한은 보장되지
않으며, 누적 추적/재예약 경로도 확인되지 않았다. 현재 액션 카테고리에 있는 해결 선택은
Done/Snooze뿐이므로 Scheduled/Need help/Not applicable도 구현된 선택지로 간주하지 않는다.

---

### Daily Recurring Habit behavior

Tasks where therapeutic or health value depends on **daily consistency**. The value
of these tasks is cumulative — missing a single day is minor, but missing several
days breaks the habit formation cycle that the guide is designed to support.

**Guide bundle examples**:
- 1日10分の呼吸リセット — 10-minute daily breathing reset (depression management)
- 産後回復ルーティン — postpartum recovery routines (7 daily exercises across weeks 2–24)
- 感情日記 — emotion journaling (weekly recurring)
- ゆっくりお散歩タイム — gentle daily walk (20–30 min)

#### Notification schedule

| Timing | Notification | Tone |
|---|---|---|
| **09:00 (현재 기본값)** | "Time for your 10-minute breathing reset" | Warm invitation |
| **+3 hours** (if not completed) | "Still time for today's breathing — even 5 minutes helps" | Gentle nudge, lowered bar |
| **19:30** (if still not completed) | "Quick check-in before the day ends — one deep breath counts" | Last chance, micro-task |

현재 앱 스케줄 경로는 초기 알림 시각 인자를 전달하지 않아 기본 09:00을 사용한다.
스케줄러 API의 사용자 지정 인자만으로 사용자 설정 기능이 제공되는 것은 아니다.

#### Rules

- **Framing**: Warm and non-judgmental. Never punitive or guilt-inducing. The goal
  is to support a habit, not enforce compliance.
  - ✅ "Time for your breathing reset"
  - ✅ "Still time today — even a short session helps"
  - ❌ "You missed yesterday's exercise"
  - ❌ "WARNING: streak broken"
- **Budget exemption (policy target)**: Daily habits are intended to be exempt from
  a weekly push budget and constrained to **max 1 initial push + 2 follow-ups per
  habit per day**. 현재 weekly budget은 구현 근거가 없고, 알림은 64개 전체 슬롯 제한을
  받는다.
- **Miss recovery** (no escalation): If a habit is missed for **3+ consecutive
  days**, the system suggests a "reset plan" — reducing scope rather than
  increasing pressure:
  - "It's been a few days. Want to try a 5-minute version instead of 10?"
  - "You can restart anytime. How about just one deep breath today?"
  The system **never gets louder** on repeated misses. It gets **smaller** — offering
  micro-tasks (research on progressive snooze degradation shows smaller asks
  outperform louder escalation for repeat-snooze scenarios).
- **Streak cooldown (policy target)**: After **21 consecutive days** of completion,
  the intended behavior is every-other-day check-ins. 현재 스케줄러는 쿨다운 중에도
  매일 반복되는 초기 알림을 남기고 후속 알림만 생략하므로, 격일 알림은 구현되지 않았다.
- **Snooze behavior**: Snoozing reschedules to the next follow-up interval. No
  escalation on repeated snooze. After 2 snoozes in one day, the system offers:
  "Skip today and try again tomorrow?"
- **Multi-habit batching**: If a parent has 3+ daily habits active simultaneously
  (common during postpartum recovery weeks 2–8), the system may batch the initial
  morning reminders into a single notification: "Your 3 daily routines are ready:
  breathing, walk, journaling." Follow-ups remain individual per habit.

현재 `HabitStreak` 모델과 스케줄러에는 회복 제안/쿨다운 로직이 있지만, 완료·미완료를
기록하는 `recordHabitCompletion`/`recordHabitMiss`의 production 호출 경로는 확인되지
않았다. Daily Habit도 현재 번들 Guide에는 0개다. 따라서 streak 기반 규칙과 위의 누적
snooze 규칙은 현행 사용자 동작으로 보장되지 않는 정책 목표다.

---

### Track 1 safety constraints

- Tasks classified as Track 1 **cannot be demoted to Track 2**. This is a hard
  system constraint, not a user preference.
- **Rationale**: A sleep-deprived parent at 3 AM might dismiss a birth-registration
  reminder thinking "just put it in the briefing." By the next briefing, the
  deadline may have passed.
- Track 1 tasks can only be:
  - Completed (via acknowledgment)
  - Snoozed (within limits)
  - Marked "not applicable" (with confirmation prompt)
- The Track 2 → Track 1 promotion override exists (see Override section), but
  the reverse direction is architecturally blocked.

---

## Track 2 — Briefing (Detail)

**Assigned to**: True Fuzzy Window, Pre-Event Countdown, Annual Calendar Event, Calendar Month Anchor

Briefings batch multiple Track 2 todos into a single notification per window unit.

### Briefing Window Units

The app implements four briefing window units. `Within a Month` is a rolling
30-day horizon; it is not a calendar-month or quarterly window:

| Window | Scope | Default Alarm Time | Fires | Rationale |
|---|---|---|---|---|
| **Today** | Todos actionable today | **08:00 daily** | Every morning | Start-of-day awareness before the day gets away from you |
| **This Week** | Todos actionable this Mon–Sun | **Monday 09:00** | Once per week | Weekly planning moment; Monday morning has highest engagement for planning tasks |
| **Next Week** | Todos actionable next Mon–Sun | **Friday 18:00** | Once per week | Weekend planning window; gives parents time to prepare before the week starts |
| **Within a Month** | Todos overlapping the next 30 days | **Sunday 20:00** | Once per week | Rolling lookahead for upcoming items that are outside this or next week |

All four default times are pre-set so briefings work **without any user configuration**.

### Per-Unit Configurable Alarm Times

각 브리핑 창의 시각/요일/활성화 설정을 담는 `BriefingConfig`와 Firestore 읽기·쓰기
함수는 있다. 다만 현재 `SettingView`에는 설정 UI가 없고 `saveBriefingConfig`를 호출하는
앱 경로도 확인되지 않았다. 저장 인코더는 `today`/`this_week`/`next_week`만 기록하고
`within_a_month`는 누락한다. 아래 UI와 설정 규칙은 **제품 정책 목표**이며, 현재 사용자가
앱에서 조정할 수 있는 기능으로 간주하지 않는다.

**Settings model** (conceptual — each window is independently configurable):

```
briefing_alarm_times:
  today:          { time: "08:00", enabled: true }                    # fires daily
  this_week:      { time: "09:00", day: "monday", enabled: true }     # fires weekly
  next_week:      { time: "18:00", day: "friday", enabled: true }     # fires weekly
  within_a_month: { time: "20:00", day: "sunday", enabled: true }     # fires weekly
```

각 창에 필요한 설정 컨트롤(현재 UI 미구현):

| Control | Today | This Week | Next Week | Within a Month |
|---|---|---|---|---|
| **Alarm time** | Time picker (HH:MM) | Day-of-week + time picker | Day-of-week + time picker | Day-of-week + time picker |
| **Enabled toggle** | On / Off | On / Off | On / Off | On / Off |

- **Today** only needs a time picker — it fires every day at that time.
- **This Week**, **Next Week**, and **Within a Month** each need a day-of-week selector
  + time picker (they fire once per week on the chosen day).
- Disabling a window suppresses that briefing notification but does **not** delete
  its todos — they remain visible in-app, and disabling a window does not create an
  alternate briefing assignment by itself.

#### Alarm time constraints (정책 목표)

| Rule | Detail |
|---|---|
| **Quiet hours** | Alarm times are clamped to **07:00–21:00**. Setting 06:00 → 07:00; setting 23:00 → 21:00. |
| **Minimum gap** | No two briefing alarms may fire within 30 minutes of each other on the same day. On conflict, the narrower-scope window wins (Today > This Week > Next Week > Within a Month) and the other shifts by +30 min. |
| **Day boundary** | "This Week" alarm day must be **Mon–Thu**; "Next Week" alarm day must be **Thu–Sun**. This prevents semantic overlap (e.g., "This Week" on Sunday is too late to plan). |
| **Reset to default** | A single "Reset briefing times" action in Settings restores all four windows to system defaults. |

현재 소스에는 개별 시간의 `clampToQuietHours()` 헬퍼만 있으며 이를 호출하는 앱 경로는
확인되지 않았다. 30분 간격 조정과 요일 경계 검증도 구현 근거를 찾지 못했다. 따라서
이 표의 제한은 현재 동작 보장이 아니라 구현 목표다.

Custom Todo의 Track 2 분류는 이 문서의 Track 판정 규칙(위 표와 데이터 계약 절)과 일치한다. `61b68d1` 변경에서 의도적으로 도입됐다. 원 설계의 unknown 기본 Track 1과 다르다. canonical 저장 데이터의 알 수 없는 `task_type` 문자열은 `TodoRepositoryMappingRepository`의 디코딩 검증 대상이다. 알 수 없는 문자열, 누락 값, 정상 Custom Todo를 동일한 입력으로 취급하지 않는다.

`canPromote`는 Track 2에서 Track 1으로의 전환만 허용한다. 이는 함수의 허용 조건이며, 영구 승격 상태가 실제로 저장된다는 증거는 아니다.

## 브리핑 범위와 기본 시간

A single "briefing time" setting would force one of these rhythms to feel wrong.
Four independent alarm times let each briefing land at the moment it's most useful —
while the defaults ensure this works perfectly out of the box for parents who never
open Settings.

### Per-Type Briefing Behavior

Each of the four Track 2 task types interacts with briefings differently:

#### True Fuzzy Window (vaccinations, milestones, growth & development)
- **Nature**: Tasks with a valid date *range*, not a single deadline. No one "right" day.
- **Briefing behavior**: Appears in briefings once its fuzzy window start date enters the "next week" horizon. Stays in briefings throughout the window, with tone shifting from informational → action-oriented as the window progresses.
- **Exposure start**: When the fuzzy window's start date is 2–3 weeks away.
- **Example**: "🟡 This week: BCG vaccination — your baby is now in the recommended window (5–8 months). Ask about it at your next checkup."

#### Pre-Event Countdown (baby supplies, school enrollment prep, daycare)
- **Nature**: Multi-week/month preparation with a known target date. Multiple sub-tasks spread over time.
- **Briefing behavior**: Sub-tasks surface in briefings according to their individual offset dates. Early items appear in "next week" briefings weeks before the event; final items appear in "today" briefings close to the event.
- **Safety valve**: When a Pre-Event Countdown task enters its final 20% of preparation window, remaining incomplete sub-tasks auto-promote to Track 1 (see Override section). This prevents the "forgot the car seat" scenario.
- **Exposure start**: When the *first* sub-task's offset date is 2–3 weeks away.
- **Example**: "📋 Next week: Hospital bag — start packing essentials. You're 6 weeks from your due date."

#### Annual Calendar Event (school sports day, recitals, ceremonies)
- **Nature**: Fixed calendar dates that recur yearly. Known well in advance.
- **Briefing behavior**: Appears in "next week" briefing 7 days before the event, then in "today" briefing on the day. Preparation sub-tasks (e.g., "pack lunch for sports day") surface in earlier briefings according to their offsets.
- **Exposure start**: 2–3 weeks before the event date.
- **Example**: "📅 This week: School sports day is Thursday. Sub-tasks: gym clothes (✓ done), lunch box (not started)."

#### Calendar Month Anchor (randoseru purchase in October, seasonal gear)
- **Nature**: Tasks anchored to a calendar month rather than a specific date. The month is the target, not a day.
- **Briefing behavior**: Appears in briefings at the start of the anchor month (or earlier if the guide specifies a lead time). Remains in briefings throughout the month until completed.
- **Exposure start**: 2–3 weeks before the anchor month begins.
- **Example**: "🗓️ This week: October is randoseru shopping season. Popular styles sell out — consider visiting stores this weekend."

### Briefing Assignment Logic

Each Track 2 todo appears in the **nearest applicable window**:

```
function assignBriefingWindow(todo, today):
  if todo.window_contains(today):
      return TODAY
  if todo.window_overlaps(this_week):
      return THIS_WEEK
  if todo.window_overlaps(next_week):
      return NEXT_WEEK
  if todo.window_overlaps(within_30_days):
      return WITHIN_A_MONTH
  // Not yet in any window — will be picked up when it enters range
  return NONE
```

Each todo is assigned to one nearest applicable window per scheduling pass. For
long windows, `exposureDates` controls whether the item is shown on its start,
middle, and end exposure dates.

### Progressive Exposure Rule

To avoid overwhelming parents with distant future items, briefings use a
**progressive exposure** model based on the todo's actionable window duration.
Longer windows get more exposures, spread across the window at **start, middle,
and end** positions:

| Window Duration | Exposures | Placement Within Window |
|---|---|---|
| Today | Todo 기간이 오늘을 포함 | 다음 08:00 |
| This Week | 위 조건이 아니며 이번 월요일부터 일요일과 겹침 | 월요일 09:00 |
| Next Week | 위 조건이 아니며 다음 월요일부터 일요일과 겹침 | 금요일 18:00 |
| Within a Month | 위 조건이 아니며 오늘부터 30일 뒤까지와 겹침 | 일요일 20:00 |

`BriefingScheduler+Windowing`은 양끝을 포함한 겹침을 비교하고 첫 일치 범위 하나를 선택한다. `BriefingScheduler+Trigger`는 현재 시각보다 뒤인 다음 설정 시각을 구한다. Today는 다음 시·분, 나머지는 다음 요일·시·분을 사용한다. Next Week도 콘텐츠 범위를 뜻하며, 다음 금요일이 이번 주라면 그날 예약한다. 지난 발화 날짜를 일회성 요청으로 다시 넣지 않는다.

각 범위에는 `hour`, `minute`, `weekday`, `enabled`가 있다. 발화 시각을 구하기 전에 `clampToQuietHours()`로 시를 7~21로 자르고 21시의 분을 0으로 만든다. 기존 설계의 30분 충돌 이동과 주간 알람 요일 제한은 구현하지 않는다.

## 노출 날짜와 일회성 요청

`BriefingScheduler.exposureDates`는 시작일과 종료일의 달력상 일수 차이를 사용한다. 양끝을 포함해 센 날짜 개수가 아니다.

Start (Apr 1): "This week: Enrollment documents due by Apr 10"
End   (Apr 9): "Today: Enrollment deadline tomorrow"
```

This prevents a todo with a 6-month fuzzy window from appearing in 26 weekly
briefings. Three well-placed exposures (start, middle, end) give parents
awareness, a mid-window nudge, and a closing-window prompt.

### Briefing Tone & Format

Briefings are written for a sleep-deprived parent scanning their phone one-handed
while holding a baby at 3 AM. Every design choice optimizes for **scannable in
30 seconds, actionable in one tap**.

#### Core Tone Principles

| Principle | ✅ Do | ❌ Don't |
|---|---|---|
| **Warm, not urgent** | "Here's what's coming up" | "WARNING: overdue items require action" |
| **Encouraging, not guilt-inducing** | "Still time for..." | "You missed..." |
| **Non-judgmental about timing** | "Still in the window" | "Overdue by 3 days" (for fuzzy tasks) |
| **Actionable, not informational** | Every item includes a one-tap action | Status-only text with no next step |
| **Brief** | No item exceeds 2 lines | Paragraph-length descriptions |
| **Celebrate wins** | "✓ 3 done this week!" (collapsed) | Silently clearing completed items |

**Guiding voice**: Think "supportive co-parent who already looked things up for
you" — not "task manager" and not "medical professional." The briefing should feel
like a helpful partner saying "here's what I found out for us this week."

#### Per-Window Tone Mapping (CLT-Inspired)

Construal Level Theory (CLT) — the psychological finding that people think about
distant events abstractly (WHY) and near events concretely (HOW) (Trope &
Liberman, 1998) — maps naturally onto the four briefing windows. As items move from distant to imminent, the tone
shifts from motivational context to concrete action:

| Window | Construal Level | Tone | Framing | Example |
|---|---|---|---|---|
| **Next Week** | Abstract (WHY) | Motivational, context-setting | Why this matters, what to start thinking about | "Vaccination window opens soon — here's why it matters for your baby" |
| **This Week** | Concrete (WHAT) | Planning-oriented, specific steps | What to do, who to call, what to gather | "BCG vaccine is now in window — call your pediatrician to schedule" |
| **Today** | Immediate (HOW) | Action-ready, one-tap | Exactly how to act right now, with details | "Pediatrician appointment at 2 PM — bring insurance card and vaccination record" |

This progression happens **automatically** as a todo moves through briefing
windows over time — no content authoring required per stage. The system selects
the appropriate framing based on which window the item appears in.

#### Push Notification Format (Lock Screen)

The push notification is a **summary card** — it drives the parent into the app
for details. It must be glanceable on a lock screen.

```
📋 This Week — 3 items

  • 예방접종 (BCG) — window open until Jun 15
  • 카시트 구매 — 8 weeks until due date
  • 운동회 도시락 — this Friday

Tap to view details →
```

**Push notification rules**:
- **Greeting**: Window name + item count only. No "Good morning!" in the push
  (save warmth for the in-app view where there's room)
- **Item preview**: Maximum 3 items shown in push; if more, show count ("+ 2 more")
- **No actions in push**: Tapping opens the in-app briefing view where actions live

#### In-App Briefing Format (Expanded View)

When the parent taps the push notification, they see the full briefing:

```
Good morning! Here's your week briefing.

✅ Done recently (collapsed by default)
  • 출생신고 — completed Tuesday ✓
  • 건강보험 — completed Wednesday ✓

📌 Needs attention
  1. 예방접종 (BCG) — Window open until Jun 15
     BCG vaccine can be done at your next pediatric visit.
     [Mark done]  [Snooze 1 week]

  2. 카시트 구매 — 8 weeks until due date
     Popular models sell out — consider ordering online.
     [Mark done]  [View details]

  3. 운동회 도시락 — This Friday
     Prep sub-tasks: gym clothes (✓), lunch box (not started)
     [Mark done]  [Snooze]

💡 Tip: Ask about BCG at your next well-child visit — no
   separate appointment needed.

3 items · Tap any item for full details
```

#### Format Rules

| Rule | Detail |
|---|---|
| 7 이하 | 시작 |
| 8~14 | 시작, 끝 |
| 15 이상 | 시작, 정수 나눗셈으로 계산한 중간, 끝 |

실제 `exposedTodos`는 반환 날짜가 3개 이상인 Todo만 당일 노출 날짜로 필터링한다. 1개나 2개인 Todo는 이 필터를 통과한다. 따라서 위 표를 실제 발송 횟수 1·2·3회의 보장으로 쓰면 안 된다.

사용자 승인 정책은 **최신 본문은 한 번만 예약**이다. Todo 미리보기가 있는 브리핑은 범위별 다음 한 건만 `NotificationCadence.once`로 예약한다. OS에 같은 본문의 일간·주간 반복을 맡기지 않는다. 앱에서 재계산할 기회가 생기면 최신 본문과 다음 발화 날짜로 같은 식별자의 요청을 교체한다. 기존 식별자의 `_repeating` 접미사는 교체·제거의 안정성을 위해 유지하지만 실제 cadence는 일회성이다.

필수 SwiftSyntax pre-build 규칙 `BRIEFING_ONCE`는 실제 `BriefingScheduler+Descriptors.swift`의 `NotificationDescriptor` 생성자에 `.once`를 명시하도록 검사한다. `.daily`, `.weekly`, 이전 요일별 분기를 넣으면 테스트를 생략한 빌드도 실패한다. 모든 Swift 파일의 키워드를 금지하는 규칙은 아니다.

앱을 다시 열지 않고 OS가 백그라운드 실행 기회도 주지 않으면, 이미 예약된 한 건 이후 브리핑은 없다. 사용자가 승인한 절충이다. 일회성 예약도 다음 재계산 전의 Todo 변경을 저절로 반영하지는 않는다. 서버 push나 무기한 최신 브리핑 전달은 제공하지 않는다.

기본 push 미리보기는 3개 항목이고 나머지는 개수로 표시한다. 범위가 비활성화됐거나 노출 대상이 없으면 descriptor를 만들지 않는다. helper에는 모두 완료된 경우 축하 문구를 만드는 경로가 있지만, 실제 조정기는 활성 Todo만 전달한다. 앱이 완료된 Todo를 모아 축하 브리핑을 발송한다고 보장하지 않는다. 아이별 정렬, 최대 5개, 항목별 두 동작, WHY·WHAT·HOW 문구 전환은 원 설계의 요구이며 이 descriptor 경로의 구현 보장이 아니다.

## 개별 알림

`HardLegalScheduler`는 `hardLegalDeadline`만 처리한다. `windowEnd`에서 7일·3일 전 09:00, 1일 전·당일 08:00을 계산하고 현재 시각보다 미래인 요청만 반환한다. 생성이 늦었다고 즉시 보충 알림을 만드는 경로는 없다. 중요도는 1일 전과 당일이 critical, 나머지가 high다. 이 값은 앱 내부 우선순위이며 OS 전달 성공을 보장하지 않는다.

`DailyHabitScheduler`는 `dailyRecurringHabit`만 처리한다. 기본 초기 시간은 09:00, 후속은 초기 시각 3시간 뒤와 19:30이다. 활성 습관이 3개 이상이면 초기 요청을 묶는다. 후속 요청과 streak 상태는 별도로 계산한다. 법정 요청의 실제 문구는 일반적인 준비 안내이며, Guide별 서류·기관·지원 자원을 자동 생성한다는 보장은 없다.

## 승격 경계와 구현 공백

| 유형 | 현재 판정 |
|---|---|
| `preEventCountdown` | 남은 일수가 전체 일수 차이의 20% 이하 |
| `trueFuzzyWindow` | 남은 일수가 7 이하 |
| `calendarMonthAnchor` | Todo의 대상 window 안이며 `windowStart`가 속한 달의 말일까지 7일 이하. 종료 다음 날 09:00 전까지 유예 |

`PromotionEngine`은 남은 일수를 최소 0으로 자르며 결과 객체만 반환한다. 월 기준은 Todo의 `windowStart`가 속한 Gregorian 월이다(ADR 0001, F3). 배타 끝 `windowEnd`가 다음 달 1일이면 끝 기준으로는 엉뚱한 달을 보게 되어 승격하지 않았다. 미래 월 Todo는 다른 달의 월말이라는 이유로 승격하지 않는다. 4월 30일 종료 Todo는 5월 1일 08:00 재예약에서도 09:00 요청을 유지하고, 09:00부터 제외한다. 기준 코드 `53bec87`에서 재현된 개별 요청 누락은 수정됐다. 조정기가 Todo와 승격 결과를 함께 보존하고 `PromotedTodoScheduler`에 전달해, 원래 유형을 바꾸지 않고 미래 개별 요청을 만든다. 브리핑 중복 제외와 기존 실패 테스트의 통과를 실제 요청 경계에서 확인했다. 다음 로컬 오전 9시의 단일 요청과 종료 다음 날 오전 9시 상한은 [[policies/domain/promoted-individual-reminders]], 실행 결과와 남은 한계는 [[plans/testing/promoted-notification-fix-verification]]를 참조한다. 실제 OS 전달을 검증한 결과는 아니다.

원 설계는 영구적인 단방향 승격과 즉시 개별 예약을 요구했다. 현재 경로에는 승격 상태의 저장·재조회가 확인되지 않으므로, 일정 변경·재시작 이후 영구 유지와 수동 승격 UI 연결을 보장하지 않는다. 이 차이는 archive의 의도와 함께 추적하며, 정상 제품 정책으로 승인하지 않는다.

## 슬롯 배분과 재예약

`SlotAllocator`는 fixed 예약을 먼저 넣고, 남은 슬롯에 dynamic 예약을 중요도 내림차순·날짜 오름차순으로 채운다. fixed는 습관 초기 요청과 범위별 다음 브리핑이다. 브리핑의 일회성 전환은 기존 예약 우선권을 바꾸지 않는다. dynamic은 습관 후속·법정 기한·승격 요청이다. 총 상한은 64다. 실제 생성 모드의 fixed 상한은 습관 2개와 브리핑 4개다. 임의 입력으로 fixed가 64개 이상이면 그 앞부분만 반환한다. 원 설계의 법정 기한 알림 무조건 예외 처리는 보장하지 않는다.

첫 재예약은 프로세스 단위로 pending queue를 비운다. 이후 identifier와 내용·trigger 등의 동일성을 비교해 제거·추가한다. 성공한 추가 요청만 프로세스 캐시에 반영한다. 이 캐시와 최초 정리 플래그는 coordinator 인스턴스 사이에 공유된다. 실패·겹친 재예약·재시작의 모든 순서가 안전하다는 형식 증명은 없다.

Todo 변화는 debounce 재예약을 호출한다. `MainTabView`와 `BackgroundTaskRegistrar`에도 재예약 호출이 있다. 백그라운드 실행 기회는 OS가 결정한다. 앱을 장기간 열지 않아도 모든 내용과 승격이 갱신된다는 zero-config 전달 보장은 검증되지 않았다. `permissionDenied` 상태는 존재하지만 원 설계의 동일한 홈 브리핑 카드 fallback을 이 변수만으로 보장하지 않는다.

## 알림 동작과 저장 준비

정책 확정 전에는 Snooze와 Skip Today를 숨긴다. 지원하는 Open과 Done 응답은 사용자·가족 범위가 있는 inbox를 거쳐 인증·가족 로드·Home 화면 준비를 기다린다. Open은 Home 탭에서 필터를 풀고 대상 Todo를 펼쳐 스크롤한다. Done은 기존 수행일 선택 시트를 열며, 날짜 저장 전에는 완료로 변경하지 않는다. 화면 전달 후 응답을 소비하고 같은 프로세스의 중복을 제거한다. inbox는 메모리 전용이므로 프로세스 종료를 넘는 전달·중복 제거는 보장하지 않는다.

Guide 생성으로 먼저 표시된 Todo는 authoritative revision이 확인될 때까지 변경 동작을 비활성화하고 저장 중 표시를 보여준다. 저장 준비가 안 된 Todo를 내구 의존 큐로 연결하지 않는다. 사용할 수 없는 Todo의 일정 시트는 사유를 표시하며 Cancel로 닫을 수 있다.

## 세션 전환과 예약 알림 큐

소유자 결정(2026-11-25)에 따라 세션이 바뀔 때 예약된(pending) 알림 큐는 다음과 같이 다룬다.

- **로그아웃**: 사용자 ID가 다른 사용자에서 바뀌거나, 앱 흐름이 main에서 login·onboarding으로 넘어가면 대기 큐와 알림 센터에 전달된 알림을 모두 지운다.
- **세션 없이 시작한 실행(Q2/Q10)**: 실행 시 세션 확인(`RootView`의 `checkExistingSession`)이 "유효한 세션 없음"으로 끝나면 이전 프로세스가 남긴 대기 큐를 지운다. 전달된 알림은 남긴다. 다른 계정이 로그인하기 전에 앞 사용자의 알림이 남지 않는다. 판단 기준은 세션 확인 결과이고 보이는 화면이 아니다. 세션이 유효한 실행도 스플래시의 2초 타이머가 세션 확인보다 먼저 끝나면 start 화면을 잠깐 거칠 수 있는데, 이때는 아무것도 지우지 않는다. 확인이 아직 끝나지 않은 동안에도 지우지 않는다. 코드는 `RescheduleCoordinator.launchSessionChecked(_:)`이다. 저장된 세션이 거부된 실행(계정이 없거나(`accountGone`) 세션이 무효(`sessionInvalid`)여서 `checkExistingSession`이 로그아웃하는 경우)은 로그아웃(Q9)과 같이 대기 큐와 전달된 알림을 모두 지운다(오너 결정 2026-11-27). 코드는 `DeviceDataEraser.listenersStep`의 `resetSession(signedOut: true)`이고, `DeviceDataEraserTests`의 "refused stored session" 항목이 고정한다.
- **세션이 있는 실행(S8b)**: 실행이 main(또는 그 앞의 att)으로 가면, 이 프로세스에 세션이 준비되기 전까지 대기 큐를 유지한다. 첫 준비된 재예약이 큐를 다시 채운다. 백그라운드 새로고침으로 시작한 실행도 같다.
- **전달된 알림(Q9)**: 첫 세션 활성화는 알림 센터에 이미 전달된 알림을 지우지 않고 유지한다. 로그아웃은 지금처럼 지운다.

형식 모델에서는 `RescheduleCoordinator.tla`의 `Reset(TRUE)`가 세션 없는 실행 도착도 나타낸다. 변이 M21(세션 전에 로그아웃 reset이 큐를 유지)은 `QuiescentSessionIsolation`이 2 상태에서 잡는다. Swift 고정 테스트는 `ReconcilerSessionPinTests`의 S8b·Q2/Q10 항목이다.

## 검증과 미확인 항목

현재 참조 테스트는 `TwoTrackReminderTests`, `AppLayerCoverageTests`, `GuideShiftNotificationTests`, `Integration/GuideShiftNotificationEmulatorTests`다. 테스트 파일의 존재나 helper 성공은 실제 OS 수신 증거가 아니다.

| Trigger | Threshold | Example |
|---|---|---|
| **Pre-Event Countdown — final 20%** | `remaining ≤ 0.2 × window_duration` | Baby supplies with 10-week window → last 2 weeks switch to individual reminders |
| **True Fuzzy Window — closing window** | `latest_date − today ≤ 7 days` | BCG vaccination window closes May 13 → auto-promotes on May 6 |
| **Calendar Month Anchor — final week** | `anchor_month_end − today ≤ 7 days` | Randoseru purchase anchored to October → promotes Oct 25 |

**Rationale**: These thresholds convert "nice to do sometime" into "must do now."
A weekly briefing that fires Monday might not be seen until Wednesday — if the
window closes Friday, the parent has already lost the chance. Individual reminders
eliminate this gap.

**What happens on promotion**:
1. The todo is removed from future briefings
2. A Track 1 notification schedule is generated starting immediately
3. The notification tone shifts from briefing-warm to action-urgent
4. The todo cannot be returned to Track 2 (one-way operation)

현재 구현 대조: 자동 승격 여부는 매 reschedule 때 다시 계산되고 Todo에 승격 상태를
저장하지 않는다. 예를 들어 Calendar Month Anchor는 현재 달의 마지막 주에만 승격되어
다음 달에 조건이 사라질 수 있다. `promoteManually`도 계산 함수만 있으며 production
호출/저장 경로가 없다. 따라서 위의 영구적 단방향 보장은 현재 구현 계약이 아니다.

### Manual promotion (user-triggered)

제품 목표로는 부모가 브리핑 항목에서 **"Remind me individually"**를 눌러 Track 1로
올릴 수 있다. 현재 `PromotionEngine.promoteManually` 계산 함수는 있지만, 앱 UI에서
호출하는 경로는 확인되지 않았다. 이 동작은 아직 사용자 기능으로 제공되지 않는다.
이 기능이 구현되면 다음 상황을 대상으로 한다:

- "I keep forgetting to buy the car seat — just ping me directly"
- "This vaccination is at a specific clinic that's only open Tuesdays"

**정책 목표**:
- Intended one-way operation: promotion 이후 Track 1에 유지
- The UI shows a confirmation: "This item will get its own reminders instead
  of appearing in briefings. This can't be undone."
- No limit on how many Track 2 items a parent can promote

### Reverse override (Track 1 → Track 2) is NEVER allowed

A Track 1 todo (Hard Legal Deadline, Daily Recurring Habit) can **never** be
demoted to Track 2, regardless of context. This is not a user preference — it
is a hard system constraint enforced at the architecture level.

#### Why this asymmetry exists — the safety-direction argument

The override rule follows a single principle: **when in doubt, over-notify**.

| Direction | Risk if allowed | Severity |
|---|---|---|
| Track 2 → Track 1 (promotion) | Parent receives one extra individual notification for a task that was already in briefings. Minor annoyance at worst. | **Low** — slightly noisier |
| Track 1 → Track 2 (demotion) | A legal deadline gets buried in a Monday briefing. Parent skims it, forgets by Wednesday, deadline passes Friday. Fine of up to ¥50,000 and delayed benefits. | **Catastrophic** — legal/financial harm |

The asymmetry is intentional: the cost of a false positive (one unnecessary
ping) is trivially low compared to the cost of a false negative (a missed
legal deadline or broken therapeutic habit).

#### Scenarios that make reverse override dangerous

1. **Sleep-deprived dismissal**: A parent at 3 AM gets a birth registration
   reminder. Thinking "I'll deal with this later," they tap "Move to briefing."
   The next briefing is Monday morning — but the deadline is Sunday. By the time
   they see it, the deadline has passed.

2. **Notification fatigue overreaction**: A parent overwhelmed by daily habit
   reminders thinks "just batch everything." Their postpartum depression
   breathing exercises disappear into a weekly digest. They miss 5 consecutive
   days. The therapeutic purpose of the habit — which depends on daily
   consistency — is defeated.

3. **Partner miscommunication**: One parent demotes a legal deadline thinking
   the other parent is handling it. Neither sees an individual reminder.
   The deadline passes.

In all three scenarios, the parent's *intent* was reasonable (reduce noise),
but the *outcome* causes real harm. The system protects parents from this
class of mistake by making the dangerous direction impossible.

#### 누락 타입 fallback과의 관계

누락 타입 fallback은 현재 `TrackClassifier`의 자연스러운 묶음 처리 규칙을 따른다.
즉 누락 타입과 커스텀 Todo는 Track 2로 분류된다. enum에 없는 raw 값은 fallback
대상이 아니라 Guide 로드/Firestore 매핑 오류다.

---

## Fallback Behavior — Zero-Config Guarantee

The system is designed so that a parent who installs the app, selects a guide bundle,
and never opens Settings will still receive correctly timed notifications for every
task. This is the **zero-config guarantee**: briefings work without any user setup.

이는 제품 목표이며 현재 코드가 모든 Todo의 전달을 보장한다는 뜻은 아니다. iOS 64개
알림 슬롯 제한, 권한 거부 시 확인된 앱 내 대체 전달 경로 부재, 알림 재예약 전까지
반복 브리핑 본문이 갱신되지 않는 점을 고려해야 한다.

### Why this matters for our users

Sleep-deprived parents routinely skip onboarding, ignore settings screens, and may not
open the app for days after install. The system must tolerate all of these behaviors
and still deliver value. Every fallback defaults to the **safe direction** — over-inform
rather than silently drop.

### Fallback Chain

| Scenario | What's missing | System behavior | Rationale |
|---|---|---|---|
| **No briefing times configured** | User never opened Settings | System defaults apply: Today 08:00, This Week Mon 09:00, Next Week Fri 18:00, Within a Month Sun 20:00 | Pre-set defaults chosen for common parenting routines. No configuration step gates briefing delivery. |
| **Missing task type** | `task_type` field absent in guide bundle JSON | Classified as **Track 2** (Briefing) | `TaskType? == nil` is the current fallback; custom Todos follow the same route. |
| **Unrecognized raw task type** | `task_type` string is not a `TaskType` enum value | Guide JSON decode or Firestore Todo mapping fails; it is not silently classified | Add the enum, classifier, persistence mapping, and tests before shipping a new type. |
| **No notification permissions** | User denied or hasn't granted push permission | 현재 소스에서 권한 거부 시 브리핑 내용을 홈 화면 카드로 표시하는 경로는 확인되지 않았다. `permissionDenied` 상태는 있지만 카드 대체 전달은 구현 근거 부족. | iOS requires explicit permission for push. 앱 내 대체 전달은 별도 구현이 필요하다. |
| **User hasn't opened app in 7+ days** | No recent app session | 이미 예약된 반복 브리핑은 계속 발화할 수 있지만 본문은 예약 시점 스냅샷이다. 앱 재예약 전 변경된 Todo 상태가 반영된다는 보장은 없다. | Local notifications are scheduled ahead of time and don't require the app to be open. |
| **All tasks in a window completed** | No pending items for today/this-week/next-week/within-a-month | 노출 항목이 있고 그 항목에 활성 Todo가 없으면 현재 구현은 "Great job keeping up." 축하 알림을 만든다. 비노출 항목의 완료 여부까지 확인하지 않으며 노출일이 아니면 알림이 생성되지 않을 수 있다. | Positive reinforcement maintains the briefing habit. Parent learns to expect and trust the briefing cadence. |
| **No children added yet** | Profile setup incomplete | Briefings are suppressed (no empty notifications). First briefing fires automatically once a guide is activated and todos are generated. | Sending a blank briefing before any tasks exist would train the parent to ignore briefings. |
| **Timezone change** | User travels or relocates | Briefing times follow the device's current local timezone. No manual adjustment needed. | iOS `UNCalendarNotificationTrigger` respects the device timezone automatically. |
| **Multiple guides activated simultaneously** | Busy season (e.g., new baby + school enrollment) | All Track 2 tasks across all guides merge into the same briefing windows. No per-guide briefing separation. | One unified briefing per window prevents notification multiplication during busy periods. |
| **Guide bundle updated after install** | New tasks added via guide update | New todos inherit track classification and appear in the next applicable briefing window automatically. No re-configuration required. | Guide→Todo generation applies auto-classification at creation time. |

### System Default Summary

These values are baked into the app binary and require no user action to activate:

```
BRIEFING_DEFAULTS:
  today:
    time: "08:00"
    frequency: daily
    enabled: true
  this_week:
    time: "09:00"
    day: monday
    frequency: weekly
    enabled: true
  next_week:
    time: "18:00"
    day: friday
    frequency: weekly
    enabled: true
  within_a_month:
    time: "20:00"
    day: sunday
    frequency: weekly
    enabled: true

QUIET_HOURS:
  start: "21:00"
  end: "07:00"
  # No briefings fire during quiet hours regardless of user settings

CLASSIFICATION_DEFAULT:
  missing_task_type: track_2          # briefing; current TrackClassifier fallback
  unrecognized_task_type: invalid     # decode/mapping failure, not Track 2

NOTIFICATION_FALLBACK:
  push_denied: in_app_card    # same content, different delivery channel
```

### The "Just Works" Test

A valid system state is: parent installs → selects one guide → locks phone → never
opens Settings. The expected outcome:

1. Guide generates todos with auto-classified tracks
2. Track 1 todos (if any) schedule individual reminders immediately
3. Track 2 todos appear in the next applicable briefing window
4. Briefings fire at system default times (08:00 / Mon 09:00 / Fri 18:00 / Sun 20:00)
5. Parent sees briefing on lock screen → taps to see details in-app
6. No setup step was required at any point

This zero-config path is the **primary user journey**, not an edge case. Most parents
will never adjust briefing times, and the system is designed so they never need to.

---

## Current Bundle Coverage — 5 of 6 Task Types

The `TaskType` enum and reminder schedulers define six types, but the current
`Resources/guides/` bundle (20 Guides, 163 items) contains five. The following
counts are the current JSON inventory; `daily_recurring_habit` has no bundled
item yet.

| Task Type | Current item count | Representative bundled Guides | Track |
|---|---:|---|---|
| Hard Legal Deadline | 33 | `us_ca_*`, `us_ny_*`, `us_tx_*` baby/year and school Guides | Track 1 |
| Daily Recurring Habit | 0 | No current bundled item; scheduler/model/tests exist | Track 1 when created |
| True Fuzzy Window | 33 | US state baby, childcare, kindergarten, and summer Guides | Track 2 |
| Pre-Event Countdown | 20 | `kr_birth_preparation`, US state baby/school Guides | Track 2 |
| Annual Calendar Event | 56 | `kr_grade3_events`, Japanese school Guides, US school Guides | Track 2 |
| Calendar Month Anchor | 21 | US state childcare, school, and seasonal Guides | Track 2 |

---

## Decision Log

The following 8 decisions were confirmed during the strategy interview and are
explicitly documented here with rationale:

| # | Decision | Rationale |
|---|---|---|
| 1 | **Two tracks only** (not 5 modes) | 5 modes created implementation complexity disproportionate to UX benefit. Two tracks cover all 6 task types with less code and fewer edge cases. |
| 2 | **Auto-classification by task type** (not user-chosen) | Sleep-deprived parents won't configure reminder modes per todo. The system knows the task type from the guide bundle JSON — use that knowledge. |
| 3 | **Four briefing windows** (today / this week / next week / within a month) | A rolling 30-day window adds lookahead without introducing a calendar-month or quarterly schedule. |
| 4 | **Override only Track 2→Track 1** (never reverse) | Safety-direction principle: more notification is safer than less. Demoting a legal deadline to a digest risks real harm. |
| 5 | **System default briefing times pre-set** | Zero-config guarantee for parents who never open Settings. Defaults chosen based on common parenting routines. |
| 6 | **Progressive exposure** (1/2/3 exposures based on distance) | Prevents notification fatigue from long-window items while ensuring nothing is missed as deadlines approach. |
| 7 | **Briefing batching reduces notification count** | Batched/digest notifications show 35% higher engagement and 28% lower opt-out vs individual pings (HCI snooze study, 295 users over 1 year). |
| 8 | **Missing task types default to Track 2** | Current implementation groups nil/legacy items with briefing work; custom Todos use the same fallback. An unrecognized raw value is invalid rather than a fallback case. |

---

## Relationship to Original Research

This document is the **active strategy** for Parentodo's reminder system and is
fully self-contained — reading the original research document is **not required**
to understand or implement this strategy.

The original `fuzzy-date-reminder-strategy.md` is preserved as a historical
research record containing the full Agent Council analysis (3-agent panel:
Claude, Codex/GPT-5.2, Gemini), academic citations, and the 5-mode architecture
that informed this simplified design. It serves as background context for anyone
who wants to understand *why* certain decisions were made, but all actionable
information is contained in this document.

Key research insights retained in this strategy:
- **Construal Level Theory (CLT)**: Briefing tone shifts from WHY (distant) to HOW (imminent) as items approach their window — reflected in progressive exposure
- **Notification fatigue budget**: Briefing batching directly addresses the 5+/week opt-out risk identified by all three research agents
- **Event-based prospective memory**: Briefings naturally anchor todos to time contexts ("this week") rather than abstract dates
- **Sleep-deprived parent PM deficit**: Zero-config defaults and auto-classification eliminate cognitive burden of setup

## Related
- [[research/reminders/fuzzy-date-reminder-strategy]]
- [[architecture/ScheduleShiftService]]

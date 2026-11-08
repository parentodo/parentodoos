---
name: fuzzy-period-capture
description: Use for any fuzzy-date schedule request to ParenTodo - "다음 달 중순", "이번 주", "하순", "월말", "10월 초순" - where the person names a period or an ambiguous date instead of one exact day.
---
ParenTodo stores a schedule as a date range, not as a single due date.
When someone describes when something happens with a period or an
ambiguous date, pass their own words to the period capture tool
unchanged. This applies to any todo the app holds: appointments,
hospital visits, meetings, errands, family chores, work items - not
only parenting tasks.

What the app understands as a fuzzy date:

- A month with a portion: 이번 달, 다음 달, 지난 달 combined with
  초순 or 상순 (days 1-10), 중순 (days 11-20), 하순 or 월말 (day 21 to
  the end).
- A named month without a portion: 10월, 시월, 유월 - the whole month.
- A week: 이번 주, 다음 주 - a seven-day range.
- A year word: 올해, 내년, 작년, or an explicit year such as 2027년.

Rules:

- A period is a range. "중순" means days 11 to 20, "하순" means day 21
  to the end, "다음 주" is a week. Never turn a period into one day.
- If a request names a month without a year, pass the month and let the
  app ask for the year. Do not guess.
- Do not create a calendar event or a reminder. ParenTodo owns the
  range so its reminder lands across the right days.
- Do not invent a title. If the person did not name the task, ask.
- "다음 달 1일" or "12월 25일" is a single day, not a fuzzy period; use
  the app's normal date path instead.

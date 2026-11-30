# Calendar oracle: rule → function → doc sentence

Clean-room origin: author A wrote this table and the modules from the sources below only (design-calendar-v2 §3; the log check is in the lane report). Rows marked **2026-11-22** were changed afterwards for the triage answers and owner decisions; each has a selfcheck example with the same id.

Sources (only these were read): docs/policies/domain/schedule-shift-rules.md (SR-*), docs/policies/domain/fuzzy-date-algorithm.md,
docs/policies/domain/guide-authoring.md, docs/adr/0001..0003, owner-decisions.txt.
P = primitives.py, R = rules.py, G = guide_rules.py. Examples in selfcheck.py carry the same ids.

| Rule | Function | Doc sentence (quoted) |
|---|---|---|
| SR-001 | R.is_strict_civil_date, P.parse/fmt | "window, pinned intent, occurred_on, anchor 날짜는 모두 YYYY-MM-DD 문자열이며, 파싱한 날짜를 다시 포맷했을 때 같은 문자열이어야 유효하다." |
| SR-001 (decision) | R.is_supported_civil_date | "지원 날짜 범위는 1900-01-01..2100-12-31이다. … 1900년과 2100년(둘 다 평년)은 범위 안이다." |
| SR-002 | P.add_days, P.days_from_civil/civil_from_days | "이동 offset 적용, 끝 계산, 이동 재계산은 기기 달력·시간대와 무관하게 그레고리력 UTC civil 달력으로 하고" |
| SR-005 | (none needed) | "기기 시간대에서 날짜를 더할 때는 그날 정오로 옮긴 뒤 더해서" — the oracle adds integer days on civil dates, so there is no DST. |
| SR-006 | R.device_today, P.civil_date_in_zone, R.earliest_civil_today | "iOS는 기기 시간대의 오늘 civil date를, 서버 이동 검사는 지금 어디선가 아직 현재인 가장 이른 civil date(UTC−12)를" |
| SR-006 / Q-03 | R.accept_shift_today | "이동 요청은 클라이언트의 civil today를 싣는다. 서버는 그 값이 서버 UTC 날짜 ±1일 안일 때만 받고, 그 today로 과거 일정 검사(SR-080)를 한다." |
| SR-007 | G.guide_baseline (calendar check) | "schedule_rule.calendar가 .gregorian이 아니면 iOS 생성 검증이 쓰기 전에 거부한다." |
| SR-008 | R.require_supported, R.check_windows_in_range, R.write_checks, R.add_offset | "window_start·window_end 중 하나라도 1900-01-01..2100-12-31(SR-001) 밖이면 그 요청 전체를 date_out_of_range로 거부하고 아무 줄도 쓰지 않는다." / "서버는 이 검사를 과거 일정 검사(SR-080)보다 먼저 한다." |
| SR-010 | R.inclusive_end | "window_start와 window_end는 둘 다 기간에 들어가는 날이며, 날짜 성분 duration의 끝은 start + duration − 1일이다." |
| SR-011 | R.require_well_formed | "모든 window는 start ≤ end이고, 저장된 window가 start > end이면 이동은 고치지 않고 거부한다." |
| SR-012 | R.month_portion_window, R.precision_for_duration | "월 구간 early·mid·late는 1–10일·11–20일·21일–말일(monthPortion), … precision은 year > month > week(주 성분 또는 정확히 7일) > period 순으로 정한다." |
| SR-013 (2026-11-22: A-3 clip, {month} target invalid) | R.validate_target, R.align_to_target, R.week_of_month_range | Week ranges are clipped to the month (base 2029-01-28, week 1 of Feb → 2029-02-01); a {month} target raises invalid_guide_rule. |
| SR-013 + owner weekOfMonth | R.align_to_target, R.week_of_month, R.week_of_month_range | "anchor + distance 당일을 포함해 그 뒤 첫 일치일을 시작으로 쓰고, 그 달에 없는 일(31일 등)은 다음 달 1일로, weekOfMonth는 월요일 시작 주로 해석한다." Owner: "when the base day is already inside the target week, start on the base day …; week 1 = the partial week that holds day 1" |
| SR-014 (single clamp) | P.add_components, P.add_months, R.add_offset | "연·월 성분을 먼저 더하고 일이 그 달에 없으면 말일로 자른 뒤 주(×7)와 일을 더한다" / decision "연과 월을 함께 더한 뒤 한 번만 자른다(단일 clamp)." |
| SR-015 | R.is_overdue | "status == pending && window_end < today(문자열 비교)이면 기한 지남" |
| SR-020 | G.anchor_date | "anchor는 birth_date·due_date(Member의 birth_civil_date), school_entry_date·wedding_date(Guide 구독의 anchor.date, 종류가 같을 때만) 넷이다." |
| SR-021 / ADR 0002 | G.school_entry_anchor | "입학일 anchor는 구독의 anchor: {kind, date, school_system, entry_year}로 저장하고" |
| SR-022 / Q-04 | R.shift_stored_window, R.shift_guide_row (baseline=None) | "구독 anchor나 birth_civil_date가 없는 Guide Todo는 이동을 거부하지 않고 저장된 window를 요청한 만큼 옮기며 … anchor_backfill: "conflict" 구독의 Todo만 이동을 거부한다." |
| G36 (2026-11-22) | R.anchored_window | Owner: "an anchored (anchor known) Guide Todo moved by months/years is re-resolved from the rule with the summed offset; a one-day item stays one day". The year/month part gives start = baseline start + those components and end = inclusive_end(start, baseline["duration"]), never SR-042. |
| Owner 2026-11-25 (next to G36, golden G47) | R.anchored_window | Owner: "a day or week move of an anchored Guide Todo keeps the day count: both ends move by the same days (2027-01-30..02-27 + 1 day -> 01-31..02-28)". The week (x7) and day components move both ends after the G36 part, as SR-043 does for month portions; the pinned bridge (SR-051) and the recompute (SR-024) use the same rule for their day offsets. |
| SR-012 / bundle gap (2026-11-22) | G.duration_offset | "a week in a duration is 7 days and weekOfMonth in a duration is refused" (invalid_guide_rule) |
| SR-021 / SR-025 bundle gap (2026-11-22) | G.school_entry_anchor, R.move_school_entry_anchor(school_system=…) | "a Feb 29 school-entry anchor uses the single clamp" |
| SR-023 | R.anchored_window, R.shift_guide_row | "anchor를 알고 저장된 window가 "anchor + 규칙 + 저장 offset" 재계산과 시작일이 같으면, 이동 결과 window는 … resolveWindow(anchor, rule, 합산 offset)이다." |
| SR-024 | R.recompute_from_anchor | "pending이고 pinned가 아닌 규칙 기반 Todo의 baseline을 다시 계산하며, relativeOffset의 Δ는 그대로 다시 적용한다." |
| SR-025 | R.move_school_entry_anchor | "입학일 anchor는 새 출생 연도와 옛 출생 연도의 차이만큼 연도를 옮기고, 사용자가 고른 입학 연도 보정은 유지한다." |
| SR-029 / Q-11 | R.guide_items_to_create, G.windows_for_guide_add | "Guide를 추가하면 window_end < today인 항목은 Todo로 만들지 않는다(오늘 끝나는 항목은 만든다)." |
| SR-030 | R.resolve_custom_selection | "today는 그날, tomorrow는 다음 날(둘 다 day), thisWeek는 주 시작부터 7일, nextWeek는 그 7일 뒤 7일(week), month all은 1일–말일(month), early·mid·late는 1–10·11–20·21–말일(monthPortion), month date는 그날(day)이다." |
| SR-031 | P.week_start, P.apple_weekday | "주는 클라이언트 달력의 firstWeekday(1=일요일..7=토요일)에 시작하며, thisWeek는 오늘을 포함하는 주, nextWeek는 정확히 7일 뒤다." |
| SR-034 | R.resolve_custom_selection | "today가 서버 UTC 날짜에서 2일 넘게 떨어지면 invalid_today로 거부하고, firstWeekday가 1–7 정수가 아니면 invalid_first_weekday로 거부한다." |
| SR-040 | R.normalize_offset | "이동 offset의 성분은 year·month·weekOfYear·day뿐이고 … 저장 키는 year·month·week_of_year·day다." |
| SR-041 | R.sum_offsets, R.anchored_window | "기존 offset과 새 delta는 성분별로 더하고, anchor를 아는 Guide Todo는 합산 offset을 baseline에 한 번만 적용하므로 … (1월 31일 + 1개월 + 1개월 = 3월 31일)." |
| SR-042 | R.shift_inclusive_end, R.shift_stored_window | "이동한 끝은 (end + 1일) + offset − 1일이고, 그 값이 새 시작보다 앞서면 새 시작으로 자른다." (G32) |
| SR-043 | R.anchored_window (portion branch) | "연·월 성분을 기준 달에 먼저 더한 뒤 구간을 다시 구하고, 일·주 성분은 양끝에 더한다(2월 late + 1개월 = 3월 21–31일)." |
| SR-045 + owner | R._check_target (solo_shift, chain_shift) | "이동의 시작 Todo는 pending이어야 하며, 서버는 아니면 target_not_pending으로 거부한다." Owner: "Solo shift of a done Todo: refuse" |
| SR-047 | (no check, by design) | "min_interval_from_previous 위반은 어떤 쓰기도 거부하지 않고" |
| SR-050 | R.solo_shift | "단독 이동은 대상 Todo의 window와 intent만 바꾸고 다른 Todo는 그대로 두며" |
| SR-051 | R.shift_guide_row (soloRelative) | "none이면 relativeOffset(Δ), relativeOffset(x)이면 relativeOffset(x + Δ) … anchor를 알면 baseline 시작에서 "pinned 시작 + Δ"까지의 일수를 offset으로 쓴다(pinned bridge)." (G35) |
| SR-052 | R.shift_guide_row (soloPinned) | "soloPinned는 window를 Δ만큼 옮기고(끝은 SR-042) intent를 pinned(새 시작, 새 끝, 현재 precision)으로 바꾸며" |
| SR-060 / SR-061 / SR-062 | R.chain_scope, R.chain_order_key | "연쇄 후보는 시작 Todo와 subscription_id와 subject_member_id가 같은 pending Todo" / "window_start 오름차순(코드포인트), 같으면 sort_order 오름차순(없으면 맨 뒤), 같으면 id 오름차순(코드포인트)" / "시작 Todo와 suffix를 같은 delta로 한 번씩 옮긴다." |
| SR-063 / SR-064 | R.shift_guide_row (chain) | "none → relativeOffset(Δ), relativeOffset(x) → relativeOffset(x + Δ), pinned(s, e) → pinned(s + Δ, e')(끝은 SR-042)" / "window는 이동한 pin과 같다." |
| SR-065 / Q-05 | R.chain_shift (chain_intent_kind="pinned") | "서버는 mode: "chain"에 pinned chainIntent가 온 요청을 거부한다." |
| SR-067 / SR-070 / owner | R.chain_shift, R._custom_solo | "범위가 한 줄이고 그 Todo에 guide_id와 subscription_id가 없으면(Custom Todo), mode와 관계없이 결과 intent는 pinned(새 window)다." Owner: "Chain shift with a Custom Todo target: move that one Todo as a pinned solo move" |
| SR-071 / SR-075 / Q-10 | R.custom_shift_window, R.is_whole_month | "이전 window가 한 달 전체(1일–그 달 말일)이고 새 시작일이 1일이면 새 window는 새 시작일이 속한 달 전체다. 그 밖에는 끝 = 새 시작일 + (이전 끝 − 이전 시작)일이다." (G18–G22e) |
| SR-073 / Q-08 | R.drain_custom_create | "늦게 배출된 This Week·Next Week Custom Todo는 사용자가 고른 주의 미리보기 window를 pinned window로 그대로 만든다. 그 window가 이미 과거면 SR-074(Q-01)로 거부한다." |
| SR-074 / Q-01 | R.resolve_custom_selection, R.write_checks | "Custom Todo를 만들거나 window를 바꾸는 편집은 window_end가 오늘 이후여야 하며(오늘 끝나는 window는 허용)" |
| SR-080 / Q-02 | R.refuse_if_any_ends_before_today, R.write_checks | "사용자 이동이 쓰는 모든 줄(시작 Todo와 연쇄 뒤 Todo 전부)의 window_end가 오늘 이후여야 하며, 오늘 끝나는 window는 허용하고, 하나라도 어기면 이동 전체를 거부한다." |
| SR-090 / Q-06 | R.occurred_on_allowed, R.latest_civil_today | "occurred_on은 미래일 수 없다(오늘까지). 과거 날짜는 window보다 한참 이전이어도 허용한다." |
| SR-095 / Q-07 | R.recompute_from_anchor | Owner: "recompute only on a pending restore (a done restore keeps its window); a recomputed window that ends before today is restored as is" |
| ADR 0001, fuzzy-date-algorithm.md, guide-authoring.md | G.guide_baseline, G.first_window | "2. anchor에 distance 날짜 성분을 더한다. 3. target이 있으면 일치하는 날짜로 정렬한다. 4. windowDuration의 날짜 성분 또는 월 구간으로 양끝을 계산한다." / ADR 0001 선택지 1 "날짜 성분 duration의 끝을 start + duration − 1일로 계산한다." |
| guide-authoring.md | G.school_entry_anchor (KOREAN_ELEMENTARY) | "null 또는 누락이면 한국 초등(3월 1일, 출생연도 +7) 기본값 적용" |
| ADR 0003 / SR-004 | (display only; out of scope) | "저장 window와 selection.year/month/day는 그레고리력이고" — every function here is Gregorian. |

## Generator (design-calendar-v2 §4-5)

| File | Role |
|---|---|
| goldens.py | G01-G46 (52 rows) with machine-readable inputs; the generator refuses to write unless rules.py reproduces every one |
| ops.py | O1-O10 enumerations, row formats, chunk digests, the 28-year periodicity self-check, --table |
| calendar-oracle.py | CLI and launcher: copies the inputs into a temp root, runs oracle.py there confined by an audit hook, writes parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/ back or compares it byte for byte (--check, --check-quick); --rows, --table |
| oracle.py | the generator: header, shards, the fixture files, --rows and --table; runs only through calendar-oracle.py |
| check-cleanroom-log.py | did a clean-room session read outside its folder (exit 0 / 1 / 2) |

## Primitives (brief item 1)

| Need | Function |
|---|---|
| parse / format YYYY-MM-DD | P.parse, P.fmt, P.is_strict_civil_date |
| add days | P.add_days |
| add months / years, single clamp | P.add_months, P.add_years, P.add_components |
| month length, leap year | P.month_length, P.is_leap |
| weekday (ISO), Foundation numbering, configurable first weekday | P.iso_weekday, P.apple_weekday, P.week_start, P.iso_week_start |
| civil date in a zone | P.civil_date_in_zone (zoneinfo), P.civil_date_at_offset |
| integer conversion without datetime | P.days_from_civil, P.civil_from_days |
| cross-check vs datetime, every day 1600-01-01..2400-12-31 | P.cross_check (292560 days) |

## Where newer text overrides older text

- **Inclusive ends (ADR 0001 / SR-010) override guide-authoring.md.** guide-authoring.md's examples give exclusive ends: "{ "month": 1 }이면 계산된 windowEnd는 2029년 11월 1일" and JP uniform "windowEnd 2033-03-21". Its algorithm summary says "4. end = start + window_duration". The oracle uses SR-010 instead: 2029-10-31 and 2033-03-20 (selfcheck: guide-authoring examples).
- **Single clamp (owner decision, SR-014) overrides the iOS per-component clamp.** Owner: "contract wins, iOS double clamp is the defect".
- **Supported range 1900-2100 (owner, SR-001/SR-008)** is new; older text has no range.
- **Custom shifts (Q-10 plus its 2026-11-22 exception) override SR-071's plain day-count rule.** A whole-month window moved to a 1st stays a whole month.
- **The end of a pinned window moved by months follows SR-042 (ADR 0001 §5)**, not "pinned(s+Δ, e+Δ)" in the decision log. The catalog records this as C-11, which I only know from that entry.
- **Q-11 overrides the GuideDetailView "window_start < today" criterion.** The oracle uses window_end < today.
- **Solo shift of a done Todo (owner)** is refused. SR-045's exception says iOS moves it. That is code behaviour, not the contract.
- **Q-03 (client today ±1 day) replaces UTC−12 for the shift past check.** UTC−12 survives only for the Rules comparisons in SR-074, and SR-090 uses UTC+14.
- **The owner's weekOfMonth decision makes SR-013 "as written" the contract.** Week 1 is the partial week that holds day 1.

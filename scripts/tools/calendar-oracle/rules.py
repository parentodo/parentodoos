"""Date rules of docs/policies/domain/schedule-shift-rules.md, one function per rule.

Every function takes and returns "YYYY-MM-DD" strings and plain dicts/lists.
A refusal raises RuleError(code); code is the documented error name.

Offsets are dicts with any of: year, month, week_of_year (alias weekOfYear), day.
A window is {"start": s, "end": e} (both inclusive, SR-010).
An intent is {"kind": "none"} | {"kind": "relative", "offset": {...}}
           | {"kind": "pinned", "start": s, "end": e}.
A Guide baseline (what anchor + rule gives, see guide_rules.py) is
  {"start": s, "end": e, "portion": None | "early" | "mid" | "late",
   "duration": None | portion name | offset dict (the rule's window_duration)}.

Written clean-room by author A (design-calendar-v2 section 3) from the docs and owner decisions
only; then changed for the triage answers and owner decisions of 2026-11-22 (A-3 weekOfMonth
clip, G36 anchored re-resolve, bundle gaps). Each change has a selfcheck example with its id.
"""

import primitives as P

SUPPORTED_FIRST = "1900-01-01"
SUPPORTED_LAST = "2100-12-31"
PORTIONS = ("early", "mid", "late")


class RuleError(Exception):
    def __init__(self, code, detail=""):
        super().__init__(code if not detail else "%s: %s" % (code, detail))
        self.code = code


# ---------------------------------------------------------------------------
# SR-001  "window, pinned intent, occurred_on, anchor 날짜는 모두 YYYY-MM-DD 문자열이며,
#          파싱한 날짜를 다시 포맷했을 때 같은 문자열이어야 유효하다."
#         결정: "지원 날짜 범위는 1900-01-01..2100-12-31이다. 엄격한 civil date(형식 검사)와
#          지원 날짜(엄격하고 범위 안)를 나눈다." "1900년과 2100년(둘 다 평년)은 범위 안이다."
# ---------------------------------------------------------------------------
def is_strict_civil_date(s):
    return P.is_strict_civil_date(s)


def is_supported_civil_date(s):
    return P.is_strict_civil_date(s) and SUPPORTED_FIRST <= s <= SUPPORTED_LAST


# ---------------------------------------------------------------------------
# SR-008  "이동(단독·연쇄)이나 생성이 쓰는 window_start·window_end 중 하나라도
#          1900-01-01..2100-12-31(SR-001) 밖이면 그 요청 전체를 date_out_of_range로 거부하고
#          아무 줄도 쓰지 않는다."  세부: "서버는 이 검사를 과거 일정 검사(SR-080)보다 먼저 한다."
# ---------------------------------------------------------------------------
def require_supported(*dates):
    for s in dates:
        if not is_strict_civil_date(s):
            raise RuleError("invalid_civil_date", repr(s))
        if not is_supported_civil_date(s):
            raise RuleError("date_out_of_range", s)


def check_windows_in_range(windows):
    for w in windows:
        require_supported(w["start"], w["end"])


# SR-040 "이동 offset의 성분은 year·month·weekOfYear·day뿐이고, 시·분·초, calendar,
#         timeZone은 거부하며, 저장 키는 year·month·week_of_year·day다."
_OFFSET_KEYS = {"year": "year", "month": "month", "day": "day",
                "week_of_year": "week_of_year", "weekOfYear": "week_of_year"}


def normalize_offset(offset):
    out = {"year": 0, "month": 0, "week_of_year": 0, "day": 0}
    for k, v in (offset or {}).items():
        if k not in _OFFSET_KEYS or not isinstance(v, int) or isinstance(v, bool):
            raise RuleError("invalid_offset", "%s=%r" % (k, v))
        out[_OFFSET_KEYS[k]] += v
    return out


# ---------------------------------------------------------------------------
# SR-014  "연·월 성분을 먼저 더하고 일이 그 달에 없으면 말일로 자른 뒤 주(×7)와 일을 더한다
#          (1월 31일 + 1개월 = 2월 28일 또는 29일)."
#         결정: "연과 월을 함께 더한 뒤 한 번만 자른다(단일 clamp)."
#         예: "2028-02-29 + {1년, 1개월} = 2029-03-29, 2028-02-29 + {−1년, 1개월} = 2027-03-29."
# ---------------------------------------------------------------------------
def add_offset(s, offset):
    o = normalize_offset(offset)
    try:
        return P.add_components(s, o["year"], o["month"], o["week_of_year"], o["day"])
    except P.CivilDateError:
        # The result does not even have a four-digit year (e.g. {year: 8000}, G42).
        raise RuleError("date_out_of_range", "%s + %r" % (s, offset))


# SR-041 "기존 offset과 새 delta는 성분별로 더하고"
def sum_offsets(a, b):
    a, b = normalize_offset(a), normalize_offset(b)
    return {k: a[k] + b[k] for k in a}


def is_zero_offset(o):
    return all(v == 0 for v in normalize_offset(o).values())


# ---------------------------------------------------------------------------
# SR-010  "window_start와 window_end는 둘 다 기간에 들어가는 날이며, 날짜 성분 duration의 끝은
#          start + duration − 1일이다."  예외: "duration이 없으면 하루짜리(end = start)다.
#          start + duration이 start보다 뒤가 아니면 끝은 start다."
# ---------------------------------------------------------------------------
def inclusive_end(start, duration):
    if duration is None:
        return start
    past = add_offset(start, duration)
    if past <= start:
        return start
    return P.add_days(past, -1)


# ---------------------------------------------------------------------------
# SR-012 / SR-030  "월 구간 early·mid·late는 1–10일·11–20일·21일–말일(monthPortion)"
# ---------------------------------------------------------------------------
def month_portion_window(year, month, portion):
    last = P.month_length(year, month)
    first_day, last_day = {"early": (1, 10), "mid": (11, 20), "late": (21, last)}[portion]
    return {"start": P.fmt((year, month, first_day)), "end": P.fmt((year, month, last_day))}


def whole_month_window(year, month):
    return {"start": P.fmt((year, month, 1)), "end": P.fmt((year, month, P.month_length(year, month)))}


# SR-012  "precision은 year > month > week(주 성분 또는 정확히 7일) > period 순으로 정한다."
#         "duration이 없으면 하루(day)", 월 구간은 monthPortion.
def precision_for_duration(duration):
    if duration is None:
        return "day"
    if duration in PORTIONS:
        return "monthPortion"
    d = duration
    if d.get("year", 0) >= 1:
        return "year"
    if d.get("month", 0) >= 1:
        return "month"
    if any(d.get(k, 0) for k in ("weekOfMonth", "weekOfYear", "week_of_year")) or d.get("day") == 7:
        return "week"
    return "period"


# ---------------------------------------------------------------------------
# weekOfMonth.  SR-013 "weekOfMonth는 월요일 시작 주로 해석한다."
# Owner 2026-11-22: "week 1 = the partial week that holds day 1 (code today)."
# ---------------------------------------------------------------------------
def week_of_month(s, first_weekday=2):
    y, m, d = P.parse(s)
    lead = (P.apple_weekday(P.fmt((y, m, 1))) - first_weekday) % 7
    return (d - 1 + lead) // 7 + 1


def week_of_month_range(year, month, week, first_weekday=2):
    """Week number 'week' of the month (Monday..Sunday by default), clipped to the month.
    Week 1 is the partial week that holds day 1, so it starts on the 1st; the last week
    ends on the month's last day. None when that week does not exist in the month.
    Triage A-3 (owner "week 1 = the partial week that holds day 1"; SR-013 "첫 일치일";
    guide-authoring §3 "distance가 가리키는 달 안에서"): a day of the previous month is
    not a matching day, so base 2029-01-28 with week 1 of February starts 2029-02-01."""
    if week < 1:
        return None
    first = P.fmt((year, month, 1))
    last = P.fmt((year, month, P.month_length(year, month)))
    ws = P.add_days(P.week_start(first, first_weekday), 7 * (week - 1))
    if ws > last:
        return None
    return {"start": max(ws, first), "end": min(P.add_days(ws, 6), last)}


# ---------------------------------------------------------------------------
# SR-013  "규칙에 target(일·월, weekOfMonth)이 있으면 anchor + distance 당일을 포함해 그 뒤 첫
#          일치일을 시작으로 쓰고, 그 달에 없는 일(31일 등)은 다음 달 1일로, weekOfMonth는 월요일
#          시작 주로 해석한다."
#         Owner 2026-11-22: "weekOfMonth: when the base day is already inside the target week,
#          start on the base day (SR-013 as written)."
#         fuzzy-date-algorithm.md / guide-authoring.md: Calendar.nextDate(after: base-1day, matching: target)
# Open readings were settled by the 2026-11-22 triage: A-1 (missing day -> next month's 1st),
# A-3 (week clipped to the month), and the bundle gap ({month} targets are invalid).
# ---------------------------------------------------------------------------
# Bundle gaps (owner 2026-11-22): "a {month} target is invalid (refuse at bundle validation)".
# A target is exactly one of {"day": d} or {"weekOfMonth": w}.
def validate_target(target):
    if not target:
        return
    if set(target) == {"day"} and isinstance(target["day"], int) and 1 <= target["day"] <= 31:
        return
    if set(target) == {"weekOfMonth"} and isinstance(target["weekOfMonth"], int) and 1 <= target["weekOfMonth"] <= 6:
        return
    raise RuleError("invalid_guide_rule", "target %r" % (target,))


def align_to_target(base, target):
    validate_target(target)
    if not target:
        return base
    by, bm, bd = P.parse(base)
    if "weekOfMonth" in target:
        w = target["weekOfMonth"]
        y, m = by, bm
        for _ in range(24):
            r = week_of_month_range(y, m, w)
            if r is not None and r["end"] >= base:
                return max(r["start"], base)
            y, m, _d = P.add_months_ymd(y, m, 1, 1)
        raise RuleError("unalignable_target", repr(target))
    want_d = target["day"]
    y, m = by, bm
    for _ in range(3):
        if want_d <= P.month_length(y, m):
            cand = P.fmt((y, m, want_d))
        else:
            # "그 달에 없는 일(31일 등)은 다음 달 1일로"
            ny, nm, _d = P.add_months_ymd(y, m, 1, 1)
            cand = P.fmt((ny, nm, 1))
        if cand >= base:
            return cand
        y, m, _d = P.add_months_ymd(y, m, 1, 1)
    raise RuleError("unalignable_target", repr(target))


# ---------------------------------------------------------------------------
# SR-042  "이동한 끝은 (end + 1일) + offset − 1일이고, 그 값이 새 시작보다 앞서면 새 시작으로
#          자른다."  ADR 0001 §5: "끝 다음 날을 옮긴 뒤 하루를 뺀다."
# ---------------------------------------------------------------------------
def shift_inclusive_end(end, offset, new_start):
    e = P.add_days(add_offset(P.add_days(end, 1), offset), -1)
    return new_start if e < new_start else e


# ---------------------------------------------------------------------------
# SR-022  "구독 anchor나 birth_civil_date가 없는 Guide Todo는 이동을 거부하지 않고 저장된 window를
#          요청한 만큼 옮기며 offset은 relativeOffset에 더하고"   (stored path, no anchor)
# SR-041 예외 / Q-04: "anchor를 모르는 Guide Todo ... 월 이동을 반복하면 드리프트가 생긴다
#          (1월 31일 → 2월 28일 → 3월 28일)."  SR-042 결정 G32: "2027-01-31..01-31 + 1개월 →
#          02-28..02-28, 다시 + 1개월 → 03-28..03-31."
# SR-052  pinned window: "window를 Δ만큼 옮기고(끝은 SR-042)"
# ---------------------------------------------------------------------------
def shift_stored_window(window, offset):
    s = add_offset(window["start"], offset)
    return {"start": s, "end": shift_inclusive_end(window["end"], offset, s)}


# ---------------------------------------------------------------------------
# SR-023  "anchor를 알고 저장된 window가 'anchor + 규칙 + 저장 offset' 재계산과 시작일이 같으면,
#          이동 결과 window는 저장 window + delta가 아니라 resolveWindow(anchor, rule, 합산 offset)이다."
# SR-041  "anchor를 아는 Guide Todo는 합산 offset을 baseline에 한 번만 적용하므로 같은 월 이동을
#          반복해도 드리프트가 없다(1월 31일 + 1개월 + 1개월 = 3월 31일)."
# SR-043  "월 구간(early·mid·late) Guide window는 연·월 성분을 기준 달에 먼저 더한 뒤 구간을 다시
#          구하고, 일·주 성분은 양끝에 더한다(2월 late + 1개월 = 3월 21–31일)."
# G36 (owner 2026-11-22): "an anchored (anchor known) Guide Todo moved by months/years is
#          re-resolved from the rule with the summed offset; a one-day item stays one day
#          (2027-02-28 + 1 month -> 2027-03-28 only). SR-042's month-end stretch applies only on
#          the stored path (anchor unknown)."
# Owner 2026-11-25 (next to G36): "a day or week move of an anchored Guide Todo keeps the day
#          count: both ends move by the same days (2027-01-30..02-27 + 1 day -> 01-31..02-28)."
#   So the year and month components re-resolve: start = aligned baseline start + those components
#   (SR-014, triage A-4), end = the rule's window_duration on that start (SR-010), never SR-042.
#   The week (x7) and day components then move both ends, as SR-043 does for month portions. A
#   summed offset with days (a day move, the pinned bridge, a recompute) keeps the day count.
#   baseline["duration"] is the rule's window_duration (None = one day), as guide_rules gives it.
# ---------------------------------------------------------------------------
def anchored_window(baseline, offset):
    o = normalize_offset(offset)
    if baseline.get("portion"):
        y, m, _d = P.parse(baseline["start"])
        ny, nm, _d = P.add_months_ymd(y, m, 1, 12 * o["year"] + o["month"])
        w = month_portion_window(ny, nm, baseline["portion"])
        days = 7 * o["week_of_year"] + o["day"]
        return {"start": P.add_days(w["start"], days), "end": P.add_days(w["end"], days)}
    s = add_offset(baseline["start"], {"year": o["year"], "month": o["month"]})
    e = inclusive_end(s, baseline["duration"])
    days = 7 * o["week_of_year"] + o["day"]
    return {"start": P.add_days(s, days), "end": P.add_days(e, days)}


def _replays_stored(baseline, stored_offset, stored_window):
    # SR-023 예외: "재계산 시작일이 저장 시작일과 다르면 ... 저장 window에서 옮긴다."
    return anchored_window(baseline, stored_offset)["start"] == stored_window["start"]


# ---------------------------------------------------------------------------
# SR-051  soloRelative: "intent가 none이면 relativeOffset(Δ), relativeOffset(x)이면
#          relativeOffset(x + Δ)로 바꾸고, window는 저장 window + Δ다(anchor를 알면 SR-023)."
#         예외: "기존 intent가 pinned면 pin을 버린다. anchor를 모르면 relativeOffset(Δ)로 새로 시작하고,
#          anchor를 알면 baseline 시작에서 'pinned 시작 + Δ'까지의 일수를 offset으로 쓴다(pinned bridge)."
#         G35: baseline 2027-01-30..01-31, pinned +1개월(02-28..02-28) 뒤 +1일 soloRelative → 03-01..03-02.
# SR-063  chain: "none → relativeOffset(Δ), relativeOffset(x) → relativeOffset(x + Δ),
#          pinned(s, e) → pinned(s + Δ, e')(끝은 SR-042)"
# SR-064  "연쇄 안의 pinned Todo는 pin 시작·끝을 같은 규칙으로 옮기고, window는 이동한 pin과 같다."
# SR-052  soloPinned: "window를 Δ만큼 옮기고(끝은 SR-042) intent를 pinned(새 시작, 새 끝, 현재
#          precision)으로 바꾸며"
# ---------------------------------------------------------------------------
def shift_guide_row(window, intent, delta, mode, baseline=None):
    """One Guide Todo row. mode: 'soloRelative' | 'soloPinned' | 'chain'.
    baseline: the anchor + rule window (offset zero) when the anchor is known, else None."""
    kind = (intent or {"kind": "none"})["kind"]
    if mode == "soloPinned":
        w = shift_stored_window(window, delta)
        return w, {"kind": "pinned", "start": w["start"], "end": w["end"]}
    if kind == "pinned":
        if mode == "chain":
            pin = shift_stored_window({"start": intent["start"], "end": intent["end"]}, delta)
            return pin, {"kind": "pinned", "start": pin["start"], "end": pin["end"]}
        # soloRelative on a pinned row drops the pin.
        if baseline is None:
            return shift_stored_window(window, delta), {"kind": "relative", "offset": normalize_offset(delta)}
        target_start = add_offset(intent["start"], delta)
        n = P.days_between(baseline["start"], target_start)
        off = normalize_offset({"day": n})
        return anchored_window(baseline, off), {"kind": "relative", "offset": off}
    old = (intent or {}).get("offset") if kind == "relative" else None
    new_off = sum_offsets(old or {}, delta)
    if baseline is not None and _replays_stored(baseline, old or {}, window):
        w = anchored_window(baseline, new_off)
    else:
        w = shift_stored_window(window, delta)
    return w, {"kind": "relative", "offset": new_off}


# ---------------------------------------------------------------------------
# SR-075  "Custom Todo 이동의 새 시작일은 스테퍼면 이전 시작일 + 단계 offset(SR-014, 말일에서 잘림),
#          날짜 선택이면 고른 날이다. 이전 window가 한 달 전체(1일–그 달 말일)이고 새 시작일이 1일이면
#          새 window는 새 시작일이 속한 달 전체다. 그 밖에는 끝 = 새 시작일 + (이전 끝 − 이전 시작)일이다."
# Owner Q-10 exception: "Feb 1-28 +1 month -> Mar 1-31".
# SR-071 / SR-070: intent is pinned to the new window.
# ---------------------------------------------------------------------------
def is_whole_month(window):
    y, m, d = P.parse(window["start"])
    return d == 1 and window["end"] == P.fmt((y, m, P.month_length(y, m)))


def custom_shift_window(window, offset=None, picked=None):
    if (offset is None) == (picked is None):
        raise ValueError("give exactly one of offset (stepper) or picked (date picker)")
    new_start = picked if picked is not None else add_offset(window["start"], offset)
    y, m, d = P.parse(new_start)
    if is_whole_month(window) and d == 1:
        return whole_month_window(y, m)
    return {"start": new_start, "end": P.add_days(new_start, P.days_between(window["start"], window["end"]))}


# ---------------------------------------------------------------------------
# SR-080  "사용자 이동이 쓰는 모든 줄(시작 Todo와 연쇄 뒤 Todo 전부)의 window_end가 오늘 이후여야
#          하며, 오늘 끝나는 window는 허용하고, 하나라도 어기면 이동 전체를 거부한다."
# SR-074  "Custom Todo를 만들거나 window를 바꾸는 편집은 window_end가 오늘 이후여야 하며(오늘 끝나는
#          window는 허용)"
# Q-01, Q-02 (owner-decisions.txt).
# ---------------------------------------------------------------------------
def refuse_if_any_ends_before_today(windows, today):
    for w in windows:
        if w["end"] < today:
            raise RuleError("window_end_before_today", "%s < %s" % (w["end"], today))


def write_checks(windows, today):
    """SR-008 range first, then SR-080 past (SR-008 세부)."""
    check_windows_in_range(windows)
    refuse_if_any_ends_before_today(windows, today)


# SR-011 "모든 window는 start ≤ end이고, 저장된 window가 start > end이면 이동은 고치지 않고 거부한다."
def require_well_formed(window):
    if not (is_strict_civil_date(window["start"]) and is_strict_civil_date(window["end"])):
        raise RuleError("invalid_existing_civil_date")
    if window["start"] > window["end"]:
        raise RuleError("invalid_existing_civil_date", "start after end")


# SR-015 "status == pending && window_end < today(문자열 비교)이면 기한 지남"
def is_overdue(status, window_end, today):
    return status == "pending" and window_end < today


# ---------------------------------------------------------------------------
# Shift entry points (solo / chain).
# SR-045 "이동의 시작 Todo는 pending이어야 하며, 서버는 아니면 target_not_pending으로 거부한다."
#   owner: "Solo shift of a done Todo: refuse (as the server, same as the chain rule)."
# SR-022 "anchor_backfill: 'conflict' 구독의 Todo만 이동을 거부한다."  (guide_anchor_conflict)
# SR-067 / owner: "Chain shift with a Custom Todo target: move that one Todo as a pinned solo move."
# SR-065 / Q-05: "서버는 mode: 'chain'에 pinned chainIntent가 온 요청을 거부한다."
# SR-060 "연쇄 후보는 시작 Todo와 subscription_id와 subject_member_id가 같은 pending Todo"
# SR-061 "후보는 window_start 오름차순(코드포인트), 같으면 sort_order 오름차순(없으면 맨 뒤), 같으면
#         id 오름차순(코드포인트, 로캘 비교 아님)으로 정렬하고"
# SR-062 "연쇄 이동은 시작 Todo와 suffix를 같은 delta로 한 번씩 옮긴다."
# SR-047 "min_interval_from_previous 위반은 어떤 쓰기도 거부하지 않고"
# A todo: {"id", "status", "start", "end", "intent", "guide_id", "subscription_id",
#          "subject_member_id", "sort_order", "baseline" (optional), "anchor_conflict" (optional)}
# ---------------------------------------------------------------------------
def is_custom(todo):
    return not todo.get("guide_id") and not todo.get("subscription_id")


def chain_order_key(todo):
    so = todo.get("sort_order")
    # Python str comparison is by code point, as SR-061 requires.
    return (todo["start"], 0 if so is not None else 1, so if so is not None else 0, todo["id"])


def _custom_solo(todo, delta, today):
    w = custom_shift_window({"start": todo["start"], "end": todo["end"]}, offset=delta)
    write_checks([w], today)
    return [{"id": todo["id"], "start": w["start"], "end": w["end"],
             "intent": {"kind": "pinned", "start": w["start"], "end": w["end"]}}]


def _check_target(todo):
    require_well_formed({"start": todo["start"], "end": todo["end"]})
    if todo.get("status") != "pending":
        raise RuleError("target_not_pending")
    if todo.get("anchor_conflict"):
        raise RuleError("guide_anchor_conflict")


def solo_shift(todo, delta, mode, today):
    """SR-050 "단독 이동은 대상 Todo의 window와 intent만 바꾸고 다른 Todo는 그대로 두며"

    A zero delta is accepted and rewrites the same window (server behaviour). That is not a
    contract (SR-053, C-08 "규칙이 없다"; triage A-6), so no golden or fixture row uses a
    zero delta (ops.py asserts it)."""
    _check_target(todo)
    if is_custom(todo):
        return _custom_solo(todo, delta, today)
    w, intent = shift_guide_row({"start": todo["start"], "end": todo["end"]},
                                todo.get("intent"), delta, mode, todo.get("baseline"))
    write_checks([w], today)
    return [{"id": todo["id"], "start": w["start"], "end": w["end"], "intent": intent}]


def chain_scope(todos, target_id):
    target = next(t for t in todos if t["id"] == target_id)
    same = [t for t in todos
            if t.get("status") == "pending"
            and t.get("subscription_id") == target.get("subscription_id")
            and t.get("subject_member_id") == target.get("subject_member_id")
            and t.get("guide_id") == target.get("guide_id")]
    same.sort(key=chain_order_key)
    i = [t["id"] for t in same].index(target_id)
    return same[i:]


def chain_shift(todos, target_id, delta, today, chain_intent_kind="relative"):
    if chain_intent_kind == "pinned":
        raise RuleError("invalid_chain_intent")
    target = next((t for t in todos if t["id"] == target_id), None)
    if target is None:
        raise RuleError("target_not_in_scope")
    _check_target(target)
    if is_custom(target):
        return _custom_solo(target, delta, today)
    if not target.get("subscription_id"):
        raise RuleError("target_not_in_scope")
    scope = chain_scope(todos, target_id)
    out = []
    for t in scope:
        require_well_formed({"start": t["start"], "end": t["end"]})
        if t.get("anchor_conflict"):
            raise RuleError("guide_anchor_conflict")
        w, intent = shift_guide_row({"start": t["start"], "end": t["end"]},
                                    t.get("intent"), delta, "chain", t.get("baseline"))
        out.append({"id": t["id"], "start": w["start"], "end": w["end"], "intent": intent})
    write_checks(out, today)
    return out


# ---------------------------------------------------------------------------
# SR-024 / SR-095 / Q-07: recompute from the (current) anchor.
# SR-024 "Member birth_civil_date가 바뀌면 그 Member가 anchor 주인인 pending이고 pinned가 아닌 규칙
#          기반 Todo의 baseline을 다시 계산하며, relativeOffset의 Δ는 그대로 다시 적용한다."
#         "재계산으로 끝이 오늘보다 이전이 되어도 거부하지 않고"
# Q-07 details: "recompute only on a pending restore (a done restore keeps its window); a recomputed
#          window that ends before today is restored as is"
# ---------------------------------------------------------------------------
def recompute_from_anchor(window, intent, status, new_baseline):
    kind = (intent or {"kind": "none"})["kind"]
    if status != "pending" or kind == "pinned" or new_baseline is None:
        return dict(window)
    off = intent.get("offset", {}) if kind == "relative" else {}
    return anchored_window(new_baseline, off)


# ---------------------------------------------------------------------------
# SR-025 "입학일 anchor는 새 출생 연도와 옛 출생 연도의 차이만큼 연도를 옮기고, 사용자가 고른 입학
#          연도 보정은 유지한다."  예외: "연도 차이가 0이면 그대로 둔다."
# ---------------------------------------------------------------------------
# Bundle gaps (owner 2026-11-22): "a Feb 29 school-entry anchor uses the single clamp". With the
# school system's entry day the move clamps once from that day, so a Feb 29 entry day moved into
# a common year and back returns to Feb 29 (no double clamp). Without it, SR-014 on the date.
def move_school_entry_anchor(anchor_date, old_birth, new_birth, school_system=None):
    diff = P.parse(new_birth)[0] - P.parse(old_birth)[0]
    if diff == 0:
        return anchor_date
    if school_system is None:
        return P.add_years(anchor_date, diff)
    y = P.parse(anchor_date)[0] + diff
    m, d = school_system["entry_month"], school_system["entry_day"]
    return P.fmt((y, m, min(d, P.month_length(y, m))))


# ---------------------------------------------------------------------------
# SR-030  "today는 그날, tomorrow는 다음 날(둘 다 day), thisWeek는 주 시작부터 7일, nextWeek는 그 7일
#          뒤 7일(week), month all은 1일–말일(month), early·mid·late는 1–10·11–20·21–말일
#          (monthPortion), month date는 그날(day)이다."
# SR-031  "주는 클라이언트 달력의 firstWeekday(1=일요일..7=토요일)에 시작하며, thisWeek는 오늘을
#          포함하는 주, nextWeek는 정확히 7일 뒤다."
# SR-034  "today가 서버 UTC 날짜에서 2일 넘게 떨어지면 invalid_today로 거부하고, firstWeekday가 1–7
#          정수가 아니면 invalid_first_weekday로 거부한다."
# SR-074 / Q-01: refuse a window that ends before today.  SR-001: years 1900-2100.
# selection: {"kind": "today"|"tomorrow"|"thisWeek"|"nextWeek"}
#          | {"kind": "month", "year", "month", "part": "all"|"early"|"mid"|"late"}
#          | {"kind": "monthDate", "year", "month", "day"}
# ---------------------------------------------------------------------------
def resolve_custom_selection(selection, today, first_weekday, server_utc_date=None):
    if not is_strict_civil_date(today):
        raise RuleError("invalid_today")
    if server_utc_date is not None and abs(P.days_between(server_utc_date, today)) > 2:
        raise RuleError("invalid_today")
    if not isinstance(first_weekday, int) or isinstance(first_weekday, bool) or not 1 <= first_weekday <= 7:
        raise RuleError("invalid_first_weekday")
    k = selection.get("kind")
    if k == "today":
        w, prec = {"start": today, "end": today}, "day"
    elif k == "tomorrow":
        t = P.add_days(today, 1)
        w, prec = {"start": t, "end": t}, "day"
    elif k in ("thisWeek", "nextWeek"):
        ws = P.week_start(today, first_weekday)
        if k == "nextWeek":
            ws = P.add_days(ws, 7)
        w, prec = {"start": ws, "end": P.add_days(ws, 6)}, "week"
    elif k in ("month", "monthDate"):
        y, m = selection.get("year"), selection.get("month")
        if not isinstance(y, int) or not 1900 <= y <= 2100 or not isinstance(m, int) or not 1 <= m <= 12:
            raise RuleError("invalid_selection")
        if k == "monthDate":
            d = selection.get("day")
            if not isinstance(d, int) or not 1 <= d <= P.month_length(y, m):
                raise RuleError("invalid_selection")
            s = P.fmt((y, m, d))
            w, prec = {"start": s, "end": s}, "day"
        else:
            part = selection.get("part", "all")
            if part == "all":
                w, prec = whole_month_window(y, m), "month"
            elif part in PORTIONS:
                w, prec = month_portion_window(y, m, part), "monthPortion"
            else:
                raise RuleError("invalid_selection")
    else:
        raise RuleError("invalid_selection")
    write_checks([w], today)
    return {"start": w["start"], "end": w["end"], "precision": prec}


# SR-073 + Q-08: draining a queued Custom create on a later day.
#  "month 선택은 오늘로 다시 고정하고(같은 window), today·tomorrow·날짜 선택은 저장된 그날을 month date
#   선택으로 바꾸며"; Q-08 "늦게 배출된 This Week·Next Week Custom Todo는 사용자가 고른 주의 미리보기
#   window를 pinned window로 그대로 만든다. 그 window가 이미 과거면 SR-074(Q-01)로 거부한다."
#  So for every kind the queued preview window is kept, then checked with the drain-time today.
def drain_custom_create(preview_window, drain_today):
    w = {"start": preview_window["start"], "end": preview_window["end"]}
    write_checks([w], drain_today)
    return w


# SR-029 / Q-11 "Guide를 추가하면 window_end < today인 항목은 Todo로 만들지 않는다(오늘 끝나는 항목은
#          만든다)."  Owner: "Guide upgrade never creates a Todo whose window already ended (same as Q-11)."
#          "Q-11 'today': the device today at drain (send) time."
def guide_items_to_create(windows, today):
    return [w for w in windows if not w["end"] < today]


# SR-090 / Q-06 "occurred_on은 미래일 수 없다(오늘까지). 과거 날짜는 window보다 한참 이전이어도 허용한다."
def occurred_on_allowed(occurred_on, today):
    return is_strict_civil_date(occurred_on) and occurred_on <= today


# ---------------------------------------------------------------------------
# Which "today".
# SR-006 / Q-03 "이동 요청은 클라이언트의 civil today를 싣는다. 서버는 그 값이 서버 UTC 날짜 ±1일 안일
#          때만 받고, 그 today로 과거 일정 검사(SR-080)를 한다."
# SR-074 Rules: "가장 이른 civil date(UTC−12) 기준으로 비교한다."
# SR-090 Rules: "가장 늦은 civil date(UTC+14) 기준으로 비교한다."
# ---------------------------------------------------------------------------
def accept_shift_today(client_today, server_utc_date):
    if not is_strict_civil_date(client_today):
        raise RuleError("invalid_today")
    if abs(P.days_between(server_utc_date, client_today)) > 1:
        raise RuleError("invalid_today")
    return client_today


def earliest_civil_today(epoch_seconds):
    return P.civil_date_at_offset(epoch_seconds, -12)


def latest_civil_today(epoch_seconds):
    return P.civil_date_at_offset(epoch_seconds, 14)


# SR-006 "iOS는 기기 시간대의 오늘 civil date"
def device_today(epoch_seconds, zone):
    return P.civil_date_in_zone(epoch_seconds, zone)

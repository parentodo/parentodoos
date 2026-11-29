"""First window of a Guide Todo from its anchor and rule.

Sources: docs/adr/0001-guide-window-end-inclusive.md, docs/adr/0002-civil-guide-anchor-on-subscription.md,
docs/policies/domain/fuzzy-date-algorithm.md "Guide 규칙 계산", docs/policies/domain/guide-authoring.md
"알고리즘 요약", schedule-shift-rules.md SR-010, SR-012, SR-013, SR-014, SR-020, SR-021, SR-029, SR-008.
"""

import primitives as P
import rules as R

# guide-authoring.md: "school_system ... null 또는 누락이면 한국 초등(3월 1일, 출생연도 +7) 기본값 적용"
KOREAN_ELEMENTARY = {"entry_month": 3, "entry_day": 1, "birth_year_offset": 7}


# ---------------------------------------------------------------------------
# guide-authoring.md 알고리즘 요약 1:
#   "birth_date → member.birthDate; due_date → member.birthDate (태아일 때 = 예정일);
#    school_entry_date → birthYear + birth_year_offset, entry_month/entry_day"
# ADR 0002 / SR-021: "출생일은 Member birth_civil_date(YYYY-MM-DD)로, 입학일 anchor는 구독의
#   anchor: {kind, date, school_system, entry_year}로 저장하고"
# ADR 0002 선택지 1: "입학일 Guide는 새 출생 연도 + school_system 기준 연차 + 사용자 보정(저장된
#   entry_year와 기준 연도의 차이)으로 계산한다."
# ---------------------------------------------------------------------------
# Bundle gaps (owner 2026-11-22): "a Feb 29 school-entry anchor uses the single clamp", so an
# entry day the year does not have is clamped once to the month's last day (SR-014).
def school_entry_anchor(birth_civil_date, school_system=None, entry_year=None):
    ss = school_system or KOREAN_ELEMENTARY
    by = P.parse(birth_civil_date)[0]
    year = entry_year if entry_year is not None else by + ss["birth_year_offset"]
    return P.fmt((year, ss["entry_month"], min(ss["entry_day"], P.month_length(year, ss["entry_month"]))))


def anchor_date(anchor_type, birth_civil_date=None, subscription_anchor=None):
    """SR-020 "anchor는 birth_date·due_date(Member의 birth_civil_date), school_entry_date·
    wedding_date(Guide 구독의 anchor.date, 종류가 같을 때만) 넷이다."
    Returns None when the anchor is not known (SR-022 path)."""
    if anchor_type in ("birth_date", "due_date"):
        return birth_civil_date
    if anchor_type in ("school_entry_date", "wedding_date"):
        sa = subscription_anchor or {}
        if sa.get("kind") == anchor_type and sa.get("anchor_backfill") != "conflict":
            return sa.get("date")
        return None
    raise R.RuleError("unknown_anchor_type", anchor_type)


# ---------------------------------------------------------------------------
# fuzzy-date-algorithm.md "Guide 규칙 계산":
#   "2. anchor에 distance 날짜 성분을 더한다. 3. target이 있으면 일치하는 날짜로 정렬한다.
#    4. windowDuration의 날짜 성분 또는 월 구간으로 양끝을 계산한다."
# SR-014 single clamp for distance; SR-013 target; SR-010 inclusive end (ADR 0001 선택지 1:
#   "날짜 성분 duration의 끝을 start + duration − 1일로 계산한다."); SR-012 portions/precision.
# Returns the baseline used by rules.anchored_window as well.
# ---------------------------------------------------------------------------
def _distance_offset(distance):
    d = dict(distance or {})
    return {"year": d.get("year", 0), "month": d.get("month", 0),
            "week_of_year": d.get("weekOfYear", d.get("week_of_year", 0)), "day": d.get("day", 0)}


# Bundle gaps (owner 2026-11-22): "a week in a duration is 7 days and weekOfMonth in a duration is
# refused". A date-component window_duration may use only year, month, weekOfYear and day.
_DURATION_KEYS = {"year", "month", "weekOfYear", "day"}


def duration_offset(duration):
    """The rule's window_duration as an offset dict, a portion name, or None (one day)."""
    if duration is None or duration in R.PORTIONS:
        return duration
    if not isinstance(duration, dict) or not set(duration) <= _DURATION_KEYS:
        raise R.RuleError("invalid_guide_rule", "window_duration %r" % (duration,))
    return {"year": duration.get("year", 0), "month": duration.get("month", 0),
            "week_of_year": duration.get("weekOfYear", 0), "day": duration.get("day", 0)}


def guide_baseline(anchor, rule):
    if rule.get("calendar", "gregorian") != "gregorian":
        # SR-007 "schedule_rule.calendar가 .gregorian이 아니면 iOS 생성 검증이 쓰기 전에 거부한다."
        raise R.RuleError("unsupported_calendar", rule.get("calendar"))
    base = R.add_offset(anchor, _distance_offset(rule.get("distance")))
    start = R.align_to_target(base, rule.get("target"))
    duration = rule.get("window_duration")
    dur = duration_offset(duration)
    if dur in R.PORTIONS:
        y, m, _d = P.parse(start)
        w = R.month_portion_window(y, m, dur)
        return {"start": w["start"], "end": w["end"], "portion": dur, "duration": dur,
                "precision": "monthPortion"}
    return {"start": start, "end": R.inclusive_end(start, dur), "portion": None, "duration": dur,
            "precision": R.precision_for_duration(duration)}


def first_window(anchor, rule):
    """The first window of one Guide item. Refuses with date_out_of_range (SR-008:
    "오류 코드는 이동과 생성(M-GUIDE GR-10의 Guide 생성 포함)이 같다")."""
    b = guide_baseline(anchor, rule)
    R.require_supported(b["start"], b["end"])
    return {"start": b["start"], "end": b["end"], "precision": b["precision"]}


def windows_for_guide_add(anchor, items, today):
    """SR-029 / Q-11: items whose window already ended (window_end < today) are not created.
    An item whose window is out of the supported range refuses the add (SR-008, whole request)."""
    out = []
    for it in items:
        w = first_window(anchor, it["schedule_rule"])
        if not w["end"] < today:
            out.append(dict(w, id=it["id"]))
    return out

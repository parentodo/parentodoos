"""Self-check for the clean-room calendar oracle.

Run: python3 -I calendar-oracle/selfcheck.py   (exit 0 only if everything passes)

Every expected value below was worked out by hand from the doc text named in
the example's rule id; quoted G-ids are the doc's own golden examples.
"""

import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import primitives as P  # noqa: E402
import rules as R  # noqa: E402
import guide_rules as G  # noqa: E402

EXAMPLES = []


def ex(rule_id, desc):
    def deco(fn):
        EXAMPLES.append((rule_id, desc, fn))
        return fn
    return deco


def W(s, e):
    return {"start": s, "end": e}


def refused(code, fn, *a, **k):
    try:
        fn(*a, **k)
    except R.RuleError as e:
        return e.code == code or ("got %s" % e.code)
    return "not refused"


# --------------------------------------------------------------- primitives
@ex("SR-001", "strict civil date: format must round-trip")
def _():
    return (R.is_strict_civil_date("2028-02-29") and not R.is_strict_civil_date("2027-02-29")
            and not R.is_strict_civil_date("2027-2-01") and not R.is_strict_civil_date("10027-01-10")
            and not R.is_strict_civil_date("2027-13-01") and not R.is_strict_civil_date("2027-04-31"))


@ex("SR-001", "supported range 1900-01-01..2100-12-31 is inclusive")
def _():
    return (R.is_supported_civil_date("1900-01-01") and R.is_supported_civil_date("2100-12-31")
            and not R.is_supported_civil_date("1899-12-31") and not R.is_supported_civil_date("2101-01-01"))


@ex("SR-001", "1900 and 2100 are common years; 2000 is leap")
def _():
    return (P.month_length(1900, 2), P.month_length(2100, 2), P.month_length(2000, 2),
            R.is_strict_civil_date("1900-02-29"), R.is_strict_civil_date("2100-02-29")) == (28, 28, 29, False, False)


@ex("SR-002", "year end: 2027-12-31 + 1 day = 2028-01-01; 2028-01-01 - 1 day = 2027-12-31")
def _():
    return P.add_days("2027-12-31", 1) == "2028-01-01" and P.add_days("2028-01-01", -1) == "2027-12-31"


@ex("SR-031", "weekdays: 1900-01-01 Monday, 2100-12-31 Friday, 2027-03-01 Monday")
def _():
    return (P.iso_weekday("1900-01-01"), P.iso_weekday("2100-12-31"), P.iso_weekday("2027-03-01")) == (1, 5, 1)


@ex("SR-006", "civil date in a zone: instant 2026-11-22T15:30Z is 11-23 in Seoul, 11-22 in LA")
def _():
    t = P.days_from_civil(2026, 11, 22) * 86400 + 15 * 3600 + 30 * 60
    return (R.device_today(t, "Asia/Seoul"), R.device_today(t, "America/Los_Angeles"),
            R.earliest_civil_today(t), R.latest_civil_today(t)) == ("2026-11-23", "2026-11-22", "2026-11-22", "2026-11-23")


# --------------------------------------------------------------- SR-014 clamp
@ex("SR-014", "Jan 31 + 1 month = Feb 28 (2027) / Feb 29 (2028)")
def _():
    return R.add_offset("2027-01-31", {"month": 1}) == "2027-02-28" and R.add_offset("2028-01-31", {"month": 1}) == "2028-02-29"


@ex("SR-014", "single clamp: 2028-02-29 + {1y,1m} = 2029-03-29 (doc example)")
def _():
    return R.add_offset("2028-02-29", {"year": 1, "month": 1}) == "2029-03-29"


@ex("SR-014", "single clamp: 2028-02-29 + {-1y,1m} = 2027-03-29 (doc example)")
def _():
    return R.add_offset("2028-02-29", {"year": -1, "month": 1}) == "2027-03-29"


@ex("SR-014", "Feb 29 + 1 year clamps to Feb 28; + 4 years stays Feb 29")
def _():
    return R.add_offset("2024-02-29", {"year": 1}) == "2025-02-28" and R.add_offset("2024-02-29", {"year": 4}) == "2028-02-29"


@ex("SR-014", "negative move: 2028-03-31 - 1 month = 2028-02-29; 2027-03-31 - 1 month = 2027-02-28")
def _():
    return R.add_offset("2028-03-31", {"month": -1}) == "2028-02-29" and R.add_offset("2027-03-31", {"month": -1}) == "2027-02-28"


@ex("SR-014", "month first, then weeks and days: 2027-01-31 + {1m, 1d} = 2027-03-01")
def _():
    return R.add_offset("2027-01-31", {"month": 1, "day": 1}) == "2027-03-01"


@ex("SR-014", "year end by month: 2027-12-31 + 2 months = 2028-02-29; 1900-03-31 - 1 month = 1900-02-28")
def _():
    return R.add_offset("2027-12-31", {"month": 2}) == "2028-02-29" and R.add_offset("1900-03-31", {"month": -1}) == "1900-02-28"


# --------------------------------------------------------------- SR-010/012 ends
@ex("SR-010", "ADR 0001: {day: 7} from 2027-03-01 ends 03-07 (7 days, not 8)")
def _():
    return R.inclusive_end("2027-03-01", {"day": 7}) == "2027-03-07"


@ex("SR-010", "ADR 0001: {month: 1} from 2027-01-28/29/30/31 all end 2027-02-27")
def _():
    return {R.inclusive_end("2027-01-%02d" % d, {"month": 1}) for d in (28, 29, 30, 31)} == {"2027-02-27"}


@ex("SR-010", "ADR 0001: {month: 1} from 2028-01-29/30/31 all end 2028-02-28")
def _():
    return {R.inclusive_end("2028-01-%02d" % d, {"month": 1}) for d in (29, 30, 31)} == {"2028-02-28"}


@ex("SR-010", "no duration = one day; a non-positive duration ends on start")
def _():
    return R.inclusive_end("2027-05-05", None) == "2027-05-05" and R.inclusive_end("2027-05-05", {"day": 0}) == "2027-05-05" \
        and R.inclusive_end("2027-05-05", {"day": -3}) == "2027-05-05"


@ex("SR-012", "late Feb 2028 = 21..29; late Feb 2100 = 21..28; early = 1..10; mid = 11..20")
def _():
    return (R.month_portion_window(2028, 2, "late") == W("2028-02-21", "2028-02-29")
            and R.month_portion_window(2100, 2, "late") == W("2100-02-21", "2100-02-28")
            and R.month_portion_window(2027, 4, "early") == W("2027-04-01", "2027-04-10")
            and R.month_portion_window(2027, 4, "mid") == W("2027-04-11", "2027-04-20"))


@ex("SR-012", "precision: None day, 7 days week, 10 days period, month, year, portion")
def _():
    f = R.precision_for_duration
    return [f(None), f({"day": 7}), f({"day": 10}), f({"month": 1}), f({"year": 1}), f("late"), f({"year": 1, "month": 1})] == \
        ["day", "week", "period", "month", "year", "monthPortion", "year"]


# --------------------------------------------------------------- SR-013 target / weekOfMonth
@ex("SR-013", "day target includes the base day; a passed day goes to next month")
def _():
    return (R.align_to_target("2033-07-01", {"day": 20}) == "2033-07-20"
            and R.align_to_target("2033-07-20", {"day": 20}) == "2033-07-20"
            and R.align_to_target("2033-07-21", {"day": 20}) == "2033-08-20")


@ex("SR-013", "day 31 missing in the month -> 1st of the next month")
def _():
    return R.align_to_target("2027-04-05", {"day": 31}) == "2027-05-01" and R.align_to_target("2027-02-10", {"day": 30}) == "2027-03-01"


@ex("SR-013", "weekOfMonth (Monday weeks, week 1 holds day 1): 2029-05-01 -> week 2 starts 05-07")
def _():
    return R.week_of_month("2029-05-01") == 1 and R.week_of_month("2029-05-07") == 2 and R.align_to_target("2029-05-01", {"weekOfMonth": 2}) == "2029-05-07"


@ex("SR-013", "owner: base inside the target week starts on the base day")
def _():
    # 2029-05-09 (Wed) is in week 2 (05-07..05-13) -> start 05-09; week 1 from 05-01 (Tue, week 1 = 04-30..05-06) -> 05-01
    return R.align_to_target("2029-05-09", {"weekOfMonth": 2}) == "2029-05-09" and R.align_to_target("2029-05-01", {"weekOfMonth": 1}) == "2029-05-01"


@ex("SR-013", "base after the target week -> that week of the next month")
def _():
    # 2029-05-20 is after week 2 of May -> June 2029: 06-01 is Friday, week 1 = 05-28..06-03, week 2 = 06-04..06-10
    return R.align_to_target("2029-05-20", {"weekOfMonth": 2}) == "2029-06-04"


# --------------------------------------------------------------- guide first windows
@ex("ADR-0002/guide-authoring", "school entry anchors: KR 2020 -> 2027-03-01, JP middle -> 2033-04-01, US -> 2026-09-01")
def _():
    return (G.school_entry_anchor("2020-05-10"),
            G.school_entry_anchor("2020-05-10", {"entry_month": 4, "entry_day": 1, "birth_year_offset": 13}),
            G.school_entry_anchor("2020-05-10", {"entry_month": 9, "entry_day": 1, "birth_year_offset": 6})) == \
        ("2027-03-01", "2033-04-01", "2026-09-01")


@ex("guide-authoring", "KR grade 3: early 2029-03-01..10, week 2 2029-05-07..13, sports day month 2029-10-01..31 (ADR 0001 end)")
def _():
    a = "2027-03-01"
    return (G.first_window(a, {"distance": {"year": 2}, "window_duration": "early"}) == dict(W("2029-03-01", "2029-03-10"), precision="monthPortion")
            and G.first_window(a, {"distance": {"year": 2, "month": 2}, "target": {"weekOfMonth": 2}, "window_duration": {"day": 7}})
            == dict(W("2029-05-07", "2029-05-13"), precision="week")
            and G.first_window(a, {"distance": {"year": 2, "month": 7}, "window_duration": {"month": 1}})
            == dict(W("2029-10-01", "2029-10-31"), precision="month"))


@ex("guide-authoring", "US grade 8: mid 2034-08-11..20; Field Day 2035-05-07..13")
def _():
    a = "2026-09-01"
    return (G.first_window(a, {"distance": {"year": 8, "month": -1}, "window_duration": "mid"}) == dict(W("2034-08-11", "2034-08-20"), precision="monthPortion")
            and G.first_window(a, {"distance": {"year": 8, "month": 8}, "target": {"weekOfMonth": 2}, "window_duration": {"day": 7}})
            == dict(W("2035-05-07", "2035-05-13"), precision="week"))


@ex("guide-authoring", "JP: uniform 2033-03-01..03-20 ({day:20}, ADR 0001 end), summer break 2033-07-20 exact day")
def _():
    a = "2033-04-01"
    return (G.first_window(a, {"distance": {"year": 0, "month": -1}, "target": {"day": 1}, "window_duration": {"day": 20}})
            == dict(W("2033-03-01", "2033-03-20"), precision="period")
            and G.first_window(a, {"distance": {"year": 0, "month": 3}, "target": {"day": 20}, "window_duration": None})
            == dict(W("2033-07-20", "2033-07-20"), precision="day"))


@ex("guide-authoring", "due date 2027-07-15: weekOfYear -9/-6/-2/+3/+17 -> 05-13, 06-03, 07-01, 08-05, 11-11")
def _():
    got = [G.first_window("2027-07-15", {"distance": {"weekOfYear": w}})["start"] for w in (-9, -6, -2, 3, 17)]
    return got == ["2027-05-13", "2027-06-03", "2027-07-01", "2027-08-05", "2027-11-11"]


@ex("guide-authoring", "birth 2020-05-10 + 3y / 7y -> 2023-05-10 / 2027-05-10; Feb 29 birth + 1y -> Feb 28")
def _():
    return (G.first_window("2020-05-10", {"distance": {"year": 3}})["start"] == "2023-05-10"
            and G.first_window("2020-05-10", {"distance": {"year": 7}})["start"] == "2027-05-10"
            and G.first_window("2024-02-29", {"distance": {"year": 1}})["start"] == "2025-02-28")


@ex("SR-008", "a Guide window past 2100-12-31 is refused at creation")
def _():
    return refused("date_out_of_range", G.first_window, "2100-06-01", {"distance": {"month": 7}, "window_duration": {"month": 1}})


@ex("SR-029", "Guide add skips windows ending before today; one ending today is created (Q-11)")
def _():
    items = [{"id": "a", "schedule_rule": {"distance": {"day": -2}}},
             {"id": "b", "schedule_rule": {"distance": {"day": 0}}},
             {"id": "c", "schedule_rule": {"distance": {"day": -3}, "window_duration": {"day": 7}}}]
    got = G.windows_for_guide_add("2027-03-10", items, "2027-03-10")
    return [g["id"] for g in got] == ["b", "c"]


# --------------------------------------------------------------- stored path / anchored path
@ex("SR-042", "G32 stored path: 2027-01-31..01-31 +1m -> 02-28..02-28, +1m again -> 03-28..03-31")
def _():
    a = R.shift_stored_window(W("2027-01-31", "2027-01-31"), {"month": 1})
    b = R.shift_stored_window(a, {"month": 1})
    return a == W("2027-02-28", "2027-02-28") and b == W("2027-03-28", "2027-03-31")


@ex("SR-042", "whole Feb + 1 month -> whole March (03-01..03-31), not 03-28 (C-11)")
def _():
    return R.shift_stored_window(W("2027-02-01", "2027-02-28"), {"month": 1}) == W("2027-03-01", "2027-03-31")


@ex("SR-042", "whole March - 1 month ends on Feb's last day (2028: 02-01..02-29)")
def _():
    return R.shift_stored_window(W("2028-03-01", "2028-03-31"), {"month": -1}) == W("2028-02-01", "2028-02-29")


@ex("SR-042", "day offsets move both ends; end clamped to new start")
def _():
    return (R.shift_stored_window(W("2027-12-30", "2028-01-02"), {"day": 3}) == W("2028-01-02", "2028-01-05")
            and R.shift_inclusive_end("2027-01-31", {"month": 1}, "2027-02-28") == "2027-02-28")


@ex("SR-041", "anchored: Jan 31 + 1m + 1m = Mar 31 (summed offset, no drift); stored drifts to Mar 28")
def _():
    base = {"start": "2027-01-31", "end": "2027-01-31", "portion": None, "duration": None}
    rows = [{"id": "g", "status": "pending", "start": "2027-01-31", "end": "2027-01-31", "intent": {"kind": "none"},
             "guide_id": "x", "subscription_id": "x__m", "subject_member_id": "m", "sort_order": 1, "baseline": base}]
    r1 = R.solo_shift(rows[0], {"month": 1}, "soloRelative", "2027-01-01")[0]
    rows[0].update(start=r1["start"], end=r1["end"], intent=r1["intent"])
    r2 = R.solo_shift(rows[0], {"month": 1}, "soloRelative", "2027-01-01")[0]
    stored = R.shift_stored_window(R.shift_stored_window(W("2027-01-31", "2027-01-31"), {"month": 1}), {"month": 1})
    return (r1["start"], r2["start"], r2["intent"]["offset"]["month"], stored["start"]) == ("2027-02-28", "2027-03-31", 2, "2027-03-28")


@ex("SR-043", "Feb late + 1 month = Mar 21..31 (anchored month portion)")
def _():
    return R.anchored_window({"start": "2027-02-21", "end": "2027-02-28", "portion": "late"}, {"month": 1}) == W("2027-03-21", "2027-03-31")


@ex("SR-023", "anchored path not taken when the recomputed start differs from the stored start")
def _():
    base = {"start": "2027-01-10", "end": "2027-01-16", "portion": None, "duration": {"day": 7}}
    w, i = R.shift_guide_row(W("2027-01-12", "2027-01-18"), {"kind": "none"}, {"day": 1}, "soloRelative", base)
    return w == W("2027-01-13", "2027-01-19") and i == {"kind": "relative", "offset": {"year": 0, "month": 0, "week_of_year": 0, "day": 1}}


@ex("SR-051", "G35 pinned bridge: baseline 01-30..01-31, pinned +1m (02-28..02-28), +1d soloRelative -> 03-01..03-02")
def _():
    base = {"start": "2027-01-30", "end": "2027-01-31", "portion": None, "duration": {"day": 2}}
    w1, i1 = R.shift_guide_row(W("2027-01-30", "2027-01-31"), {"kind": "none"}, {"month": 1}, "soloPinned", base)
    w2, i2 = R.shift_guide_row(w1, i1, {"day": 1}, "soloRelative", base)
    return w1 == W("2027-02-28", "2027-02-28") and w2 == W("2027-03-01", "2027-03-02") and i2["offset"]["day"] == 30


@ex("SR-051", "G48 pinned bridge by a month: pin 02-28..02-28, +1m soloRelative -> start 03-28 (57 days), keeps 2 days -> 03-28..03-29")
def _():
    base = {"start": "2027-01-30", "end": "2027-01-31", "portion": None, "duration": {"day": 2}}
    w2, i2 = R.shift_guide_row(W("2027-02-28", "2027-02-28"), {"kind": "pinned", "start": "2027-02-28", "end": "2027-02-28"},
                               {"month": 1}, "soloRelative", base)
    return w2 == W("2027-03-28", "2027-03-29") and i2["offset"]["day"] == 57 and i2["offset"]["month"] == 0


@ex("SR-051", "soloRelative accumulates an existing relativeOffset; anchorless pinned restarts at relativeOffset(delta)")
def _():
    _w, i = R.shift_guide_row(W("2027-05-03", "2027-05-04"), {"kind": "relative", "offset": {"day": 2}}, {"day": 3}, "soloRelative")
    w2, i2 = R.shift_guide_row(W("2027-05-03", "2027-05-04"), {"kind": "pinned", "start": "2027-05-03", "end": "2027-05-04"}, {"day": 3}, "soloRelative")
    return i["offset"]["day"] == 5 and w2 == W("2027-05-06", "2027-05-07") and i2["offset"]["day"] == 3


@ex("G36/SR-023", "owner G36: anchored one-day items stay one day after a month/year move (2027-02-28, 2028-02-29, 2027-04-30)")
def _():
    def moved(anchor, delta):
        b = G.guide_baseline(anchor, {"distance": {"day": 0}, "target": None, "window_duration": None})
        t = {"id": "g", "status": "pending", "start": b["start"], "end": b["end"], "intent": {"kind": "none"},
             "guide_id": "x", "subscription_id": "x__m", "subject_member_id": "m", "sort_order": 1, "baseline": b}
        r = R.solo_shift(t, delta, "soloRelative", "2027-01-01")[0]
        return W(r["start"], r["end"])
    return (moved("2027-02-28", {"month": 1}) == W("2027-03-28", "2027-03-28")
            and moved("2028-02-29", {"year": 1, "month": 1}) == W("2029-03-29", "2029-03-29")
            and moved("2027-04-30", {"month": 1}) == W("2027-05-30", "2027-05-30")
            and moved("2027-01-31", {"month": 1}) == W("2027-02-28", "2027-02-28"))


@ex("G36/SR-042", "the month-end stretch stays on the stored path only: stored 2027-02-28 + 1 month -> 03-28..03-31")
def _():
    return R.shift_stored_window(W("2027-02-28", "2027-02-28"), {"month": 1}) == W("2027-03-28", "2027-03-31")


@ex("G36/SR-023", "anchored re-resolve takes the end from the rule's duration: {month: 1} from 2027-01-31 + 1 month -> 02-28..03-27")
def _():
    b = G.guide_baseline("2027-01-31", {"distance": {"day": 0}, "target": None, "window_duration": {"month": 1}})
    return b["end"] == "2027-02-27" and R.anchored_window(b, {"month": 1}) == W("2027-02-28", "2027-03-27")


@ex("G36/owner 2026-11-25", "anchored day/week moves keep the day count: {month: 1} rule 2027-01-30..02-27 + 1 day -> 01-31..02-28, + 1 week -> 02-06..03-06; {month: 1, day: 1} -> 02-28..03-27 + 1 day")
def _():
    b = G.guide_baseline("2027-01-30", {"distance": {"day": 0}, "target": None, "window_duration": {"month": 1}})
    return (b == {**b, "start": "2027-01-30", "end": "2027-02-27"}
            and R.anchored_window(b, {"day": 1}) == W("2027-01-31", "2027-02-28")
            and R.anchored_window(b, {"week_of_year": 1}) == W("2027-02-06", "2027-03-06")
            and R.anchored_window(b, {"month": 1, "day": 1}) == W("2027-03-01", "2027-03-28")
            and R.anchored_window(b, {"day": 1})["start"] == R.add_offset(b["start"], {"day": 1}))


@ex("SR-013/A-3", "weekOfMonth week 1 is clipped to the month: base 2029-01-28, week 1 of Feb 2029 -> 2029-02-01")
def _():
    return (R.align_to_target("2029-01-28", {"weekOfMonth": 1}) == "2029-02-01"
            and R.week_of_month_range(2029, 2, 1) == W("2029-02-01", "2029-02-04")
            and R.week_of_month_range(2029, 4, 1) == W("2029-04-01", "2029-04-01")
            and R.week_of_month_range(2029, 4, 6) == W("2029-04-30", "2029-04-30"))


@ex("SR-013/bundle-gap", "a {month} target is an invalid Guide rule (refused, not resolved)")
def _():
    return (refused("invalid_guide_rule", G.first_window, "2027-01-10", {"distance": {"day": 0}, "target": {"month": 3}}) is True
            and refused("invalid_guide_rule", G.first_window, "2027-01-10", {"distance": {"day": 0}, "target": {"day": 5, "month": 3}}) is True)


@ex("SR-012/bundle-gap", "weekOfMonth in a window_duration is refused; a weekOfYear duration counts 7 days per week")
def _():
    return (refused("invalid_guide_rule", G.first_window, "2027-03-01", {"distance": {"day": 0}, "window_duration": {"weekOfMonth": 1}}) is True
            and G.first_window("2027-03-01", {"distance": {"day": 0}, "window_duration": {"weekOfYear": 2}})
            == dict(W("2027-03-01", "2027-03-14"), precision="week"))


@ex("SR-021/bundle-gap", "a Feb 29 school entry day is clamped once: birth 2020 -> 2027-02-28, birth 2021 -> 2028-02-29")
def _():
    ss = {"entry_month": 2, "entry_day": 29, "birth_year_offset": 7}
    return G.school_entry_anchor("2020-05-10", ss) == "2027-02-28" and G.school_entry_anchor("2021-05-10", ss) == "2028-02-29"


@ex("SR-025/bundle-gap", "a Feb 29 school-entry anchor moved by birth year clamps once from the entry day (no drift back)")
def _():
    ss = {"entry_month": 2, "entry_day": 29, "birth_year_offset": 7}
    a = R.move_school_entry_anchor("2028-02-29", "2021-01-01", "2022-01-01", ss)
    b = R.move_school_entry_anchor(a, "2022-01-01", "2021-01-01", ss)
    return a == "2029-02-28" and b == "2028-02-29" and R.move_school_entry_anchor("2028-02-29", "2021-01-01", "2025-01-01") == "2032-02-29"


# --------------------------------------------------------------- chain
def _todo(id_, start, end, so, status="pending", intent=None, **kw):
    t = {"id": id_, "status": status, "start": start, "end": end, "intent": intent or {"kind": "none"},
         "guide_id": "g", "subscription_id": "g__m", "subject_member_id": "m", "sort_order": so}
    t.update(kw)
    return t


@ex("SR-061/SR-062", "chain scope: suffix by (start, sort_order, id codepoint); done rows and other subscriptions stay")
def _():
    ts = [_todo("b", "2027-05-01", "2027-05-01", 2), _todo("a", "2027-05-01", "2027-05-01", 1),
          _todo("C", "2027-05-01", "2027-05-01", None), _todo("c", "2027-05-01", "2027-05-01", None),
          _todo("d", "2027-06-01", "2027-06-01", 9, status="done"),
          _todo("e", "2027-06-02", "2027-06-02", 1, subscription_id="other")]
    return [t["id"] for t in R.chain_scope(ts, "b")] == ["b", "C", "c"]


@ex("SR-063/SR-064", "chain +1 month: none -> relative, pinned whole Feb -> pinned whole March")
def _():
    ts = [_todo("t", "2027-01-31", "2027-01-31", 1),
          _todo("p", "2027-02-01", "2027-02-28", 2, intent={"kind": "pinned", "start": "2027-02-01", "end": "2027-02-28"})]
    out = R.chain_shift(ts, "t", {"month": 1}, "2027-01-01")
    return (out[0]["start"], out[0]["intent"]["kind"], out[1]["start"], out[1]["end"], out[1]["intent"]["kind"]) == \
        ("2027-02-28", "relative", "2027-03-01", "2027-03-31", "pinned")


@ex("SR-080/Q-02", "a chain is refused when one successor would still end before today")
def _():
    ts = [_todo("a", "2027-03-01", "2027-03-01", 1), _todo("b", "2027-03-05", "2027-03-05", 2)]
    # move a(03-01) by +20d is fine for b? b -> 03-25. With today 03-23: a -> 03-21 < today -> refused.
    return refused("window_end_before_today", R.chain_shift, ts, "a", {"day": 20}, "2027-03-23")


@ex("SR-080", "a move ending exactly today is allowed")
def _():
    return R.solo_shift(_todo("a", "2027-03-01", "2027-03-02", 1), {"day": 21}, "soloRelative", "2027-03-23")[0]["end"] == "2027-03-23"


@ex("SR-045", "shifting a done Todo is refused (target_not_pending), solo and chain")
def _():
    t = _todo("a", "2027-03-01", "2027-03-01", 1, status="done")
    return refused("target_not_pending", R.solo_shift, t, {"day": 1}, "soloRelative", "2027-01-01") is True and \
        refused("target_not_pending", R.chain_shift, [t], "a", {"day": 1}, "2027-01-01") is True


@ex("SR-065", "chain with a pinned chain intent is refused")
def _():
    return refused("invalid_chain_intent", R.chain_shift, [_todo("a", "2027-03-01", "2027-03-01", 1)], "a", {"day": 1}, "2027-01-01", "pinned")


@ex("SR-011", "a stored start-after-end window is refused, not fixed")
def _():
    return refused("invalid_existing_civil_date", R.solo_shift, _todo("a", "2027-03-05", "2027-03-01", 1), {"day": 1}, "soloRelative", "2027-01-01")


@ex("SR-022", "anchor_backfill conflict refuses the shift")
def _():
    return refused("guide_anchor_conflict", R.solo_shift, _todo("a", "2027-03-01", "2027-03-01", 1, anchor_conflict=True), {"day": 1}, "soloRelative", "2027-01-01")


# --------------------------------------------------------------- SR-008 range on shifts
@ex("SR-008", "G40: Custom 2100-12-20..12-25 stepper +1 month (request {day:31}) -> date_out_of_range")
def _():
    c = {"id": "c", "status": "pending", "start": "2100-12-20", "end": "2100-12-25"}
    return refused("date_out_of_range", R.solo_shift, c, {"day": 31}, "soloPinned", "2100-12-01")


@ex("SR-008", "G41: Guide 2100-12-15..12-31 +1 month -> date_out_of_range")
def _():
    return refused("date_out_of_range", R.solo_shift, _todo("a", "2100-12-15", "2100-12-31", 1), {"month": 1}, "soloRelative", "2100-12-01")


@ex("SR-008", "G42: Custom 2027-01-10..01-12, {year: 8000} -> date_out_of_range, not window_end_before_today")
def _():
    c = {"id": "c", "status": "pending", "start": "2027-01-10", "end": "2027-01-12"}
    return refused("date_out_of_range", R.solo_shift, c, {"year": 8000}, "soloPinned", "2027-01-05")


@ex("SR-008", "G43: Guide 1900-01-01..01-01, -1 day -> date_out_of_range (before the past check)")
def _():
    return refused("date_out_of_range", R.solo_shift, _todo("a", "1900-01-01", "1900-01-01", 1), {"day": -1}, "soloRelative", "2026-11-23")


@ex("SR-008", "moving a window ending 2100-12-31 back a day stays in range (2100-12-30)")
def _():
    return R.solo_shift(_todo("a", "2100-12-31", "2100-12-31", 1), {"day": -1}, "soloRelative", "2100-01-01")[0]["end"] == "2100-12-30"


# --------------------------------------------------------------- SR-075 custom whole-month shape
def _cs(s, e, **k):
    return R.custom_shift_window(W(s, e), **k)


@ex("SR-075", "G18: 2027-01-29..01-31 +1 month -> 02-28..03-02 (keeps 2 days)")
def _():
    return _cs("2027-01-29", "2027-01-31", offset={"month": 1}) == W("2027-02-28", "2027-03-02")


@ex("SR-075", "G19: whole Feb 2027 + {day:28} -> 03-01..03-31")
def _():
    return _cs("2027-02-01", "2027-02-28", offset={"day": 28}) == W("2027-03-01", "2027-03-31")


@ex("SR-075", "G20: whole Mar 2028 + {day:-29} -> 2028-02-01..02-29")
def _():
    return _cs("2028-03-01", "2028-03-31", offset={"day": -29}) == W("2028-02-01", "2028-02-29")


@ex("SR-075", "G21: whole Feb 2028 + {day:366} -> 2029-02-01..02-28; same with {year:1}")
def _():
    return _cs("2028-02-01", "2028-02-29", offset={"day": 366}) == W("2029-02-01", "2029-02-28") == \
        _cs("2028-02-01", "2028-02-29", offset={"year": 1})


@ex("SR-075", "G22: 2027-02-21..02-28 +1 month -> 03-21..03-28")
def _():
    return _cs("2027-02-21", "2027-02-28", offset={"month": 1}) == W("2027-03-21", "2027-03-28")


@ex("SR-075", "G22a: whole Feb 2027, picked 2027-05-01 -> 05-01..05-31")
def _():
    return _cs("2027-02-01", "2027-02-28", picked="2027-05-01") == W("2027-05-01", "2027-05-31")


@ex("SR-075", "G22b: whole Feb +{1m,1d} -> 03-02..03-29; G22c: 02-01..02-27 +1m -> 03-01..03-27")
def _():
    return _cs("2027-02-01", "2027-02-28", offset={"month": 1, "day": 1}) == W("2027-03-02", "2027-03-29") and \
        _cs("2027-02-01", "2027-02-27", offset={"month": 1}) == W("2027-03-01", "2027-03-27")


@ex("SR-075", "G22d: whole Jan picked 02-15 -> 02-15..03-17; G22e: 01-01..02-28 +1m -> 02-01..03-31")
def _():
    return _cs("2027-01-01", "2027-01-31", picked="2027-02-15") == W("2027-02-15", "2027-03-17") and \
        _cs("2027-01-01", "2027-02-28", offset={"month": 1}) == W("2027-02-01", "2027-03-31")


@ex("SR-075", "year end: whole Dec 2027 + 1 month -> whole Jan 2028; whole Dec 1899 is never produced (range)")
def _():
    c = {"id": "c", "status": "pending", "start": "1900-01-01", "end": "1900-01-31"}
    return _cs("2027-12-01", "2027-12-31", offset={"month": 1}) == W("2028-01-01", "2028-01-31") and \
        refused("date_out_of_range", R.solo_shift, c, {"month": -1}, "soloPinned", "1899-01-01") is True


@ex("SR-067/SR-070", "Custom target of a chain moves alone, pinned to its new window")
def _():
    c = {"id": "c", "status": "pending", "start": "2027-02-01", "end": "2027-02-28"}
    out = R.chain_shift([c], "c", {"month": 1}, "2027-01-01")
    return out == [{"id": "c", "start": "2027-03-01", "end": "2027-03-31", "intent": {"kind": "pinned", "start": "2027-03-01", "end": "2027-03-31"}}]


# --------------------------------------------------------------- selections
@ex("SR-030/SR-031", "thisWeek / nextWeek by firstWeekday (today 2027-03-03 Wed)")
def _():
    r = R.resolve_custom_selection
    return (r({"kind": "thisWeek"}, "2027-03-03", 2) == {"start": "2027-03-01", "end": "2027-03-07", "precision": "week"}
            and r({"kind": "thisWeek"}, "2027-03-03", 1) == {"start": "2027-02-28", "end": "2027-03-06", "precision": "week"}
            and r({"kind": "nextWeek"}, "2027-03-03", 2) == {"start": "2027-03-08", "end": "2027-03-14", "precision": "week"}
            and r({"kind": "thisWeek"}, "2027-03-07", 1)["start"] == "2027-03-07")


@ex("SR-030", "today / tomorrow over a year end; month all/late/date")
def _():
    r = R.resolve_custom_selection
    return (r({"kind": "tomorrow"}, "2027-12-31", 2)["start"] == "2028-01-01"
            and r({"kind": "month", "year": 2028, "month": 2, "part": "all"}, "2028-01-15", 2) == {"start": "2028-02-01", "end": "2028-02-29", "precision": "month"}
            and r({"kind": "month", "year": 2027, "month": 2, "part": "late"}, "2027-01-15", 2) == {"start": "2027-02-21", "end": "2027-02-28", "precision": "monthPortion"}
            and r({"kind": "monthDate", "year": 2027, "month": 2, "day": 28}, "2027-01-15", 2)["end"] == "2027-02-28")


@ex("SR-001/SR-008", "1900-02 whole month selection = 1900-02-01..1900-02-28 (doc decision value)")
def _():
    return R.resolve_custom_selection({"kind": "month", "year": 1900, "month": 2, "part": "all"}, "1900-01-10", 2) == \
        {"start": "1900-02-01", "end": "1900-02-28", "precision": "month"}


@ex("SR-074/Q-01", "Custom create refuses an early portion that already ended; a window ending today is fine")
def _():
    r = R.resolve_custom_selection
    return refused("window_end_before_today", r, {"kind": "month", "year": 2027, "month": 3, "part": "early"}, "2027-03-11", 2) is True and \
        r({"kind": "month", "year": 2027, "month": 3, "part": "early"}, "2027-03-10", 2)["end"] == "2027-03-10"


@ex("SR-034", "selection today must be within server date +-2 days; firstWeekday 1..7")
def _():
    r = R.resolve_custom_selection
    return (r({"kind": "today"}, "2027-03-03", 2, server_utc_date="2027-03-01")["start"] == "2027-03-03"
            and refused("invalid_today", r, {"kind": "today"}, "2027-03-04", 2, server_utc_date="2027-03-01") is True
            and refused("invalid_first_weekday", r, {"kind": "today"}, "2027-03-04", 8) is True)


@ex("SR-006/Q-03", "shift today accepted only within server UTC date +-1 day (across a year end)")
def _():
    return (R.accept_shift_today("2028-01-01", "2027-12-31") == "2028-01-01"
            and refused("invalid_today", R.accept_shift_today, "2028-01-02", "2027-12-31") is True)


@ex("SR-073/Q-08", "late-drained week Custom create keeps the picked week; refused if it is now past")
def _():
    w = W("2027-03-01", "2027-03-07")
    return R.drain_custom_create(w, "2027-03-07") == w and refused("window_end_before_today", R.drain_custom_create, w, "2027-03-08") is True


# --------------------------------------------------------------- misc
@ex("SR-015", "overdue = pending and window_end < today")
def _():
    return R.is_overdue("pending", "2027-03-01", "2027-03-02") and not R.is_overdue("pending", "2027-03-02", "2027-03-02") \
        and not R.is_overdue("done", "2027-03-01", "2027-03-02")


@ex("SR-090/Q-06", "occurred_on may be today or any past day, never tomorrow")
def _():
    return R.occurred_on_allowed("2027-03-02", "2027-03-02") and R.occurred_on_allowed("1999-01-01", "2027-03-02") \
        and not R.occurred_on_allowed("2027-03-03", "2027-03-02")


@ex("SR-025", "birth year 2020 -> 2021 moves school entry 2027-03-01 to 2028-03-01; same year keeps it")
def _():
    return R.move_school_entry_anchor("2027-03-01", "2020-05-10", "2021-01-02") == "2028-03-01" and \
        R.move_school_entry_anchor("2027-03-01", "2020-05-10", "2020-12-31") == "2027-03-01"


@ex("SR-024/Q-07", "recompute: relative offset re-applied on the new baseline; pinned and done untouched; past kept")
def _():
    nb = {"start": "2027-06-10", "end": "2027-06-16", "portion": None, "duration": {"day": 7}}
    rel = R.recompute_from_anchor(W("2027-05-12", "2027-05-18"), {"kind": "relative", "offset": {"day": 2}}, "pending", nb)
    pin = R.recompute_from_anchor(W("2027-05-12", "2027-05-18"), {"kind": "pinned", "start": "2027-05-12", "end": "2027-05-18"}, "pending", nb)
    done = R.recompute_from_anchor(W("2027-05-12", "2027-05-18"), {"kind": "none"}, "done", nb)
    return rel == W("2027-06-12", "2027-06-18") and pin == W("2027-05-12", "2027-05-18") and done == pin


def main():
    n = P.cross_check("1600-01-01", "2400-12-31")
    print("cross-check days_from_civil/civil_from_days vs datetime: %d days, 1600-01-01..2400-12-31, all equal" % n)
    failures = 0
    for rule_id, desc, fn in EXAMPLES:
        try:
            res = fn()
            ok = res is True
        except Exception as e:  # noqa: BLE001
            res, ok = "%s: %s" % (type(e).__name__, e), False
        if not ok:
            failures += 1
            print("FAIL [%s] %s -> %r" % (rule_id, desc, res))
    print("examples: %d, passed: %d, failed: %d" % (len(EXAMPLES), len(EXAMPLES) - failures, failures))
    import test_tz_guard   # the generator's --check tz guard and comparison (not rule examples; run here so they are not left out)
    import test_check
    guards = [test_tz_guard.main(), test_check.main()]
    return 0 if failures == 0 and guards == [0, 0] else 1


if __name__ == "__main__":
    sys.exit(main())

"""Goldens G01-G48 of the calendar oracle design (v2 section 7), each tied to its CR id.

Expected values are the design's "expected" column, completed where the owner ruled:
G36 states the whole window (owner 2026-11-22: a one-day anchored item stays one day); G47 is the
owner decision of 2026-11-25 next to it (an anchored day or week move keeps the day count), added
after the clean room; and the
refusal codes the design leaves as "refused" are the documented codes (SR-008 date_out_of_range,
SR-080 window_end_before_today). The clean-room authors A (rules.py) and B (hand goldens) agree
on all 52 rows (compare.py, lane report).

Each golden has a machine-readable input so both platforms' tests can drive their own code with
it. evaluate() runs one golden through rules.py and returns the canonical string:
  a window S..E; several cases joined by " / "; a sequence by " ; "; a refusal refused:<code>;
  facts as key=value pairs joined by ", ".
Context the rows leave out (triage B-11 and MISMATCHES.md): "today" for shift rows is
2026-11-22; G23 is the resolved window (today 1900-01-01, so the SR-074 past check is not what
the row tests); G27 has no minimumDaysInFirstWeek input (CR-031: the week does not depend on
it); G28/G30 are civil-day steps (SR-005); G35 compares the written window.
"""

import primitives as P
import rules as R

TODAY = "2026-11-22"


def _win(w):
    return "%s..%s" % (w["start"], w["end"])


def _attempt(fn):
    try:
        return fn()
    except R.RuleError as e:
        return "refused:" + e.code


def _W(s, e):
    return {"start": s, "end": e}


def _select(sel, today, fw):
    return _attempt(lambda: _win(R.resolve_custom_selection(sel, today, fw)))


def _seq(baseline, window, deltas):
    intent, out = {"kind": "none"}, []
    for d in deltas:
        window, intent = R.shift_guide_row(window, intent, d, "soloRelative", baseline)
        out.append(_win(window))
    return " ; ".join(out)


def _solo(todo, delta, today):
    t = dict(id="t1", status="pending", **todo)
    return _attempt(lambda: _win(R.solo_shift(t, delta, "soloRelative", today)[0]))


def _zone_facts(inp):
    t1, t2 = inp["instants"]
    utc = R.device_today(t1, "UTC")
    acc = lambda c: "ok" if _attempt(lambda: R.accept_shift_today(c, utc)) == c else "refused"  # noqa: E731
    return ("utc-12=%s/%s, utc=%s/%s, kiritimati=%s/%s, client %s=%s, client %s=%s" % (
        R.earliest_civil_today(t1), R.earliest_civil_today(t2),
        R.device_today(t1, "UTC"), R.device_today(t2, "UTC"),
        R.device_today(t1, "Pacific/Kiritimati"), R.device_today(t2, "Pacific/Kiritimati"),
        inp["clients"][0], acc(inp["clients"][0]), inp["clients"][1], acc(inp["clients"][1])))


def evaluate(g):
    k, i = g["kind"], g["input"]
    if k == "add":
        return _attempt(lambda: R.add_offset(i["date"], i["offset"]))
    if k == "guide_stored":
        return _win(R.shift_stored_window(i["window"], i["offset"]))
    if k == "custom":
        return _win(R.custom_shift_window(i["window"], offset=i.get("offset"), picked=i.get("picked")))
    if k == "select":
        return " / ".join(_select(s, i["today"], i.get("first_weekday", 2)) for s in i["selections"])
    if k == "weeks":
        return " / ".join(" ; ".join(_select({"kind": kind}, c["today"], c["first_weekday"]) for kind in c["kinds"])
                          for c in i["cases"])
    if k == "guide_sequence":
        b = i.get("baseline")
        return _seq(b, _W(i["window"]["start"], i["window"]["end"]), i["deltas"])
    if k == "bridge":
        b = i["baseline"]
        w1, i1 = R.shift_guide_row(_W(b["start"], b["end"]), {"kind": "none"}, i["pinned_delta"], "soloPinned", b)
        w2, _i2 = R.shift_guide_row(w1, i1, i["relative_delta"], "soloRelative", b)
        return _win(w2)
    if k == "strict":
        return " / ".join("valid" if R.is_strict_civil_date(s) else "invalid" for s in i["strings"])
    if k == "supported":
        return " / ".join("strict=%s supported=%s" % ("yes" if R.is_strict_civil_date(s) else "no",
                                                       "yes" if R.is_supported_civil_date(s) else "no")
                          for s in i["strings"])
    if k == "past_check":
        return " / ".join(_attempt(lambda e=e: (R.write_checks([_W(e, e)], i["today"]), "accepted")[1])
                          for e in i["ends"])
    if k == "zone_facts":
        return _zone_facts(i)
    if k == "solo_shift":
        return _solo(i["todo"], i["delta"], i["today"])
    raise ValueError("unknown golden kind %r" % k)


def _g(id_, cr, kind, inp, expected):
    return {"id": id_, "cr": cr, "kind": kind, "input": inp, "expected": expected}


def _add(id_, date, expected, **o):
    return _g(id_, "CR-014", "add", {"date": date, "offset": o}, expected)


def _stored(id_, s, e, expected, **o):
    return _g(id_, "CR-042", "guide_stored", {"window": _W(s, e), "offset": o}, expected)


def _custom(id_, cr, s, e, expected, offset=None, picked=None):
    inp = {"window": _W(s, e)}
    inp.update({"offset": offset} if offset is not None else {"picked": picked})
    return _g(id_, cr, "custom", inp, expected)


def _month(y, m, part):
    return {"kind": "month", "year": y, "month": m, "part": part}


ONE_DAY_0131 = {"start": "2027-01-31", "end": "2027-01-31", "portion": None, "duration": None}
ONE_DAY_0229 = {"start": "2028-02-29", "end": "2028-02-29", "portion": None, "duration": None}
MONTH_0130 = {"start": "2027-01-30", "end": "2027-02-27", "portion": None, "duration": {"month": 1}}
G26_WEEKS = "2026-12-28..2027-01-03 ; 2027-01-04..2027-01-10"
_INSTANTS = [P.days_from_civil(2026, 11, 22) * 86400 + 11 * 3600 + 30 * 60, P.days_from_civil(2026, 11, 22) * 86400 + 12 * 3600]
GUIDE = {"guide_id": "g1", "subscription_id": "s1"}

GOLDENS = [
    _add("G01", "2027-01-31", "2027-02-28", month=1),
    _add("G02", "2028-01-31", "2028-02-29", month=1),
    _add("G03", "2100-01-31", "2100-02-28", month=1),
    _add("G04", "2000-01-31", "2000-02-29", month=1),
    _add("G05", "1900-01-31", "1900-02-28", month=1),
    _add("G06", "2028-02-29", "2029-02-28", year=1),
    _add("G07", "2096-02-29", "2100-02-28", year=4),
    _add("G08", "2028-02-29", "2029-03-29", year=1, month=1),
    _add("G09", "2028-02-29", "2027-03-29", year=-1, month=1),
    _add("G10", "2027-01-31", "2027-03-01", month=1, day=1),
    _add("G11", "2027-03-31", "2027-02-27", month=-1, day=-1),
    _add("G12", "2027-01-31", "2027-03-07", month=1, week_of_year=1),
    _add("G13", "2027-12-31", "2028-02-29", month=2),
    _stored("G14", "2027-02-01", "2027-02-28", "2027-03-01..2027-03-31", month=1),
    _stored("G15", "2028-03-01", "2028-03-31", "2028-02-01..2028-02-29", month=-1),
    _stored("G16", "2027-01-30", "2027-01-31", "2027-02-28..2027-02-28", month=1),
    _stored("G17", "2027-01-31", "2027-02-06", "2027-02-28..2027-03-06", month=1),
    _custom("G18", "CR-075", "2027-01-29", "2027-01-31", "2027-02-28..2027-03-02", offset={"month": 1}),
    _custom("G19", "CR-075", "2027-02-01", "2027-02-28", "2027-03-01..2027-03-31", offset={"month": 1}),
    _custom("G20", "CR-075", "2028-03-01", "2028-03-31", "2028-02-01..2028-02-29", offset={"month": -1}),
    _custom("G21", "CR-075", "2028-02-01", "2028-02-29", "2029-02-01..2029-02-28", offset={"month": 12}),
    _custom("G22", "CR-075", "2027-02-21", "2027-02-28", "2027-03-21..2027-03-28", offset={"month": 1}),
    _custom("G22a", "CR-075", "2027-02-01", "2027-02-28", "2027-05-01..2027-05-31", picked="2027-05-01"),
    _custom("G22b", "CR-075", "2027-02-01", "2027-02-28", "2027-03-02..2027-03-29", offset={"month": 1, "day": 1}),
    _custom("G22c", "CR-075", "2027-02-01", "2027-02-27", "2027-03-01..2027-03-27", offset={"month": 1}),
    _custom("G22d", "CR-075", "2027-01-01", "2027-01-31", "2027-02-15..2027-03-17", picked="2027-02-15"),
    _custom("G22e", "CR-075", "2027-01-01", "2027-02-28", "2027-02-01..2027-03-31", offset={"month": 1}),
    _g("G23", "CR-030", "select", {"today": "1900-01-01", "selections": [_month(2100, 2, "all"), _month(2000, 2, "all"), _month(1900, 2, "all")]},
       "2100-02-01..2100-02-28 / 2000-02-01..2000-02-29 / 1900-02-01..1900-02-28"),
    _g("G24", "CR-030", "select", {"today": TODAY, "selections": [_month(2028, 2, "late")]}, "2028-02-21..2028-02-29"),
    _g("G24b", "CR-030", "select", {"today": TODAY, "selections": [_month(2027, 1, "late")]}, "2027-01-21..2027-01-31"),
    _g("G25", "CR-031", "weeks", {"cases": [{"today": TODAY, "first_weekday": fw, "kinds": ["thisWeek"]} for fw in (1, 2, 7)]},
       "2026-11-22..2026-11-28 / 2026-11-16..2026-11-22 / 2026-11-21..2026-11-27"),
    _g("G26", "CR-031", "weeks", {"cases": [{"today": "2027-01-01", "first_weekday": 2, "kinds": ["thisWeek", "nextWeek"]}]}, G26_WEEKS),
    _g("G27", "CR-031", "weeks", {"minimum_days_in_first_week": [1, 4, 7],
                                  "cases": [{"today": "2027-01-01", "first_weekday": 2, "kinds": ["thisWeek", "nextWeek"]}] * 3},
       " / ".join([G26_WEEKS] * 3)),
    _g("G28", "CR-005", "select", {"zone": "America/Santiago", "today": "2027-09-04", "selections": [{"kind": "tomorrow"}]}, "2027-09-05..2027-09-05"),
    _g("G29", "CR-031", "weeks", {"zone": "America/Santiago", "cases": [{"today": "2027-09-05", "first_weekday": 1, "kinds": ["thisWeek"]}]},
       "2027-09-05..2027-09-11"),
    _g("G30", "CR-005", "select", {"zone": "America/Nuuk", "today": "2027-03-27", "selections": [{"kind": "tomorrow"}]}, "2027-03-28..2027-03-28"),
    _g("G31", "CR-022", "guide_sequence", {"baseline": ONE_DAY_0131, "window": ONE_DAY_0131, "deltas": [{"month": 1}, {"month": 1}]},
       "2027-02-28..2027-02-28 ; 2027-03-31..2027-03-31"),
    _g("G32", "CR-042", "guide_sequence", {"baseline": None, "window": ONE_DAY_0131, "deltas": [{"month": 1}, {"month": 1}]},
       "2027-02-28..2027-02-28 ; 2027-03-28..2027-03-31"),
    _g("G33", "CR-022", "guide_sequence", {"baseline": ONE_DAY_0131, "window": ONE_DAY_0131, "deltas": [{"month": 1}, {"month": -1}]},
       "2027-02-28..2027-02-28 ; 2027-01-31..2027-01-31"),
    _g("G34", "CR-042", "guide_sequence", {"baseline": None, "window": ONE_DAY_0131, "deltas": [{"month": 1}, {"month": -1}]},
       "2027-02-28..2027-02-28 ; 2027-01-28..2027-01-31"),
    _g("G35", "CR-022", "bridge", {"baseline": {"start": "2027-01-30", "end": "2027-01-31", "portion": None, "duration": {"day": 2}},
                                   "pinned_delta": {"month": 1}, "relative_delta": {"day": 1}}, "2027-03-01..2027-03-02"),
    _g("G48", "CR-022", "bridge", {"baseline": {"start": "2027-01-30", "end": "2027-01-31", "portion": None, "duration": {"day": 2}},
                                   "pinned_delta": {"month": 1}, "relative_delta": {"month": 1}}, "2027-03-28..2027-03-29"),
    _g("G36", "CR-022", "guide_sequence", {"baseline": ONE_DAY_0229, "window": ONE_DAY_0229, "deltas": [{"year": 1, "month": 1}]},
       "2029-03-29..2029-03-29"),
    _g("G47", "CR-022", "guide_sequence", {"baseline": MONTH_0130, "window": MONTH_0130, "deltas": [{"day": 1}]},
       "2027-01-31..2027-02-28"),
    _g("G37", "CR-001", "strict", {"strings": ["2000-02-29", "1900-02-29", "2100-02-29", "2027-04-31", "2027-13-01"]},
       "valid / invalid / invalid / invalid / invalid"),
    _g("G38", "CR-080", "past_check", {"today": TODAY, "ends": ["2026-11-21", "2026-11-22"]}, "refused:window_end_before_today / accepted"),
    _g("G39", "CR-006", "zone_facts", {"instants": _INSTANTS, "clients": ["2026-11-23", "2026-11-24"]},
       "utc-12=2026-11-21/2026-11-22, utc=2026-11-22/2026-11-22, kiritimati=2026-11-23/2026-11-23, client 2026-11-23=ok, client 2026-11-24=refused"),
    _g("G40", "CR-RANGE", "solo_shift", {"todo": {"start": "2100-12-20", "end": "2100-12-25"}, "delta": {"month": 1}, "today": TODAY},
       "refused:date_out_of_range"),
    _g("G41", "CR-RANGE", "solo_shift", {"todo": dict(start="2100-12-15", end="2100-12-31", **GUIDE), "delta": {"month": 1}, "today": TODAY},
       "refused:date_out_of_range"),
    _g("G42", "CR-RANGE", "solo_shift", {"todo": {"start": "2027-01-10", "end": "2027-01-12"}, "delta": {"year": 8000}, "today": TODAY},
       "refused:date_out_of_range"),
    _g("G43", "CR-RANGE", "solo_shift", {"todo": dict(start="1900-01-01", end="1900-01-01", **GUIDE), "delta": {"day": -1}, "today": TODAY},
       "refused:date_out_of_range"),
    _g("G44", "CR-001", "supported", {"strings": ["1899-12-31", "2101-01-01"]}, "strict=yes supported=no / strict=yes supported=no"),
    _g("G45", "SR-004", "select", {"device_calendar": "buddhist", "locale": "th_TH", "today": TODAY, "selections": [_month(2027, 2, "all")]},
       "2027-02-01..2027-02-28"),
    _g("G46", "SR-004", "weeks", {"device_calendar": "islamicUmmAlQura", "locale": "ar_SA",
                                  "cases": [{"today": TODAY, "first_weekday": 7, "kinds": ["thisWeek"]}]}, "2026-11-21..2026-11-27"),
]


def failures():
    """[(id, expected, actual)] for every golden the rules module does not reproduce."""
    out = []
    for g in GOLDENS:
        got = evaluate(g)
        if got != g["expected"]:
            out.append((g["id"], g["expected"], got))
    return out

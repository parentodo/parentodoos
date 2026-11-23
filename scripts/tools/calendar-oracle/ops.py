"""Operations O1-O10 of the calendar oracle design (v2 section 5): day sets, delta sets,
row formats and chunking. Every expected value comes from rules.py / guide_rules.py; this file
only enumerates inputs, formats rows and hashes chunks.

Row format: "<input>><output>" per line ("\n"), inputs and outputs as production strings.
A refused row's output is "!<code>" (for range refusals "!date_out_of_range"). A chunk digest is
the first 16 hex digits of SHA-256 over its rows, each followed by "\n".
"""

import hashlib
import json
import os
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

import guide_rules as G
import primitives as P
import rules as R

FIRST, LAST = "1900-01-01", "2100-12-31"
FULL = [P.from_days(n) for n in range(P.to_days(FIRST), P.to_days(LAST) + 1)]   # 73,414 days
DAY_INDEX = {s: i for i, s in enumerate(FULL)}
CYCLE_DAYS = 10227                                  # 28 Gregorian years without a century leap gap
PERIOD_FIRST, PERIOD_LAST = "1901-03-01", "2072-02-28"
CORE_CYCLE = [s for s in FULL if "2020-01-01" <= s <= "2047-12-31"]


def off(y=0, m=0, w=0, d=0):
    return {"year": y, "month": m, "week_of_year": w, "day": d}


def label(o):
    o = R.normalize_offset(o)
    s = "".join("%s%d" % (k, o[n]) for k, n in (("y", "year"), ("m", "month"), ("w", "week_of_year"), ("d", "day")) if o[n])
    return s or "0"


def _pm(values, make):
    return [make(s * v) for v in values for s in (1, -1)]


COMBOS = [off(y=1, m=1), off(y=1, m=-1), off(y=-1, m=1), off(m=1, d=1), off(m=-1, d=-1), off(m=1, w=1), off(m=2, d=-3)]
MONTHS = _pm((1, 2, 3, 6, 11, 12, 13, 24, 48), lambda v: off(m=v))
YEARS = _pm((1, 3, 4), lambda v: off(y=v))
DELTA_ALL = (_pm((1, 2, 6, 7, 13, 14, 27, 28, 29, 30, 31, 59, 60, 61, 365, 366, 1461), lambda v: off(d=v))
             + _pm((1, 2, 4, 52), lambda v: off(w=v)) + MONTHS + YEARS + COMBOS)                       # 73
DELTA_WIN = MONTHS + YEARS + COMBOS + _pm((1, 31, 365), lambda v: off(d=v))                             # 37
LENGTHS = (0, 1, 6, 9, 10, 27, 28, 29, 30, 364, 365)
O8_OFFSETS = [off(m=1), off(m=-1), off(m=12), off(y=1), off(y=1, m=1), off(d=1)]
O9_PAIRS = [(off(m=1), off(m=1)), (off(m=1), off(m=-1)), (off(y=1), off(m=1))]
assert len(DELTA_ALL) == 73 and len(DELTA_WIN) == 37
# SR-053 / triage A-6: a zero delta is not a contract, so no row uses one.
assert not any(R.is_zero_offset(o) for o in DELTA_ALL + DELTA_WIN + O8_OFFSETS + [d for p in O9_PAIRS for d in p])


def decade(s):
    return s[:3] + "0s"


def digest(rows):
    h = hashlib.sha256()
    for r in rows:
        h.update(r.encode("utf-8"))
        h.update(b"\n")
    return h.hexdigest()[:16]


def _w(w):
    return "%s,%s" % (w["start"], w["end"])


def _refusal(e):
    return "!" + e.code


# ---------------------------------------------------------------- bundle rules
def bundle_rules(repo_root):
    """The distinct schedule_rules of the bundled Guides, sorted by canonical JSON."""
    folder = os.path.join(repo_root, "parentodo-ios", "Parentodo", "Resources", "guides")
    seen = set()
    for name in sorted(os.listdir(folder)):
        if name.endswith(".json"):
            with open(os.path.join(folder, name), encoding="utf-8") as fh:
                for item in json.load(fh)["items"]:
                    seen.add(json.dumps(item["schedule_rule"], sort_keys=True, separators=(",", ":")))
    return [json.loads(s) for s in sorted(seen)]


# ---------------------------------------------------------------- tasks
# A task computes every row of one (op, parameters) column over its day set and returns
# ({chunk key: [rows]}, periodicity problems). Rows whose expected output leaves the supported
# range go to the O10 chunk with the same suffix (design: "moves out of O1-O3 and into O10").

def _put(chunks, key, row):
    chunks.setdefault(key, []).append(row)


def task_o1(delta):
    lab, chunks, outs = label(delta), {}, []
    for s in FULL:
        try:
            r = R.add_offset(s, delta)
            R.require_supported(r)
            _put(chunks, "O1|%s|%s" % (lab, decade(s)), "%s>%s" % (s, r))
            outs.append((P.to_days(s), P.to_days(r)))
        except R.RuleError as e:
            _put(chunks, "O10|O1|%s|%s" % (lab, decade(s)), "%s>%s" % (s, _refusal(e)))
            outs.append(None)
    return chunks, _periodicity("O1|" + lab, outs, _reach(delta, 0))


def _window_column(op, delta, length, fn):
    lab, chunks, outs = label(delta), {}, []
    for i, s in enumerate(FULL):
        if i + length >= len(FULL):
            outs.append(None)
            continue
        win = {"start": s, "end": FULL[i + length]}
        key = "%s|%s|%d|%s" % (op, lab, length, decade(s))
        try:
            w = fn(win, delta)
            R.check_windows_in_range([w])
            _put(chunks, key, "%s>%s" % (_w(win), _w(w)))
            outs.append((P.to_days(s), P.to_days(win["end"]), P.to_days(w["start"]), P.to_days(w["end"])))
        except R.RuleError as e:
            _put(chunks, "O10|" + key, "%s>%s" % (_w(win), _refusal(e)))
            outs.append(None)
    return chunks, _periodicity("%s|%s|%d" % (op, lab, length), outs, _reach(delta, length))


def _stored_move(win, delta):
    # O2: an anchorless Guide Todo with intent none; soloRelative and chain write the same window.
    return R.shift_guide_row(win, {"kind": "none"}, delta, "soloRelative", None)[0]


def _custom_move(win, delta):
    # O3: stepper move of a Custom Todo (CR-075). Both request forms must give this window.
    return R.custom_shift_window(win, offset=delta)


def task_o2(delta, length):
    return _window_column("O2", delta, length, _stored_move)


def task_o3(delta, length):
    return _window_column("O3", delta, length, _custom_move)


def _reach(delta, length):
    """Days a row can reach from its input start, intermediate values included."""
    o = R.normalize_offset(delta)
    return abs(o["year"]) * 366 + abs(o["month"]) * 31 + abs(o["week_of_year"]) * 7 + abs(o["day"]) + length + 2


def _periodicity(name, outs, reach):
    """Self-check (design section 4): answers for D and D + 28 years agree, shifted, for
    D in 1901-03-01..2072-02-28. A row is compared when every date its computation can touch
    (D +- reach, intermediate values such as SR-042's end + 1 day or a clamp in February before a
    day offset included) stays inside that span, so neither D nor D + 28 years reaches 1900-02 or
    2100-02, the two common-year Februaries that break the cycle. outs[i] holds the day numbers of
    row i's input and output, or None when it was refused. Returns problems (empty = holds)."""
    lo, hi = DAY_INDEX[PERIOD_FIRST] + reach, DAY_INDEX[PERIOD_LAST] - reach
    bad = []
    for i in range(lo, hi + 1):
        a, b = outs[i], outs[i + CYCLE_DAYS]
        if a is None:
            continue
        if b is None:
            bad.append("%s at %s: refused only after 28 years" % (name, FULL[i]))
            continue
        if tuple(x + CYCLE_DAYS for x in a) != b:
            bad.append("%s at %s" % (name, FULL[i]))
            if len(bad) > 3:
                break
    return bad


def _anchored_row(anchor, rule, delta):
    b = G.guide_baseline(anchor, rule)
    w, _i = R.shift_guide_row({"start": b["start"], "end": b["end"]}, {"kind": "none"}, delta, "soloRelative", b)
    R.check_windows_in_range([w])
    return w


def task_o8(rule_index, rule, delta):
    """O8: on-grid anchored Guide Todo (intent none) moved soloRelative; anchors over the CORE cycle."""
    lab, chunks = label(delta), {}
    for a in CORE_CYCLE:
        key = "O8|r%02d|%s|%s" % (rule_index, decade(a), lab)
        try:
            _put(chunks, key, "%s>%s" % (a, _w(_anchored_row(a, rule, delta))))
        except R.RuleError as e:
            _put(chunks, "O10|" + key, "%s>%s" % (a, _refusal(e)))
    return chunks, []


O9_ANCHORS = [s for s in CORE_CYCLE if int(s[8:]) >= 28 or s[5:] == "02-29"]


def _sequence(anchor, rule, pair, anchored):
    b = G.guide_baseline(anchor, rule)
    window, intent, out = {"start": b["start"], "end": b["end"]}, {"kind": "none"}, []
    for d in pair:
        try:
            window, intent = R.shift_guide_row(window, intent, d, "soloRelative", b if anchored else None)
            R.check_windows_in_range([window])
            out.append(_w(window))
        except R.RuleError as e:
            out.append(_refusal(e))
            break
    return ";".join(out)


def task_o9(rule_index, rule, pair_index):
    """O9: two soloRelative moves, the second from the first's written row; anchored|stored."""
    pair = O9_PAIRS[pair_index]
    key = "O9|r%02d|%s+%s" % (rule_index, label(pair[0]), label(pair[1]))
    rows = ["%s>%s|%s" % (a, _sequence(a, rule, pair, True), _sequence(a, rule, pair, False)) for a in O9_ANCHORS]
    return {key: rows}, []


# ---------------------------------------------------------------- small (full-row) operations
O4_YEARS = list(range(1899, 2102)) + [0, 1, 99, 100, 999, 1000, 9999]


def o4_rows():
    """CR-001: strict and supported for YYYY-MM-DD, MM 00-13, DD 00-32. Output: two digits, 1 = yes."""
    rows = []
    for y in O4_YEARS:
        for m in range(14):
            for d in range(33):
                s = "%04d-%02d-%02d" % (y, m, d)
                rows.append("%s>%d%d" % (s, R.is_strict_civil_date(s), R.is_supported_civil_date(s)))
    return rows


O5_TODAY = "1900-01-01"   # the resolved window; the SR-074 past check is not what O5 tests (G23)


def o5_rows():
    """CR-030: month selections of every month 1900-01..2100-12, parts all/early/mid/late."""
    rows = []
    for y in range(1900, 2101):
        for m in range(1, 13):
            for part in ("all", "early", "mid", "late"):
                w = R.resolve_custom_selection({"kind": "month", "year": y, "month": m, "part": part}, O5_TODAY, 2)
                rows.append("%04d-%02d:%s>%s" % (y, m, part, _w(w)))
    return rows


def task_o6(first_weekday):
    """CR-031: thisWeek;nextWeek for every today in FULL. Chunk per (firstWeekday, decade)."""
    chunks = {}
    for t in FULL:
        outs = []
        for kind in ("thisWeek", "nextWeek"):
            try:
                outs.append(_w(R.resolve_custom_selection({"kind": kind}, t, first_weekday)))
            except R.RuleError as e:
                outs.append(_refusal(e))
        _put(chunks, "O6|fw%d|%s" % (first_weekday, decade(t)), "%s>%s" % (t, ";".join(outs)))
    return chunks, []


O7_ZONES = ["UTC", "Asia/Seoul", "America/Los_Angeles", "Pacific/Kiritimati", "Etc/GMT+12", "America/Santiago",
            "America/Nuuk", "Australia/Lord_Howe", "Asia/Kathmandu"]


def _transitions(zone, first_year=2026, last_year=2030):
    z = ZoneInfo(zone)
    t = int(datetime(first_year, 1, 1, tzinfo=timezone.utc).timestamp())
    end = int(datetime(last_year + 1, 1, 1, tzinfo=timezone.utc).timestamp())
    offset = lambda x: datetime.fromtimestamp(x, tz=z).utcoffset()  # noqa: E731
    out, prev = [], offset(t)
    while t < end:
        nxt = t + 3600
        cur = offset(nxt)
        if cur != prev:
            lo, hi = t, nxt
            while hi - lo > 1:
                mid = (lo + hi) // 2
                if offset(mid) == prev:
                    lo = mid
                else:
                    hi = mid
            out.append(hi)
            prev = cur
        t = nxt
    return out


def _civil_epoch(s, hh=0, mm=0):
    return P.to_days(s) * 86400 + hh * 3600 + mm * 60


def o7_rows():
    """CR-005 / CR-006 zone facts: zone|epoch>today,tomorrow,thisWeek start (firstWeekday 1).
    Instants: every offset transition 2026-2030 of each zone at -60 s, 0 s and +60 s, the G39
    instants, and 00:00/11:59/12:00/23:59 UTC of the G28-G30 days. Plus UTC-12/UTC+14 rows."""
    fixed = [_civil_epoch(d, h, m) for d in ("2026-11-22", "2027-09-04", "2027-09-05", "2027-03-27")
             for h, m in ((0, 0), (11, 30), (11, 59), (12, 0), (23, 59))]
    rows = []
    for zone in O7_ZONES:
        instants = sorted(set(fixed + [t + k for t in _transitions(zone) for k in (-60, 0, 60)]))
        for t in instants:
            today = R.device_today(t, zone)
            tomorrow = R.resolve_custom_selection({"kind": "tomorrow"}, today, 1)["start"]
            week = R.resolve_custom_selection({"kind": "thisWeek"}, today, 1)["start"]
            rows.append("%s|%d>%s,%s,%s" % (zone, t, today, tomorrow, week))
    for t in fixed:
        rows.append("UTC-12|%d>%s" % (t, R.earliest_civil_today(t)))
        rows.append("UTC+14|%d>%s" % (t, R.latest_civil_today(t)))
    return rows


def o10_extra_rows():
    """P3 extras: {year: +-k} from the range edges and a leap day, as a Custom stepper move
    (one-day window) and as an anchorless Guide move; pinned Guide windows moved past the range."""
    rows = []
    for s in ("1900-01-01", "2000-02-29", "2100-12-31"):
        for k in (1, 10, 100, 200, 1000, 8000):
            for sign in (1, -1):
                delta = {"year": sign * k}
                win = {"start": s, "end": s}
                for name, fn in (("custom", _custom_move), ("guide", _stored_move)):
                    try:
                        w = fn(win, delta)
                        R.check_windows_in_range([w])
                        out = _w(w)
                    except R.RuleError as e:
                        out = _refusal(e)
                    rows.append("%s|%s|%s>%s" % (name, _w(win), label(delta), out))
    for s, e, delta in (("2100-12-01", "2100-12-31", {"month": 1}), ("1900-01-01", "1900-01-31", {"month": -1}),
                        ("2100-12-25", "2100-12-31", {"day": 7}), ("1900-01-01", "1900-01-07", {"day": -7})):
        pin = {"kind": "pinned", "start": s, "end": e}
        try:
            w, _i = R.shift_guide_row({"start": s, "end": e}, pin, delta, "chain", None)
            R.check_windows_in_range([w])
            out = _w(w)
        except R.RuleError as err:
            out = _refusal(err)
        rows.append("pinned-chain|%s,%s|%s>%s" % (s, e, label(delta), out))
    return rows


# ---------------------------------------------------------------- wire expectations (P1, Custom part)
def wire_custom_rows():
    """The oracle window for every Custom wire-table row of design section 6 (P1).
    Input window x gesture -> expected window. Guide wire rows need step 8's recorded
    pre-states and are generated there."""
    windows = []
    for y in (2027, 2028, 2029, 2100):
        for m in range(1, 13):
            windows.append(R.whole_month_window(y, m))
    windows += [R.whole_month_window(1900, m) for m in (1, 2, 3)]
    windows += [{"start": s, "end": e} for s, e in (("2027-01-29", "2027-01-31"), ("2027-01-31", "2027-01-31"),
                                                    ("2027-02-21", "2027-02-28"), ("2027-03-01", "2027-03-30"),
                                                    ("2027-12-25", "2028-01-05"), ("2027-02-01", "2027-02-27"))]
    steppers = _pm((1, 2, 12, 13), lambda v: {"month": v}) + _pm((1,), lambda v: {"week_of_year": v}) \
        + _pm((1, 31), lambda v: {"day": v})
    rows = []
    for win in windows:
        y, m, d = P.parse(win["start"])
        ny, nm, _d = P.add_months_ymd(y, m, 1, 1)
        picks = [("next1st", P.fmt((ny, nm, 1))),
                 ("prev1st", P.fmt((y, m, 1)) if d != 1 else P.fmt(P.add_months_ymd(y, m, 1, -1))),
                 ("nextYearSameDay", R.add_offset(win["start"], {"year": 1})),
                 ("the15th", P.fmt((y, m, 15)))]
        gestures = [("stepper:" + label(o), {"offset": o}) for o in steppers] + \
                   [("picker:" + n, {"picked": p}) for n, p in picks]
        for name, g in gestures:
            try:
                if "picked" in g and not R.is_supported_civil_date(g["picked"]):
                    raise R.RuleError("date_out_of_range", g["picked"])
                w = R.custom_shift_window(win, **g)
                R.check_windows_in_range([w])
                out = _w(w)
            except R.RuleError as e:
                out = _refusal(e)
            rows.append({"window": _w(win), "gesture": name, "expected": out})
    return rows


# ---------------------------------------------------------------- literal table for TLA+ (--table)
def table(spec):
    """spec: {"anchors": [...], "rules": [...], "offsets": [...]} -> rows of
    {anchor, rule, offset, window} where window is "S,E" or "!code" (anchored path, CR-022/CR-043)."""
    out = []
    for a in spec["anchors"]:
        for rule in spec["rules"]:
            for o in spec["offsets"]:
                try:
                    b = G.guide_baseline(a, rule)
                    w = R.anchored_window(b, o)
                    R.check_windows_in_range([w])
                    val = _w(w)
                except R.RuleError as e:
                    val = _refusal(e)
                out.append({"anchor": a, "rule": rule, "offset": o, "window": val})
    return out

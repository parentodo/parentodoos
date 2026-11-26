"""Civil (proleptic Gregorian) date primitives for the clean-room calendar oracle.

Python 3 stdlib only. Dates cross every public boundary as "YYYY-MM-DD" strings.
Internally a date is a (year, month, day) tuple or an integer day number
(days since 1970-01-01, see days_from_civil).

Sources: docs/policies/domain/schedule-shift-rules.md SR-001, SR-002, SR-014, SR-031.
"""

import re
from functools import lru_cache

# ---------------------------------------------------------------------------
# Integer civil <-> day-number conversion (no datetime).
# Day 0 is 1970-01-01. Proleptic Gregorian, valid for any year.
# ---------------------------------------------------------------------------


def days_from_civil(y, m, d):
    """Days since 1970-01-01 for the proleptic Gregorian date y-m-d."""
    y -= m <= 2                      # years start in March so Feb 29 is last
    era = (y if y >= 0 else y - 399) // 400
    yoe = y - era * 400              # [0, 399]
    mp = (m + 9) % 12                # March = 0 ... February = 11
    doy = (153 * mp + 2) // 5 + d - 1          # [0, 365]
    doe = yoe * 365 + yoe // 4 - yoe // 100 + doy  # [0, 146096]
    return era * 146097 + doe - 719468


def civil_from_days(z):
    """Inverse of days_from_civil: day number -> (y, m, d)."""
    z += 719468
    era = (z if z >= 0 else z - 146096) // 146097
    doe = z - era * 146097                                   # [0, 146096]
    yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365  # [0, 399]
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe // 4 - yoe // 100)          # [0, 365]
    mp = (5 * doy + 2) // 153                                # [0, 11]
    d = doy - (153 * mp + 2) // 5 + 1                        # [1, 31]
    m = mp + 3 if mp < 10 else mp - 9                        # [1, 12]
    return (y + (m <= 2), m, d)


# ---------------------------------------------------------------------------
# Calendar facts
# ---------------------------------------------------------------------------


def is_leap(y):
    return y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)


def month_length(y, m):
    if m == 2:
        return 29 if is_leap(y) else 28
    return 30 if m in (4, 6, 9, 11) else 31


# ---------------------------------------------------------------------------
# Parse / format (SR-001: strict "YYYY-MM-DD"; reformat must round-trip)
# ---------------------------------------------------------------------------

_DATE_RE = re.compile(r"\A(\d{4})-(\d{2})-(\d{2})\Z")


class CivilDateError(ValueError):
    pass


@lru_cache(maxsize=None)  # pure; the generator calls it millions of times
def parse(s):
    """Strict parse. Raises CivilDateError unless format(parse(s)) == s."""
    if not isinstance(s, str):
        raise CivilDateError("not a string: %r" % (s,))
    mo = _DATE_RE.match(s)
    if not mo:
        raise CivilDateError("not YYYY-MM-DD: %r" % (s,))
    y, m, d = (int(g) for g in mo.groups())
    if not (1 <= m <= 12) or not (1 <= d <= month_length(y, m)):
        raise CivilDateError("no such day: %r" % (s,))
    return (y, m, d)


def fmt(ymd):
    y, m, d = ymd
    if not (0 <= y <= 9999):
        # A five-digit year would not round-trip and is the bug SR-008 names.
        raise CivilDateError("year outside 0000..9999: %r" % (y,))
    return "%04d-%02d-%02d" % (y, m, d)


def is_strict_civil_date(s):
    try:
        parse(s)
        return True
    except CivilDateError:
        return False


@lru_cache(maxsize=None)
def to_days(s):
    return days_from_civil(*parse(s))


@lru_cache(maxsize=None)
def from_days(n):
    return fmt(civil_from_days(n))


def days_between(a, b):
    """b - a in days."""
    return to_days(b) - to_days(a)


# ---------------------------------------------------------------------------
# Arithmetic
# ---------------------------------------------------------------------------


def add_days(s, n):
    return from_days(to_days(s) + n)


def add_months_ymd(y, m, d, months):
    """Add whole months and clamp the day ONCE to the target month's end."""
    total = y * 12 + (m - 1) + months
    ny, nm = total // 12, total % 12 + 1
    return (ny, nm, min(d, month_length(ny, nm)))


def add_months(s, months):
    return fmt(add_months_ymd(*parse(s), months))


def add_years(s, years):
    return add_months(s, 12 * years)


def add_components(s, year=0, month=0, week=0, day=0):
    """SR-014 single clamp: year and month are added together first, the day
    is clamped once to that month's end, then weeks (x7) and days are added."""
    y, m, d = add_months_ymd(*parse(s), 12 * year + month)
    return from_days(days_from_civil(y, m, d) + 7 * week + day)


# ---------------------------------------------------------------------------
# Weekdays
# ---------------------------------------------------------------------------


def iso_weekday(s):
    """ISO weekday: 1 = Monday .. 7 = Sunday. 1970-01-01 was a Thursday."""
    return (to_days(s) + 3) % 7 + 1


def apple_weekday(s):
    """Foundation weekday numbering used by firstWeekday (SR-031):
    1 = Sunday, 2 = Monday, ..., 7 = Saturday."""
    return iso_weekday(s) % 7 + 1


def week_start(s, first_weekday=2):
    """First day of the week holding s, where weeks start on first_weekday
    (1 = Sunday .. 7 = Saturday; 2 = Monday = ISO)."""
    if first_weekday not in range(1, 8):
        raise ValueError("first_weekday must be 1..7")
    back = (apple_weekday(s) - first_weekday) % 7
    return add_days(s, -back)


def iso_week_start(s):
    return week_start(s, 2)


# ---------------------------------------------------------------------------
# Civil date in a time zone
# ---------------------------------------------------------------------------


def civil_date_in_zone(epoch_seconds, zone):
    """The civil date at instant epoch_seconds (UTC seconds) in IANA zone."""
    from datetime import datetime, timezone
    from zoneinfo import ZoneInfo
    dt = datetime.fromtimestamp(epoch_seconds, tz=timezone.utc).astimezone(ZoneInfo(zone))
    return "%04d-%02d-%02d" % (dt.year, dt.month, dt.day)


def civil_date_at_offset(epoch_seconds, offset_hours):
    """Civil date at a fixed UTC offset, without datetime (UTC-12 / UTC+14)."""
    return from_days((int(epoch_seconds) + int(offset_hours * 3600)) // 86400)


# ---------------------------------------------------------------------------
# Cross-check against datetime
# ---------------------------------------------------------------------------


def cross_check(first="1600-01-01", last="2400-12-31"):
    """Compare the integer conversion with datetime over every day in range.
    Returns the number of days checked; raises AssertionError on a mismatch."""
    from datetime import date, timedelta
    d = date.fromisoformat(first)
    end = date.fromisoformat(last)
    epoch_ord = date(1970, 1, 1).toordinal()
    n = days_from_civil(d.year, d.month, d.day)
    count = 0
    one = timedelta(days=1)
    while d <= end:
        assert d.toordinal() - epoch_ord == n, (d, n)
        assert civil_from_days(n) == (d.year, d.month, d.day), (d, n)
        assert days_from_civil(d.year, d.month, d.day) == n, (d, n)
        assert month_length(d.year, d.month) == ((d.replace(day=28) + timedelta(days=4)).replace(day=1) - timedelta(days=1)).day
        assert iso_weekday(d.isoformat()) == d.isoweekday(), d
        count += 1
        n += 1
        d += one
    return count

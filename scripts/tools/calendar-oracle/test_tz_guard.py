#!/usr/bin/env python3
"""Tests for the --check tz guard of calendar-oracle.py.

Run: python3 -I scripts/tools/calendar-oracle/test_tz_guard.py   (exit 0 only if every case passes)

The fixtures' only tz-dependent rows are O7 (and the zone goldens, whose zones are O7's). They
depend on each zone's UTC offset at instants inside the guard range, not on the tz release name.
So --check compares the offsets and transitions of those zones on this host with the table in the
fixtures' header, and blocks (exit 2, naming the zone) only when they differ. Each case below
points zoneinfo at a fake tz directory of TZif files written here, built from this host's own
offsets with one change.
"""

import contextlib
import importlib.util
import io
import os
import shutil
import struct
import sys
import tempfile
import zoneinfo

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_spec = importlib.util.spec_from_file_location("calendar_oracle_cli", os.path.join(HERE, "calendar-oracle.py"))
CLI = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(CLI)

WEEK = 7 * 86400


def tzif(start_offset, transitions):
    """A version 1 TZif file: start_offset (seconds east of UTC) before the first transition,
    then each (epoch, offset after) in order."""
    offsets = [start_offset]
    for _t, o in transitions:
        if o not in offsets:
            offsets.append(o)
    out = struct.pack(">4sc15x6l", b"TZif", b"\0", 0, 0, 0, len(transitions), len(offsets), 5)
    out += b"".join(struct.pack(">l", t) for t, _o in transitions)
    out += bytes(offsets.index(o) for _t, o in transitions)
    out += b"".join(struct.pack(">lbB", o, 0, 0) for o in offsets)
    return out + b"FAKE\0"


@contextlib.contextmanager
def fake_tz(zones, release="9999z"):
    """zones: {name: (start offset, [(epoch, offset after)])}; a name mapped to None is left out."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-faketz-")
    try:
        for name, spec in zones.items():
            if spec is None:
                continue
            path = os.path.join(d, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as fh:
                fh.write(tzif(*spec))
        with open(os.path.join(d, "+VERSION"), "w", encoding="utf-8") as fh:
            fh.write(release + "\n")
        zoneinfo.reset_tzpath(to=[d])
        zoneinfo.ZoneInfo.clear_cache()
        yield d
    finally:
        zoneinfo.reset_tzpath()
        zoneinfo.ZoneInfo.clear_cache()
        shutil.rmtree(d, ignore_errors=True)


HOST = {z: CLI.zone_offsets(z) for z in CLI.TZ_ZONES}
FIXTURE_HEADER = {"tzdata": CLI.tz_release(), "tz_offsets": CLI.tz_table()}
SANTIAGO = "America/Santiago"


def with_change(zone, change):
    zones = dict(HOST)
    zones[zone] = change(*HOST[zone]) if change else None
    return zones


CASES = []


def case(desc):
    def deco(fn):
        CASES.append((desc, fn))
        return fn
    return deco


@case("the guard zones are O7's zones, and Santiago has transitions in the range")
def _():
    return list(CLI.TZ_ZONES) == list(CLI.ops.O7_ZONES) and len(HOST[SANTIAGO][1]) >= 4


@case("same offsets under another release name: the guard passes and the release is read from the fake")
def _():
    with fake_tz(HOST, release="9999z"):
        return CLI.tz_release() == "9999z" and CLI.tz_guard(FIXTURE_HEADER) is None


@case("one Santiago transition moved by a week inside the range: blocked, naming the zone and the instant")
def _():
    def move_first(start, trs):
        (t, o), rest = trs[0], trs[1:]
        return start, [(t + WEEK, o)] + rest
    with fake_tz(with_change(SANTIAGO, move_first)):
        msg = CLI.tz_guard(FIXTURE_HEADER)
    first = CLI.iso_instant(HOST[SANTIAGO][1][0][0])
    return bool(msg) and SANTIAGO in msg and first in msg or msg


@case("Santiago's offset changed with no transition (a zone that stops DST): blocked")
def _():
    with fake_tz(with_change(SANTIAGO, lambda start, trs: (start, []))):
        msg = CLI.tz_guard(FIXTURE_HEADER)
    return bool(msg) and SANTIAGO in msg or msg


@case("a transition added after the range (2032): the guard passes")
def _():
    t2032 = 1956528000  # 2032-01-01T00:00:00Z
    with fake_tz(with_change(SANTIAGO, lambda start, trs: (start, trs + [(t2032, trs[-1][1] + 3600)]))):
        return CLI.tz_guard(FIXTURE_HEADER) is None


@case("a zone missing from the host tz database: blocked, naming the zone")
def _():
    with fake_tz(with_change("Asia/Kathmandu", None)):
        msg = CLI.tz_guard(FIXTURE_HEADER)
    return bool(msg) and "Asia/Kathmandu" in msg or msg


@case("fixtures without a tz table: blocked with a regenerate message")
def _():
    msg = CLI.tz_guard({"tzdata": "2026b"})
    return bool(msg) and "tz_offsets" in msg or msg


@case("--check on the committed fixtures under a changed Santiago exits 2 before generating, naming the zone")
def _():
    def drop_last(start, trs):
        return start, trs[:-1]
    err = io.StringIO()
    with fake_tz(with_change(SANTIAGO, drop_last)), contextlib.redirect_stderr(err):
        code = CLI.main(["calendar-oracle.py", "--check"])
    text = err.getvalue()
    return (code == 2 and SANTIAGO in text and "cross-check" not in text) or (code, text)


@case("the committed fixtures' tz table equals this host's (the check is not blocked here)")
def _():
    committed = CLI.load_dir(os.path.join(CLI.ROOT, CLI.OUT_REL))
    return sorted(committed) == sorted(CLI.GENERATED) and all(CLI.tz_guard(f.get("header", {})) is None for f in committed.values()) or \
        [CLI.tz_guard(f.get("header", {})) for f in committed.values()][:1]


def main():
    failures = 0
    for desc, fn in CASES:
        try:
            res = fn()
            ok = res is True
        except Exception as e:  # noqa: BLE001
            res, ok = "%s: %s" % (type(e).__name__, e), False
        if not ok:
            failures += 1
            print("FAIL %s -> %r" % (desc, res))
    print("tz guard cases: %d, passed: %d, failed: %d" % (len(CASES), len(CASES) - failures, failures))
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

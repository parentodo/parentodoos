#!/usr/bin/env python3
"""Tests for the --check comparison of calendar-oracle.py.

Run: python3 -I scripts/tools/calendar-oracle/test_check.py   (exit 0 only if every case passes)

Each case copies the committed fixture folder to a temp dir, changes the copy, and runs
main(["--check"]) against it. build() is replaced by one that returns the committed fixtures,
which is what the real generator gives when the plain --check exits 0, so a case costs seconds,
not the full regeneration. The real regeneration is the plain --check run.
"""

import contextlib
import copy
import importlib.util
import io
import json
import os
import platform
import shutil
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_spec = importlib.util.spec_from_file_location("calendar_oracle_cli", os.path.join(HERE, "calendar-oracle.py"))
CLI = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(CLI)

FIXTURES = os.path.join(CLI.ROOT, CLI.OUT_REL)
COMMITTED = CLI.load_dir(FIXTURES)


def run_check(change):
    """change(dir) edits the copied fixture folder; returns (exit code, stdout, stderr)."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-check-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL, CLI.build
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        change(d)
        CLI.OUT_REL = d   # os.path.join(ROOT, absolute) is the absolute path
        CLI.build = lambda rules_list, log: (copy.deepcopy(COMMITTED), [])
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = CLI.main(["calendar-oracle.py", "--check"])
    finally:
        CLI.OUT_REL, CLI.build = saved
        shutil.rmtree(d, ignore_errors=True)
    return code, out.getvalue(), err.getvalue()


def rewrite(d, name, change):
    path = os.path.join(d, name)
    with open(path, encoding="utf-8") as fh:
        obj = json.load(fh)
    change(obj)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(CLI.dump(obj))


def first_chunk(obj):
    return sorted(obj["chunks"])[0]


CASES = []


def case(desc):
    def deco(fn):
        CASES.append((desc, fn))
        return fn
    return deco


@case("the committed fixture folder holds every generated file")
def _():
    return sorted(COMMITTED) == sorted(CLI.GENERATED) or sorted(COMMITTED)


@case("unchanged fixtures: --check exits 0")
def _():
    code, out, err = run_check(lambda d: None)
    return code == 0 and "DIFF" not in out or (code, out, err[-400:])


@case("a hand-edited chunk digest in digests.json: --check exits 1 and names the chunk")
def _():
    key = first_chunk(COMMITTED["digests.json"])

    def edit(obj):
        obj["chunks"][key] = "0" * 16
    code, out, err = run_check(lambda d: rewrite(d, "digests.json", edit))
    return code == 1 and ("digests.json chunk %s" % key) in out or (code, out, err[-400:])


@case("a hand-edited expected value in goldens.json: --check exits 1 and names the golden")
def _():
    def edit(obj):
        obj["goldens"][0]["expected"] = "hand-edited"
    code, out, err = run_check(lambda d: rewrite(d, "goldens.json", edit))
    return code == 1 and "goldens.json goldens[0]" in out or (code, out, err[-400:])


@case("a hand-edited wire-expect.json: --check exits 1")
def _():
    def edit(obj):
        obj["custom"] = obj["custom"][1:]
    code, out, err = run_check(lambda d: rewrite(d, "wire-expect.json", edit))
    return code == 1 and "wire-expect.json custom" in out or (code, out, err[-400:])


@case("a generated fixture deleted: --check exits 1 naming it missing")
def _():
    code, out, err = run_check(lambda d: os.remove(os.path.join(d, "sequences.json")))
    return code == 1 and "sequences.json: missing" in out or (code, out, err[-400:])


@case("the real quick rebuild (no stub): a hand-edited goldens.json copy makes --check-quick exit 1")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-quick-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        CLI.OUT_REL = d
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            clean = CLI.main(["calendar-oracle.py", "--check-quick"])

        def edit(obj):
            obj["goldens"][-1]["expected"] = "hand-edited"
        rewrite(d, "goldens.json", edit)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            edited = CLI.main(["calendar-oracle.py", "--check-quick"])
    finally:
        CLI.OUT_REL = saved
        shutil.rmtree(d, ignore_errors=True)
    last = "goldens.json goldens[%d]" % (len(COMMITTED["goldens.json"]["goldens"]) - 1)
    return (clean, edited) == (0, 1) and last in out.getvalue() or (clean, edited, out.getvalue()[-400:], err.getvalue()[-400:])


def run_quick(change):
    """The real --check-quick (no stub) on a copy of the fixture folder that change(dir) edited."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-quick-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        change(d)
        CLI.OUT_REL = d
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = CLI.main(["calendar-oracle.py", "--check-quick"])
    finally:
        CLI.OUT_REL = saved
        shutil.rmtree(d, ignore_errors=True)
    return code, out.getvalue(), err.getvalue()


@case("two hosts with other Python versions and tz release names write byte-identical fixtures")
def _():
    rules_list = CLI.ops.bundle_rules(CLI.ROOT)
    saved = platform.python_version, CLI.tz_release
    texts = []
    try:
        for py, tz in (("3.11.2", "2026b"), ("3.14.7", "2026f-rearguard")):
            platform.python_version, CLI.tz_release = (lambda v=py: v), (lambda v=tz: v)
            texts.append({n: CLI.dump(o) for n, o in CLI.quick_files(CLI.header(rules_list)).items()})
    finally:
        platform.python_version, CLI.tz_release = saved
    return texts[0] == texts[1] or sorted(n for n in texts[0] if texts[0][n] != texts[1][n])


@case("--check-quick: a chunk file made from an older schedule-shift-rules.md exits 1 naming its header")
def _():
    def edit(obj):
        obj["header"]["schedule_shift_rules_sha256"] = "0" * 64
    code, out, err = run_quick(lambda d: rewrite(d, "anchored.json", edit))
    return code == 1 and "anchored.json header" in out or (code, out[-400:], err[-400:])


def old_format_headers(d, names=CLI.GENERATED):
    for name in names:
        rewrite(d, name, lambda obj: obj["header"].update(python="3.11.2", tzdata="2026b"))


@case("--check-quick: old-format headers (python, tzdata) on all six files exit 1 naming each header")
def _():
    code, out, err = run_quick(old_format_headers)
    named = [n for n in CLI.GENERATED if "DIFF %s header: differs in python, tzdata" % n in out]
    return code == 1 and named == list(CLI.GENERATED) or (code, named, out[-600:], err[-400:])


@case("--check: old-format headers (python, tzdata) on all six files exit 1")
def _():
    code, out, err = run_check(old_format_headers)
    return code == 1 and "DIFF anchored.json header: differs in python, tzdata" in out or (code, out[-600:], err[-400:])


@case("--check-quick: a python field left only in anchored.json's header exits 1 naming the field")
def _():
    code, out, err = run_quick(lambda d: rewrite(d, "anchored.json", lambda obj: obj["header"].update(python="3.11.2")))
    return code == 1 and "DIFF anchored.json header: differs in python\n" in out or (code, out[-600:], err[-400:])


@case("--check-quick with small.json missing exits 2 naming small.json")
def _():
    code, out, err = run_quick(lambda d: os.remove(os.path.join(d, "small.json")))
    return code == 2 and "small.json" in err or (code, out[-400:], err[-400:])


@case("files other tools write (ios-known.json, wire-requests.json, a new one) are not compared: --check exits 0")
def _():
    def change(d):
        for name in ("ios-known.json", "wire-requests.json", "other-tool.json"):
            with open(os.path.join(d, name), "w", encoding="utf-8") as fh:
                fh.write('{"hand": "edited"}\n')
    code, out, err = run_check(change)
    return code == 0 and "DIFF" not in out or (code, out, err[-400:])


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
    print("check cases: %d, passed: %d, failed: %d" % (len(CASES), len(CASES) - failures, failures))
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

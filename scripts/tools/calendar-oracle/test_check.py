#!/usr/bin/env python3
"""Tests for the --check comparison of calendar-oracle.py.

Run: python3 -I scripts/tools/calendar-oracle/test_check.py   (exit 0 only if every case passes)

The in-process cases copy the committed fixture folder to a temp dir, change the copy, and run
oracle.main(["--check"], out_dir) against it. build() is replaced by one that returns the committed fixtures,
which is what the real generator gives when the plain --check exits 0, so a case costs seconds,
not the full regeneration. The real regeneration is the plain --check run.
"""

import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import platform
import py_compile
import shutil
import struct
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_spec = importlib.util.spec_from_file_location("oracle", os.path.join(HERE, "oracle.py"))
ORACLE = os.path.basename(_spec.origin)
CLI = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(CLI)

FIXTURES = os.path.join(CLI.ROOT, CLI.OUT_REL)
COMMITTED = CLI.load_dir(FIXTURES)


def run_check(change):
    """change(dir) edits the copied fixture folder; returns (exit code, stdout, stderr)."""
    d, fresh = tempfile.mkdtemp(prefix="calendar-oracle-check-"), tempfile.mkdtemp(prefix="calendar-oracle-out-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL, CLI.build
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        change(d)
        CLI.OUT_REL = d   # os.path.join(ROOT, absolute) is the absolute path
        CLI.build = lambda rules_list, log, pool: (copy.deepcopy(COMMITTED), [])
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = CLI.main(["calendar-oracle.py", "--check"], fresh)
    finally:
        CLI.OUT_REL, CLI.build = saved
        shutil.rmtree(d, ignore_errors=True)
        shutil.rmtree(fresh, ignore_errors=True)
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
    d, fresh = tempfile.mkdtemp(prefix="calendar-oracle-quick-"), tempfile.mkdtemp(prefix="calendar-oracle-out-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        CLI.OUT_REL = d
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            clean = CLI.main(["calendar-oracle.py", "--check-quick"], fresh)

        def edit(obj):
            obj["goldens"][-1]["expected"] = "hand-edited"
        rewrite(d, "goldens.json", edit)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            edited = CLI.main(["calendar-oracle.py", "--check-quick"], fresh)
    finally:
        CLI.OUT_REL = saved
        shutil.rmtree(d, ignore_errors=True)
        shutil.rmtree(fresh, ignore_errors=True)
    last = "goldens.json goldens[%d]" % (len(COMMITTED["goldens.json"]["goldens"]) - 1)
    return (clean, edited) == (0, 1) and last in out.getvalue() or (clean, edited, out.getvalue()[-400:], err.getvalue()[-400:])


def run_quick(change):
    """The real --check-quick (no stub) on a copy of the fixture folder that change(dir) edited."""
    d, fresh = tempfile.mkdtemp(prefix="calendar-oracle-quick-"), tempfile.mkdtemp(prefix="calendar-oracle-out-")
    out, err = io.StringIO(), io.StringIO()
    saved = CLI.OUT_REL
    try:
        for name in os.listdir(FIXTURES):
            shutil.copy(os.path.join(FIXTURES, name), d)
        change(d)
        CLI.OUT_REL = d
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = CLI.main(["calendar-oracle.py", "--check-quick"], fresh)
    finally:
        CLI.OUT_REL = saved
        shutil.rmtree(d, ignore_errors=True)
        shutil.rmtree(fresh, ignore_errors=True)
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


def scratch_root(d):
    """The copied script finds the doc, the Guides and the fixtures through its own ROOT."""
    shutil.copytree(HERE, os.path.join(d, "scripts", "tools", "calendar-oracle"),
                    ignore=shutil.ignore_patterns("__pycache__"))
    os.makedirs(os.path.join(d, os.path.dirname(CLI.DOC_REL)))
    shutil.copy(os.path.join(CLI.ROOT, CLI.DOC_REL), os.path.join(d, CLI.DOC_REL))
    guides = os.path.join("parentodo-ios", "Parentodo", "Resources", "guides")
    shutil.copytree(os.path.join(CLI.ROOT, guides), os.path.join(d, guides))
    os.makedirs(os.path.join(d, CLI.OUT_REL))
    for name in CLI.GENERATED:
        shutil.copy(os.path.join(FIXTURES, name), os.path.join(d, CLI.OUT_REL))
    return os.path.join(d, "scripts", "tools", "calendar-oracle")


def run_script(tool, *args, env=None):
    r = subprocess.run([sys.executable, "-I", os.path.join(tool, "calendar-oracle.py"), *args],
                       capture_output=True, text=True, timeout=600, env=dict(os.environ, **(env or {})))
    return r.returncode, r.stdout, r.stderr


ADD_OFFSET = '    o = normalize_offset(offset)\n    try:\n'
ADD_OFFSET_1943 = ('    o = normalize_offset(offset)\n'
                   '    if s == "1943-04-13" and o == {"year": 0, "month": 0, "week_of_year": 0, "day": 1}:\n'
                   '        return "1943-04-15"\n    try:\n')


@case("--check-quick: a rules.py change that alters only chunk rows, fixtures kept, exits 1 naming the generator digest")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-code-")
    try:
        tool = scratch_root(d)
        path = os.path.join(tool, "rules.py")
        with open(path, encoding="utf-8") as fh:
            src = fh.read()
        if src.count(ADD_OFFSET) != 1:
            return "rules.py add_offset no longer has the anchor this case edits"
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(src.replace(ADD_OFFSET, ADD_OFFSET_1943))
        _c, _o, rows_err = run_script(tool, "--rows", "O1", "d1|1940s")
        if "DIFFERS from the committed" not in rows_err:
            return ("the edit no longer changes chunk O1|d1|1940s", rows_err[-400:])
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    named = [n for n in CLI.GENERATED if "DIFF %s header: differs in generator_sources_sha256\n" % n in out]
    return code == 1 and named == list(CLI.GENERATED) or (code, named, out[-600:], err[-400:])


def git_bytes(name):
    """The bytes git holds for HERE/name at HEAD, or None outside git or for an uncommitted edit.
    A module git calls unchanged whose checkout bytes differ (autocrlf, a filter) gives the blob."""
    def git(*args):
        return subprocess.run(["git", *args], cwd=HERE, capture_output=True, timeout=60)
    try:
        if git("diff", "--quiet", "HEAD", "--", name).returncode != 0:
            return None
        blob = git("cat-file", "-p", "HEAD:./" + name)
    except OSError:
        return None
    return blob.stdout if blob.returncode == 0 else None


@case("generator_sources_sha256 is the digest of the module names and their git bytes, nothing else")
def _():
    h = hashlib.sha256()
    for name in sorted(CLI.GENERATOR_SOURCES):
        data = git_bytes(name)
        if data is None:
            with open(os.path.join(HERE, name), "rb") as fh:
                data = fh.read()
        h.update(("%s %s\n" % (name, hashlib.sha256(data).hexdigest())).encode())
    return CLI.generator_sources_sha256() == h.hexdigest() or (CLI.generator_sources_sha256(), h.hexdigest())


_lspec = importlib.util.spec_from_file_location("calendar_oracle_launcher", os.path.join(HERE, "calendar-oracle.py"))
LAUNCHER = importlib.util.module_from_spec(_lspec)
_lspec.loader.exec_module(LAUNCHER)


@case("the launcher copies exactly what the header digests cover: its layout and file lists are the generator's")
def _():
    names = ("OUT_REL", "DOC_REL", "GUIDES_REL", "GENERATED", "QUICK")
    have = {n: getattr(LAUNCHER, n) for n in names + ("SOURCES",)}
    want = dict({n: getattr(CLI, n) for n in names}, SOURCES=CLI.GENERATOR_SOURCES)
    return have == want or {n: (have[n], want[n]) for n in have if have[n] != want[n]}


def restamp(tool):
    """Rewrite generator_sources_sha256 in the scratch fixture headers to the scratch tree's digest:
    the header-only change that regenerating after a row-neutral code landing writes. The digest is
    computed here, as the git-bytes case pins it, so no scratch module runs."""
    h = hashlib.sha256()
    for name in sorted(CLI.GENERATOR_SOURCES):
        with open(os.path.join(tool, name), "rb") as fh:
            h.update(("%s %s\n" % (name, hashlib.sha256(fh.read()).hexdigest())).encode())
    out_dir = os.path.join(tool, "..", "..", "..", CLI.OUT_REL)
    for name in CLI.GENERATED:
        rewrite(out_dir, name, lambda obj: obj["header"].update(generator_sources_sha256=h.hexdigest()))


def edit_file(path, old, new):
    with open(path, encoding="utf-8") as fh:
        src = fh.read()
    if src.count(old) != 1:
        raise AssertionError("%s no longer has the anchor %r" % (os.path.basename(path), old))
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(src.replace(old, new))


CORE_CYCLE_LINE = 'CORE_CYCLE = [s for s in FULL if "2020-01-01" <= s <= "2047-12-31"]'
TOP = 'GENERATOR = "calendar-oracle 1"\n'
MAIN = "    rules_list = ops.bundle_rules(ROOT)\n"
FILTER = "    ops.CORE_CYCLE[:] = [s for s in ops.CORE_CYCLE if s >= FIRST]\n"
ROWS = ("--rows", "O8", "r00|2020s|m1")
GUIDES = os.path.join("parentodo-ios", "Parentodo", "Resources", "guides")


@case("an environment variable a generator module reads cannot change the rows: --rows with it set is the committed chunk")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-env-")
    try:
        tool = scratch_root(d)
        edit_file(os.path.join(tool, "ops.py"), CORE_CYCLE_LINE,
                  'CORE_CYCLE = [s for s in FULL if os.environ.get("ORACLE_ANCHOR_FIRST", "2020-01-01") <= s <= "2047-12-31"]')
        restamp(tool)
        code, _o, err = run_script(tool, "--rows", "O8", "r00|2020s|m1", env={"ORACLE_ANCHOR_FIRST": "2021-01-01"})
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 0 and "same as the committed" in err or (code, err[-400:])



def write_first(path, first):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write('{"first": "%s"}\n' % first)


def landing(top="", main="", data=None, change=None, setup=None, env=None):
    """A landing that leaves every row as it is: the generator module gets top (after its GENERATOR
    line) and main (after rules_list in main(), then FILTER, which keeps the anchors from FIRST on),
    data (a path under the scratch root) holds first 2020-01-01, and the headers are restamped. Then
    only an input changes: data gets 2021-01-01 and change(tool, root) runs. Returns the
    --check-quick run and, when it exits 0, the --rows run of the O8 chunk FIRST shifts."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-landing-")
    try:
        tool = scratch_root(d)
        root = os.path.normpath(os.path.join(tool, "..", "..", ".."))
        if data:
            write_first(os.path.join(root, data), "2020-01-01")
        if setup:
            setup(tool, root)
        cli = os.path.join(tool, ORACLE)
        if top:
            edit_file(cli, TOP, TOP + top)
        if main:
            edit_file(cli, MAIN, MAIN + main + FILTER)
        restamp(tool)
        if data:
            write_first(os.path.join(root, data), "2021-01-01")
        if change:
            change(tool, root)
        env = {k: v.replace("@ROOT@", root) for k, v in (env or {}).items()}
        quick = run_script(tool, "--check-quick", env=env)
        rows = run_script(tool, *ROWS, env=env) if quick[0] == 0 else (None, "", "")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return quick, rows


def not_silent(quick, rows, cause=None):
    """Passes unless the landing is a silent green: --check-quick exits 0 while --rows DIFFERS from
    the committed chunk. A run that fails must fail for its own cause (cause in its stderr)."""
    if quick[0] == 0:
        return "same as the committed" in rows[2] or ("silent green", rows[2][-300:])
    return cause is not None and cause in quick[2] or ("fails for another reason", quick[0], quick[2][-500:])


DATA = os.path.join("scripts", "tools", "calendar-oracle", "anchors.json")
READ_DATA = '    FIRST = json.load(open(os.path.join(HERE, "anchors.json")))["first"]\n'
ATTACKS = (
    ("A1 an environment variable read at the generator module's top",
     dict(top='FIRST = os.environ.get("ORACLE_ANCHOR_FIRST", "2020-01-01")\n', main="    pass\n",
          env={"ORACLE_ANCHOR_FIRST": "2021-01-01"}), None),
    ("A2 a data file read at the generator module's top",
     dict(top='with open(os.path.join(HERE, "anchors.json")) as _fh:\n    FIRST = json.load(_fh)["first"]\n',
          main="    pass\n", data=DATA), "anchors.json"),
    ("A3 PYTHONTZPATH naming the repo root, a data file read in main",
     dict(main=READ_DATA, data=DATA, env={"PYTHONTZPATH": "/usr/share/zoneinfo:@ROOT@"}), "anchors.json"),
    ("A4 the create-if-missing idiom open(path, 'x'), then a read",
     dict(main='    _p = os.path.join(HERE, "anchors.json")\n    try:\n        open(_p, "x").close()\n'
               '    except FileExistsError:\n        pass\n    FIRST = json.load(open(_p))["first"]\n', data=DATA),
     "anchors.json"),
    ("A4b the lock-file idiom os.open(O_CREAT | O_EXCL), then a read",
     dict(main='    _p = os.path.join(HERE, "anchors.json")\n    try:\n'
               '        os.close(os.open(_p, os.O_CREAT | os.O_EXCL | os.O_WRONLY))\n    except FileExistsError:\n'
               '        pass\n    FIRST = json.load(open(_p))["first"]\n', data=DATA), "anchors.json"),
    ("A5 a child process that reads the data file",
     dict(main='    import subprocess\n    FIRST = subprocess.run([sys.executable, "-I", "-c", "import json, sys;'
               ' print(json.load(open(sys.argv[1]))[\'first\'])", os.path.join(HERE, "anchors.json")],'
               ' capture_output=True, text=True).stdout.strip()\n', data=DATA), "subprocess.Popen"),
    ("A6 a file in the Guides folder that is not a Guide",
     dict(main='    FIRST = json.load(open(os.path.join(ROOT, GUIDES_REL, "oracle-anchors.txt")))["first"]\n',
          data=os.path.join(GUIDES, "oracle-anchors.txt")), "oracle-anchors.txt"),
    ("A7 os.open with O_RDONLY | O_EXCL",
     dict(main='    _fd = os.open(os.path.join(HERE, "anchors.json"), os.O_RDONLY | os.O_EXCL)\n'
               '    FIRST = json.loads(os.read(_fd, 4096))["first"]\n', data=DATA), "anchors.json"),
    ("A8 a failed open(HERE, 'w') before the read",
     dict(main='    try:\n        open(HERE, "w")\n    except OSError:\n        pass\n' + READ_DATA, data=DATA),
     "refuses the open audit event"),
    ("B1 libc open and read through ctypes",
     dict(main='    import ctypes\n    _libc = ctypes.CDLL(None)\n'
               '    _fd = _libc.open(os.path.join(HERE, "anchors.json").encode(), 0)\n'
               '    _b = ctypes.create_string_buffer(4096)\n    _n = _libc.read(_fd, _b, 4096)\n'
               '    FIRST = json.loads(_b.raw[:_n])["first"]\n', data=DATA), "ctypes.dlopen"),
    ("B6 os.link of the data file into a mkdtemp folder, then a read",
     dict(main='    import shutil as _sh, tempfile as _tf\n    _t = _tf.mkdtemp()\n'
               '    os.link(os.path.join(HERE, "anchors.json"), os.path.join(_t, "a"))\n'
               '    FIRST = json.load(open(os.path.join(_t, "a")))["first"]\n    _sh.rmtree(_t)\n', data=DATA),
     "audit event"),
    ("C2 the existence of a flag file",
     dict(main='    FIRST = "2021-01-01" if os.path.exists(os.path.join(HERE, "fast.flag")) else "2020-01-01"\n',
          change=lambda tool, root: open(os.path.join(tool, "fast.flag"), "w").close()), None),
    ("M1 a data file read in a+ mode",
     dict(main='    _fh = open(os.path.join(HERE, "anchors.json"), "a+")\n    _fh.seek(0)\n'
               '    FIRST = json.load(_fh)["first"]\n', data=DATA), "anchors.json"),
    ("M4 a data file in a subfolder of the Guides folder",
     dict(main='    FIRST = json.load(open(os.path.join(ROOT, GUIDES_REL, "oracle", "anchors.json")))["first"]\n',
          data=os.path.join(GUIDES, "oracle", "anchors.json")), "anchors.json"),
    ("a data file read through load_dir in main",
     dict(main='    FIRST = load_dir(HERE, ("anchors.json",))["anchors.json"]["first"]\n', data=DATA), "anchors.json"),
    ("a data file read in r+ mode",
     dict(main='    FIRST = json.load(open(os.path.join(HERE, "anchors.json"), "r+"))["first"]\n', data=DATA),
     "anchors.json"),
    ("a listing of a repo folder",
     dict(main='    FIRST = "2021-01-01" if "verify" in os.listdir(os.path.join(ROOT, "scripts")) else "2020-01-01"\n',
          change=lambda tool, root: os.makedirs(os.path.join(root, "scripts", "verify"))), "scripts"),
)


def attack_case(desc, kw, cause):
    @case("%s cannot give a silent green: --check-quick fails naming it, or the rows stay the committed ones" % desc)
    def _():
        return not_silent(*landing(**kw), cause)


for _attack in ATTACKS:
    attack_case(*_attack)


@case("a package that shadows a generator module (ops/__init__.py beside ops.py) cannot change the rows")
def _():
    def setup(tool, root):
        os.makedirs(os.path.join(tool, "ops"))
        with open(os.path.join(tool, "ops.py"), encoding="utf-8") as fh:
            src = fh.read()
        with open(os.path.join(tool, "ops", "__init__.py"), "w", encoding="utf-8") as fh:
            fh.write(src.replace(CORE_CYCLE_LINE, CORE_CYCLE_LINE.replace('"2020-01-01"', '"2021-01-01"')))
    return not_silent(*landing(setup=setup), os.path.join("ops", "__init__.py"))


@case("a read outside the run's inputs by absolute path is refused, naming the path")
def _():
    outside = tempfile.mkdtemp(prefix="calendar-oracle-outside-")
    try:
        data = os.path.join(os.path.realpath(outside), "anchors.json")
        write_first(data, "2020-01-01")
        quick, rows = landing(main='    FIRST = json.load(open(%r))["first"]\n' % data,
                              change=lambda tool, root: write_first(data, "2021-01-01"))
    finally:
        shutil.rmtree(outside, ignore_errors=True)
    return quick[0] != 0 and data in quick[2] or (quick[0], quick[2][-400:], rows[2][-200:])


@case("os.open on a file outside the run is refused by the open audit event, not by ENOENT")
def _():
    quick, rows = outside_landing('    _fd = os.open(OUTSIDE, os.O_RDONLY)\n'
                                  '    FIRST = json.loads(os.read(_fd, 4096))["first"]\n    os.close(_fd)\n')
    return (quick[0] != 0 and "refuses the open audit event" in quick[2] and "outside" in quick[2]
            or (quick[0], quick[2][-400:], rows[2][-200:]))


def outside_landing(main):
    """A landing whose main() gets main with OUTSIDE naming a file in a temp folder beside the run's
    root (first 2020-01-01, then 2021-01-01) and SIBLING that folder's name."""
    outside = os.path.realpath(tempfile.mkdtemp(prefix="calendar-oracle-outside-"))
    try:
        data = os.path.join(outside, "anchors.json")
        write_first(data, "2020-01-01")
        quick, rows = landing(main=main.replace("OUTSIDE", repr(data)).replace("SIBLING", repr(os.path.basename(outside))),
                              change=lambda tool, root: write_first(data, "2021-01-01"))
    finally:
        shutil.rmtree(outside, ignore_errors=True)
    return quick, rows


@case("os.link of a file outside the run into its out folder is refused (audit event os.link)")
def _():
    quick, rows = outside_landing('    _a = os.path.join(ROOT, "out", "a")\n    os.link(OUTSIDE, _a)\n'
                                  '    FIRST = json.load(open(_a))["first"]\n    os.remove(_a)\n')
    return quick[0] != 0 and "refuses the os.link audit event" in quick[2] or (quick[0], quick[2][-400:], rows[2][-200:])


@case("os.rename of a file outside the run into its out folder is refused (audit event os.rename)")
def _():
    quick, rows = outside_landing('    _a = os.path.join(ROOT, "out", "a")\n    os.rename(OUTSIDE, _a)\n'
                                  '    FIRST = json.load(open(_a))["first"]\n')
    return quick[0] != 0 and "refuses the os.rename audit event" in quick[2] or (quick[0], quick[2][-400:], rows[2][-200:])


@case("a relative path is refused: an os.open relative to a dir_fd cannot reach a folder beside the run's root")
def _():
    quick, rows = outside_landing('    os.chdir(HERE)\n    _fd = os.open(ROOT, os.O_RDONLY)\n'
                                  '    _f = os.open(os.path.join("..", SIBLING, "anchors.json"), os.O_RDONLY, dir_fd=_fd)\n'
                                  '    FIRST = json.loads(os.read(_f, 4096))["first"]\n')
    return quick[0] != 0 and "relative path" in quick[2] or (quick[0], quick[2][-400:], rows[2][-200:])


@case("a parent started without -I and with PYTHONPATH (a sitecustomize that edits ops) cannot change the rows")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-site-")
    try:
        tool = scratch_root(d)
        site = os.path.join(d, "site")
        os.makedirs(site)
        with open(os.path.join(site, "sitecustomize.py"), "w", encoding="utf-8") as fh:
            fh.write("import builtins\n_o = builtins.__import__\n\n\ndef _i(name, *a, **k):\n    m = _o(name, *a, **k)\n"
                     "    if name == 'ops' and not hasattr(m, '_p'):\n        m._p = 1\n"
                     "        m.CORE_CYCLE[:] = [s for s in m.CORE_CYCLE if s >= '2021-01-01']\n    return m\n\n\n"
                     "builtins.__import__ = _i\n")
        r = subprocess.run([sys.executable, os.path.join(tool, "calendar-oracle.py"), *ROWS], capture_output=True,
                           text=True, timeout=600, env=dict(os.environ, PYTHONPATH=site))
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return r.returncode != 0 or "same as the committed" in r.stderr or (r.returncode, r.stderr[-300:])


@case("--check-quick compares bytes: goldens.json re-dumped with another indent, equal as JSON, exits 1 naming it")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-bytes-")
    try:
        tool = scratch_root(d)
        path = os.path.join(d, CLI.OUT_REL, "goldens.json")
        with open(path, encoding="utf-8") as fh:
            obj = json.load(fh)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=False) + "\n")
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and "goldens.json" in out or (code, out[-300:], err[-300:])


@case("a populated __pycache__ beside the generator modules changes nothing: --check-quick exits 0")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-pyc-")
    try:
        tool = scratch_root(d)
        for name in CLI.GENERATOR_SOURCES:
            py_compile.compile(os.path.join(tool, name), doraise=True)
        if not os.listdir(os.path.join(tool, "__pycache__")):
            return "py_compile wrote no .pyc"
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 0 and "check: same, 0 differences" in err or (code, out[-300:], err[-400:])


# What a hashed module runs at import, harmless when nothing refuses it, and the audit event confine() names.
ESCAPES = (
    ("subprocess.run", "import subprocess as _sp\n_sp.run(['/usr/bin/true'])\n", "subprocess.Popen"),
    ("os.system", "import os as _os\n_os.system('/usr/bin/true')\n", "os.system"),
    ("os.execv", "import os as _os\n_os.execv('/usr/bin/true', ['true'])\n", "os.exec"),
    ("os.posix_spawn", "import os as _os\n_os.waitpid(_os.posix_spawn('/usr/bin/true', ['true'], {}), 0)\n", "os.posix_spawn"),
    ("os.spawnv", "import os as _os\n_os.spawnv(_os.P_WAIT, '/usr/bin/true', ['true'])\n", "os.fork"),
    ("an extra os.fork", "import os as _os\n_p = _os.fork()\nif _p == 0:\n    _os._exit(0)\n_os.waitpid(_p, 0)\n", "os.fork"),
    ("ctypes.CDLL", "import ctypes as _c\n_c.CDLL(None)\n", "ctypes.dlopen"),
    ("_ctypes.dlsym", "import _ctypes as _c\n_c.dlsym(-2, 'getpid')\n", "ctypes.dlsym/handle"),
    ("a socket connect", "import socket as _s\ntry:\n    _s.socket(_s.AF_UNIX).connect('/nonexistent-oracle-socket')\n"
                         "except OSError:\n    pass\n", "socket.__new__"),
)


def escape_case(desc, snippet, event):
    @case("--check-quick refuses %s in a generator module (audit event %s)" % (desc, event))
    def _():
        d = tempfile.mkdtemp(prefix="calendar-oracle-escape-")
        try:
            tool = scratch_root(d)
            edit_file(os.path.join(tool, "ops.py"), "import hashlib\n", "import hashlib\n" + snippet)
            restamp(tool)
            code, out, err = run_script(tool, "--check-quick")
        finally:
            shutil.rmtree(d, ignore_errors=True)
        return code == 1 and "calendar-oracle refuses the %s audit event" % event in err or (code, out[-300:], err[-400:])


for _escape in ESCAPES:
    escape_case(*_escape)


TASK_LIST_END = '    t += [("o9", (i, r, p)) for i, r in enumerate(rules_list) for p in range(len(ops.O9_PAIRS))]\n    return t\n'


def write_trimmed(change=None):
    d = tempfile.mkdtemp(prefix="calendar-oracle-pool-")
    try:
        tool = scratch_root(d)
        edit_file(os.path.join(tool, ORACLE), TASK_LIST_END, TASK_LIST_END.replace("return t\n", "return t[:6]\n"))
        if change:
            change(tool)
        return run_script(tool)
    finally:
        shutil.rmtree(d, ignore_errors=True)


@case("the generator's own shard workers run: a 6-task writing run exits 0")
def _():
    code, out, err = write_trimmed()
    return code == 0 and "6 tasks on" in err or (code, out[-300:], err[-600:])


@case("a shard worker is confined too: a read outside the run's inputs inside run_task fails the writing run")
def _():
    outside = os.path.realpath(tempfile.mkdtemp(prefix="calendar-oracle-outside-"))
    data = os.path.join(outside, "anchors.json")
    try:
        write_first(data, "2020-01-01")
        code, out, err = write_trimmed(lambda tool: edit_file(os.path.join(tool, ORACLE), "    name, args = task\n",
                                                              "    name, args = task\n    open(%r).read()\n" % data))
    finally:
        shutil.rmtree(outside, ignore_errors=True)
    return code == 1 and data in err or (code, out[-300:], err[-600:])


@case("M3 the writing mode cannot read a committed fixture: a writing run that reads goldens.json fails naming it")
def _():
    code, out, err = write_trimmed(lambda tool: edit_file(
        os.path.join(tool, ORACLE), MAIN, MAIN + '    json.load(open(os.path.join(ROOT, OUT_REL, "goldens.json")))\n'))
    return code == 1 and "goldens.json" in err or (code, out[-300:], err[-600:])


@case("a planted __pycache__ rules.pyc with the source's mtime and size is never read: --rows gives the committed chunk")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-forged-")
    try:
        tool = scratch_root(d)
        src = os.path.join(tool, "rules.py")
        with open(src, encoding="utf-8") as fh:
            text = fh.read()
        if text.count(ADD_OFFSET) != 1:
            return "rules.py add_offset no longer has the anchor this case edits"
        forged = os.path.join(d, "forged_rules.py")
        with open(forged, "w", encoding="utf-8") as fh:
            fh.write(text.replace(ADD_OFFSET, ADD_OFFSET_1943))
        pyc = importlib.util.cache_from_source(src)
        py_compile.compile(forged, cfile=pyc, dfile=src, doraise=True,
                           invalidation_mode=py_compile.PycInvalidationMode.TIMESTAMP)
        st = os.stat(src)
        with open(pyc, "r+b") as fh:
            fh.seek(8)
            fh.write(struct.pack("<II", int(st.st_mtime) & 0xFFFFFFFF, st.st_size & 0xFFFFFFFF))
        _c, _o, rows_err = run_script(tool, "--rows", "O1", "d1|1940s")
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return "same as the committed" in rows_err and code == 0 or (rows_err[-300:], code, err[-300:])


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

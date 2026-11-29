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
import hashlib
import importlib.machinery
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


def scratch_root(d):
    """A copy of the repo parts calendar-oracle.py reads: its own folder, the doc, the bundled Guides
    and the generated fixtures. The copied script finds them through its own ROOT."""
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


def data_file_landing(read):
    """A row-neutral landing whose main() reads a sidecar anchors.json through read(path), with
    the headers restamped; then only the data file changes. Returns the --check-quick run."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-data-")
    try:
        tool = scratch_root(d)
        data = os.path.join(tool, "anchors.json")
        with open(data, "w", encoding="utf-8") as fh:
            fh.write('{"first": "2020-01-01"}\n')
        edit_file(os.path.join(tool, "calendar-oracle.py"), "    rules_list = ops.bundle_rules(ROOT)\n",
                  "    rules_list = ops.bundle_rules(ROOT)\n"
                  "    first = json.loads(%s)[\"first\"]\n"
                  "    ops.CORE_CYCLE[:] = [s for s in ops.CORE_CYCLE if s >= first]\n" % read)
        restamp(tool)
        with open(data, "w", encoding="utf-8") as fh:
            fh.write('{"first": "2021-01-01"}\n')
        code, out, err = run_script(tool, "--check-quick")
        rows = run_script(tool, "--rows", "O8", "r00|2020s|m1")[2] if code == 0 else ""
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and "calendar-oracle/anchors.json, which no header digest covers" in err or (code, out[-300:], err[-400:], rows[-200:])


@case("--check-quick refuses a data file the generator reads that no header digest covers (anchors.json through load_dir)")
def _():
    return data_file_landing('json.dumps(load_dir(HERE, ("anchors.json",))["anchors.json"])')


@case("--check-quick refuses a data file the generator reads in r+ mode (an open that can write is still a read)")
def _():
    return data_file_landing('open(os.path.join(HERE, "anchors.json"), "r+").read()')


@case("--check-quick refuses a package that shadows a generator module (ops/__init__.py beside ops.py)")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-shadow-")
    try:
        tool = scratch_root(d)
        os.makedirs(os.path.join(tool, "ops"))
        shutil.copy(os.path.join(tool, "ops.py"), os.path.join(tool, "ops", "__init__.py"))
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and os.path.join("ops", "__init__.py") in err or (code, out[-300:], err[-400:])


@case("--check-quick refuses an extension module in the tool folder (loaded without an open of its bytes)")
def _():
    origins = [(m, getattr(importlib.util.find_spec(m), "origin", None) or "")
               for m in ("array", "_csv", "_bisect", "_heapq", "_json", "_struct", "mmap", "cmath", "_queue", "_ctypes")]
    ext = [(m, o) for m, o in origins if o.endswith(tuple(importlib.machinery.EXTENSION_SUFFIXES))]
    if not ext:
        return ("no stdlib extension module on this interpreter is a shared library", origins)
    name, origin = ext[0]
    so = os.path.basename(origin)
    d = tempfile.mkdtemp(prefix="calendar-oracle-ext-")
    try:
        tool = scratch_root(d)
        edit_file(os.path.join(tool, "ops.py"), "import hashlib\n", "import %s  # noqa: F401\nimport hashlib\n" % name)
        restamp(tool)
        shutil.copy(origin, os.path.join(tool, so))
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and "calendar-oracle/%s, which no header digest covers" % so in err or (code, out[-300:], err[-400:])


@case("a populated __pycache__ beside the generator modules is no uncovered read: --check-quick exits 0")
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


@case("--check-quick refuses a directory listing in the repo that no header digest covers")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-list-")
    try:
        tool = scratch_root(d)
        edit_file(os.path.join(tool, "ops.py"), "import hashlib\n",
                  "import hashlib\nimport os as _os\n_TOOLS = _os.listdir(_os.path.join(_os.path.dirname(__file__), '..'))\n")
        restamp(tool)
        code, out, err = run_script(tool, "--check-quick")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and "reads scripts/tools, which no header digest covers" in err or (code, out[-300:], err[-400:])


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
                         "except OSError:\n    pass\n", "socket.connect"),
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
    """The writing mode on a scratch tree whose task list is cut to 6 tasks; change(tool) edits it first."""
    d = tempfile.mkdtemp(prefix="calendar-oracle-pool-")
    try:
        tool = scratch_root(d)
        edit_file(os.path.join(tool, "calendar-oracle.py"), TASK_LIST_END, TASK_LIST_END.replace("return t\n", "return t[:6]\n"))
        if change:
            change(tool)
        return run_script(tool)
    finally:
        shutil.rmtree(d, ignore_errors=True)


@case("the generator's own shard workers still run under confine: a 6-task writing run exits 0")
def _():
    code, out, err = write_trimmed()
    return code == 0 and "6 tasks on" in err or (code, out[-300:], err[-600:])


@case("a shard worker is confined too: an uncovered read inside run_task fails the writing run")
def _():
    def change(tool):
        with open(os.path.join(tool, "anchors.json"), "w", encoding="utf-8") as fh:
            fh.write("{}\n")
        edit_file(os.path.join(tool, "calendar-oracle.py"), "    name, args = task\n",
                  "    name, args = task\n    open(os.path.join(HERE, 'anchors.json')).read()\n")
    code, out, err = write_trimmed(change)
    return code == 1 and "calendar-oracle/anchors.json, which no header digest covers" in err or (code, out[-300:], err[-600:])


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

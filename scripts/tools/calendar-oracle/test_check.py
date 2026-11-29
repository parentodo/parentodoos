#!/usr/bin/env python3
"""Tests for the --check comparison of calendar-oracle.py.

Run: python3 -I scripts/tools/calendar-oracle/test_check.py   (exit 0 only if every case passes)

Each case copies the committed fixture folder to a temp dir, changes the copy, and runs
main(["--check"]) against it. build() is replaced by one that returns the committed fixtures,
which is what the real generator gives when the plain --check exits 0, so a case costs seconds,
not the full regeneration. The real regeneration is the plain --check run.
"""

import ast
import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import platform
import shutil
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


def local_import_closure(name="calendar-oracle.py"):
    seen, todo = set(), [name]
    while todo:
        f = todo.pop()
        if f in seen:
            continue
        seen.add(f)
        with open(os.path.join(HERE, f), encoding="utf-8") as fh:
            tree = ast.parse(fh.read())
        for node in ast.walk(tree):
            mods = [a.name for a in node.names] if isinstance(node, ast.Import) else \
                [node.module] if isinstance(node, ast.ImportFrom) and node.module else []
            todo += [m + ".py" for m in mods if os.path.exists(os.path.join(HERE, m + ".py"))]
    return sorted(seen)


@case("the generator digest covers every module calendar-oracle.py loads, and only those")
def _():
    want = local_import_closure()
    return sorted(CLI.GENERATOR_SOURCES) == want or (sorted(CLI.GENERATOR_SOURCES), want)


# What the six hashed modules may read at run time besides each other, by (module, function).
# The Guides, schedule-shift-rules.md and the tz database have their own header digests; the rest
# are not generator inputs.
ALLOWED_OPEN_SITES = {
    ("calendar-oracle.py", "tz_release"): "the tz database release name (tzdata.zi, +VERSION); tz_offsets covers the tz database",
    ("calendar-oracle.py", "sha256_file"): "the hashed modules and schedule-shift-rules.md, each into its own header digest",
    ("calendar-oracle.py", "run_sharded"): "the generator's own shard results, written by its forked workers",
    ("calendar-oracle.py", "write_files"): "writes the fixtures",
    ("calendar-oracle.py", "load_dir"): "the committed fixtures, read to compare against",
    ("calendar-oracle.py", "main"): "--table input and output files named on the command line, never a fixture",
    ("ops.py", "bundle_rules"): "the bundled Guides; bundle_rules_sha256 covers them",
}
# zoneinfo reads the tz database without open(); the tz_offsets header field covers what it reads.
ALLOWED_STDLIB_IMPORTS = {"datetime", "functools", "hashlib", "json", "os", "re", "shutil", "sys",
                          "tempfile", "time", "zoneinfo"}
LOADER_BUILTINS = {"open", "exec", "eval", "compile", "__import__", "__builtins__"}


def runtime_loads(names):
    """Each import outside the hashed set and allowed stdlib, each loader builtin outside
    ALLOWED_OPEN_SITES, and the (module, function) of every open() found."""
    hashed = {n[:-3] for n in names}
    bad, open_sites = [], set()
    for f in names:
        with open(os.path.join(HERE, f), encoding="utf-8") as fh:
            tree = ast.parse(fh.read())

        def walk(node, fn):
            for ch in ast.iter_child_nodes(node):
                inner = ch.name if isinstance(ch, (ast.FunctionDef, ast.AsyncFunctionDef)) else fn
                mods = [a.name for a in ch.names] if isinstance(ch, ast.Import) else \
                    [ch.module or "."] if isinstance(ch, ast.ImportFrom) else []
                for m in mods:
                    if m.split(".")[0] not in hashed | ALLOWED_STDLIB_IMPORTS or getattr(ch, "level", 0):
                        bad.append("%s:%d imports %s" % (f, ch.lineno, m))
                if isinstance(ch, ast.Name) and ch.id in LOADER_BUILTINS:
                    if ch.id == "open" and (f, fn) in ALLOWED_OPEN_SITES:
                        open_sites.add((f, fn))
                    else:
                        bad.append("%s:%d %s in %s" % (f, ch.lineno, ch.id, fn))
                walk(ch, inner)
        walk(tree, "<module>")
    return bad, open_sites


@case("the hashed modules load no code or data outside the hashed set but the named reads")
def _():
    bad, sites = runtime_loads(CLI.GENERATOR_SOURCES)
    return not bad and sites == set(ALLOWED_OPEN_SITES) or (bad, sorted(set(ALLOWED_OPEN_SITES) - sites))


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
    the header-only change that regenerating after a row-neutral code landing writes."""
    probe = ("import importlib.util, sys\n"
             "s = importlib.util.spec_from_file_location('cli', sys.argv[1])\n"
             "m = importlib.util.module_from_spec(s)\n"
             "s.loader.exec_module(m)\n"
             "print(m.generator_sources_sha256())\n")
    r = subprocess.run([sys.executable, "-I", "-c", probe, os.path.join(tool, "calendar-oracle.py")],
                       capture_output=True, text=True, timeout=600, check=True)
    out_dir = os.path.join(tool, "..", "..", "..", CLI.OUT_REL)
    for name in CLI.GENERATED:
        rewrite(out_dir, name, lambda obj: obj["header"].update(generator_sources_sha256=r.stdout.strip()))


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


@case("--check-quick refuses a data file the generator reads that no header digest covers (anchors.json through load_dir)")
def _():
    d = tempfile.mkdtemp(prefix="calendar-oracle-data-")
    try:
        tool = scratch_root(d)
        data = os.path.join(tool, "anchors.json")
        with open(data, "w", encoding="utf-8") as fh:
            fh.write('{"first": "2020-01-01"}\n')
        edit_file(os.path.join(tool, "calendar-oracle.py"), "    rules_list = ops.bundle_rules(ROOT)\n",
                  "    rules_list = ops.bundle_rules(ROOT)\n"
                  "    first = load_dir(HERE, (\"anchors.json\",))[\"anchors.json\"][\"first\"]\n"
                  "    ops.CORE_CYCLE[:] = [s for s in ops.CORE_CYCLE if s >= first]\n")
        restamp(tool)
        with open(data, "w", encoding="utf-8") as fh:
            fh.write('{"first": "2021-01-01"}\n')
        code, out, err = run_script(tool, "--check-quick")
        rows = run_script(tool, "--rows", "O8", "r00|2020s|m1")[2] if code == 0 else ""
    finally:
        shutil.rmtree(d, ignore_errors=True)
    return code == 1 and "anchors.json" in err or (code, out[-300:], err[-400:], rows[-200:])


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

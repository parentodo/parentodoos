#!/usr/bin/env python3
"""Calendar oracle launcher (design-calendar-v2 sections 4-5).

  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py            write the fixtures
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check    regenerate and compare with the committed
                                                     fixtures, byte for byte; the differing chunks are named
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check-quick  the same for goldens.json, small.json and
                                                     wire-expect.json only, and the headers of the chunk files
                                                     (seconds; no chunk enumeration)
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --rows OP CHUNK   print one chunk's expected rows
                                                     (OP may be TICK: --rows TICK O2|m1|28)
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --table SPEC.json [OUT.json]   anchored table for TLA+

Exit codes: 0 same / written; 1 the fixtures differ from the rules or a self-check failed (nothing is
written); 2 usage error, or this host's tz database gives the O7 zones other offsets than the fixtures
record. oracle.py documents the generator, the header and the row formats.

The generator never runs in this process. This launcher copies exactly its inputs into a fresh temp
root: SOURCES (generator_sources_sha256 covers them, this file included), the schedule-shift-rules doc,
the Guides' *.json, the host tz database, and in --check, --check-quick and --rows the committed
fixtures. It starts a fresh python3 -I on the copy with a fixed environment. That process makes its
shard workers, then installs an audit hook (confine) before it imports the generator. The hook allows
reads only under the temp root and sys.base_prefix and writes only under the temp root's out/, and it
refuses every subprocess, exec, spawn, fork, ctypes and socket event. So no input the header misses can
reach a row. This launcher alone writes back to the repo.
"""

import json
import os
import shutil
import subprocess
import sys
import sysconfig
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
OUT_REL = os.path.join("parentodo-ios", "ParentodoTests", "Fixtures", "CalendarOracle")
DOC_REL = os.path.join("docs", "policies", "domain", "schedule-shift-rules.md")
GUIDES_REL = os.path.join("parentodo-ios", "Parentodo", "Resources", "guides")
SOURCES = ("calendar-oracle.py", "goldens.py", "guide_rules.py", "ops.py", "oracle.py", "primitives.py", "rules.py")
GENERATED = ("anchored.json", "digests.json", "goldens.json", "sequences.json", "small.json", "wire-expect.json")
QUICK = ("goldens.json", "small.json", "wire-expect.json")
READS_FIXTURES = ("--check", "--check-quick", "--rows")
REFUSED = ("subprocess.", "os.exec", "os.spawn", "os.posix_spawn", "os.fork", "os.system", "pty.", "ctypes.", "socket.")
# The path arguments of the events that read or write a path; "open" is decided by its mode and flags.
READ_ARGS = {"os.listdir": (0,), "os.scandir": (0,), "os.chdir": (0,), "import": (1,)}
WRITE_ARGS = {"os.mkdir": (0,), "os.remove": (0,), "os.rmdir": (0,), "os.rename": (0, 1), "os.link": (0, 1),
              "os.symlink": (1,), "os.truncate": (0,), "os.chmod": (0,), "os.chown": (0,), "os.utime": (0,),
              "os.chflags": (0,)}
WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC | os.O_APPEND


class Refused(RuntimeError):
    pass


def confine(root, out):
    reads = (os.path.realpath(root), os.path.realpath(sys.base_prefix))
    writes = (os.path.realpath(out),)

    def need(path, dirs, event):
        if isinstance(path, int):
            return
        p = os.fsdecode(os.fspath(path)) if path is not None else os.getcwd()
        if not os.path.isabs(p):
            raise Refused("calendar-oracle refuses the %s audit event on the relative path %s" % (event, p))
        real = os.path.realpath(p)
        if not any(real == d or real.startswith(d + os.sep) for d in dirs):
            raise Refused("calendar-oracle refuses the %s audit event on %s, outside %s" % (event, real, " and ".join(dirs)))

    def hook(event, args):
        if event.startswith(REFUSED):
            raise Refused("calendar-oracle refuses the %s audit event" % event)
        if event == "open":
            mode, flags = args[1] or "", args[2] or 0
            writing = any(c in mode for c in "wxa+") or flags & WRITE_FLAGS
            need(args[0], writes if writing else reads, event)
        elif event in WRITE_ARGS:
            for i in WRITE_ARGS[event]:
                need(args[i], writes, event)
        elif event in READ_ARGS:
            for i in READ_ARGS[event]:
                if event != "import" or args[i] is not None:
                    need(args[i], reads, event)

    sys.addaudithook(hook)


class Pool:
    """Shard workers forked before confine() (which refuses os.fork); each confines itself at once.
    run() starts them; worker k runs oracle.shard(k, size) and leaves its results in out/shards/k.json.
    Not multiprocessing.Pool: it needs POSIX semaphores, which Android/Termux does not provide."""

    def __init__(self, size, root, out):
        self.size, self.workers = size, []
        for k in range(size):
            r, w = os.pipe()
            pid = os.fork()
            if pid == 0:
                os.close(w)
                for _pid, other, _path in self.workers:
                    os.close(other)
                code = 1
                try:
                    confine(root, out)
                    if os.read(r, 1) == b"g":
                        sys.path.insert(0, HERE)
                        import oracle
                        with open(self.path(out, k), "w", encoding="utf-8") as fh:
                            json.dump(oracle.shard(k, size), fh)
                    code = 0
                except BaseException as e:  # noqa: BLE001
                    print("shard %d failed: %s" % (k, e), file=sys.stderr, flush=True)
                os._exit(code)
            os.close(r)
            self.workers.append((pid, w, self.path(out, k)))

    @staticmethod
    def path(out, k):
        return os.path.join(out, "shards", "%d.json" % k)

    def run(self):
        workers, self.workers = self.workers, []
        for _pid, w, _path in workers:
            os.write(w, b"g")
            os.close(w)
        results = []
        for pid, _w, path in workers:
            _pid, status = os.waitpid(pid, 0)
            if status != 0:
                raise RuntimeError("a generator shard failed (status %d)" % status)
            with open(path, encoding="utf-8") as fh:
                results.extend(json.load(fh))
        return results

    def close(self):
        workers, self.workers = self.workers, []
        for _pid, w, _path in workers:
            os.close(w)
        for pid, _w, _path in workers:
            os.waitpid(pid, 0)


def run_confined(args):
    """The generator process: HERE is the temp root's copy of this folder."""
    out = os.path.join(ROOT, "out")
    sys.dont_write_bytecode = True
    sys.pycache_prefix = os.path.join(ROOT, "pycache")
    import random  # noqa: F401  its import reads /dev/urandom
    import zoneinfo  # its import reads SystemVersion.plist through sysconfig on macOS
    zoneinfo.reset_tzpath(to=[os.path.join(ROOT, "zoneinfo")])
    pool = Pool(os.cpu_count() or 2, ROOT, out)
    try:
        confine(ROOT, out)
        sys.path.insert(0, HERE)
        import oracle
        return oracle.main(["calendar-oracle.py", *args], out, pool)
    finally:
        pool.close()


def host_tz_dir():
    """The tz database this Python reads when nothing overrides it (the build's TZPATH, not PYTHONTZPATH)."""
    for d in (sysconfig.get_config_var("TZPATH") or "").split(os.pathsep):
        if d and os.path.isdir(d):
            return d
    return None


def stage(root, args):
    """Copy the inputs of a run with args into root; returns the generator's own arguments."""
    def copy(rel, src=None):
        dst = os.path.join(root, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src or os.path.join(ROOT, rel), dst)

    tool = os.path.relpath(HERE, ROOT)
    for name in SOURCES:
        copy(os.path.join(tool, name))
    copy(DOC_REL)
    guides = os.path.join(ROOT, GUIDES_REL)
    for name in sorted(os.listdir(guides)):
        if name.endswith(".json") and os.path.isfile(os.path.join(guides, name)):
            copy(os.path.join(GUIDES_REL, name))
    if args and args[0] in READS_FIXTURES:
        for name in GENERATED:
            if os.path.exists(os.path.join(ROOT, OUT_REL, name)):
                copy(os.path.join(OUT_REL, name))
    tz = host_tz_dir()
    if tz:
        shutil.copytree(tz, os.path.join(root, "zoneinfo"))
    os.makedirs(os.path.join(root, "out", "shards"))
    os.makedirs(os.path.join(root, "pycache"))
    if args[:1] == ["--table"]:
        copy("table-spec.json", args[1])
        return ["--table", os.path.join(root, "table-spec.json"), os.path.join(root, "out", "table.json")]
    return args


def finish(args, out):
    """After the generator exits 0: write back (the writing mode, --table) or compare bytes (the checks)."""
    if not args:
        for name in GENERATED:
            shutil.copyfile(os.path.join(out, name), os.path.join(ROOT, OUT_REL, name))
        print("wrote %s" % OUT_REL, file=sys.stderr)
        return 0
    if args[:1] == ["--table"]:
        if len(args) == 3:
            shutil.copyfile(os.path.join(out, "table.json"), args[2])
        else:
            with open(os.path.join(out, "table.json"), encoding="utf-8") as fh:
                sys.stdout.write(fh.read())
        return 0
    if args in (["--check"], ["--check-quick"]):
        differ = []
        for name in QUICK if args == ["--check-quick"] else GENERATED:
            with open(os.path.join(out, name), "rb") as a, open(os.path.join(ROOT, OUT_REL, name), "rb") as b:
                if a.read() != b.read():
                    differ.append(name)
        for name in differ:
            print("DIFF %s: the committed bytes differ from a fresh rebuild (same JSON, other formatting)" % name)
        if differ:
            print("check: DIFFERS in bytes", file=sys.stderr)
            return 1
    return 0


def usage_ok(args):
    return (args in ([], ["--check"], ["--check-quick"]) or (args[:1] == ["--rows"] and len(args) == 3)
            or (args[:1] == ["--table"] and len(args) in (2, 3)))


def main(argv):
    if argv[1:2] == ["--confined"]:
        return run_confined(argv[2:])
    args = argv[1:]
    if not usage_ok(args):
        print(__doc__, file=sys.stderr)
        return 2
    root = tempfile.mkdtemp(prefix="calendar-oracle-run-")
    try:
        inner = stage(root, args)
        env = {"TZ": "UTC", "TMPDIR": root}
        script = os.path.join(root, os.path.relpath(HERE, ROOT), "calendar-oracle.py")
        r = subprocess.run([sys.executable, "-I", script, "--confined", *inner], env=env, cwd=root, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            return r.returncode if r.returncode > 0 else 1
        return finish(args, os.path.join(root, "out"))
    finally:
        shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv))

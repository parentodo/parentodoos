#!/usr/bin/env python3
"""Calendar oracle generator (design-calendar-v2 sections 4-5).

  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py            write the fixtures
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check    regenerate to a temp dir and compare
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --rows OP CHUNK   print one chunk's expected rows
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --table SPEC.json [OUT.json]   anchored table for TLA+

Exit codes: 0 same / written; 1 the fixtures differ from the rules (each differing chunk is
named) or a self-check failed (nothing is written); 2 usage error, or the tz database release
differs from the one the fixtures were built with.

Before writing, the generator refuses unless: the integer days_from_civil/civil_from_days
cross-check passes over 1600-01-01..2400-12-31; the 28-year periodicity self-check passes for
O1-O3; every golden (goldens.py) equals the rules module.
Fixtures: parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/. Row formats: ops.py and the
"row_formats" entry of digests.json.
"""

import hashlib
import json
import os
import platform
import shutil
import sys
import tempfile
import time
import zoneinfo

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True

import goldens  # noqa: E402
import ops  # noqa: E402
import primitives as P  # noqa: E402

ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
OUT_REL = os.path.join("parentodo-ios", "ParentodoTests", "Fixtures", "CalendarOracle")
DOC_REL = os.path.join("docs", "policies", "domain", "schedule-shift-rules.md")
GENERATOR = "calendar-oracle 1"
CR_IDS = ["CR-001", "CR-002", "CR-005", "CR-006", "CR-010", "CR-013", "CR-014", "CR-022", "CR-030", "CR-031",
          "CR-042", "CR-043", "CR-075", "CR-080", "CR-RANGE"]
ROW_FORMATS = {
    "O1": "date>date (CR-014 add); chunk O1|delta|decade",
    "O2": "start,end>start,end (CR-042 anchorless Guide move, soloRelative = chain); chunk O2|delta|length|decade",
    "O3": "start,end>start,end (CR-075 Custom stepper move; the wire {day: N} and the raw {delta} request must both give it);"
          " chunk O3|delta|length|decade",
    "O6": "today>thisWeek;nextWeek (CR-031, S,E or !code); chunk O6|fwN|decade",
    "O8": "anchor>start,end (CR-022/CR-043 on-grid anchored Guide Todo, intent none, soloRelative); chunk O8|rNN|decade|delta",
    "O9": "anchor>anchored first;second|stored first;second (CR-022 and CR-042 sequences); chunk O9|rNN|delta+delta",
    "O10": "the rows of O1-O3 and O8 whose expected output leaves 1900-01-01..2100-12-31: input>!date_out_of_range;"
           " chunk O10|<the original chunk key>",
    "decade": "of the input start (O1-O3, O6) or the anchor (O8): 1900s..2100s",
    "digest": "first 16 hex of SHA-256 over the chunk's rows, each followed by a newline, in input order",
    "delta": "y<n>m<n>w<n>d<n>, zero components left out",
}


def tz_release():
    for d in zoneinfo.TZPATH:
        for name, pick in (("tzdata.zi", lambda line: line.startswith("# version") and line.split()[-1]),
                           ("+VERSION", lambda line: line.strip())):
            p = os.path.join(d, name)
            if os.path.exists(p):
                with open(p, encoding="utf-8") as fh:
                    for line in fh:
                        v = pick(line)
                        if v:
                            return v
    return "unknown"


def sha256_file(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def header(rules_list):
    return {"generator": GENERATOR, "python": platform.python_version(), "tzdata": tz_release(),
            "schedule_shift_rules_sha256": sha256_file(os.path.join(ROOT, DOC_REL)),
            "bundle_rules_sha256": hashlib.sha256(json.dumps(rules_list, sort_keys=True).encode()).hexdigest(),
            "cr_ids": CR_IDS}


# ---------------------------------------------------------------- tasks
def task_list(rules_list):
    t = [("o1", (d,)) for d in ops.DELTA_ALL]
    t += [(op, (d, n)) for op in ("o2", "o3") for d in ops.DELTA_WIN for n in ops.LENGTHS]
    t += [("o6", (fw,)) for fw in range(1, 8)]
    t += [("o8", (i, r, d)) for i, r in enumerate(rules_list) for d in ops.O8_OFFSETS]
    t += [("o9", (i, r, p)) for i, r in enumerate(rules_list) for p in range(len(ops.O9_PAIRS))]
    return t


def run_task(task):
    name, args = task
    chunks, problems = getattr(ops, "task_" + name)(*args)
    return {k: ops.digest(v) for k, v in chunks.items()}, problems, sum(len(v) for v in chunks.values())


def compute(rules_list, log):
    problems = []
    t0 = time.time()
    n = P.cross_check("1600-01-01", "2400-12-31")
    log("cross-check: %d days equal (%.1fs)" % (n, time.time() - t0))
    for gid, exp, got in goldens.failures():
        problems.append("golden %s: expected %s, rules give %s" % (gid, exp, got))
    if problems:
        return None, problems
    log("goldens: %d equal" % len(goldens.GOLDENS))
    digests, rows = {}, 0
    tasks = task_list(rules_list)
    for d, p, nrows in run_sharded(tasks, os.cpu_count() or 2):
        digests.update(d)
        problems.extend(p)
        rows += nrows
    log("chunk rows: %d in %d chunks, %d tasks on %d processes (%.0fs)"
        % (rows, len(digests), len(tasks), os.cpu_count() or 2, time.time() - t0))
    return digests, problems


def run_sharded(tasks, n):
    """Run tasks in n forked children (round-robin shards). multiprocessing.Pool needs POSIX
    semaphores, which Android/Termux does not provide, so each child writes its results to a
    temp file and the parent reads them after waitpid."""
    tmp = tempfile.mkdtemp(prefix="calendar-oracle-shards-")
    pids = []
    try:
        for k in range(n):
            path = os.path.join(tmp, "%d.json" % k)
            pid = os.fork()
            if pid == 0:
                code = 0
                try:
                    res = [run_task(t) for t in tasks[k::n]]
                    with open(path, "w", encoding="utf-8") as fh:
                        json.dump(res, fh)
                except BaseException as e:  # noqa: BLE001
                    print("shard %d failed: %r" % (k, e), file=sys.stderr)
                    code = 1
                os._exit(code)
            pids.append((pid, path))
        out = []
        for pid, path in pids:
            _pid, status = os.waitpid(pid, 0)
            if status != 0:
                raise RuntimeError("a generator shard failed (status %d)" % status)
            with open(path, encoding="utf-8") as fh:
                out.extend(json.load(fh))
        return out
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def build(rules_list, log):
    digests, problems = compute(rules_list, log)
    if problems:
        return None, problems
    h = header(rules_list)
    pick = lambda *pre: {k: v for k, v in sorted(digests.items()) if k.startswith(pre)}  # noqa: E731
    files = {
        "goldens.json": {"header": h, "today": goldens.TODAY, "goldens": goldens.GOLDENS},
        "digests.json": {"header": h, "row_formats": ROW_FORMATS,
                         "deltas": {"all": [ops.label(d) for d in ops.DELTA_ALL], "window": [ops.label(d) for d in ops.DELTA_WIN]},
                         "lengths": list(ops.LENGTHS),
                         "chunks": pick("O1|", "O2|", "O3|", "O6|", "O10|O1|", "O10|O2|", "O10|O3|")},
        "anchored.json": {"header": h, "rules": rules_list, "offsets": [ops.label(d) for d in ops.O8_OFFSETS],
                          "anchors": [ops.CORE_CYCLE[0], ops.CORE_CYCLE[-1]],
                          "chunks": pick("O8|", "O10|O8|")},
        "sequences.json": {"header": h, "rules": rules_list,
                           "pairs": ["%s+%s" % (ops.label(a), ops.label(b)) for a, b in ops.O9_PAIRS],
                           "anchors": "days 28-31 and Feb 29 of 2020-01-01..2047-12-31", "chunks": pick("O9|")},
        "small.json": {"header": h, "O4": ops.o4_rows(), "O5": ops.o5_rows(), "O7": ops.o7_rows(), "O10": ops.o10_extra_rows()},
        "wire-expect.json": {"header": h, "custom": ops.wire_custom_rows()},
    }
    return files, []


def dump(obj):
    return json.dumps(obj, indent=1, sort_keys=True, ensure_ascii=False) + "\n"


def write_files(files, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name, obj in files.items():
        with open(os.path.join(out_dir, name), "w", encoding="utf-8") as fh:
            fh.write(dump(obj))


def _comparable(obj):
    o = json.loads(json.dumps(obj))
    o.get("header", {}).pop("python", None)
    return o


def diff_files(old, new):
    """Names of what differs: changed chunk keys, or the changed top-level fields."""
    out = []
    for name in sorted(set(old) | set(new)):
        a, b = old.get(name), new.get(name)
        if a is None or b is None:
            out.append("%s: %s" % (name, "missing" if a is None else "not generated"))
            continue
        a, b = _comparable(a), _comparable(b)
        for key in sorted(set(a) | set(b)):
            if a.get(key) == b.get(key):
                continue
            if key == "chunks":
                ca, cb = a.get(key) or {}, b.get(key) or {}
                for ck in sorted(set(ca) | set(cb)):
                    if ca.get(ck) != cb.get(ck):
                        out.append("%s chunk %s: %s -> %s" % (name, ck, ca.get(ck), cb.get(ck)))
            elif isinstance(a.get(key), list) and isinstance(b.get(key), list) and len(a[key]) == len(b[key]):
                for i, (x, y) in enumerate(zip(a[key], b[key])):
                    if x != y:
                        out.append("%s %s[%d]: %s -> %s" % (name, key, i, json.dumps(x)[:160], json.dumps(y)[:160]))
            else:
                out.append("%s %s: differs" % (name, key))
    return out


def load_dir(d):
    out = {}
    if os.path.isdir(d):
        for name in os.listdir(d):
            if name.endswith(".json"):
                with open(os.path.join(d, name), encoding="utf-8") as fh:
                    out[name] = json.load(fh)
    return out


# ---------------------------------------------------------------- --rows
def rows_for(op, chunk, rules_list):
    key = "%s|%s" % (op, chunk)
    inner = chunk if op == "O10" else key
    parts = inner.split("|")
    kind = parts[0]
    by_label = lambda ds, lab: next(d for d in ds if ops.label(d) == lab)  # noqa: E731
    if kind == "O1":
        chunks, _p = ops.task_o1(by_label(ops.DELTA_ALL, parts[1]))
    elif kind in ("O2", "O3"):
        chunks, _p = getattr(ops, "task_" + kind.lower())(by_label(ops.DELTA_WIN, parts[1]), int(parts[2]))
    elif kind == "O6":
        chunks, _p = ops.task_o6(int(parts[1][2:]))
    elif kind == "O8":
        i = int(parts[1][1:])
        chunks, _p = ops.task_o8(i, rules_list[i], by_label(ops.O8_OFFSETS, parts[3]))
    elif kind == "O9":
        i = int(parts[1][1:])
        pi = ["%s+%s" % (ops.label(a), ops.label(b)) for a, b in ops.O9_PAIRS].index(parts[2])
        chunks, _p = ops.task_o9(i, rules_list[i], pi)
    else:
        raise KeyError(op)
    return key, chunks.get(key, [])


def main(argv):
    log = lambda m: print(m, file=sys.stderr, flush=True)  # noqa: E731
    out_dir = os.path.join(ROOT, OUT_REL)
    rules_list = ops.bundle_rules(ROOT)
    args = argv[1:]
    t0 = time.time()
    if args[:1] == ["--table"] and len(args) in (2, 3):
        with open(args[1], encoding="utf-8") as fh:
            text = dump({"header": header(rules_list), "rows": ops.table(json.load(fh))})
        if len(args) == 3:
            with open(args[2], "w", encoding="utf-8") as fh:
                fh.write(text)
        else:
            sys.stdout.write(text)
        return 0
    if args[:1] == ["--rows"] and len(args) == 3:
        try:
            key, rows = rows_for(args[1], args[2], rules_list)
        except (KeyError, IndexError, ValueError, StopIteration):
            log("unknown chunk %s|%s (see row_formats in digests.json)" % (args[1], args[2]))
            return 2
        for r in rows:
            print(r)
        committed = {}
        for name in ("digests.json", "anchored.json", "sequences.json"):
            committed.update(load_dir(out_dir).get(name, {}).get("chunks", {}))
        mark = "same as" if committed.get(key) == ops.digest(rows) else "DIFFERS from"
        log("%s: %d rows, digest %s, %s the committed %s" % (key, len(rows), ops.digest(rows), mark, committed.get(key)))
        return 0
    if args == ["--check"]:
        committed = load_dir(out_dir)
        tz = (committed.get("digests.json") or {}).get("header", {}).get("tzdata")
        if tz and tz != tz_release():
            log("tz database %s differs from the fixtures' %s: blocked, not checked" % (tz_release(), tz))
            return 2
        files, problems = build(rules_list, log)
        if problems:
            for p in problems:
                log("SELF-CHECK: " + p)
            return 1
        tmp = tempfile.mkdtemp(prefix="calendar-oracle-")
        try:
            write_files(files, tmp)
            fresh = load_dir(tmp)
        finally:
            shutil.rmtree(tmp)
        diffs = diff_files(committed, fresh)
        for d in diffs[:200]:
            print("DIFF " + d)
        if len(diffs) > 200:
            print("... %d more" % (len(diffs) - 200))
        log("check: %s, %d differences (%.0fs). Inspect a chunk: --rows <OP> <rest of the chunk key>"
            % ("same" if not diffs else "DIFFERS", len(diffs), time.time() - t0))
        return 1 if diffs else 0
    if args:
        print(__doc__, file=sys.stderr)
        return 2
    files, problems = build(rules_list, log)
    if problems:
        for p in problems:
            log("SELF-CHECK: " + p)
        log("nothing written")
        return 1
    write_files(files, out_dir)
    log("wrote %s (%s) in %.0fs" % (OUT_REL, ", ".join("%s %d KB" % (n, os.path.getsize(os.path.join(out_dir, n)) // 1024)
                                                     for n in sorted(files)), time.time() - t0))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

#!/usr/bin/env python3
"""Calendar oracle generator (design-calendar-v2 sections 4-5).

  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py            write the fixtures
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check    regenerate to a temp dir and compare the
                                                     parsed JSON of the GENERATED files (content, not formatting)
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check-quick  the same for goldens.json, small.json and
                                                     wire-expect.json only (seconds; no chunk enumeration)
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --rows OP CHUNK   print one chunk's expected rows
                                                     (OP may be TICK: --rows TICK O2|m1|28)
  python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --table SPEC.json [OUT.json]   anchored table for TLA+

Exit codes: 0 same / written; 1 the fixtures differ from the rules (each differing chunk is
named) or a self-check failed (nothing is written); 2 usage error, or this host's tz database
gives the O7 zones other offsets or transitions over the guard range than the fixtures were built
with (the zone and the first differing instant are named). The header records nothing about the
host (no Python version, no tz release name), so every machine whose zones agree writes the same
bytes. The header records a digest of the generator modules (GENERATOR_SOURCES), so a code change
that alters only chunk rows still changes every header. Every mode runs with the environment cleared
(KEPT_ENV) and refuses to read a repo file other than those, the Guides, the doc and the generated
fixtures (confine), so no input the header misses can shape a row. --check-quick also refuses a
chunk file whose header is not the current one.

Before writing, the generator refuses unless: the integer days_from_civil/civil_from_days
cross-check passes over 1600-01-01..2400-12-31; the 28-year periodicity self-check passes for
O1-O3; every golden (goldens.py) equals the rules module.
Fixtures: parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/. Row formats: ops.py and the
"row_formats" entry of digests.json.
"""

import hashlib
import importlib.util
import json
import os
import shutil
import sys
import tempfile
import time
import zoneinfo
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
OUT_REL = os.path.join("parentodo-ios", "ParentodoTests", "Fixtures", "CalendarOracle")
DOC_REL = os.path.join("docs", "policies", "domain", "schedule-shift-rules.md")
GUIDES_REL = os.path.join("parentodo-ios", "Parentodo", "Resources", "guides")
GENERATOR = "calendar-oracle 1"
# The files of this folder a run may read; generator_sources_sha256 covers them. confine() refuses
# a read of any other file in the repo except the Guides, the doc and the fixtures this tool owns.
GENERATOR_SOURCES = ("calendar-oracle.py", "goldens.py", "guide_rules.py", "ops.py", "primitives.py", "rules.py")
# The fixture files this generator owns. The fixture folder also holds files other tools write
# (ios-known.json, wire-requests.json); --check compares and tz-checks only these.
GENERATED = ("anchored.json", "digests.json", "goldens.json", "sequences.json", "small.json", "wire-expect.json")
# Where tempfile puts the shard files; no row depends on it. Every other variable is removed.
KEPT_ENV = ("TMPDIR",)


class UncoveredRead(RuntimeError):
    pass


def confine(argv):
    """Make the environment and the repo files outside the header digests unreadable to this run.
    The audit hook sees every open(), the source reads of imports included, so a module or a data
    file no digest covers raises where it is read, in the forked shards too."""
    for key in [k for k in os.environ if k not in KEPT_ENV]:
        del os.environ[key]
    real = os.path.realpath
    root = real(ROOT)
    covered = {real(os.path.join(HERE, n)) for n in GENERATOR_SOURCES}
    covered.add(real(os.path.join(ROOT, DOC_REL)))
    if argv[1:2] in (["--check"], ["--check-quick"], ["--rows"]):
        covered |= {real(os.path.join(ROOT, OUT_REL, n)) for n in GENERATED}
    covered |= {real(p) for p in argv[2:3] if argv[1:2] == ["--table"]}
    here, guides = real(HERE), real(os.path.join(ROOT, GUIDES_REL))
    allowed_dirs = [real(d) for d in (sys.base_prefix, sys.prefix, *zoneinfo.TZPATH)]
    own = set()

    def under(p, dirs):
        return any(p == d or p.startswith(d + os.sep) for d in dirs)

    def refuse(p):
        raise UncoveredRead("calendar-oracle reads %s, which no header digest covers; name it in GENERATOR_SOURCES"
                            " or remove the read" % (os.path.relpath(p, root) if under(p, [root]) else p))

    def check(path):
        p = real(path)
        if under(p, [root]) and "__pycache__" in p.split(os.sep):
            p = importlib.util.source_from_cache(p)
        if not (p in covered or os.path.dirname(p) == guides or under(p, allowed_dirs) or under(p, own)):
            refuse(p)

    def hook(event, args):
        if event == "open" and isinstance(args[0], (str, bytes)):
            path, mode, flags = os.fsdecode(args[0]), args[1] or "", args[2] or 0
            if "w" in mode or "x" in mode or flags & (os.O_TRUNC | os.O_EXCL):
                own.add(real(path))
            elif mode == "a" or mode == "ab" or flags & os.O_ACCMODE == os.O_WRONLY:
                pass
            else:
                check(path)
        elif event == "import" and isinstance(args[1], str):
            check(args[1])
        elif event in ("os.listdir", "os.scandir") and isinstance(args[0], (str, bytes)):
            p = real(os.fsdecode(args[0]))
            if under(p, [root]) and p not in (here, guides) and not under(p, own):
                refuse(p)
        elif event == "tempfile.mkdtemp":
            own.add(real(args[0]))

    sys.addaudithook(hook)


if __name__ == "__main__":
    confine(sys.argv)
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True

import goldens  # noqa: E402
import ops  # noqa: E402
import primitives as P  # noqa: E402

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


# ---------------------------------------------------------------- tz guard
# O7 (and the zone goldens, whose zones are O7's) are the only rows that read the tz database, and
# only at instants inside 2026-2030 (ops._transitions scans that span). So what the fixtures depend
# on is each zone's UTC offset over that span: the offset at its start and every transition in it.
TZ_ZONES = tuple(ops.O7_ZONES)
TZ_YEARS = (2026, 2030)
TZ_RANGE = "%d-01-01T00:00:00Z..%d-01-01T00:00:00Z" % (TZ_YEARS[0], TZ_YEARS[1] + 1)


def iso_instant(epoch):
    return datetime.fromtimestamp(epoch, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _fmt_offset(seconds):
    sign = "-" if seconds < 0 else "+"
    h, rest = divmod(abs(seconds), 3600)
    m, s = divmod(rest, 60)
    return "%s%02d:%02d%s" % (sign, h, m, ":%02d" % s if s else "")


def zone_offsets(zone):
    """(offset in seconds at the range start, [(transition epoch, offset after)]) on this host."""
    z = zoneinfo.ZoneInfo(zone)
    off = lambda t: int(datetime.fromtimestamp(t, tz=z).utcoffset().total_seconds())  # noqa: E731
    start = int(datetime(TZ_YEARS[0], 1, 1, tzinfo=timezone.utc).timestamp())
    return off(start), [(t, off(t)) for t in ops._transitions(zone, *TZ_YEARS)]


def _zone_lines(zone):
    start_offset, transitions = zone_offsets(zone)
    lines, before = ["start %s" % _fmt_offset(start_offset)], start_offset
    for t, after in transitions:
        lines.append("%s %s>%s" % (iso_instant(t), _fmt_offset(before), _fmt_offset(after)))
        before = after
    return lines


def tz_table(zones=TZ_ZONES):
    return {"range": TZ_RANGE, "zones": {z: _zone_lines(z) for z in zones}}


def tz_guard(committed_header):
    """None when this host's tz database gives the fixtures' zones the recorded offsets over the
    guard range; otherwise the message that blocks --check."""
    want = committed_header.get("tz_offsets")
    release = "this host's tz database %s" % tz_release()
    if not want or "zones" not in want:
        return "%s: small.json is missing or its header records no tz_offsets table; regenerate the fixtures with this generator" % release
    if want.get("range") != TZ_RANGE:
        return "%s: the fixtures' tz_offsets range %s is not this generator's %s" % (release, want.get("range"), TZ_RANGE)
    for zone, lines in sorted(want["zones"].items()):
        try:
            have = _zone_lines(zone)
        except (zoneinfo.ZoneInfoNotFoundError, ValueError, OSError) as e:
            return "%s has no usable zone %s (%s), which the O7 rows use" % (release, zone, type(e).__name__)
        if have != lines:
            i = next((k for k, (a, b) in enumerate(zip(lines, have)) if a != b), min(len(lines), len(have)))
            exp = lines[i] if i < len(lines) else "(no more transitions)"
            got = have[i] if i < len(have) else "(no more transitions)"
            return ("%s: %s differs over %s, first at entry %d: fixtures \"%s\", this host \"%s\". The O7 rows depend"
                    " on these offsets; fix this host's tz database, or regenerate the fixtures on purpose"
                    % (release, zone, TZ_RANGE, i, exp, got))
    return None


def sha256_file(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def generator_sources_sha256():
    h = hashlib.sha256()
    for name in sorted(GENERATOR_SOURCES):
        h.update(("%s %s\n" % (name, sha256_file(os.path.join(HERE, name)))).encode())
    return h.hexdigest()


def header(rules_list):
    return {"generator": GENERATOR, "tz_offsets": tz_table(),
            "schedule_shift_rules_sha256": sha256_file(os.path.join(ROOT, DOC_REL)),
            "bundle_rules_sha256": hashlib.sha256(json.dumps(rules_list, sort_keys=True).encode()).hexdigest(),
            "generator_sources_sha256": generator_sources_sha256(),
            "cr_ids": CR_IDS}


# ---------------------------------------------------------------- TICK digests (tier A)
# The decade chunks are too large for a pre-commit tier. TICK digests cover the same rows of O1-O3 for
# the TICK days only (design section 5: 2027-01-01..2028-12-31 plus January-March of 1900, 2000 and
# 2100) and, for O2/O3, only the lengths in LENGTHS_TICK. Key: TICK|<chunk key without its decade>,
# rows in input order; a refused row keeps its O10 prefix (TICK|O10|O2|m1|28).
TICK_DAYS = frozenset(s for s in ops.FULL if "2027-01-01" <= s <= "2028-12-31"
                      or (s[:4] in ("1900", "2000", "2100") and s[5:7] in ("01", "02", "03")))
LENGTHS_TICK = (0, 1, 27, 28, 29, 30)


def _tick_key(chunk_key):
    return "TICK|" + chunk_key.rsplit("|", 1)[0]


def tick_digests(name, args, chunks):
    if name not in ("o1", "o2", "o3") or (name != "o1" and args[1] not in LENGTHS_TICK):
        return {}
    rows = {}
    for key, chunk_rows in chunks.items():   # decade chunks come in date order
        rows.setdefault(_tick_key(key), []).extend(r for r in chunk_rows if r[:10] in TICK_DAYS)
    return {k: ops.digest(v) for k, v in rows.items() if v}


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
    digests = {k: ops.digest(v) for k, v in chunks.items()}
    digests.update(tick_digests(name, args, chunks))
    return digests, problems, sum(len(v) for v in chunks.values())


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


def _wire_guide():
    cases = ops.wire_guide_cases()
    return {"today": ops.WIRE_TODAY, "rules": ops.WIRE_RULES, "cases": cases, "rows": ops.wire_guide_rows(cases)}


# The generated files that need no chunk enumeration: --check-quick rebuilds and compares these in seconds.
QUICK = ("goldens.json", "small.json", "wire-expect.json")


def quick_files(h):
    return {
        "goldens.json": {"header": h, "today": goldens.TODAY, "goldens": goldens.GOLDENS},
        "small.json": {"header": h, "O4": ops.o4_rows(), "O5": ops.o5_rows(), "O7": ops.o7_rows(), "O10": ops.o10_extra_rows()},
        "wire-expect.json": {"header": h, "custom": ops.wire_custom_rows(), "guide": _wire_guide()},
    }


def build(rules_list, log):
    digests, problems = compute(rules_list, log)
    if problems:
        return None, problems
    h = header(rules_list)
    pick = lambda *pre: {k: v for k, v in sorted(digests.items()) if k.startswith(pre)}  # noqa: E731
    files = {
        **quick_files(h),
        "digests.json": {"header": h, "row_formats": ROW_FORMATS,
                         "deltas": {"all": [ops.label(d) for d in ops.DELTA_ALL], "window": [ops.label(d) for d in ops.DELTA_WIN]},
                         "lengths": list(ops.LENGTHS),
                         "tick": {"days": "2027-01-01..2028-12-31, 1900-01-01..1900-03-31, 2000-01-01..2000-03-31,"
                                          " 2100-01-01..2100-03-31 (%d days)" % len(TICK_DAYS),
                                  "lengths": list(LENGTHS_TICK)},
                         "chunks": pick("O1|", "O2|", "O3|", "O6|", "O10|O1|", "O10|O2|", "O10|O3|", "TICK|")},
        "anchored.json": {"header": h, "rules": rules_list, "offsets": [ops.label(d) for d in ops.O8_OFFSETS],
                          "anchors": [ops.CORE_CYCLE[0], ops.CORE_CYCLE[-1]],
                          "chunks": pick("O8|", "O10|O8|")},
        "sequences.json": {"header": h, "rules": rules_list,
                           "pairs": ["%s+%s" % (ops.label(a), ops.label(b)) for a, b in ops.O9_PAIRS],
                           "anchors": "days 28-31 and Feb 29 of 2020-01-01..2047-12-31", "chunks": pick("O9|")},
    }
    if sorted(files) != sorted(GENERATED):
        raise RuntimeError("build() writes %s but GENERATED names %s" % (sorted(files), sorted(GENERATED)))
    return files, []


def dump(obj):
    return json.dumps(obj, indent=1, sort_keys=True, ensure_ascii=False) + "\n"


def write_files(files, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for name, obj in files.items():
        with open(os.path.join(out_dir, name), "w", encoding="utf-8") as fh:
            fh.write(dump(obj))


def diff_files(old, new):
    """Names of what differs: changed chunk keys, or the changed top-level fields."""
    out = []
    for name in sorted(set(old) | set(new)):
        a, b = old.get(name), new.get(name)
        if a is None or b is None:
            out.append("%s: %s" % (name, "missing" if a is None else "not generated"))
            continue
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
            elif isinstance(a.get(key), dict) and isinstance(b.get(key), dict):
                out.append("%s %s: differs in %s" % (name, key, ", ".join(k for k in sorted(set(a[key]) | set(b[key])) if a[key].get(k) != b[key].get(k))))
            else:
                out.append("%s %s: differs" % (name, key))
    return out


def load_dir(d, names=GENERATED):
    """The files of `names` that exist in d, parsed."""
    out = {}
    for name in names:
        path = os.path.join(d, name)
        if os.path.exists(path):
            with open(path, encoding="utf-8") as fh:
                out[name] = json.load(fh)
    return out


# ---------------------------------------------------------------- --rows
def _task_chunks(inner, rules_list):
    """The chunks of the task that owns chunk key `inner` (O1, O2, O3, O6, O8, O9; no O10 prefix)."""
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
        raise KeyError(inner)
    return chunks


def rows_for(op, chunk, rules_list):
    key = "%s|%s" % (op, chunk)
    if op == "TICK":
        inner = chunk[4:] if chunk.startswith("O10|") else chunk
        chunks = _task_chunks(inner + "|1900s", rules_list)
        return key, [r for k, rows in chunks.items() if _tick_key(k) == key for r in rows if r[:10] in TICK_DAYS]
    inner = chunk if op == "O10" else key
    return key, _task_chunks(inner, rules_list).get(key, [])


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
    if args in (["--check"], ["--check-quick"]):
        quick = args == ["--check-quick"]
        committed = load_dir(out_dir)
        blocked = tz_guard((committed.get("small.json") or {}).get("header", {}))
        if blocked:
            log("TZ: %s: blocked, not checked" % blocked)
            return 2
        if quick:
            problems = ["golden %s: expected %s, rules give %s" % f for f in goldens.failures()]
            h = header(rules_list)
            files = None if problems else quick_files(h)
            log("quick: %s only; the chunk files %s are compared by header, their chunks need the full --check"
                % (", ".join(QUICK), ", ".join(n for n in GENERATED if n not in QUICK)))
        else:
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
        if quick:
            committed = {n: ({"header": o.get("header")} if n not in QUICK else o) for n, o in committed.items()}
            fresh.update({n: {"header": json.loads(json.dumps(h))} for n in GENERATED if n not in QUICK})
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

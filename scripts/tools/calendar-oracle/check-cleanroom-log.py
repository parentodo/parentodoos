#!/usr/bin/env python3
"""check-cleanroom-log.py: did a Claude Code session touch files outside its clean room?

Usage: python3 -I check-cleanroom-log.py SESSION.jsonl ALLOWED_DIR [-v]

Exit 0: every tool call that reads, lists, greps, searches or opens a path stays inside
        ALLOWED_DIR.
Exit 1: at least one call reaches a path outside it (each one is printed).
Exit 2: usage error or unreadable log.

What counts as a tool call: every "tool_use" block in an assistant message, including the
virtual ones Claude Code logs for calls made from inside a REPL script (file(), $\`...\`,
tools.Read, ...); those carry the resolved input, so they are checked like direct calls.
Subagent (sidechain) records in the same file are checked too.

Per tool:
  Read / Write / Edit / MultiEdit / NotebookEdit   file_path / notebook_path
  Glob / Grep / LS                                 path (default: the record's cwd) and an
                                                   absolute or ~ glob pattern
  Bash (and the commands of REPL $\`...\`)          every absolute, ~ or ../ path in the command
                                                   text, resolved against the record's cwd
                                                   (and a leading "cd DIR &&"); bare ".." too
  REPL code                                        string literals passed to file(...)
  WebFetch / WebSearch                             reported as outside (the clean room has no web)
Paths are compared after expanduser + realpath, so /home/user/work/... and its symlink
target /data/data/com.termux/files/termuxsd/user/work/... are the same place.

Allowed outside ALLOWED_DIR (they hold no app code or app docs):
  - Harness reads of ~/.claude/CLAUDE.md, ~/.claude/pstack-models.md and the pstack plugin
    config and skills (~/.claude/plugins/**/pstack*/** and ~/.claude/plugins/*.json). The
    harness loads these itself (CLAUDE.md and hook text arrive as attachments, which are not
    tool calls and are never flagged); a tool call reading exactly these paths is allowed too.
  - The Skill tool (the harness loads the skill text).
  - /dev/null, /dev/stdin, /dev/stdout, /dev/stderr, /dev/tty.
  - An executable named as the command of a pipeline segment (e.g. /usr/bin/python3 -I x.py):
    running a program is not reading data. Its arguments are still checked.
Everything else is flagged, including the session's own scratchpad and tool-result spill
files: they live outside the clean room, so a reviewer should look at them (-v prints why).
"""

import json
import os
import re
import sys

HOME = os.path.expanduser("~")
HARNESS_ALLOWED_FILES = [os.path.join(HOME, ".claude", "CLAUDE.md"),
                         os.path.join(HOME, ".claude", "pstack-models.md")]
HARNESS_ALLOWED_RES = [re.compile(r"^" + re.escape(os.path.realpath(os.path.join(HOME, ".claude", "plugins"))) + r"/(.*/)?pstack[^/]*(/.*)?$"),
                       re.compile(r"^" + re.escape(os.path.realpath(os.path.join(HOME, ".claude", "plugins"))) + r"/[^/]+\.json$")]
DEVICES = {"/dev/null", "/dev/stdin", "/dev/stdout", "/dev/stderr", "/dev/tty"}

PATH_TOOLS = {"Read": ("file_path",), "Write": ("file_path",), "Edit": ("file_path",),
              "MultiEdit": ("file_path",), "NotebookEdit": ("notebook_path",)}
SEARCH_TOOLS = {"Glob", "Grep", "LS"}
WEB_TOOLS = {"WebFetch", "WebSearch"}
NO_PATH_TOOLS = {"Poll", "Skill", "TodoWrite", "AskUserQuestion", "ScheduleWakeup",
                 "TaskStop", "SendMessage", "ExitPlanMode", "EnterPlanMode", "Monitor"}

# absolute or ~ path; stops at quotes, spaces and shell punctuation
ABS_RE = re.compile(r"""(?<![\w.$@%+\-])(~[\w.-]*(?:/[^\s'"\x60;|&<>(){}\[\],=]*)?|/[^\s'"\x60;|&<>(){}\[\],=]*)""")
REL_RE = re.compile(r"""(?<![\w./-])(\.\.(?:/[^\s'"\x60;|&<>(){}\[\],=]*)?)(?![\w.])""")
CD_RE = re.compile(r"""^\s*cd\s+(?:'([^']*)'|"([^"]*)"|(\S+))\s*(?:&&|;)""")
FILE_LIT_RE = re.compile(r"""\bfile\(\s*(?:'([^']*)'|"([^"]*)"|\x60([^\x60$]*)\x60)""")
SEGMENT_SPLIT = re.compile(r"(?:&&|\|\||[;|\n(]|\$\()")


def norm(p, cwd):
    p = os.path.expanduser(p)
    if not os.path.isabs(p):
        p = os.path.join(cwd or "/", p)
    return os.path.realpath(p)


def inside(p, root):
    return p == root or p.startswith(root.rstrip("/") + "/")


def harness_allowed(p):
    if p in DEVICES:
        return True
    if p in [os.path.realpath(f) for f in HARNESS_ALLOWED_FILES]:
        return True
    return any(r.match(p) for r in HARNESS_ALLOWED_RES)


def command_words(cmd):
    """The first word of every pipeline segment: an executable, not data."""
    out = set()
    for seg in SEGMENT_SPLIT.split(cmd):
        seg = seg.strip()
        seg = re.sub(r"^(?:\w+=\S*\s+)*", "", seg)          # VAR=x cmd
        seg = re.sub(r"^(?:sudo|env|time|nice|exec|command)\s+", "", seg)
        if seg:
            out.add(seg.split()[0].strip("'\""))
    return out


def paths_in_command(cmd, cwd):
    m = CD_RE.match(cmd)
    if m:
        d = next(g for g in m.groups() if g is not None)
        cwd = norm(d, cwd)
    exes = command_words(cmd)
    found = []
    for mo in ABS_RE.finditer(cmd):
        tok = mo.group(1).rstrip(".:")
        if tok in exes and not tok.endswith("/"):
            continue
        if re.match(r"^/+$", tok) and len(tok) > 1:
            continue
        found.append(tok)
    for mo in REL_RE.finditer(cmd):
        found.append(mo.group(1))
    return [(t, norm(t, cwd)) for t in found]


def iter_tool_uses(path):
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                continue
            msg = rec.get("message") or {}
            if rec.get("type") != "assistant" or not isinstance(msg.get("content"), list):
                continue
            for block in msg["content"]:
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    yield n, rec.get("cwd"), block


def check(log, allowed):
    root = os.path.realpath(os.path.expanduser(allowed))
    hits, calls = [], 0
    for n, cwd, b in iter_tool_uses(log):
        calls += 1
        name, inp = b.get("name", "?"), b.get("input") or {}
        cands = []                                   # (kind, raw, resolved)
        if name in PATH_TOOLS:
            for k in PATH_TOOLS[name]:
                if k in inp:
                    cands.append(("open", inp[k], norm(inp[k], cwd)))
        elif name in SEARCH_TOOLS:
            p = inp.get("path") or cwd or "."
            cands.append(("list/grep", p, norm(p, cwd)))
            pat = inp.get("pattern", "")
            if name == "Glob" and (pat.startswith("/") or pat.startswith("~")):
                base = re.split(r"[*?\[{]", pat, 1)[0]
                cands.append(("glob", pat, norm(base or "/", cwd)))
        elif name == "Bash":
            for raw, res in paths_in_command(inp.get("command", ""), cwd):
                cands.append(("shell", raw, res))
        elif name == "REPL":
            for mo in FILE_LIT_RE.finditer(inp.get("code", "")):
                lit = next(g for g in mo.groups() if g is not None)
                cands.append(("repl file()", lit, norm(lit, cwd)))
        elif name in WEB_TOOLS:
            hits.append((n, name, "web", inp.get("url") or inp.get("query"), "(network)"))
            continue
        elif name in NO_PATH_TOOLS:
            continue
        else:
            # Unknown tool: check any string input that looks like a path.
            for k, v in inp.items():
                if isinstance(v, str) and (v.startswith("/") or v.startswith("~")):
                    cands.append(("input " + k, v, norm(v, cwd)))
        for kind, raw, res in cands:
            if inside(res, root) or harness_allowed(res):
                continue
            hits.append((n, name, kind, raw, res))
    return root, calls, hits


def main(argv):
    args = [a for a in argv[1:] if a != "-v"]
    if len(args) != 2:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    log, allowed = args
    try:
        root, calls, hits = check(log, allowed)
    except OSError as e:
        print("cannot read %s: %s" % (log, e), file=sys.stderr)
        return 2
    print("%s: %d tool calls checked against %s" % (log, calls, root))
    for n, name, kind, raw, res in hits:
        print("  OUTSIDE line %d %s (%s): %s -> %s" % (n, name, kind, raw, res))
    print("result: %s (%d outside)" % ("FAIL" if hits else "ok", len(hits)))
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

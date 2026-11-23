#!/usr/bin/env python3
"""Write GuideTable.tla and AnchorShared.tla for the M-GUIDE pass L model from the calendar oracle.

    python3 -I gen-guide-table.py --oracle <dir of calendar-oracle> [--check] [--anchor-table AnchorTable.tla]

The oracle (scripts/tools/calendar-oracle on branch formal/calendar-oracle) is the clean-room source, imported by
path and never copied: guide_rules.guide_baseline gives the offset-zero window of a Guide rule from its anchor
(SR-010, SR-012, SR-013, SR-014 single clamp), and rules.anchored_window moves it by a relative offset
<<months, days>> (SR-023 with the G36 decision, SR-043 for a month portion). This script holds no calendar
arithmetic. It converts the oracle's YYYY-MM-DD strings to the model's day numbers with the oracle's own
primitives.to_days.

GuideTable.tla: one row per (anchor, rule, offset) with months, days >= 0 and months + days <= the largest step
bound in the cfgs of this folder (MaxCreate, MaxResub, MaxUpgrade). A shift adds one month or one day per step and
no step lowers an offset, so these are all the offsets a cfg can reach. A lookup outside them fails loudly (Win in
GuideGeneration.tla asserts); a larger bound in a cfg makes --check fail until the table is generated again.

AnchorShared.tla: the rows the model shares with M-ANCHOR's AnchorTable (design 4.1). AnchorTable.tla is not on
this branch (it is on formal/anchor-model-tla), so this script generates the shared part the same way
gen-anchor-table.py does: M-ANCHOR's own anchor and rule definitions (copied below with their names B1, S, R2, R3),
the same oracle functions, over the offsets this model reaches. GuideGeneration.tla ASSUMEs that its Table equals
these rows, so a change to this model's anchors or rules that leaves M-ANCHOR's behind fails at parse time.
--anchor-table compares AnchorShared's rows with a committed AnchorTable.tla too (exit 1 on any difference).

--check regenerates in memory and exits 1 when a committed file differs (0 when both are equal, 2 when the oracle
is missing).
"""
import argparse
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
EPOCH = "2031-01-01"        # day 0 of the model
FIRST, LAST = "2031-01-01", "2033-12-31"   # every window the model uses stays inside (design 4.1)

# This model's anchors and rules (GuideGeneration.tla, design-mguide-v2 4.1), in the Guide schedule_rule JSON shape.
ANCHORS = [("B", "2031-01-20"), ("S0", "2031-03-01"), ("S1", "2032-03-01")]
RULES = [
    ("RA", {"calendar": "gregorian", "distance": {"month": 1}, "target": {"day": 31}, "window_duration": {"month": 1}}),
    ("RB", {"calendar": "gregorian", "distance": {"month": 2}, "target": None, "window_duration": "late"}),
    ("RC", {"calendar": "gregorian", "distance": {"day": 14}, "target": None, "window_duration": {"day": 10}}),
    ("RA2", {"calendar": "gregorian", "distance": {"month": 1}, "target": {"day": 31}, "window_duration": {"day": 7}}),
    ("RD", {"calendar": "gregorian", "distance": {"day": 3}, "target": None, "window_duration": {"day": 2}}),
]

# M-ANCHOR's definitions, as gen-anchor-table.py on formal/anchor-model-tla (1ef9854b) writes them, for the pairs
# this model shares: (B1, R2) is this model's (B, RA), (S, R3) is (S0, RC).
ANCHOR_ANCHORS = {"B1": "2031-01-20", "S": "2031-03-01"}
ANCHOR_RULES = {
    "R2": {"calendar": "gregorian", "distance": {"month": 1}, "target": {"day": 31}, "window_duration": {"month": 1}},
    "R3": {"calendar": "gregorian", "distance": {"day": 14}, "target": None, "window_duration": {"day": 10}},
}
SHARED = [(("B1", "R2"), ("B", "RA")), (("S", "R3"), ("S0", "RC"))]
# AnchorTable.tla's pair order and rectangle (gen-anchor-table.py PAIRS, M_RANGE, D_RANGE), for --anchor-table.
ANCHOR_TABLE_PAIRS = [("B1", "R1"), ("B2", "R1"), ("B1", "R2"), ("B2", "R2"), ("S", "R3")]
ANCHOR_TABLE_M0, ANCHOR_TABLE_D0 = -6, -200


def oracle_sha(oracle_dir):
    try:
        out = subprocess.run(["git", "-C", oracle_dir, "rev-parse", "--short=8", "HEAD"], capture_output=True, text=True)
        return out.stdout.strip() if out.returncode == 0 and out.stdout.strip() else "unknown"
    except OSError:
        return "unknown"


def max_steps():
    """The largest MaxCreate/MaxResub/MaxUpgrade in this folder's cfgs."""
    bound = 0
    for name in sorted(os.listdir(HERE)):
        if name.endswith(".cfg"):
            with open(os.path.join(HERE, name)) as fh:
                for m in re.finditer(r"^\s*Max(?:Create|Resub|Upgrade)\s*=\s*(\d+)", fh.read(), re.M):
                    bound = max(bound, int(m.group(1)))
    if bound == 0:
        raise SystemExit("gen-guide-table: no MaxCreate/MaxResub/MaxUpgrade in the cfgs of %s" % HERE)
    return bound


def offsets(n):
    return [(m, d) for m in range(0, n + 1) for d in range(0, n + 1 - m)]


def load(oracle_dir):
    sys.path.insert(0, oracle_dir)
    import primitives as P
    import rules as R
    import guide_rules as G
    return P, R, G


def window(P, R, G, anchor, rule, m, d):
    w = R.anchored_window(G.guide_baseline(anchor, rule), {"month": m, "day": d})
    epoch = P.to_days(EPOCH)
    if not (FIRST <= w["start"] <= LAST and FIRST <= w["end"] <= LAST):
        raise SystemExit("gen-guide-table: %s %r %d,%d leaves %s..%s: %r" % (anchor, rule, m, d, FIRST, LAST, w))
    return P.to_days(w["start"]) - epoch, P.to_days(w["end"]) - epoch, w


def grid(cells):
    """cells[m][d] for m in 0..n, d in 0..n-m as nested TLA+ tuples (TLA+ index m + 1, then d + 1). The rows are
    nested by anchor, rule and months: one flat chain of rows joined by @@ overflows TLC's parser stack."""
    return "<<" + ", ".join("<<" + ", ".join("<<%d, %d>>" % c for c in row) + ">>" for row in cells) + ">>"


def cells_for(P, R, G, anchor, rule, n, notes=None, label=None):
    cells = []
    for m in range(0, n + 1):
        row = []
        for d in range(0, n + 1 - m):
            s, e, w = window(P, R, G, anchor, rule, m, d)
            row.append((s, e))
            if notes is not None and (m, d) == (0, 0):
                notes.append("\\*   %s %s..%s [%d,%d]" % (label, w["start"], w["end"], s, e))
        cells.append(row)
    return cells


OFFSETS_TLA = "UNION {{<<m, d>> : d \\in 0..(%s - m)} : m \\in 0..%s}"


def rule_text(rule):
    """A Guide schedule_rule in a quote-free form the graph header can print: key:value pairs joined by ",", a unit
    map as unit=n joined by "+", None as "-", a portion name as itself."""
    def part(value):
        if value is None:
            return "-"
        if isinstance(value, dict):
            return "+".join("%s=%d" % (unit, count) for unit, count in value.items())
        return str(value)
    return "calendar:%s,distance:%s,target:%s,duration:%s" % (
        rule["calendar"], part(rule["distance"]), part(rule["target"]), part(rule["window_duration"]))


def build_guide(P, R, G, sha, n):
    notes, groups = [], []
    for an, ad in ANCHORS:
        fields = ["%s |-> %s" % (rn, grid(cells_for(P, R, G, ad, rule, n, notes, "%s %s" % (an, rn))))
                  for rn, rule in RULES]
        groups.append("%s |-> [%s]" % (an, ",\n           ".join(fields)))
    rule_notes = "".join("\\*   %s = distance %s, target %s, duration %s\n"
                         % (rn, rule["distance"], rule["target"], rule["window_duration"]) for rn, rule in RULES)
    portions = sorted(rn for rn, rule in RULES if rule["window_duration"] in R.PORTIONS)
    count = len(ANCHORS) * len(RULES) * len(offsets(n))
    rows_tla = ",\n   ".join(groups)
    notes_tla = "\n".join(notes)
    offsets_tla = OFFSETS_TLA % ("TableBound", "TableBound")
    epoch = P.to_days(EPOCH)
    anchor_dates = ", ".join('%s |-> "%s"' % (an, ad) for an, ad in ANCHORS)
    anchor_days = ", ".join("%s |-> %d" % (an, P.to_days(ad) - epoch) for an, ad in ANCHORS)
    rule_texts = ",\n                  ".join('%s |-> "%s"' % (rn, rule_text(rule)) for rn, rule in RULES)
    return f"""------------------------------ MODULE GuideTable ------------------------------
\* GENERATED by gen-guide-table.py from the calendar oracle; do not edit by hand.
\* Oracle: scripts/tools/calendar-oracle at {sha} (guide_rules.guide_baseline, rules.anchored_window).
\* Days count from {EPOCH} (day 0). Key <<anchor, rule, months, days>>: the window of the rule from that anchor,
\* moved by a relative offset of <<months, days>>. Value <<start, end>>, end inclusive.
\* Rows: {count} ({len(ANCHORS)} anchors x {len(RULES)} rules x {len(offsets(n))} offsets with months, days >= 0 and
\* months + days <= {n}, the largest step bound in the cfgs).
\* Anchors: {", ".join("%s %s" % a for a in ANCHORS)}.
{rule_notes}\* Rows at offset <<0, 0>>:
{notes_tla}
EXTENDS Naturals, TLC

TableBound == {n}
TableOffsets == {offsets_tla}
TableAnchors == {{{", ".join('"%s"' % a for a, _ in ANCHORS)}}}
TableRules == {{{", ".join('"%s"' % r for r, _ in RULES)}}}

\* TableRows[anchor][rule][months + 1][days + 1] = <<start, end>>
TableRows ==
  [{rows_tla}]

Table == [k \in {{<<a, r, o[1], o[2]>> : a \in TableAnchors, r \in TableRules, o \in TableOffsets}}
            |-> TableRows[k[1]][k[2]][k[3] + 1][k[4] + 1]]

\* Rules whose duration is a month portion (no exclusive-end legacy form, SR-027).
PortionRules == {{{", ".join('"%s"' % p for p in portions)}}}

\* The source of the graph header (GuideGraph.tla): each anchor's civil date and day number, and each rule as its
\* schedule_rule JSON in a quote-free form (rule_text in gen-guide-table.py).
TableAnchorDate == [{anchor_dates}]
TableAnchorDay == [{anchor_days}]
TableRuleText == [{rule_texts}]
=============================================================================
"""


def shared_rows(P, R, G, n):
    out = []
    for (aa, ar), (ga, gr) in SHARED:
        for m, d in offsets(n):
            s, e, _w = window(P, R, G, ANCHOR_ANCHORS[aa], ANCHOR_RULES[ar], m, d)
            out.append(((aa, ar, m, d), (ga, gr), (s, e)))
    return out


def build_shared(P, R, G, sha, n):
    grids = "\n    @@ ".join('(<<"%s", "%s">> :> %s)' % (aa, ar, grid(cells_for(P, R, G, ANCHOR_ANCHORS[aa], ANCHOR_RULES[ar], n)))
                             for (aa, ar), _g in SHARED)
    pairs = " @@ ".join('(<<"%s", "%s">> :> <<"%s", "%s">>)' % (aa, ar, ga, gr) for (aa, ar), (ga, gr) in SHARED)
    offsets_tla = OFFSETS_TLA % ("SharedBound", "SharedBound")
    return f"""----------------------------- MODULE AnchorShared -----------------------------
\* GENERATED by gen-guide-table.py from the calendar oracle; do not edit by hand.
\* The rows M-GUIDE shares with M-ANCHOR's AnchorTable (design-mguide-v2 4.1). AnchorTable.tla is not on this
\* branch, so these rows are generated the way gen-anchor-table.py generates them: M-ANCHOR's anchors (B1, S) and
\* rules (R2, R3) as that script defines them, the same oracle functions, over the offsets this model reaches
\* (months, days >= 0, months + days <= {n}). Oracle: scripts/tools/calendar-oracle at {sha}.
\* GuideGeneration.tla ASSUMEs SharedWithAnchor: Table equals these rows under the pair mapping below.
EXTENDS Naturals, TLC

\* M-ANCHOR pair -> this model's pair.
SharedPairs == {pairs}

SharedBound == {n}
SharedOffsets == {offsets_tla}

\* SharedGrid[<<anchor, rule>>][months + 1][days + 1] = <<start, end>>
SharedGrid ==
       {grids}

AnchorSharedRows == [k \in {{<<p[1], p[2], o[1], o[2]>> : p \in DOMAIN SharedGrid, o \in SharedOffsets}}
                       |-> SharedGrid[<<k[1], k[2]>>][k[3] + 1][k[4] + 1]]
=============================================================================
"""


def parse_anchor_table(path):
    """Rows of a committed AnchorTable.tla: {(anchor, rule, m, d): (start, end)} for the shared M-ANCHOR pairs."""
    with open(path) as fh:
        text = fh.read()
    blocks = re.findall(r"\\\* (\S+) (\S+) \(anchor [^)]*\): baseline [^\n]*\n <<\n(.*?)>>(?:,\n\\\*|\n>>)", text, re.S)
    table = {}
    for an, rn, body in blocks:
        mrows = re.findall(r"<<((?:<<-?\d+,-?\d+>>|NR)(?:,(?:<<-?\d+,-?\d+>>|NR))*)>>", body)
        for mi, mrow in enumerate(mrows):
            for di, cell in enumerate(re.finditer(r"<<(-?\d+),(-?\d+)>>|NR", mrow)):
                if cell.group(0) != "NR":
                    table[(an, rn, ANCHOR_TABLE_M0 + mi, ANCHOR_TABLE_D0 + di)] = (int(cell.group(1)), int(cell.group(2)))
    return table


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--oracle", required=True, help="directory holding the oracle's primitives.py, rules.py, guide_rules.py")
    ap.add_argument("--sha", help="oracle commit to stamp (default: git rev-parse in --oracle)")
    ap.add_argument("--check", action="store_true", help="compare with the committed files instead of writing them")
    ap.add_argument("--anchor-table", help="a committed AnchorTable.tla to compare the shared rows with")
    a = ap.parse_args()
    oracle = os.path.abspath(a.oracle)
    for f in ("primitives.py", "rules.py", "guide_rules.py"):
        if not os.path.isfile(os.path.join(oracle, f)):
            print("gen-guide-table: %s not found in %s" % (f, oracle), file=sys.stderr)
            return 2
    P, R, G = load(oracle)
    sha = a.sha or oracle_sha(oracle)
    n = max_steps()
    rows = shared_rows(P, R, G, n)
    outputs = {"GuideTable.tla": build_guide(P, R, G, sha, n), "AnchorShared.tla": build_shared(P, R, G, sha, n)}
    status = 0
    if a.anchor_table:
        committed = parse_anchor_table(a.anchor_table)
        diff = [(k, v, committed.get(k)) for k, _g, v in rows if committed.get(k) != v]
        print("AnchorTable %s: %d shared rows compared, %d differ" % (a.anchor_table, len(rows), len(diff)))
        for k, v, c in diff[:20]:
            print("  %s: generated %s, AnchorTable %s" % (k, v, c))
        if diff or not committed:
            status = 1
    for name, text in outputs.items():
        path = os.path.join(HERE, name)
        if a.check:
            same = os.path.isfile(path) and open(path).read() == text
            print("%s %s" % (name, "matches the oracle" if same else "DIFFERS from the oracle"))
            if not same:
                status = 1
        else:
            with open(path, "w") as fh:
                fh.write(text)
            print("wrote %s" % path)
    return status


if __name__ == "__main__":
    sys.exit(main())

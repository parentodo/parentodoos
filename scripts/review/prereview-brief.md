# Pre-review attack: standard brief

You attack a change you did not write, before its author reports it done and asks for the independent review. Do not
edit, commit or push in the author's worktree. Probe in scratch copies. No deploy.

Find an input where a check says green but should be red. For each of these, say what you tried and what you proved,
with a probe a reviewer can rerun:

1. Green that should be red: every path that accepts the change (hooks, CI fallbacks, gates, import paths) with inputs
   the author did not test: missing, edited or partial files, env overrides, refs that shadow branch names, merges
   that skip hooks, crafted bundles.
2. Every changed bound or threshold is a raise, not a loosening: pins, allowlists, timeouts, counts, legacy lists.
3. Every merge in the range keeps both sides: no line from either parent is lost or rewritten outside a conflict.
4. Every new or renamed test has red-first proof: it fails on the code before the change.
5. Source-scan pins, fixtures that list files, doc line cites and replay tables follow the change.

The author may add scope below this brief. Nothing the author adds replaces an item above.

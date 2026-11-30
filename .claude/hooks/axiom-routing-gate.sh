#!/bin/bash -p
# Axiom routing gate for Claude Code hooks.
# -p: bash reads no BASH_ENV, ENV, SHELLOPTS or exported function from the caller, each of which ran before line 1.
#
# PreToolUse (Write|Edit|MultiEdit): refuse a .swift edit under parentodo-ios/ until this
# session has read one .agents/skills/axiom-<name>/SKILL.md. Exit 2 blocks the tool call and
# shows the reason to the model.
# PostToolUse (Read): record such a read as this session's routing evidence.
#
# The gate fails closed: when it cannot run (no jq, unreadable payload, no state dir) it
# exits 2, so a broken check never lets an edit through silently.
# Mirrors .omo/extensions/axiom-routing-gate.ts so both harnesses enforce the same rule.

set -uo pipefail

cannot_run() {
  echo "AXIOM ROUTING GATE: Design safety check could not run: $1. Fix: $2, then retry the same call." >&2
  exit 2
}

command -v jq >/dev/null 2>&1 || cannot_run "jq is not installed or not on PATH" "install it with 'brew install jq'"

payload=$(cat)
printf '%s' "$payload" | jq -e 'type == "object"' >/dev/null 2>&1 \
  || cannot_run "the hook payload is not a JSON object" "retry; if this repeats, tell the owner the Claude Code hook input changed"
event=$(printf '%s' "$payload" | jq -r '.hook_event_name // empty' 2>/dev/null)
tool=$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null)
session=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)
file=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' 2>/dev/null)

[ -n "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
[ -n "$file" ] || exit 0
case "$file" in
  /*) path="$file" ;;
  *) path="$cwd/$file" ;;
esac

state_root="$HOME/.omo/agent/state/axiom-routing"
safe_session=$(printf '%s' "${session:-unknown}" | tr -c 'A-Za-z0-9._-' '_')
marker="$state_root/claude-$safe_session.json"

case "$event" in
  PostToolUse)
    case "$path" in
      */.agents/skills/axiom-*/SKILL.md|*/.claude/skills/axiom-*/SKILL.md)
        mkdir -p "$state_root" || cannot_run "cannot create $state_root" "make $HOME/.omo writable"
        read_now=$(cat "$marker" 2>/dev/null | jq -r '.read // [] | .[]' 2>/dev/null)
        if ! grep -qxF -- "$path" <<<"$read_now"; then
          { printf '%s\n' "$read_now" | grep -F . ; printf '%s\n' "$path"; } \
            | jq -R . | jq -s '{read: .}' > "$marker"
        fi
        ;;
    esac
    exit 0
    ;;
  PreToolUse) ;;
  *) exit 0 ;;
esac

case "$tool" in
  Write|Edit|MultiEdit) ;;
  *) exit 0 ;;
esac

case "$path" in
  *.swift) ;;
  *) exit 0 ;;
esac
case "$path" in
  */parentodo-ios/*) ;;
  *) exit 0 ;;
esac

if [ -s "$marker" ] && [ "$(jq -r '.read | length' "$marker" 2>/dev/null)" != "0" ]; then
  exit 0
fi

candidates=$(ls -d "$cwd"/.agents/skills/axiom-*/SKILL.md 2>/dev/null | sed -n '1,40p' | p="$cwd/" awk 'BEGIN { p = ENVIRON["p"] } index($0, p) == 1 { $0 = substr($0, length(p) + 1) } { print }' | paste -sd ', ' -)
relative=${path#"$cwd/"}
{
  echo "AXIOM ROUTING GATE: refusing this edit to $relative."
  echo "This session has not read any applicable axiom skill yet, and this repo requires that check before Swift work."
  if [ -n "$candidates" ]; then
    echo "Read one of these first (then retry the edit unchanged): $candidates"
  else
    echo "Read the applicable SKILL.md under .agents/skills/axiom-*/ first, then retry the edit unchanged."
  fi
  echo "If no narrower skill fits, read .agents/skills/axiom-swift/SKILL.md (general Swift), then retry the edit unchanged."
} >&2
exit 2

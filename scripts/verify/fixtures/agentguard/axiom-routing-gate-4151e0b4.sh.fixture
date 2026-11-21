#!/bin/bash
# Axiom routing gate for Claude Code hooks.
#
# PreToolUse (Write|Edit|MultiEdit): refuse a .swift edit under parentodo-ios/ until this
# session has read one .agents/skills/axiom-<name>/SKILL.md. Exit 2 blocks the tool call and
# shows the reason to the model.
# PostToolUse (Read): record such a read as this session's routing evidence.
#
# Escape hatch: PARENTODO_AXIOM_GATE=off skips the refusal for one session.
# Mirrors .omo/extensions/axiom-routing-gate.ts so both harnesses enforce the same rule.

set -uo pipefail

[ "${PARENTODO_AXIOM_GATE:-}" = "off" ] && exit 0

payload=$(cat)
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
      */.agents/skills/axiom-*/SKILL.md)
        mkdir -p "$state_root"
        read_now=$(cat "$marker" 2>/dev/null | jq -r '.read // [] | .[]' 2>/dev/null)
        if ! printf '%s\n' "$read_now" | grep -qxF "$path"; then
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

candidates=$(ls -d "$cwd"/.agents/skills/axiom-*/SKILL.md 2>/dev/null | head -40 | sed "s|$cwd/||" | paste -sd ', ' -)
relative=${path#"$cwd/"}
{
  echo "AXIOM ROUTING GATE: refusing this edit to $relative."
  echo "This session has not read any applicable axiom skill yet, and this repo requires that check before Swift work."
  if [ -n "$candidates" ]; then
    echo "Read one of these first (then retry the edit unchanged): $candidates"
  else
    echo "Read the applicable SKILL.md under .agents/skills/axiom-*/ first, then retry the edit unchanged."
  fi
  echo "If no axiom skill applies, say in one line which ones you considered and why none fits, then set PARENTODO_AXIOM_GATE=off for this session only."
} >&2
exit 2

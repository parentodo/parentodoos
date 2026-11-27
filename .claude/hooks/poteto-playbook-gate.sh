#!/bin/bash
# Poteto playbook gate for Claude Code hooks.
#
# An actor is a session, or one subagent of it. An actor whose own Skill call loaded pstack:poteto-mode may not
# edit a file of a checkout that ships this gate, and may not commit, until it has read its routed bundled
# playbook and .agents/playbooks/parentodo-lane.md with the Read tool. A context compaction voids both reads.
#   PostToolUse Skill, Read: record the load and the reads.
#   SessionStart compact: void the reads.
#   PreToolUse Write|Edit|MultiEdit|NotebookEdit: refuse the edit (exit 2, the reason goes to the model).
#   --commit-verdict: answer bash-guard.sh for a git commit (exit 0 = may commit, exit 2 = stderr is the refusal).
#
# This file alone owns the state folder, the rule (missing) and the refusal text. The Bash policy and the omo
# extension get only its exit code and stderr. The gate fails closed: when it cannot run it exits 2.

set -uo pipefail

project_playbook=".agents/playbooks/parentodo-lane.md"

cannot_run() {
  echo "POTETO PLAYBOOK GATE: Playbook check could not run: $1. Fix: $2, then retry the same call." >&2
  exit 2
}

command -v jq >/dev/null 2>&1 || cannot_run "jq is not installed or not on PATH" "install it with 'brew install jq'"

mode=hook
[ "${1:-}" = "--commit-verdict" ] && mode=commit-verdict

payload=$(cat)
fields=()
while IFS= read -r -d '' field; do
  fields+=("$field")
done < <(jq -j '
  select(type == "object")
  | (.tool_input | if type == "object" then . else {} end) as $in
  | [.hook_event_name, .tool_name, .session_id, .agent_id, .cwd, ($in.file_path // $in.notebook_path), $in.skill, .source,
     (if $in.offset != null or $in.limit != null then "partial" else null end)]
  | .[] | (if type == "string" then . else "" end) + "\u0000"' 2>/dev/null <<<"$payload")
[ "${#fields[@]}" -eq 9 ] \
  || cannot_run "the hook payload is not a JSON object" "retry; if this repeats, tell the owner the Claude Code hook input changed"
event=${fields[0]}
tool=${fields[1]}
session=${fields[2]}
agent=${fields[3]}
cwd=${fields[4]}
file=${fields[5]}
skill=${fields[6]}
source=${fields[7]}
partial=${fields[8]}

safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }

# An empty id never becomes a shared "unknown" actor: one agent's reads would open the gate for another.
safe_session=$(safe "$session")
case "$safe_session" in
  ""|.|..) cannot_run "the hook payload has no session_id" "retry; if this repeats, tell the owner the Claude Code hook input changed" ;;
esac
[ -n "${HOME:-}" ] || cannot_run "HOME is not set" "set HOME to your home folder"
state_root="$HOME/.omo/agent/state/poteto-playbook"
# Checked on every call: a state folder that cannot be written must not hide a load.
{ mkdir -p "$state_root" 2>/dev/null && [ -w "$state_root" ]; } || cannot_run "$state_root is not writable" "make $HOME/.omo writable"
session_dir="$state_root/$safe_session"
if [ -n "$agent" ]; then
  actor_dir="$session_dir/agent-$(safe "$agent")"
else
  actor_dir="$session_dir/main"
fi
# A folder this call cannot write cannot take a load or void the reads, and old reads would keep the gate open.
for dir in "$session_dir" "$actor_dir"; do
  [ ! -e "$dir" ] || [ -w "$dir" ] || cannot_run "$dir is not writable" "run chmod -R u+rwX on $session_dir"
done

[ -n "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
path=""
if [ -n "$file" ]; then
  case "$file" in
    /*) path="$file" ;;
    *) path="$cwd/$file" ;;
  esac
fi

# The rule. Prints the playbooks this actor must still read, one word per line; nothing when it may proceed.
missing() {
  [ -e "$actor_dir/loaded" ] || return 0
  if [ -e "$actor_dir/reads-void" ]; then
    printf 'bundled\nproject\n'
    return 0
  fi
  [ -e "$actor_dir/read/bundled" ] || echo bundled
  [ -e "$actor_dir/read/project" ] || echo project
}

# Voids the reads of the actor folder $1. reads-void is written first, so a clear that cannot finish (SessionStart
# cannot block) still reads as "nothing read" until a later call finishes it.
void_reads() {
  [ -e "$1/read" ] || [ -e "$1/reads-void" ] || return 0
  { : > "$1/reads-void"; } 2>/dev/null
  rm -rf "$1/read" 2>/dev/null
  [ ! -e "$1/read" ] && rm -f "$1/reads-void" 2>/dev/null
}

# Prints the nearest ancestor folder of $1 that ships this gate. Fails for a file of no such checkout (a lane
# report folder, a scratchpad, another repository), which stays open.
gated_checkout() {
  local dir="$1"
  while [ -n "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do
    dir=$(dirname "$dir")
    if [ -f "$dir/.claude/hooks/poteto-playbook-gate.sh" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  return 1
}

# The newest installed poteto-mode skill folder, or nothing.
poteto_mode_dir() {
  local base="${CLAUDE_CODE_PLUGIN_CACHE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins}" dir
  for dir in "$base"/cache/*/*/*/skills/poteto-mode "$base"/*/*/*/skills/poteto-mode; do
    [ -d "$dir" ] && printf '%s\n' "$dir"
  done | sort -V | tail -n 1
}

# The refusal text. $1 = edit|commit, $2 = what is refused, $3 = the checkout, $4 = the output of missing.
refuse() {
  local unread skill_dir
  case "$4" in
    bundled) unread="its routed bundled playbook" ;;
    project) unread="the project playbook" ;;
    *) unread="its routed bundled playbook and the project playbook" ;;
  esac
  {
    echo "POTETO PLAYBOOK GATE: refusing $2."
    echo "This agent loaded pstack:poteto-mode and has not read, since its last context compaction: $unread."
    case "$4" in
      *bundled*)
        skill_dir=$(poteto_mode_dir)
        if [ -n "$skill_dir" ]; then
          echo "Routed playbook: the \"Playbooks\" section of $skill_dir/SKILL.md matches a task to one entry. Read $skill_dir/playbooks/<title-in-kebab-case>.md."
        else
          echo "Routed playbook: the \"Playbooks\" section of the poteto-mode SKILL.md matches a task to one entry. Read <plugin>/skills/poteto-mode/playbooks/<title-in-kebab-case>.md. To find <plugin>, search the Claude Code plugins folder for a path that ends in skills/poteto-mode/SKILL.md."
        fi
        ;;
    esac
    case "$4" in
      *project*) echo "Project playbook: Read $3/$project_playbook and apply its changes at the steps it quotes." ;;
    esac
    echo "Use the Read tool on the whole file (in Code Mode: await tools.Read({file_path: ...})). The gate does not see cat, grep, file().text() or a Read with offset or limit."
    echo "Then retry the $1 unchanged."
  } >&2
  exit 2
}

case "$mode:$event:$tool" in
  hook:PostToolUse:Skill)
    case "$skill" in
      poteto-mode|*:poteto-mode) ;;
      *) exit 0 ;;
    esac
    if [ ! -e "$actor_dir/loaded" ]; then
      { mkdir -p "$actor_dir" && printf '%s\n' "$skill" > "$actor_dir/loaded"; } 2>/dev/null \
        || cannot_run "cannot record the poteto-mode load in $actor_dir" "make $HOME/.omo writable"
    fi
    exit 0
    ;;
  hook:PostToolUse:Read)
    [ -z "$partial" ] || exit 0
    case "$path" in
      */skills/poteto-mode/playbooks/*.md) fact=bundled ;;
      */"$project_playbook") fact=project ;;
      *) exit 0 ;;
    esac
    if [ -e "$actor_dir/reads-void" ]; then
      void_reads "$actor_dir" \
        || cannot_run "could not clear the playbook reads that a compaction voided in $actor_dir, so this read does not count" "run chmod -R u+rwX on that folder"
    fi
    # A temp file and a rename: a fact exists only whole, and two reads that finish together write two files.
    { mkdir -p "$actor_dir/read" && new=$(mktemp "$actor_dir/read/.new.XXXXXX") && printf '%s\n' "$path" > "$new" && mv -f "$new" "$actor_dir/read/$fact"; } 2>/dev/null \
      || cannot_run "cannot record the playbook read in $actor_dir/read" "make $HOME/.omo writable"
    exit 0
    ;;
  hook:SessionStart:*)
    [ "$source" = compact ] || exit 0
    reminder=""
    if [ -z "$agent" ] && [ -e "$actor_dir/loaded" ]; then
      read_bundled="your routed poteto-mode playbook"
      read_project="$project_playbook"
      [ -s "$actor_dir/read/bundled" ] && IFS= read -r read_bundled < "$actor_dir/read/bundled"
      [ -s "$actor_dir/read/project" ] && IFS= read -r read_project < "$actor_dir/read/project"
      reminder="poteto playbook gate: re-read $read_bundled and $read_project with the Read tool before the next edit or commit. The context compaction voided both reads."
    fi
    # A payload with no agent_id cannot say whose context was compacted, so every actor of the session reads again.
    failed=""
    if [ -n "$agent" ]; then
      void_reads "$actor_dir" || failed=" $actor_dir"
    else
      for dir in "$session_dir"/*; do
        [ -d "$dir" ] || continue
        void_reads "$dir" || failed="$failed $dir"
      done
    fi
    [ -z "$reminder" ] || echo "$reminder"
    if [ -n "$failed" ]; then
      echo "POTETO PLAYBOOK GATE: could not clear the playbook reads after the context compaction in$failed. Those reads stay void until a playbook Read clears them. Fix: run chmod -R u+rwX on that folder." >&2
      exit 2
    fi
    exit 0
    ;;
  hook:PreToolUse:Write|hook:PreToolUse:Edit|hook:PreToolUse:MultiEdit|hook:PreToolUse:NotebookEdit)
    gap=$(missing)
    [ -n "$gap" ] || exit 0
    [ -n "$path" ] || cannot_run "the $tool payload names no file_path or notebook_path" "retry; if this repeats, tell the owner the Claude Code hook input changed"
    checkout=$(gated_checkout "$path") || exit 0
    refuse edit "this edit to ${path#"$checkout/"}" "$checkout" "$gap"
    ;;
  commit-verdict:*)
    gap=$(missing)
    [ -n "$gap" ] || exit 0
    checkout=$(gated_checkout "$cwd/.") || checkout=$(cd "$(dirname "$0")/../.." && pwd)
    refuse commit "this git commit" "$checkout" "$gap"
    ;;
  *) exit 0 ;;
esac

#!/bin/bash
# emulator-lib.sh — Shared Firebase emulator management functions.
# Source this file from other scripts; do NOT execute directly.
# The sourcing script controls set -euo pipefail.

# Per-worktree scoping. Firebase only auto-picks a free port for the hub, the UI
# and logging; auth, firestore and functions keep the port in the config. Two
# worktrees therefore need their own config with offset ports, or the second
# suite refuses to start. The primary checkout keeps the historical ports.
# shellcheck source=scripts/dev/emulator-ports.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/emulator-ports.sh"
# shellcheck source=scripts/dev/emulator-rules.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/emulator-rules.sh"
# shellcheck source=scripts/dev/emulator-probe.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/emulator-probe.sh"
# shellcheck source=emulator-discovery-timeout.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/emulator-discovery-timeout.sh"
# shellcheck source=scripts/dev/emulator-lock.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/emulator-lock.sh"
# shellcheck source=scripts/build/lib/functions-deps.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../build/lib/functions-deps.sh"
# shellcheck source=scripts/verify/lib/emulator-lease.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../verify/lib/emulator-lease.sh"
EMU_SLUG=""
EMU_PORT_OFFSET=0
EMU_STATE_DIR=""
EMU_LOCK_DIR=""
EMU_PID_FILE=""
EMU_OWNER_FILE=""
EMU_REPO_FILE=""
EMU_CONFIG_FILE=""
EMU_FIREBASE_CONFIG=""
EMU_LOG_FILE=""
EMU_UI_PORT=4000
EMU_AUTH_PORT=9099
EMU_FIRESTORE_PORT=8080
EMU_FUNCTIONS_PORT=5001
OLD_PID_FILE="/tmp/parentodo-emulators.pid"  # legacy cleanup
# Stall check instead of a wall-clock bound (owner order 2026-11-26): a start is waited for as long as the
# last line of the suite's log keeps changing, and fails only after this many seconds with no new last line. A 60 s bound failed the
# merge gate at load 35 while the functions emulator was still loading (a normal start takes about 54 s).
EMU_STALL_SECONDS="${PARENTODO_EMULATOR_STALL_SECONDS:-600}"

_EMU_I_STARTED=false
_EMU_SCOPE_READY=false

_emu_worktree_slug() {
  basename "$1" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-//; s/-$//' | cut -c1-40
}

_emu_primary_ports_free() {
  local port
  for port in 9099 8080 5001; do
    if lsof -nP -tiTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
      return 1
    fi
  done
  return 0
}

# A worktree keeps the default ports while they are free, so a single worktree
# run behaves exactly like the primary checkout and the iOS tests, which dial
# 9099/8080, still reach it. The offset only appears when another suite holds
# those ports. The primary checkout never offsets.
_emu_choose_offset() {
  local stored pid
  if [ -f "$EMU_PID_FILE" ] && [ -f "$EMU_STATE_DIR/offset" ]; then
    pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      stored=$(cat "$EMU_STATE_DIR/offset" 2>/dev/null || true)
      case "$stored" in
        ''|*[!0-9]*) ;;
        *) printf '%s' "$stored"; return 0 ;;
      esac
    fi
  fi
  if [ "$EMU_SLUG" = "parentodoos" ] || _emu_primary_ports_free; then
    printf '0'
    return 0
  fi
  _emu_port_offset "$EMU_SLUG"
}

_emu_init_scope() {
  local repo_dir="$1"
  [ "$_EMU_SCOPE_READY" = true ] && return 0
  EMU_SLUG=$(_emu_worktree_slug "$repo_dir")
  # A build slot reserves its offset for the whole run; the UI tests dial it too,
  # so the emulator must use exactly this offset instead of choosing its own.
  # UI tests wipe Auth and Firestore at start, so each slot offset gets its own
  # suite and state dir. Without a reserved offset the paths stay per worktree.
  local scope="$EMU_SLUG"
  if [ -n "${PARENTODO_EMULATOR_PORT_OFFSET:-}" ]; then
    case "$PARENTODO_EMULATOR_PORT_OFFSET" in
      *[!0-9]*)
        _emu_log "ERROR: PARENTODO_EMULATOR_PORT_OFFSET must be a non-negative integer: $PARENTODO_EMULATOR_PORT_OFFSET"
        return 1
        ;;
    esac
    EMU_PORT_OFFSET="$PARENTODO_EMULATOR_PORT_OFFSET"
    scope="$EMU_SLUG-o$EMU_PORT_OFFSET"
  fi
  EMU_STATE_DIR="/tmp/parentodo-emulators-$scope"
  EMU_LOCK_DIR="$EMU_STATE_DIR.lock"
  EMU_PID_FILE="$EMU_STATE_DIR/emu.pid"
  EMU_OWNER_FILE="$EMU_STATE_DIR/owner"
  EMU_REPO_FILE="$EMU_STATE_DIR/repo"
  EMU_CONFIG_FILE="$EMU_STATE_DIR/config"
  EMU_LOG_FILE="$EMU_STATE_DIR/emulators.log"
  EMU_FIREBASE_CONFIG="$repo_dir/.firebase-emulators.$scope.json"
  if [ -z "${PARENTODO_EMULATOR_PORT_OFFSET:-}" ]; then
    EMU_PORT_OFFSET=$(_emu_choose_offset)
  fi
  _emu_apply_ports
  _EMU_SCOPE_READY=true
}
_emu_canonical_repo_path() {
  (cd "$1" && pwd -P)
}

_emu_config_identity() {
  local repo_dir="$1"
  local config
  for config in "$repo_dir/firebase.json" "$repo_dir/.firebaserc"; do
    if [ ! -f "$config" ]; then
      _emu_log "ERROR: Missing Firebase config $config"
      return 1
    fi
    shasum -a 256 "$config"
  done | shasum -a 256 | cut -d' ' -f1
}

_emu_state_matches_repo() {
  local canonical_repo="$1"
  local config_identity="$2"
  [ -f "$EMU_REPO_FILE" ] && [ -f "$EMU_CONFIG_FILE" ] \
    && [ "$(cat "$EMU_REPO_FILE" 2>/dev/null || true)" = "$canonical_repo" ] \
    && [ "$(cat "$EMU_CONFIG_FILE" 2>/dev/null || true)" = "$config_identity" ]
}

_emu_process_cwd() {
  local pid="$1"
  lsof -a -p "$pid" -d cwd -Fn 2>/dev/null \
    | while IFS= read -r line; do
        case "$line" in n*) printf '%s' "${line#n}";; esac
      done
}

_emu_log() {
  # Uses LOG_PREFIX from the sourcing script's environment
  echo "${LOG_PREFIX:-[emulator-lib]} $(date '+%H:%M:%S') $1"
}

emulators_running() {
  [ "$_EMU_SCOPE_READY" = true ] || _emu_init_scope "${REPO_DIR:-$PWD}"
  local pid port
  [ -f "$EMU_PID_FILE" ] || return 1
  pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
  grep -q 'All emulators ready' "$EMU_LOG_FILE" 2>/dev/null || return 1
  for port in "$EMU_AUTH_PORT" "$EMU_FIRESTORE_PORT" "$EMU_FUNCTIONS_PORT"; do
    lsof -nP -tiTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 || return 1
  done
  return 0
}

clean_stale_emulator_state() {
  if [ -f "$EMU_PID_FILE" ]; then
    local pid
    pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      _emu_log "Removing stale emulator state (PID $pid is dead)"
      rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
    fi
  fi
  # Remove legacy pid file
  if [ -f "$OLD_PID_FILE" ]; then
    rm -f "$OLD_PID_FILE"
  fi
}

managed_emulator_ports() {
  echo "$EMU_AUTH_PORT $EMU_FIRESTORE_PORT $EMU_FUNCTIONS_PORT"
}

require_live_lease() {
  [ "${PARENTODO_EMULATOR_PORT_OFFSET:-0}" = "0" ] && return 0
  [ "${PARENTODO_EMULATORS_ALLOW_STALE_LEASE:-0}" = "1" ] && return 0
  local state
  state="$("$(dirname -- "${BASH_SOURCE[0]}")/../build/build-slot.sh" status --json 2>/dev/null || true)"
  printf '%s' "$state" | node -e 'const s=JSON.parse(require("fs").readFileSync(0,"utf8"));const x=(s.slots||[]).find(e=>String(e.index)===process.argv[1]);process.exit(x&&x.state==="leased"&&String(x.offset)===process.argv[2]?0:1)' "${BUILD_SLOT:-0}" "$PARENTODO_EMULATOR_PORT_OFFSET" 2>/dev/null && return 0
  _emu_log "ERROR: build slot ${BUILD_SLOT:-?} does not hold port offset ${PARENTODO_EMULATOR_PORT_OFFSET} (lease reclaimed or released); re-acquire a slot before starting emulators"
  return 1
}

_emu_ensure_function_deps() {
  local repo_dir="$1" main_repo modules="$1/functions/node_modules"
  [ -d "$repo_dir/functions" ] || return 0
  functions_deps_installed "$modules" && return 0
  main_repo=$(git -C "$repo_dir" worktree list --porcelain 2>/dev/null | awk '/^worktree / && !found { print $2; found = 1 }')
  # Only a link or an empty folder is replaced; a folder with files is someone's install and stays.
  if [ -n "$main_repo" ] && functions_deps_installed "$main_repo/functions/node_modules" \
     && { [ -L "$modules" ] || [ ! -e "$modules" ] || rmdir "$modules" 2>/dev/null; }; then
    ln -sfn "$main_repo/functions/node_modules" "$modules"
    _emu_log "Linked functions/node_modules from $main_repo"
    return 0
  fi
  _emu_log "WARNING: $FUNCTIONS_DEPS_MISSING"
  return 0
}

emulator_pid_is_owned() {
  local pid="$1"
  local expected_repo="$2"
  local command
  command=$(ps -p "$pid" -o command= 2>/dev/null || true)
  case "$command" in
    *firebase*emulators:start*--project*parentodo-4e4c6*) ;;
    *)
      _emu_log "ERROR: Refusing to signal unverified PID $pid${command:+ ($command)}"
      return 1
      ;;
  esac
  if [ "$(_emu_process_cwd "$pid")" != "$expected_repo" ]; then
    _emu_log "ERROR: Refusing to signal PID $pid from a different worktree"
    return 1
  fi
}

stop_emulator_pid() {
  local pid="$1"
  local expected_repo="$2"
  local waited

  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
    wait "$pid" 2>/dev/null || true
    return 0
  fi
  emulator_pid_is_owned "$pid" "$expected_repo" || return 1

  kill "$pid" 2>/dev/null || true
  for waited in $(seq 1 50); do
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid" 2>/dev/null || true
      return 0
    fi
    sleep 1
  done

  _emu_log "Force-stopping emulator process PID $pid"
  kill -KILL "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

clean_stale_emulator_ports() {
  local port pid command occupied
  occupied=""

  for port in $(managed_emulator_ports); do
    for pid in $(lsof -nP -tiTCP:"$port" -sTCP:LISTEN 2>/dev/null || true); do
      command=$(ps -p "$pid" -o command= 2>/dev/null || true)
      occupied="${occupied}${occupied:+; }port $port PID $pid${command:+ ($command)}"
    done
  done

  if [ -n "$occupied" ]; then
    _emu_log "ERROR: Refusing to terminate unverified emulator port holders: $occupied"
    return 1
  fi
}

# Takes the machine-wide lease of this start's port offset, the lease the functions and rules suites take too. A
# worktree on the default offset 0 by its own choice moves to its hashed offset when another run leases 0; any other
# offset is refused at once, as an occupied port is.
_emu_take_port_lease() {
  local label="local emulators ($EMU_SLUG)"
  emulator_lease_try "$EMU_PORT_OFFSET" "$label" && return 0
  if [ -z "${PARENTODO_EMULATOR_PORT_OFFSET:-}" ] && [ "$EMU_SLUG" != "parentodoos" ] && [ "$EMU_PORT_OFFSET" -eq 0 ]; then
    EMU_PORT_OFFSET=$(_emu_port_offset "$EMU_SLUG")
    _emu_apply_ports
    _emu_log "Port offset 0 is leased by another run; using offset $EMU_PORT_OFFSET"
    emulator_lease_try "$EMU_PORT_OFFSET" "$label" && return 0
  fi
  _emu_log "ERROR: Refusing to start: port offset $EMU_PORT_OFFSET is leased by another run on this Mac ($(cat "$(emulator_lease_path "$EMU_PORT_OFFSET")" 2>/dev/null || true)). Retry once it ends."
  return 1
}

start_or_reuse_emulators() {
  local repo_dir="$1"
  local canonical_repo config_identity
  _emu_check_stall_seconds || return 1
  canonical_repo=$(_emu_canonical_repo_path "$repo_dir") || return 1
  _emu_init_scope "$canonical_repo"
  require_live_lease || return 1
  config_identity=$(_emu_config_identity "$canonical_repo") || return 1
  _EMU_CURRENT_REPO="$canonical_repo"
  _EMU_CURRENT_CONFIG="$config_identity"
  mkdir -p "$EMU_STATE_DIR"

  acquire_emulator_lock || return 1

  if emulators_running; then
    local existing_pid=""
    if [ -f "$EMU_PID_FILE" ]; then
      existing_pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    fi
    if [ -z "$existing_pid" ] \
      || ! _emu_state_matches_repo "$canonical_repo" "$config_identity" \
      || ! emulator_pid_is_owned "$existing_pid" "$canonical_repo"; then
      _emu_log "ERROR: Refusing to reuse an emulator suite not owned by this worktree"
      release_emulator_lock
      return 1
    fi
    # The UI tests dial the ports for this run's offset. Reusing a stack that
    # listens on a different offset makes every emulator case fail for the wrong
    # reason, so a mismatch is a refusal, not a silent reuse.
    local running_offset=""
    if [ -f "$EMU_STATE_DIR/offset" ]; then
      running_offset=$(cat "$EMU_STATE_DIR/offset" 2>/dev/null || true)
    fi
    case "$running_offset" in ''|*[!0-9]*) running_offset="unknown" ;; esac
    if [ "$running_offset" != "$EMU_PORT_OFFSET" ]; then
      _emu_log "ERROR: Refusing to reuse the running emulator suite: it uses port offset $running_offset, but this run needs offset $EMU_PORT_OFFSET. Stop it with scripts/local-dev.sh --stop and retry."
      release_emulator_lock
      return 1
    fi
    if ! emulator_rules_enforced; then
      _emu_log "ERROR: Refusing to reuse a running emulator suite that does not enforce firestore.rules. Stop it with scripts/local-dev.sh --stop and retry."
      release_emulator_lock
      return 1
    fi
    _emu_log "Firebase emulators already running — reusing verified suite"
    _EMU_I_STARTED=false
    release_emulator_lock
    return 0
  fi

  clean_stale_emulator_state
  if [ -f "$EMU_PID_FILE" ]; then
    local partial_pid
    partial_pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -n "$partial_pid" ] && kill -0 "$partial_pid" 2>/dev/null; then
      if ! _emu_state_matches_repo "$canonical_repo" "$config_identity"; then
        _emu_log "ERROR: Refusing to stop a partial emulator suite with missing or foreign identity"
        release_emulator_lock
        return 1
      fi
      # Two slots in one worktree share this state dir. The lock only serializes
      # the lookup, so a live stack at another offset belongs to the other slot:
      # stopping it would kill that slot's run.
      local partial_offset=""
      if [ -f "$EMU_STATE_DIR/offset" ]; then
        partial_offset=$(cat "$EMU_STATE_DIR/offset" 2>/dev/null || true)
      fi
      case "$partial_offset" in ''|*[!0-9]*) partial_offset="unknown" ;; esac
      if [ "$partial_offset" != "$EMU_PORT_OFFSET" ]; then
        _emu_log "ERROR: Refusing to stop the running emulator suite: it uses port offset $partial_offset, but this run needs offset $EMU_PORT_OFFSET. Stop it with scripts/local-dev.sh --stop and retry."
        release_emulator_lock
        return 1
      fi
      _emu_log "Stopping verified partial emulator suite PID $partial_pid"
      stop_emulator_pid "$partial_pid" "$canonical_repo" || {
        release_emulator_lock
        return 1
      }
    fi
    rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
  fi
  if ! _emu_take_port_lease; then
    release_emulator_lock
    return 1
  fi
  if ! clean_stale_emulator_ports; then
    emulator_lease_drop
    release_emulator_lock
    return 1
  fi

  if ! _emu_write_config "$canonical_repo"; then
    _emu_log "ERROR: Could not write the per-worktree emulator config"
    emulator_lease_drop
    release_emulator_lock
    return 1
  fi
  if [ "$EMU_PORT_OFFSET" -ne 0 ]; then
    _emu_log "Using offset ports (auth $EMU_AUTH_PORT, firestore $EMU_FIRESTORE_PORT, functions $EMU_FUNCTIONS_PORT)"
  fi
  _emu_ensure_function_deps "$canonical_repo"

  _emu_log "Starting Firebase emulators..."
  (cd "$canonical_repo" && FUNCTIONS_DISCOVERY_TIMEOUT="$(emulator_functions_discovery_timeout)" exec firebase emulators:start --only auth,firestore,functions --project parentodo-4e4c6 --config "$EMU_FIREBASE_CONFIG" > "$EMU_LOG_FILE" 2>&1) &
  local emu_pid=$!
  # firebase holds the lease from here; local-build's later children must not.
  emulator_lease_drop
  printf '%s\n' "$EMU_PORT_OFFSET" > "$EMU_STATE_DIR/offset"
  echo "$emu_pid" > "$EMU_PID_FILE"
  echo "$$" > "$EMU_OWNER_FILE"
  printf '%s\n' "$canonical_repo" > "$EMU_REPO_FILE"
  printf '%s\n' "$config_identity" > "$EMU_CONFIG_FILE"
  _EMU_I_STARTED=true

  # Hold the lock until emulators are ready — prevents a concurrent instance
  # from seeing emulators_running=false and starting a duplicate process.
  _emu_log "Waiting for emulators to be ready (fails only after ${EMU_STALL_SECONDS}s with no new last line in $EMU_LOG_FILE)..."
  _emu_progress_reset
  while ! _emu_stalled; do
    if emulators_running; then
      if ! emulator_rules_enforced; then
        stop_emulator_pid "$emu_pid" "$canonical_repo" || true
        clean_stale_emulator_ports || true
        rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
        _EMU_I_STARTED=false
        release_emulator_lock
        return 1
      fi
      _emu_log "Emulators ready (auth + firestore + functions), firestore.rules enforced"
      release_emulator_lock
      return 0
    fi
    if ! kill -0 "$emu_pid" 2>/dev/null; then
      _emu_log "ERROR: Emulator process died before it was ready. Its last log line: $(_emu_last_log_line). Check $EMU_LOG_FILE"
      wait "$emu_pid" 2>/dev/null || true
      clean_stale_emulator_ports || true
      rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
      _EMU_I_STARTED=false
      release_emulator_lock
      return 1
    fi
    sleep 1
  done

  _emu_log "ERROR: Emulators are not ready and the last line of $EMU_LOG_FILE has not changed for ${EMU_STALL_SECONDS}s, so the start is stalled; stopping it. Its last log line: $(_emu_last_log_line)"
  stop_emulator_pid "$emu_pid" "$canonical_repo"
  clean_stale_emulator_ports || true
  rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
  _EMU_I_STARTED=false
  release_emulator_lock
  return 1
}

cleanup_emulators() {
  if [ "$_EMU_I_STARTED" != "true" ]; then
    return 0
  fi
  local owner="" pid="" canonical_repo="${_EMU_CURRENT_REPO:-}" config_identity="${_EMU_CURRENT_CONFIG:-}"
  if [ -f "$EMU_OWNER_FILE" ]; then
    owner=$(cat "$EMU_OWNER_FILE" 2>/dev/null || true)
  fi
  if [ -n "$owner" ] && [ "$owner" != "$$" ]; then
    _emu_log "Skipping emulator cleanup — started by PID $owner, not $$"
    return 0
  fi
  if [ -z "$canonical_repo" ] || [ -z "$config_identity" ] \
    || ! _emu_state_matches_repo "$canonical_repo" "$config_identity" \
    || [ ! -f "$EMU_PID_FILE" ]; then
    _emu_log "Skipping emulator cleanup — emulator identity is missing or foreign"
    return 0
  fi
  pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
  _emu_log "Stopping Firebase emulators..."
  stop_emulator_pid "$pid" "$canonical_repo" || return 1
  clean_stale_emulator_ports
  rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
}

force_stop_emulators() {
  local repo_hint="${REPO_DIR:-$PWD}"
  local canonical_repo config_identity pid=""
  canonical_repo=$(_emu_canonical_repo_path "$repo_hint") || return 1
  _emu_init_scope "$canonical_repo"
  config_identity=$(_emu_config_identity "$canonical_repo") || return 1
  if [ -f "$EMU_PID_FILE" ]; then
    pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -z "$pid" ] \
      || ! _emu_state_matches_repo "$canonical_repo" "$config_identity"; then
      _emu_log "ERROR: Refusing to stop an emulator suite with missing or foreign identity"
      return 1
    fi
    _emu_log "Stopping emulators (PID $pid)..."
    stop_emulator_pid "$pid" "$canonical_repo" || return 1
  elif emulators_running; then
    _emu_log "ERROR: Refusing to stop an emulator suite without verified PID state"
    return 1
  else
    _emu_log "Cleaning partial emulator state..."
  fi

  clean_stale_emulator_ports || return 1
  rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
  rm -rf "$EMU_LOCK_DIR"
}

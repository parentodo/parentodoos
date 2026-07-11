#!/bin/bash
# emulator-lib.sh — Shared Firebase emulator management functions.
# Source this file from other scripts; do NOT execute directly.
# The sourcing script controls set -euo pipefail.

EMU_STATE_DIR="/tmp/parentodo-emulators"
EMU_LOCK_DIR="/tmp/parentodo-emulators.lock"
EMU_PID_FILE="$EMU_STATE_DIR/emu.pid"
EMU_OWNER_FILE="$EMU_STATE_DIR/owner"
OLD_PID_FILE="/tmp/parentodo-emulators.pid"  # legacy cleanup
EMU_REPO_FILE="$EMU_STATE_DIR/repo"
EMU_CONFIG_FILE="$EMU_STATE_DIR/config"

_EMU_I_STARTED=false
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
  local hub
  hub=$(curl -s http://127.0.0.1:4400/emulators 2>/dev/null || true)
  echo "$hub" | grep -q '"auth"' 2>/dev/null \
    && echo "$hub" | grep -q '"firestore"' 2>/dev/null \
    && echo "$hub" | grep -q '"functions"' 2>/dev/null
}

acquire_emulator_lock() {
  local i holder
  for i in $(seq 1 90); do
    if mkdir "$EMU_LOCK_DIR" 2>/dev/null; then
      echo "$$" > "$EMU_LOCK_DIR/holder"
      return 0
    fi
    # Check if holder PID is dead — break stale lock and retry
    holder=""
    if [ -f "$EMU_LOCK_DIR/holder" ]; then
      holder=$(cat "$EMU_LOCK_DIR/holder" 2>/dev/null || true)
    fi
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
      _emu_log "Breaking stale emulator lock (holder PID $holder is dead)"
      rm -rf "$EMU_LOCK_DIR"
      continue
    fi
    sleep 1
  done
  _emu_log "ERROR: Could not acquire emulator lock after 90s"
  return 1
}

release_emulator_lock() {
  rm -rf "$EMU_LOCK_DIR"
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
  echo "4000 4400 4500 5001 8080 9099 9150"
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
  for waited in $(seq 1 10); do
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

start_or_reuse_emulators() {
  local repo_dir="$1"
  local canonical_repo config_identity
  canonical_repo=$(_emu_canonical_repo_path "$repo_dir") || return 1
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
      _emu_log "Stopping verified partial emulator suite PID $partial_pid"
      stop_emulator_pid "$partial_pid" "$canonical_repo" || {
        release_emulator_lock
        return 1
      }
    fi
    rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
  fi
  if ! clean_stale_emulator_ports; then
    release_emulator_lock
    return 1
  fi

  _emu_log "Starting Firebase emulators..."
  (cd "$canonical_repo" && exec firebase emulators:start --only auth,firestore,functions --project parentodo-4e4c6 > /tmp/parentodo-emulators.log 2>&1) &
  local emu_pid=$!
  echo "$emu_pid" > "$EMU_PID_FILE"
  echo "$$" > "$EMU_OWNER_FILE"
  printf '%s\n' "$canonical_repo" > "$EMU_REPO_FILE"
  printf '%s\n' "$config_identity" > "$EMU_CONFIG_FILE"
  _EMU_I_STARTED=true

  # Hold the lock until emulators are ready — prevents a concurrent instance
  # from seeing emulators_running=false and starting a duplicate process.
  _emu_log "Waiting for emulators to be ready..."
  local i
  for i in $(seq 1 60); do
    if emulators_running; then
      _emu_log "Emulators ready (auth + firestore + functions)"
      release_emulator_lock
      return 0
    fi
    if ! kill -0 "$emu_pid" 2>/dev/null; then
      _emu_log "ERROR: Emulator process died. Check /tmp/parentodo-emulators.log"
      wait "$emu_pid" 2>/dev/null || true
      clean_stale_emulator_ports || true
      rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE" "$EMU_REPO_FILE" "$EMU_CONFIG_FILE"
      _EMU_I_STARTED=false
      release_emulator_lock
      return 1
    fi
    sleep 1
  done

  _emu_log "ERROR: Emulators did not start within 60s"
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

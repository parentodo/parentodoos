#!/bin/bash
# emulator-lib.sh — Shared Firebase emulator management functions.
# Source this file from other scripts; do NOT execute directly.
# The sourcing script controls set -euo pipefail.

EMU_STATE_DIR="/tmp/parentodo-emulators"
EMU_LOCK_DIR="/tmp/parentodo-emulators.lock"
EMU_PID_FILE="$EMU_STATE_DIR/emu.pid"
EMU_OWNER_FILE="$EMU_STATE_DIR/owner"
OLD_PID_FILE="/tmp/parentodo-emulators.pid"  # legacy cleanup

_EMU_I_STARTED=false

_emu_log() {
  # Uses LOG_PREFIX from the sourcing script's environment
  echo "${LOG_PREFIX:-[emulator-lib]} $(date '+%H:%M:%S') $1"
}

emulators_running() {
  local HUB
  HUB=$(curl -s http://127.0.0.1:4400/emulators 2>/dev/null || true)
  echo "$HUB" | grep -q '"auth"' 2>/dev/null && echo "$HUB" | grep -q '"firestore"' 2>/dev/null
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
      rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE"
    fi
  fi
  # Remove legacy pid file
  if [ -f "$OLD_PID_FILE" ]; then
    rm -f "$OLD_PID_FILE"
  fi
}

clean_stale_firestore_port() {
  local pids pid waited command
  pids=$(lsof -nP -tiTCP:8080 -sTCP:LISTEN 2>/dev/null || true)
  if [ -z "$pids" ]; then
    return 0
  fi

  for pid in $pids; do
    if [ -z "$pid" ]; then
      continue
    fi
    command=$(ps -p "$pid" -o comm= 2>/dev/null || true)
    _emu_log "Stopping stale Firestore emulator port holder PID $pid${command:+ ($command)}"
    kill "$pid" 2>/dev/null || _emu_log "WARNING: TERM failed for PID $pid"
  done

  for waited in $(seq 1 10); do
    pids=$(lsof -nP -tiTCP:8080 -sTCP:LISTEN 2>/dev/null || true)
    [ -z "$pids" ] && return 0
    sleep 1
  done

  for pid in $pids; do
    if [ -n "$pid" ]; then
      _emu_log "Force-stopping stale Firestore emulator port holder PID $pid"
      kill -KILL "$pid" 2>/dev/null || _emu_log "WARNING: KILL failed for PID $pid"
    fi
  done

  for waited in $(seq 1 5); do
    pids=$(lsof -nP -tiTCP:8080 -sTCP:LISTEN 2>/dev/null || true)
    [ -z "$pids" ] && return 0
    sleep 1
  done

  _emu_log "ERROR: Firestore emulator port 8080 is still occupied by PID(s): $pids"
  return 1
}

start_or_reuse_emulators() {
  local repo_dir="$1"
  mkdir -p "$EMU_STATE_DIR"

  acquire_emulator_lock || return 1

  if emulators_running; then
    _emu_log "Firebase emulators already running — reusing"
    _EMU_I_STARTED=false
    release_emulator_lock
    return 0
  fi

  clean_stale_emulator_state
  if ! clean_stale_firestore_port; then
    release_emulator_lock
    return 1
  fi

  _emu_log "Starting Firebase emulators..."
  (cd "$repo_dir" && firebase emulators:start --only auth,firestore,functions --project parentodo-4e4c6 > /tmp/parentodo-emulators.log 2>&1) &
  local emu_pid=$!
  echo "$emu_pid" > "$EMU_PID_FILE"
  echo "$$" > "$EMU_OWNER_FILE"
  _EMU_I_STARTED=true

  # Hold the lock until emulators are ready — prevents a concurrent instance
  # from seeing emulators_running=false and starting a duplicate process.
  _emu_log "Waiting for emulators to be ready..."
  local i
  for i in $(seq 1 60); do
    if emulators_running; then
      _emu_log "Emulators ready (auth + firestore)"
      release_emulator_lock
      return 0
    fi
    if ! kill -0 "$emu_pid" 2>/dev/null; then
      _emu_log "ERROR: Emulator process died. Check /tmp/parentodo-emulators.log"
      rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE"
      _EMU_I_STARTED=false
      release_emulator_lock
      return 1
    fi
    sleep 1
  done

  _emu_log "ERROR: Emulators did not start within 60s"
  rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE"
  _EMU_I_STARTED=false
  release_emulator_lock
  return 1
}

cleanup_emulators() {
  if [ "$_EMU_I_STARTED" != "true" ]; then
    return 0
  fi
  local owner=""
  if [ -f "$EMU_OWNER_FILE" ]; then
    owner=$(cat "$EMU_OWNER_FILE" 2>/dev/null || true)
  fi
  if [ -n "$owner" ] && [ "$owner" != "$$" ]; then
    _emu_log "Skipping emulator cleanup — started by PID $owner, not $$"
    return 0
  fi
  _emu_log "Stopping Firebase emulators..."
  if [ -f "$EMU_PID_FILE" ]; then
    local pid
    pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ]; then
      kill "$pid" 2>/dev/null || true
    fi
    rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE"
  fi
}

force_stop_emulators() {
  if [ -f "$EMU_PID_FILE" ]; then
    local pid
    pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      _emu_log "Stopping emulators (PID $pid)..."
      kill "$pid" 2>/dev/null || true
    fi
    rm -f "$EMU_PID_FILE" "$EMU_OWNER_FILE"
  elif emulators_running; then
    _emu_log "Finding emulator process via lsof..."
    local pid
    pid=$(lsof -ti :4400 2>/dev/null | head -1 || true)
    if [ -n "$pid" ]; then
      _emu_log "Killing emulator process PID $pid"
      kill "$pid" 2>/dev/null || true
    fi
  else
    _emu_log "No running emulators found"
  fi
  rm -rf "$EMU_LOCK_DIR"
}

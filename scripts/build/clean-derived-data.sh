#!/bin/bash
# Clean stale Xcode DerivedData, isolated worktree caches, and old archives.
#
# Usage:
#   ./scripts/build/clean-derived-data.sh                # dry-run stale global DerivedData
#   ./scripts/build/clean-derived-data.sh --force        # actually delete selected data
#   ./scripts/build/clean-derived-data.sh --worktrees 6  # include inactive worktree caches older than N hours
#   ./scripts/build/clean-derived-data.sh --archives 3   # also prune archives older than N days
#   ./scripts/build/clean-derived-data.sh --all           # delete ALL Parentodo global DerivedData

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/build-paths.sh"
DERIVED_DATA_DIR="${CLEAN_DERIVED_DATA_DIR:-$HOME/Library/Developer/Xcode/DerivedData}"
ARCHIVES_DIR="${CLEAN_ARCHIVES_DIR:-$HOME/Library/Developer/Xcode/Archives}"
WORKTREE_DERIVED_DATA_ROOT="${CLEAN_WORKTREE_DERIVED_DATA_ROOT:-}"
ACTIVE_DERIVED_DATA_PATHS="${CLEAN_ACTIVE_DERIVED_DATA_PATHS:-}"
LOG_PREFIX="[clean-dd]"

# ── Parse arguments ──────────────────────────────────────────────────────────
FORCE=false
PRUNE_ARCHIVES=false
ARCHIVE_KEEP_DAYS=3
PRUNE_WORKTREES=false
WORKTREE_KEEP_HOURS=6
CLEAN_ALL=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --force)
      FORCE=true
      shift
      ;;
    --archives)
      PRUNE_ARCHIVES=true
      if [[ -n "${2:-}" && "$2" =~ ^[0-9]+$ ]]; then
        ARCHIVE_KEEP_DAYS="$2"
        shift 2
      else
        shift
      fi
      ;;
    --worktrees)
      PRUNE_WORKTREES=true
      if [[ -n "${2:-}" && "$2" =~ ^[0-9]+$ ]]; then
        WORKTREE_KEEP_HOURS="$2"
        shift 2
      else
        shift
      fi
      ;;
    --all)
      CLEAN_ALL=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--force] [--worktrees [N]] [--archives [N]] [--all]"
      echo ""
      echo "Options:"
      echo "  --force          Actually delete (default is dry-run)"
      echo "  --worktrees [N]  Prune inactive wt-* and release-gate caches older than N hours (default: 6)"
      echo "  --archives [N]   Also prune archives older than N days (default: 3)"
      echo "  --all            Delete ALL Parentodo global DerivedData"
      echo "  -h, --help       Show this help"
      exit 0
      ;;
    *)
      echo "$LOG_PREFIX ERROR: Unknown option '$1'" >&2
      exit 1
      ;;
  esac
done

log() { echo "$LOG_PREFIX $1"; }

# ── Helpers ──────────────────────────────────────────────────────────────────
human_size() {
  du -sh "$1" 2>/dev/null | cut -f1
}

is_active_worktree_cache() {
  local candidate="${1%/}"
  local active
  local pid
  local command

  while IFS= read -r active; do
    [ -n "$active" ] && [ "${active%/}" = "$candidate" ] && return 0
  done <<< "$ACTIVE_DERIVED_DATA_PATHS"

  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    command=$(ps -p "$pid" -ww -o command= 2>/dev/null || true)
    case "$command" in
      *"$candidate"*) return 0 ;;
    esac
  done < <(pgrep -x xcodebuild 2>/dev/null || true)

  return 1
}

is_recent_worktree_cache() {
  local candidate="${1%/}"
  local cutoff_epoch
  local probe
  local modified_epoch

  cutoff_epoch=$(($(date +%s) - WORKTREE_KEEP_HOURS * 3600))
  for probe in \
    "$candidate" \
    "$candidate/Logs/Build" \
    "$candidate/Build/Products" \
    "$candidate/Build/Intermediates.noindex"; do
    [ -e "$probe" ] || continue
    modified_epoch=$(stat -f %m "$probe" 2>/dev/null || echo 0)
    [ "$modified_epoch" -gt "$cutoff_epoch" ] && return 0
  done

  return 1
}

# ── Scan DerivedData ─────────────────────────────────────────────────────────
STALE_DIRS=()
ACTIVE_DIRS=()
STALE_WORKTREE_DIRS=()
ACTIVE_WORKTREE_DIRS=()
RECENT_WORKTREE_DIRS=()
OLD_ARCHIVES=()
TOTAL_STALE_KB=0
TOTAL_WORKTREE_KB=0
TOTAL_ARCHIVE_KB=0

for dd in "$DERIVED_DATA_DIR"/Parentodo-*/; do
  [ -d "$dd" ] || continue

  plist="$dd/info.plist"
  if [ ! -f "$plist" ]; then
    STALE_DIRS+=("$dd")
    size_kb=$(du -sk "$dd" 2>/dev/null | cut -f1)
    TOTAL_STALE_KB=$((TOTAL_STALE_KB + size_kb))
    continue
  fi

  workspace=$(plutil -extract WorkspacePath raw "$plist" 2>/dev/null || echo "")
  if [ -z "$workspace" ]; then
    STALE_DIRS+=("$dd")
    size_kb=$(du -sk "$dd" 2>/dev/null | cut -f1)
    TOTAL_STALE_KB=$((TOTAL_STALE_KB + size_kb))
    continue
  fi

  # Check if the workspace's parent directory exists
  workspace_dir=$(dirname "$workspace")
  if [ "$CLEAN_ALL" = true ] || [ ! -d "$workspace_dir" ]; then
    STALE_DIRS+=("$dd")
    size_kb=$(du -sk "$dd" 2>/dev/null | cut -f1)
    TOTAL_STALE_KB=$((TOTAL_STALE_KB + size_kb))
  else
    ACTIVE_DIRS+=("$dd")
  fi
done

# ── Scan isolated worktree DerivedData ──────────────────────────────────────
if [ "$PRUNE_WORKTREES" = true ]; then
  if [ -n "$WORKTREE_DERIVED_DATA_ROOT" ]; then
    DD_ROOTS=("$WORKTREE_DERIVED_DATA_ROOT")
  else
    DD_ROOTS=("$(derived_data_root)")
    [ "$(derived_data_root)" = /tmp ] || DD_ROOTS+=(/tmp)
  fi
  for dd_root in "${DD_ROOTS[@]}"; do
    for dd in "$dd_root"/wt-*/ "$dd_root"/release-gate-dd*/; do
      [ -d "$dd" ] || continue

      if is_active_worktree_cache "$dd"; then
        ACTIVE_WORKTREE_DIRS+=("$dd")
      elif is_recent_worktree_cache "$dd"; then
        RECENT_WORKTREE_DIRS+=("$dd")
      else
        STALE_WORKTREE_DIRS+=("$dd")
        size_kb=$(du -sk "$dd" 2>/dev/null | cut -f1)
        TOTAL_WORKTREE_KB=$((TOTAL_WORKTREE_KB + size_kb))
      fi
    done
  done
fi

# ── Report DerivedData ───────────────────────────────────────────────────────
echo ""
if [ ${#ACTIVE_DIRS[@]} -gt 0 ]; then
  log "Active (keeping):"
  for dd in "${ACTIVE_DIRS[@]}"; do
    plist="$dd/info.plist"
    workspace=$(plutil -extract WorkspacePath raw "$plist" 2>/dev/null || echo "unknown")
    echo "  ✓ $(human_size "$dd")  $(basename "$dd")  → $workspace"
  done
  echo ""
fi

if [ ${#STALE_DIRS[@]} -gt 0 ]; then
  if [ "$CLEAN_ALL" = true ]; then
    log "Will delete ALL (--all):"
  else
    log "Stale (workspace gone):"
  fi
  for dd in "${STALE_DIRS[@]}"; do
    plist="$dd/info.plist"
    workspace=$(plutil -extract WorkspacePath raw "$plist" 2>/dev/null || echo "no info.plist")
    echo "  ✗ $(human_size "$dd")  $(basename "$dd")  → $workspace"
  done

  TOTAL_STALE_GB=$(echo "scale=1; $TOTAL_STALE_KB / 1048576" | bc)
  echo ""
  log "Total stale: ${TOTAL_STALE_GB} GB (${#STALE_DIRS[@]} folders)"
else
  log "No stale DerivedData found."
fi

if [ "$PRUNE_WORKTREES" = true ]; then
  echo ""
  if [ ${#ACTIVE_WORKTREE_DIRS[@]} -gt 0 ]; then
    log "Active worktree caches (keeping):"
    for dd in "${ACTIVE_WORKTREE_DIRS[@]}"; do
      echo "  ✓ $(human_size "$dd")  $(basename "$dd")"
    done
  fi

  if [ ${#RECENT_WORKTREE_DIRS[@]} -gt 0 ]; then
    log "Recent worktree caches under ${WORKTREE_KEEP_HOURS}h (keeping):"
    for dd in "${RECENT_WORKTREE_DIRS[@]}"; do
      echo "  ✓ $(human_size "$dd")  $(basename "$dd")"
    done
  fi

  if [ ${#STALE_WORKTREE_DIRS[@]} -gt 0 ]; then
    log "Inactive worktree caches older than ${WORKTREE_KEEP_HOURS}h:"
    for dd in "${STALE_WORKTREE_DIRS[@]}"; do
      echo "  ✗ $(human_size "$dd")  $(basename "$dd")"
    done
    TOTAL_WORKTREE_GB=$(echo "scale=1; $TOTAL_WORKTREE_KB / 1048576" | bc)
    log "Total stale worktree caches: ${TOTAL_WORKTREE_GB} GB (${#STALE_WORKTREE_DIRS[@]} folders)"
  else
    log "No stale worktree caches found."
  fi
fi

# ── Scan Archives ────────────────────────────────────────────────────────────
if [ "$PRUNE_ARCHIVES" = true ] && [ -d "$ARCHIVES_DIR" ]; then
  echo ""
  cutoff_date=$(date -v-${ARCHIVE_KEEP_DAYS}d +%Y-%m-%d)
  log "Archives older than $ARCHIVE_KEEP_DAYS days (before $cutoff_date):"

  for day_dir in "$ARCHIVES_DIR"/*/; do
    [ -d "$day_dir" ] || continue
    day_name=$(basename "$day_dir")

    # Compare date strings (YYYY-MM-DD sorts lexicographically)
    if [[ "$day_name" < "$cutoff_date" ]]; then
      size_kb=$(du -sk "$day_dir" 2>/dev/null | cut -f1)
      TOTAL_ARCHIVE_KB=$((TOTAL_ARCHIVE_KB + size_kb))
      count=$(find "$day_dir" -maxdepth 1 -name "*.xcarchive" 2>/dev/null | wc -l | tr -d ' ')
      OLD_ARCHIVES+=("$day_dir")
      echo "  ✗ $(human_size "$day_dir")  $day_name  ($count archives)"
    fi
  done

  if [ ${#OLD_ARCHIVES[@]} -gt 0 ]; then
    TOTAL_ARCHIVE_GB=$(echo "scale=1; $TOTAL_ARCHIVE_KB / 1048576" | bc)
    log "Total old archives: ${TOTAL_ARCHIVE_GB} GB"
  else
    log "No old archives to prune."
  fi
fi

# ── Execute or dry-run ───────────────────────────────────────────────────────
TOTAL_KB=$((TOTAL_STALE_KB + TOTAL_WORKTREE_KB + TOTAL_ARCHIVE_KB))

if [ "$TOTAL_KB" -eq 0 ]; then
  echo ""
  log "Nothing to clean. All good!"
  exit 0
fi

TOTAL_GB=$(echo "scale=1; $TOTAL_KB / 1048576" | bc)
echo ""

if [ "$FORCE" = false ]; then
  log "DRY RUN — would free ${TOTAL_GB} GB. Re-run with --force to delete."
  exit 0
fi

# Actually delete
log "Deleting ${TOTAL_GB} GB..."

if [ ${#STALE_DIRS[@]} -gt 0 ]; then
  for dd in "${STALE_DIRS[@]}"; do
    log "  Removing $(basename "$dd")..."
    rm -rf "$dd"
  done
fi

if [ ${#STALE_WORKTREE_DIRS[@]} -gt 0 ]; then
  for dd in "${STALE_WORKTREE_DIRS[@]}"; do
    log "  Removing worktree cache $(basename "$dd")..."
    rm -rf "$dd"
  done
fi

if [ ${#OLD_ARCHIVES[@]} -gt 0 ]; then
  for archive_dir in "${OLD_ARCHIVES[@]}"; do
    log "  Removing archives $(basename "$archive_dir")..."
    rm -rf "$archive_dir"
  done
fi

log "Done. Freed ${TOTAL_GB} GB."

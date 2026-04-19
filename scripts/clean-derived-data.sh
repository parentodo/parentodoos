#!/bin/bash
# Clean stale Xcode DerivedData and old archives.
#
# Stale = DerivedData whose WorkspacePath no longer exists on disk
# (i.e., the worktree was removed but the build cache remained).
#
# Usage:
#   ./scripts/clean-derived-data.sh              # dry-run (show what would be deleted)
#   ./scripts/clean-derived-data.sh --force       # actually delete stale data
#   ./scripts/clean-derived-data.sh --archives 3  # also prune archives older than N days (default: off)
#   ./scripts/clean-derived-data.sh --all         # delete ALL Parentodo DerivedData (full reset)

set -euo pipefail

DERIVED_DATA_DIR="$HOME/Library/Developer/Xcode/DerivedData"
ARCHIVES_DIR="$HOME/Library/Developer/Xcode/Archives"
LOG_PREFIX="[clean-dd]"

# ── Parse arguments ──────────────────────────────────────────────────────────
FORCE=false
PRUNE_ARCHIVES=false
ARCHIVE_KEEP_DAYS=3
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
    --all)
      CLEAN_ALL=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--force] [--archives [N]] [--all]"
      echo ""
      echo "Options:"
      echo "  --force        Actually delete (default is dry-run)"
      echo "  --archives [N] Also prune archives older than N days (default: 3)"
      echo "  --all          Delete ALL Parentodo DerivedData (full reset)"
      echo "  -h, --help     Show this help"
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

# ── Scan DerivedData ─────────────────────────────────────────────────────────
STALE_DIRS=()
ACTIVE_DIRS=()
OLD_ARCHIVES=()
TOTAL_STALE_KB=0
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
TOTAL_KB=$((TOTAL_STALE_KB + TOTAL_ARCHIVE_KB))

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

for dd in "${STALE_DIRS[@]}"; do
  log "  Removing $(basename "$dd")..."
  rm -rf "$dd"
done

if [ ${#OLD_ARCHIVES[@]} -gt 0 ]; then
  for archive_dir in "${OLD_ARCHIVES[@]}"; do
    log "  Removing archives $(basename "$archive_dir")..."
    rm -rf "$archive_dir"
  done
fi

log "Done. Freed ${TOTAL_GB} GB."

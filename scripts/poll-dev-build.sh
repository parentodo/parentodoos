#!/bin/bash
# Polls GitHub for new commits on dev/build every 10 minutes (via launchd).
#
# Uses git worktree for builds — never touches your working directory.
# You can stay on any branch and builds happen in the background.
#
# Logic:
#   1. Fetch remote
#   2. Compare local vs remote hash for dev/build
#   3. If hashes differ → diff for parentodo-ios/ changes
#   4. If parentodo-ios/ changed → build in worktree → upload to TestFlight
#   5. Post build status to GitHub (shows on PRs)

REPO_DIR="$HOME/parentodoos"
BRANCH="dev/build"
WORKTREE_DIR="$HOME/.parentodo-build/dev"
LOG_PREFIX="[parentodo-poller]"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
LAST_SUCCESS_FILE="$HOME/.parentodo-build/.last-success-hash"

log() { echo "$LOG_PREFIX [$TIMESTAMP] $1"; }
log_err() { echo "$LOG_PREFIX [$TIMESTAMP] ERROR: $1" >&2; }

cd "$REPO_DIR" || { log_err "repo dir not found at $REPO_DIR"; exit 1; }

# ── Step 1: Fetch remote ─────────────────────────────────────────────────
git fetch origin "$BRANCH" --quiet 2>&1

# ── Step 2: Get remote hash ──────────────────────────────────────────────
NEW_HASH=$(git rev-parse "origin/$BRANCH" 2>/dev/null)
if [ -z "$NEW_HASH" ]; then
  log_err "could not resolve origin/$BRANCH after fetch"
  exit 1
fi

# ── Step 3: Compare against last successful build hash ───────────────────
# Only advances after a successful build — failed builds retry on next poll
mkdir -p "$(dirname "$LAST_SUCCESS_FILE")"
OLD_HASH=$(cat "$LAST_SUCCESS_FILE" 2>/dev/null || echo "")

if [ "$OLD_HASH" = "$NEW_HASH" ]; then
  log "No new commits (hash: ${NEW_HASH:0:8})"
  exit 0
fi

if [ -z "$OLD_HASH" ]; then
  log "First run — building ${NEW_HASH:0:8}"
else
  log "New commits: ${OLD_HASH:0:8} → ${NEW_HASH:0:8}"
fi

# ── Step 4: Check if parentodo-ios/ changed ──────────────────────────────
if [ -n "$OLD_HASH" ]; then
  CHANGED_FILES=$(git diff --name-only "$OLD_HASH" "$NEW_HASH" -- parentodo-ios/)
  if [ -z "$CHANGED_FILES" ]; then
    # No iOS changes but hash differs — still record it so we don't re-check
    echo "$NEW_HASH" > "$LAST_SUCCESS_FILE"
    log "No changes in parentodo-ios/ — skipping build"
    exit 0
  fi
else
  # First run — treat everything as changed
  CHANGED_FILES="(first run — full build)"
fi

log "Changes detected in parentodo-ios/:"
echo "$CHANGED_FILES" | sed "s/^/$LOG_PREFIX   /"
log "→ Triggering dev build..."

# ── Step 6: Build in worktree (never touches main working directory) ─────
# Create or update worktree
if [ -d "$WORKTREE_DIR" ]; then
  # Update existing worktree to latest
  cd "$WORKTREE_DIR" || { log_err "cannot cd to worktree"; exit 1; }
  git checkout "$BRANCH" --quiet 2>/dev/null
  git reset --hard "origin/$BRANCH" --quiet 2>/dev/null
else
  # Create worktree for the first time
  mkdir -p "$(dirname "$WORKTREE_DIR")"
  git worktree add "$WORKTREE_DIR" "origin/$BRANCH" --detach --quiet 2>&1
  cd "$WORKTREE_DIR" || { log_err "cannot cd to new worktree"; exit 1; }
fi

log "Building in worktree: $WORKTREE_DIR"

# Symlink .env from main repo (gitignored, so worktree won't have it)
ENV_SRC="$REPO_DIR/parentodo-ios/.env"
ENV_DST="$WORKTREE_DIR/parentodo-ios/.env"
if [ -f "$ENV_SRC" ] && [ ! -f "$ENV_DST" ]; then
  ln -s "$ENV_SRC" "$ENV_DST"
  log "Symlinked .env from main repo"
fi

# ── Step 7: Run fastlane dev directly ────────────────────────────────────
cd "$WORKTREE_DIR/parentodo-ios" || { log_err "parentodo-ios not found in worktree"; exit 1; }
BUILD_START=$(date +%s)

if bundle exec fastlane dev 2>&1; then
  BUILD_END=$(date +%s)
  BUILD_DURATION=$(( BUILD_END - BUILD_START ))
  log "✅ Build succeeded (${BUILD_DURATION}s) — uploaded to TestFlight"
  BUILD_STATUS="success"
  BUILD_DESC="Dev build uploaded to TestFlight (${BUILD_DURATION}s)"

  # Only advance the hash on success — failed builds retry on next poll
  echo "$NEW_HASH" > "$LAST_SUCCESS_FILE"
else
  BUILD_END=$(date +%s)
  BUILD_DURATION=$(( BUILD_END - BUILD_START ))
  log "❌ Build failed after ${BUILD_DURATION}s — will retry on next poll"
  BUILD_STATUS="failure"
  BUILD_DESC="Dev build failed (${BUILD_DURATION}s)"
fi

# ── Step 8: Post build status to GitHub ──────────────────────────────────
# This shows as a status check on any PR that includes this commit
if command -v gh &> /dev/null; then
  gh api repos/{owner}/{repo}/statuses/"$NEW_HASH" \
    -f state="$BUILD_STATUS" \
    -f target_url="" \
    -f description="$BUILD_DESC" \
    -f context="ci/dev-build" \
    --silent 2>/dev/null && \
    log "Posted build status ($BUILD_STATUS) to commit ${NEW_HASH:0:8}" || \
    log "Warning: could not post GitHub status (gh auth may not be configured)"
fi

# ── Step 9: Clean up worktree ─────────────────────────────────────────────
cd "$REPO_DIR"
git worktree remove "$WORKTREE_DIR" --force 2>/dev/null && \
  log "Removed worktree: $WORKTREE_DIR" || \
  log "Warning: could not remove worktree"

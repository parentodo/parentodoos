#!/bin/bash
# Polls GitHub for new commits on dev/build every 10 minutes (via launchd).
#
# Logic:
#   1. Record old commit hash (before fetch)
#   2. Fetch remote
#   3. Record new remote hash
#   4. If hashes differ → diff old..new for parentodo-ios/ changes
#   5. If parentodo-ios/ changed → checkout dev/build, pull → post-merge hook fires → fastlane dev
#   6. If parentodo-ios/ unchanged → advance local ref silently (no build)

REPO_DIR="$HOME/parentodoos"
BRANCH="dev/build"
LOG_PREFIX="[parentodo-poller]"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

cd "$REPO_DIR" || {
  echo "$LOG_PREFIX [$TIMESTAMP] ERROR: repo dir not found at $REPO_DIR"
  exit 1
}

# ── Step 1: Record old local hash BEFORE fetching ──────────────────────────
OLD_HASH=$(git rev-parse "refs/heads/$BRANCH" 2>/dev/null)
if [ -z "$OLD_HASH" ]; then
  echo "$LOG_PREFIX [$TIMESTAMP] ERROR: local branch '$BRANCH' not found"
  exit 1
fi

# ── Step 2: Fetch remote (does NOT change local branch) ────────────────────
git fetch origin "$BRANCH" --quiet 2>&1

# ── Step 3: Get new remote hash ────────────────────────────────────────────
NEW_HASH=$(git rev-parse "origin/$BRANCH" 2>/dev/null)
if [ -z "$NEW_HASH" ]; then
  echo "$LOG_PREFIX [$TIMESTAMP] ERROR: could not resolve origin/$BRANCH"
  exit 1
fi

# ── Step 4: Compare hashes ─────────────────────────────────────────────────
if [ "$OLD_HASH" = "$NEW_HASH" ]; then
  echo "$LOG_PREFIX [$TIMESTAMP] No new commits (hash: ${OLD_HASH:0:8})"
  exit 0
fi

echo "$LOG_PREFIX [$TIMESTAMP] New commits: ${OLD_HASH:0:8} → ${NEW_HASH:0:8}"

# ── Step 5: Check if parentodo-ios/ has any changed files ──────────────────
# Compare old hash vs new hash directly — no history traversal
CHANGED_FILES=$(git diff --name-only "$OLD_HASH" "$NEW_HASH" -- parentodo-ios/)

if [ -z "$CHANGED_FILES" ]; then
  echo "$LOG_PREFIX [$TIMESTAMP] No changes in parentodo-ios/ — skipping build"
  # Advance local branch pointer without checkout so next poll uses correct old hash
  git branch -f "$BRANCH" "origin/$BRANCH" --quiet 2>/dev/null
  exit 0
fi

echo "$LOG_PREFIX [$TIMESTAMP] Changes detected in parentodo-ios/:"
echo "$CHANGED_FILES" | sed "s/^/$LOG_PREFIX   /"
echo "$LOG_PREFIX [$TIMESTAMP] → Triggering dev build..."

# ── Step 6: Checkout dev/build only, then pull ─────────────────────────────
git checkout "$BRANCH" --quiet
git pull origin "$BRANCH" --ff-only --quiet
# post-merge hook fires here → fastlane dev → Firebase App Distribution

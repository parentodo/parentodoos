#!/bin/bash
# Watch the dev-build poller log in real-time.
# Usage: ./scripts/watch-poller.sh [--errors]

LOG="/tmp/parentodo-dev-build-poller.log"
ERR_LOG="/tmp/parentodo-dev-build-poller.error.log"

# Check poller is running
if ! launchctl list | grep -q parentodo; then
  echo "⚠️  Poller is NOT running. Start with: make setup"
  exit 1
fi

echo "📡 Watching dev-build poller (Ctrl+C to stop)"
echo "   Log: $LOG"
echo "   Errors: $ERR_LOG"
echo "────────────────────────────────────────"

if [ "$1" = "--errors" ]; then
  tail -f "$ERR_LOG"
else
  tail -f "$LOG" | while IFS= read -r line; do
    if echo "$line" | grep -q "Triggering dev build"; then
      echo "🚀 $line"
    elif echo "$line" | grep -q "Changes detected"; then
      echo "📦 $line"
    elif echo "$line" | grep -q "ERROR"; then
      echo "❌ $line"
    elif echo "$line" | grep -q "No new commits"; then
      echo "   $line"
    else
      echo "   $line"
    fi
  done
fi

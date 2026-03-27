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
LAST_SUCCESS_FILE="$HOME/.parentodo-build/.last-success-hash"

log() { echo "$LOG_PREFIX [$(date '+%Y-%m-%d %H:%M:%S')] $1"; }
log_err() { echo "$LOG_PREFIX [$TIMESTAMP] ERROR: $1" >&2; }

# ── Slack notification helpers ───────────────────────────────────────────
ENV_FILE="$REPO_DIR/parentodo-ios/.env"
SLACK_BOT_TOKEN=""
SLACK_CHANNEL_ID=""
if [ -f "$ENV_FILE" ]; then
  SLACK_BOT_TOKEN=$(grep '^SLACK_BOT_TOKEN=' "$ENV_FILE" | cut -d'=' -f2-)
  SLACK_CHANNEL_ID=$(grep '^SLACK_CHANNEL_ID=' "$ENV_FILE" | cut -d'=' -f2-)
fi

format_duration() {
  local secs=$1
  printf '%dm %ds' $((secs / 60)) $((secs % 60))
}

send_slack() {
  local message="$1"
  if [ -z "$SLACK_BOT_TOKEN" ] || [ -z "$SLACK_CHANNEL_ID" ]; then
    log "Slack not configured — skipping notification"
    return 0
  fi
  local escaped_msg
  escaped_msg=$(python3 -c "import json,sys; print(json.dumps(sys.stdin.read().rstrip('\n')))" <<< "$message")
  local response
  response=$(curl -s -X POST "https://slack.com/api/chat.postMessage" \
    -H "Authorization: Bearer $SLACK_BOT_TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"channel\": \"$SLACK_CHANNEL_ID\", \"text\": $escaped_msg, \"unfurl_links\": false}" 2>/dev/null)
  if echo "$response" | grep -q '"ok":true'; then
    log "Slack notification sent"
  else
    local err
    err=$(echo "$response" | python3 -c "import json,sys; print(json.loads(sys.stdin.read()).get('error','unknown'))" 2>/dev/null || echo "unknown")
    log "Warning: Slack notification failed: $err (non-blocking)"
  fi
  return 0
}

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

# ── Extract commit metadata for Slack notifications ──────────────────────
COMMIT_SHORT="${NEW_HASH:0:7}"
COMMIT_MSG=$(git log -1 --format='%s' "origin/$BRANCH" 2>/dev/null || echo "unknown")
COMMIT_AUTHOR=$(git log -1 --format='%an' "origin/$BRANCH" 2>/dev/null || echo "unknown")

log "→ Triggering dev build..."

# ── Notify build start ───────────────────────────────────────────────────
send_slack ":rocket: *dev/build 빌드 시작*
• 커밋: \`${COMMIT_SHORT}\` — ${COMMIT_MSG}
• 작성자: ${COMMIT_AUTHOR}"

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
BUILD_LOG="/tmp/parentodo-build-output.log"

# Run build, capturing output for Slack/Claude analysis while still logging to stdout
(set -o pipefail; bundle exec fastlane dev 2>&1 | tee "$BUILD_LOG")
BUILD_EXIT=$?

BUILD_END=$(date +%s)
BUILD_DURATION=$(( BUILD_END - BUILD_START ))
DURATION_FMT=$(format_duration $BUILD_DURATION)

if [ $BUILD_EXIT -eq 0 ]; then
  log "✅ Build succeeded (${BUILD_DURATION}s) — uploaded to TestFlight"
  BUILD_STATUS="success"
  BUILD_DESC="Dev build uploaded to TestFlight (${BUILD_DURATION}s)"

  # Only advance the hash on success — failed builds retry on next poll
  echo "$NEW_HASH" > "$LAST_SUCCESS_FILE"

  # Extract build number from fastlane output
  BUILD_NUMBER=$(grep -oE 'Setting build number to [0-9]+' "$BUILD_LOG" | grep -oE '[0-9]+' | tail -1)
  [ -z "$BUILD_NUMBER" ] && BUILD_NUMBER=$(grep -oE 'build_number.*[0-9]+' "$BUILD_LOG" | grep -oE '[0-9]+$' | tail -1)
  [ -z "$BUILD_NUMBER" ] && BUILD_NUMBER="N/A"

  send_slack ":white_check_mark: *dev/build 빌드 성공*
• 커밋: \`${COMMIT_SHORT}\` — ${COMMIT_MSG}
• 작성자: ${COMMIT_AUTHOR}
• 빌드 번호: #${BUILD_NUMBER}
• 소요 시간: ${DURATION_FMT}
• TestFlight: 업로드 완료 (com.2pac.parentodo.dev)"
else
  log "❌ Build failed after ${BUILD_DURATION}s — will retry on next poll"
  BUILD_STATUS="failure"
  BUILD_DESC="Dev build failed (${BUILD_DURATION}s)"

  # ── Extract test failure details from xcresult ────────────────────────
  # The xcresult path in fastlane table output is split across lines, so grep fails.
  # Use the known build output directory instead.
  XCRESULT_PATH=$(find "$WORKTREE_DIR/parentodo-ios/build" -name "*.xcresult" -type d 2>/dev/null | head -1)
  [ -z "$XCRESULT_PATH" ] && XCRESULT_PATH=$(grep -oE '/[^ ]*\.xcresult' "$BUILD_LOG" | tail -1)
  TEST_FAILURE_DETAILS=""
  if [ -n "$XCRESULT_PATH" ] && [ -d "$XCRESULT_PATH" ]; then
    log "Extracting test failure details from xcresult..."
    # Get failed test names and failure messages via xcresulttool
    TEST_FAILURE_DETAILS=$(xcrun xcresulttool get test-results tests \
      --path "$XCRESULT_PATH" \
      --format json 2>/dev/null \
      | python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    failures = []
    def walk(node, path=''):
        name = node.get('name', '')
        current = f'{path}/{name}' if path else name
        if node.get('testStatus') == 'Failure':
            msg = node.get('failureMessage') or node.get('details', '')
            failures.append(f'FAIL: {current}')
            if msg:
                failures.append(f'  → {msg[:300]}')
        for child in node.get('children', []) + node.get('subtests', []):
            walk(child, current)
    if isinstance(data, list):
        for item in data:
            walk(item)
    else:
        walk(data)
    print('\n'.join(failures) if failures else '')
except:
    pass
" 2>/dev/null)
    if [ -n "$TEST_FAILURE_DETAILS" ]; then
      log "Found test failure details from xcresult"
      echo "$TEST_FAILURE_DETAILS" | sed "s/^/$LOG_PREFIX   /"
    else
      # Fallback: try plain text summary
      TEST_FAILURE_DETAILS=$(xcrun xcresulttool get test-results summary \
        --path "$XCRESULT_PATH" 2>/dev/null | head -100)
    fi
  fi

  # Fallback: extract from raw xcodebuild log if xcresult didn't yield results
  SCAN_LOG="/Users/jpark/Library/Logs/scan/Parentodo-Parentodo.log"
  if [ -z "$TEST_FAILURE_DETAILS" ] && [ -f "$SCAN_LOG" ]; then
    log "Extracting test failures from raw xcodebuild log..."
    TEST_FAILURE_DETAILS=$(grep -E '(✘ Test .*failed|✘ Test .*recorded an issue)' "$SCAN_LOG" | head -30)
  fi

  # Extract meaningful error lines for Slack (error patterns + tail, max 1500 chars)
  ERROR_SHORT=$(grep -inE '(error:|failure|failed|✗|fatal|cannot find|undefined)' "$BUILD_LOG" | tail -15 | head -c 1500)
  # Append test failure names to Slack summary
  if [ -n "$TEST_FAILURE_DETAILS" ]; then
    ERROR_SHORT="${ERROR_SHORT}

--- Failed Tests ---
$(echo "$TEST_FAILURE_DETAILS" | head -c 1000)"
  fi

  # Claude CLI analysis (non-blocking)
  # Requires ANTHROPIC_API_KEY in .env for daemon context
  CLAUDE_ANALYSIS=""
  ANTHROPIC_API_KEY=$(grep '^ANTHROPIC_API_KEY=' "$ENV_FILE" 2>/dev/null | cut -d'=' -f2-)
  export ANTHROPIC_API_KEY
  if command -v claude &> /dev/null && [ -n "$ANTHROPIC_API_KEY" ]; then
    log "Running Claude analysis on build failure..."

    # Extract meaningful error lines: grep for error/failure patterns + last 30 lines for context
    ERROR_LINES=$(grep -inE '(error:|failure|failed|✗|fatal|undefined|cannot find)' "$BUILD_LOG" | tail -30)
    ERROR_TAIL=$(tail -30 "$BUILD_LOG")
    ERROR_FOR_CLAUDE="${ERROR_LINES}

--- Last 30 lines ---
${ERROR_TAIL}"

    # Append detailed test failures for Claude analysis
    if [ -n "$TEST_FAILURE_DETAILS" ]; then
      ERROR_FOR_CLAUDE="${ERROR_FOR_CLAUDE}

--- Failed Tests (from xcresult) ---
${TEST_FAILURE_DETAILS}"
    fi

    # ── OpenTelemetry: start Collector before Claude, stop after ─────────
    # Collector runs only during Claude analysis to avoid idle Docker container.
    OTEL_COLLECTOR_CONFIG="$REPO_DIR/scripts/otel-collector-config.yaml"
    ADC_PATH="$HOME/.config/gcloud/application_default_credentials.json"
    OTEL_STARTED=false
    if [ -f "$OTEL_COLLECTOR_CONFIG" ] && [ -f "$ADC_PATH" ]; then
      docker rm -f otel-collector 2>/dev/null
      docker run -d --name otel-collector \
        -p 4317:4317 -p 4318:4318 \
        -v "$OTEL_COLLECTOR_CONFIG":/etc/otelcol-contrib/config.yaml \
        -v "$ADC_PATH":/etc/gcloud/adc.json \
        -e GOOGLE_APPLICATION_CREDENTIALS=/etc/gcloud/adc.json \
        otel/opentelemetry-collector-contrib:latest >/dev/null 2>&1
      sleep 2
      if docker ps --filter name=otel-collector --format '{{.Names}}' | grep -q otel-collector; then
        OTEL_STARTED=true
        log "OTel Collector started for telemetry export"
      else
        log "Warning: OTel Collector failed to start — telemetry will be lost"
      fi
    else
      log "Warning: OTel Collector config or ADC not found — skipping telemetry"
    fi

    export CLAUDE_CODE_ENABLE_TELEMETRY=1
    export OTEL_METRICS_EXPORTER=otlp
    export OTEL_LOGS_EXPORTER=otlp
    export OTEL_EXPORTER_OTLP_PROTOCOL=grpc
    export OTEL_EXPORTER_OTLP_ENDPOINT="http://localhost:4317"
    export OTEL_METRIC_EXPORT_INTERVAL=10000   # flush metrics every 10s
    export OTEL_LOGS_EXPORT_INTERVAL=5000      # flush logs every 5s

    # Load project context from CLAUDE.md (lightweight alternative to --add-dir)
    PROJECT_CONTEXT=""
    CLAUDE_MD="$REPO_DIR/CLAUDE.md"
    [ -f "$CLAUDE_MD" ] && PROJECT_CONTEXT=$(cat "$CLAUDE_MD")

    # macOS doesn't have GNU timeout — use background process + temp file
    CLAUDE_TMP=$(mktemp /tmp/claude-analysis-XXXXXX.txt)
    claude --print --bare \
      "아래는 iOS dev/build 빌드 에러 로그입니다. 프로젝트 맥락과 에러 로그를 참고하여 실패 원인을 진단하고 수정 방향을 제안해주세요. 한국어로, 간결하게 3-5줄로 답변하세요.

--- 프로젝트 맥락 (CLAUDE.md) ---
${PROJECT_CONTEXT}

--- 에러 로그 ---
${ERROR_FOR_CLAUDE}" > "$CLAUDE_TMP" 2>/dev/null &
    CLAUDE_PID=$!
    CLAUDE_TIMEOUT=600
    for i in $(seq 1 $CLAUDE_TIMEOUT); do
      kill -0 "$CLAUDE_PID" 2>/dev/null || break
      sleep 1
    done
    if kill -0 "$CLAUDE_PID" 2>/dev/null; then
      kill "$CLAUDE_PID" 2>/dev/null
      wait "$CLAUDE_PID" 2>/dev/null
      log "Claude analysis timed out (${CLAUDE_TIMEOUT}s)"
    fi
    CLAUDE_ANALYSIS=$(cat "$CLAUDE_TMP" 2>/dev/null)
    rm -f "$CLAUDE_TMP"
    if [ -z "$CLAUDE_ANALYSIS" ]; then
      CLAUDE_ANALYSIS="Claude 분석 타임아웃 또는 실패"
    fi
    log "Claude analysis complete"

    # ── Stop OTel Collector (flush + remove) ──────────────────────────────
    if [ "$OTEL_STARTED" = true ]; then
      sleep 3  # allow OTel SDK to flush before stopping
      docker rm -f otel-collector >/dev/null 2>&1
      log "OTel Collector stopped"
    fi
  elif command -v claude &> /dev/null; then
    CLAUDE_ANALYSIS="ANTHROPIC_API_KEY가 .env에 없음 — Claude 분석 스킵"
  else
    CLAUDE_ANALYSIS="claude CLI를 찾을 수 없음 (PATH 확인 필요)"
  fi

  send_slack ":x: *dev/build 빌드 실패*
• 커밋: \`${COMMIT_SHORT}\` — ${COMMIT_MSG}
• 작성자: ${COMMIT_AUTHOR}
• 소요 시간: ${DURATION_FMT}
• 에러 로그 (마지막 20줄):
\`\`\`${ERROR_SHORT}\`\`\`

:mag: *Claude 분석:*
${CLAUDE_ANALYSIS}"
fi

# Clean up build output log
rm -f "$BUILD_LOG"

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

#!/bin/bash
set -euo pipefail

: "${SRCROOT:?SRCROOT is required}"
: "${DERIVED_FILE_DIR:?DERIVED_FILE_DIR is required}"
swiftc_path="$(xcrun --find swiftc)"
host_lib="$(cd "$(dirname "$swiftc_path")/../lib/swift/host" && pwd -P)"
checker="$SRCROOT/scripts/check-habit-identifiers.swift"
scheduler="$SRCROOT/Parentodo/Sources/Models/DailyHabitScheduler.swift"
binary="$DERIVED_FILE_DIR/check-habit-identifiers"
mkdir -p "$DERIVED_FILE_DIR"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" "$swiftc_path" -I "$host_lib" -L "$host_lib" -Xlinker -rpath -Xlinker "$host_lib" "$checker" -o "$binary"
"$binary" "$scheduler" \
  "$SRCROOT/Parentodo/Sources/App/RescheduleCoordinator+Reconciliation.swift" \
  "$SRCROOT/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift" \
  "$SRCROOT/Parentodo/Sources/Models/NotificationDescriptor.swift" \
  "$SRCROOT/Parentodo/Sources/Models/BriefingScheduler+Descriptors.swift" \
  "$SRCROOT/Parentodo/Sources/Models"

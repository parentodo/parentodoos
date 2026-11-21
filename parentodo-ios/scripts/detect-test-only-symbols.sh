#!/usr/bin/env python3
"""
detect-test-only-symbols.sh
Detects types in Sources/Models/, Sources/App/ and Sources/ViewModels/ that are ONLY referenced
from Tests/ but have ZERO references from other Sources/ files.
"""

import os
import re
import sys

SOURCES_DIR = sys.argv[1] if len(sys.argv) > 1 else "Parentodo/Sources"
TESTS_DIR = sys.argv[2] if len(sys.argv) > 2 else "ParentodoTests"
CHECK_LAYERS = ["Models", "App", "ViewModels"]
ERRORS = 0

DECL_PATTERN = re.compile(
    r'^\s*(?:public\s+|internal\s+|@Observable\s+|@MainActor\s+)*'
    r'(?:final\s+)?'
    r'(?:enum|struct|class)\s+([A-Z][A-Za-z0-9_]+)',
)
SKIP_LINE = re.compile(r'^\s*(?:private|fileprivate|protocol)\b')

EXCEPTIONS = {
    "MockNotificationCenter",
    "LiveNotificationCenter",
    "FamilyRole",
    "ParentodoUser",
    "BriefingDisplayConfig",
    "BriefingWindowConfig",
    "DescriptorKind",
    "PromotionResult",
    "NotificationIdentifier",
    # Internal constants used within NotificationDelegate.swift (same-file refs only)
    "NotificationAction",
    "NotificationCategory",
    "NotificationUserInfoKey",
    # Registered in ParentodoApp but no cross-file type reference
    "BackgroundTaskRegistrar",
    # Voice capture parses with the on-device model; the phrase parser is kept for its unit tests.
    "FuzzyTodoPhraseError",
}

# ViewModels joined CHECK_LAYERS after these three were found dead. Each is a ratchet entry: the check fails
# when one of them is used from Sources/ or deleted (remove it here), and when a new ViewModel type joins them.
KNOWN_TEST_ONLY = {
    "HomeViewModel": "no screen constructs it; only HomeViewModelTests do. Delete it with its tests.",
    "StatusViewModel": "no screen constructs it; only its tests do. Delete it with its tests.",
    "EmailFlowState": "nested in LoginViewModel and read only inside that file; same-file use, kept as private state.",
}

symbols = {}

for layer in CHECK_LAYERS:
    layer_dir = os.path.join(SOURCES_DIR, layer)
    if not os.path.isdir(layer_dir):
        continue
    for root, _, files in os.walk(layer_dir):
        for fname in files:
            if not fname.endswith(".swift"):
                continue
            path = os.path.join(root, fname)
            with open(path) as f:
                for line in f:
                    if SKIP_LINE.search(line):
                        continue
                    m = DECL_PATTERN.search(line)
                    # Siri invokes intent types through exported metadata, not source call sites.
                    if m and re.search(r':[^{}]*\b(?:AppIntent|ToolIntent)\b', line):
                        continue
                    if m and m.group(1) not in EXCEPTIONS:
                        symbols[m.group(1)] = path


def count_refs(symbol, search_dir, exclude_file=None):
    pattern = re.compile(r'\b' + re.escape(symbol) + r'\b')
    count = 0
    for root, _, files in os.walk(search_dir):
        for fname in files:
            if not fname.endswith(".swift"):
                continue
            path = os.path.join(root, fname)
            if path == exclude_file:
                continue
            with open(path) as f:
                for line in f:
                    if line.lstrip().startswith("//"):
                        continue
                    if pattern.search(line):
                        count += 1
    return count


for symbol, defining_file in sorted(symbols.items()):
    prod_refs = count_refs(symbol, SOURCES_DIR, exclude_file=defining_file)
    test_refs = count_refs(symbol, TESTS_DIR)

    if symbol in KNOWN_TEST_ONLY:
        if not (prod_refs == 0 and test_refs > 0):
            print("[ARCH:TEST_ONLY_SYMBOL] %s is no longer test-only" % symbol)
            print("  Fix: Remove it from KNOWN_TEST_ONLY in scripts/detect-test-only-symbols.sh.")
            print()
            ERRORS += 1
        continue

    if prod_refs == 0 and test_refs > 0:
        print("[ARCH:TEST_ONLY_SYMBOL] %s" % symbol)
        print("  Defined: %s" % defining_file)
        print("  Sources/ refs: 0  |  Tests/ refs: %d" % test_refs)
        print("  Fix: Add a call site in Sources/ or remove it.")
        print()
        ERRORS += 1

for symbol in sorted(KNOWN_TEST_ONLY):
    if symbol not in symbols and os.path.isdir(os.path.join(SOURCES_DIR, "ViewModels")):
        print("[ARCH:TEST_ONLY_SYMBOL] %s no longer exists" % symbol)
        print("  Fix: Remove it from KNOWN_TEST_ONLY in scripts/detect-test-only-symbols.sh.")
        print()
        ERRORS += 1

if ERRORS > 0:
    print("Found %d test-only symbol(s) in Models/, App/ and ViewModels/." % ERRORS)
    sys.exit(1)
else:
    print("No test-only symbols in Models/, App/ or ViewModels/.")
    sys.exit(0)

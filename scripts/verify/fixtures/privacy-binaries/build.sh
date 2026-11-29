#!/bin/bash
# Rebuilds the Mach-O fixtures of privacy-product.test.js. Each one carries one kind of evidence of CoreLocation or
# AppTrackingTransparency, so a test fails when the built-product check ignores that kind. The Swift ones need Xcode.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cc() { clang -mmacosx-version-min=12.0 -Os -Wl,-x "$@"; }
printf 'int main(void) { return 0; }\n' > "$work/main.c"
printf 'int fixture(void) { return 0; }\n' > "$work/lib.c"
printf '#include <dlfcn.h>\nvoid *fixture(void) { return dlopen("/System/Library/Frameworks/CoreLocation.framework/CoreLocation", RTLD_LAZY); }\n' > "$work/dlopen.c"
printf 'extern char OBJC_CLASS_$_CLLocationManager;\nvoid *fixture(void) { return &OBJC_CLASS_$_CLLocationManager; }\n' > "$work/class.c"
printf 'extern char OBJC_CLASS_$_ATTrackingManager;\nvoid *fixture(void) { return &OBJC_CLASS_$_ATTrackingManager; }\n' > "$work/att.c"
cc -arch arm64 -o clean "$work/main.c"
cc -arch arm64 -dynamiclib -o loc-link.dylib "$work/lib.c" -Wl,-needed_framework,CoreLocation
cc -arch arm64 -arch x86_64 -dynamiclib -o fat-loc-link.dylib "$work/lib.c" -Wl,-needed_framework,CoreLocation
cc -arch arm64 -dynamiclib -o loc-class.dylib "$work/class.c" -Wl,-undefined,dynamic_lookup
cc -arch arm64 -dynamiclib -o loc-dlopen.dylib "$work/dlopen.c"
cc -arch arm64 -dynamiclib -o att-link.dylib "$work/att.c" -framework AppTrackingTransparency
printf 'import AppIntents\nprint(1)\n' > "$work/autolink.swift"
printf 'import CoreLocation\nlet manager = CLLocationManager()\nprint(manager)\n' > "$work/manager.swift"
swift() { xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios26.0-simulator -Osize "$@"; }
swift -o swift-autolink "$work/autolink.swift"
swift -o swift-cllocationmanager "$work/manager.swift"

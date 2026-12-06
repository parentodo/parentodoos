#!/bin/bash
# Rebuilds the Mach-O fixtures of privacy-product.test.js. Each one carries one kind of evidence of CoreLocation, MapKit,
# AppTrackingTransparency, AdSupport or an IP-location service, so a test fails when the built-product check ignores that kind. The Swift ones need Xcode.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"; completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
cc() { clang -mmacosx-version-min=12.0 -Os -Wl,-x "$@"; }
printf 'int main(void) { return 0; }\n' > "$work/main.c"
printf 'int fixture(void) { return 0; }\n' > "$work/lib.c"
printf '#include <dlfcn.h>\nvoid *fixture(void) { return dlopen("/System/Library/Frameworks/CoreLocation.framework/CoreLocation", RTLD_LAZY); }\n' > "$work/dlopen.c"
printf 'extern char OBJC_CLASS_$_CLLocationManager;\nvoid *fixture(void) { return &OBJC_CLASS_$_CLLocationManager; }\n' > "$work/class.c"
printf 'extern char OBJC_CLASS_$_ATTrackingManager;\nvoid *fixture(void) { return &OBJC_CLASS_$_ATTrackingManager; }\n' > "$work/att.c"
printf 'extern char OBJC_CLASS_$_ASIdentifierManager;\nvoid *fixture(void) { return &OBJC_CLASS_$_ASIdentifierManager; }\n' > "$work/ads.c"
printf 'const char *fixture(void) { return "https://free.freeipapi.com/api/json"; }\n' > "$work/ip.c"
printf '#include <dlfcn.h>\nvoid *fixture(void) { return dlopen("/System/Library/Frameworks/MapKit.framework/MapKit", RTLD_LAZY); }\n' > "$work/mk-dlopen.c"
printf '#include <dlfcn.h>\nvoid *fixture(void) { return dlopen("/System/Library/Frameworks/AdSupport.framework/AdSupport", RTLD_LAZY); }\n' > "$work/ads-dlopen.c"
cc -arch arm64 -o clean "$work/main.c"
cc -arch arm64 -dynamiclib -o loc-link.dylib "$work/lib.c" -Wl,-needed_framework,CoreLocation
cc -arch arm64 -arch x86_64 -dynamiclib -o fat-loc-link.dylib "$work/lib.c" -Wl,-needed_framework,CoreLocation
cc -arch arm64 -dynamiclib -o loc-class.dylib "$work/class.c" -Wl,-undefined,dynamic_lookup
cc -arch arm64 -dynamiclib -o loc-dlopen.dylib "$work/dlopen.c"
cc -arch arm64 -dynamiclib -o att-link.dylib "$work/att.c" -framework AppTrackingTransparency
cc -arch arm64 -dynamiclib -o adsupport-link.dylib "$work/ads.c" -framework AdSupport
cc -arch arm64 -dynamiclib -o mapkit-link.dylib "$work/lib.c" -Wl,-needed_framework,MapKit
cc -arch arm64 -dynamiclib -o ip-endpoint.dylib "$work/ip.c"
cc -arch arm64 -dynamiclib -o mk-dlopen.dylib "$work/mk-dlopen.c"
cc -arch arm64 -dynamiclib -o ads-dlopen.dylib "$work/ads-dlopen.c"
printf 'import AppIntents\nprint(1)\n' > "$work/autolink.swift"
printf 'import CoreLocation\nlet manager = CLLocationManager()\nprint(manager)\n' > "$work/manager.swift"
swift() { xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios26.0-simulator -Osize "$@"; }
swift -o swift-autolink "$work/autolink.swift"
swift -o swift-cllocationmanager "$work/manager.swift"
completed=true

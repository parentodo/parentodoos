#!/usr/bin/env bash
# =============================================================================
# Parentodo iOS — Architecture Enforcement Script
# =============================================================================
#
# Runs as an Xcode Build Phase (pre-build) via project.yml.
# Fails the build with AI-actionable error messages on layer boundary violations.
#
# ARCHITECTURE LAYERS AND ALLOWED IMPORTS:
#
#   Sources/Models/        → Foundation only. NO SwiftUI, UIKit, Firebase.
#   Sources/Repositories/  → Foundation + FirebaseFirestore. NO SwiftUI, UIKit.
#   Sources/ViewModels/    → Foundation + Observation. NO SwiftUI, UIKit, Firebase.
#   Sources/Views/         → SwiftUI + Foundation. NO Firebase direct imports.
#   Sources/Navigation/    → SwiftUI + Foundation. NO Firebase.
#   Sources/App/           → Anything (entry point / DI root).
#
# DEPENDENCY FLOW (one direction only):
#   Views → ViewModels → Repositories → Firebase SDK
#               ↑
#           Models (shared domain types)
#
# Usage (called automatically by Xcode build phase):
#   check-architecture.sh <sources_dir>
#   Example: check-architecture.sh "${SRCROOT}/Parentodo/Sources"
# =============================================================================

set -uo pipefail

SOURCES_DIR="${1:-$(dirname "$0")/../Parentodo/Sources}"
VIOLATION_COUNT=0

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

arch_error() {
    local file="$1"
    local line="$2"
    local rule="$3"
    local violation="$4"
    local fix="$5"

    # Xcode-compatible format: "error: file:line: message"
    echo "${file}:${line}: error: [ARCH:${rule}] ${violation}"
    echo "${file}:${line}: note: [ARCH:${rule}] Fix → ${fix}"
    VIOLATION_COUNT=$((VIOLATION_COUNT + 1))
}

# Check that Swift files in <layer_subdir> do NOT contain lines matching <import_pattern>.
# Usage: check_no_import <layer_subdir> <rule_id> <import_pattern> <violation_msg> <fix_msg>
check_no_import() {
    local layer_subdir="$1"
    local rule="$2"
    local import_pattern="$3"
    local violation_msg="$4"
    local fix_msg="$5"

    local dir="${SOURCES_DIR}/${layer_subdir}"
    [ ! -d "$dir" ] && return 0

    while IFS= read -r swift_file; do
        while IFS=: read -r line_num _; do
            arch_error "$swift_file" "$line_num" "$rule" \
                "$violation_msg" \
                "$fix_msg"
        done < <(grep -n "import.*${import_pattern}" "$swift_file" 2>/dev/null || true)
    done < <(find "$dir" -name "*.swift" 2>/dev/null)
}

# Check that all Swift files in <layer_subdir> are named *<required_suffix>.swift.
# Pass exception filenames as remaining arguments.
# Usage: check_naming <layer_subdir> <required_suffix> <rule_id> [exception1] [exception2] ...
check_naming() {
    local layer_subdir="$1"
    local required_suffix="$2"
    local rule="$3"
    shift 3
    local exceptions=("$@")

    local dir="${SOURCES_DIR}/${layer_subdir}"
    [ ! -d "$dir" ] && return 0

    while IFS= read -r swift_file; do
        local filename
        filename=$(basename "$swift_file")

        local is_exception=false
        for exc in "${exceptions[@]:-}"; do
            [[ "$filename" == "$exc" ]] && is_exception=true && break
        done
        $is_exception && continue

        if [[ "$filename" != *"${required_suffix}.swift" ]]; then
            local stem="${filename%.swift}"
            arch_error "$swift_file" "1" "$rule" \
                "File '${filename}' in ${layer_subdir}/ must end with '${required_suffix}.swift'" \
                "Rename to '${stem}${required_suffix}.swift'. If this file belongs in a different layer, move it to the correct directory (Models/, Views/, etc.)."
        fi
    done < <(find "$dir" -name "*.swift" 2>/dev/null)
}

# =============================================================================
# RULE 1: Views must not import Firebase directly
#
# Rationale: Views should only know about ViewModels. Firebase is an
# implementation detail of the Repositories layer. Direct Firebase usage in
# Views bypasses the ViewModel/Repository layers and makes views untestable.
# =============================================================================
check_no_import "Views" \
    "VIEW_NO_FIREBASE" \
    "Firebase" \
    "Views/ layer imports Firebase directly. Views must not know about Firebase." \
    "Remove the Firebase import from this View. \
Views get data exclusively through ViewModels (which are injected). \
Steps: (1) Create a ViewModel in Sources/ViewModels/ that calls a Repository. \
(2) Create a Repository in Sources/Repositories/ that uses FirebaseFirestore. \
(3) Inject the ViewModel into this View via @Environment or initializer."

# =============================================================================
# RULE 2: ViewModels must not import SwiftUI or UIKit
#
# Rationale: ViewModels must be testable in isolation without a UI context.
# Importing SwiftUI/UIKit creates coupling to the presentation layer,
# making ViewModels impossible to test in unit tests.
# =============================================================================
check_no_import "ViewModels" \
    "VIEWMODEL_NO_SWIFTUI" \
    "SwiftUI" \
    "ViewModels/ must not import SwiftUI. ViewModels are UI-framework independent." \
    "Remove 'import SwiftUI'. Use Foundation-only types: \
String (not Text/LocalizedStringKey), Bool (not Toggle), URL (not Image), \
Double/CGFloat (not GeometryProxy). Convert SwiftUI types in the View layer, not here."

check_no_import "ViewModels" \
    "VIEWMODEL_NO_UIKIT" \
    "UIKit" \
    "ViewModels/ must not import UIKit." \
    "Remove 'import UIKit'. Use Foundation-only types. \
If UIImage is needed, store as Data and convert to UIImage/Image in the View."

# =============================================================================
# RULE 3: ViewModels must not import Firebase directly
#
# Rationale: ViewModels orchestrate business logic by calling Repositories
# (via protocols). They should never call Firebase SDK directly — that
# breaks the Repository abstraction and makes ViewModels untestable.
# =============================================================================
check_no_import "ViewModels" \
    "VIEWMODEL_NO_FIREBASE" \
    "Firebase" \
    "ViewModels/ must not import Firebase. ViewModels call Repositories, not Firebase directly." \
    "Remove the Firebase import. \
(1) Define a Repository protocol in Sources/Repositories/ (e.g., TodoRepositoryProtocol). \
(2) Implement it with FirebaseFirestore in a concrete class (e.g., FirestoreTodoRepository). \
(3) Inject the protocol into the ViewModel via init(repository: TodoRepositoryProtocol). \
This allows unit testing with a mock repository."

# =============================================================================
# RULE 4: Models must not import SwiftUI, UIKit, or Firebase
#
# Rationale: Models are pure domain value types. They have zero dependencies
# on UI frameworks or backend SDKs. This makes them universally reusable,
# serializable, and trivially testable.
# =============================================================================
check_no_import "Models" \
    "MODEL_NO_SWIFTUI" \
    "SwiftUI" \
    "Models/ must not import SwiftUI. Models are pure domain objects (Foundation only)." \
    "Remove 'import SwiftUI'. \
Represent colors as String (hex code) or enum, images as URL or Data. \
Convert to SwiftUI Color/Image in the View layer."

check_no_import "Models" \
    "MODEL_NO_UIKIT" \
    "UIKit" \
    "Models/ must not import UIKit." \
    "Remove 'import UIKit'. \
Use Foundation types: URL, Data, String. Convert to UIKit types at the boundary (View or Repository layer)."

check_no_import "Models" \
    "MODEL_NO_FIREBASE" \
    "Firebase" \
    "Models/ must not import Firebase. Models are pure domain objects with no backend dependency." \
    "Remove the Firebase import. \
If you need Firestore-specific types (Timestamp, GeoPoint, DocumentID), \
create a DTO (Data Transfer Object) in Sources/Repositories/ that maps between \
the Firestore types and your clean domain Model."

# =============================================================================
# RULE 5: Repositories must not import SwiftUI or UIKit
#
# Rationale: Repositories handle data access only. They take and return
# Foundation/domain types. UI framework imports indicate accidental coupling
# to the presentation layer.
# =============================================================================
check_no_import "Repositories" \
    "REPOSITORY_NO_SWIFTUI" \
    "SwiftUI" \
    "Repositories/ must not import SwiftUI. Repositories handle data access only." \
    "Remove 'import SwiftUI'. Use Foundation types in Repository interfaces. \
If a caller passes a SwiftUI type, require the caller to convert it to Foundation first."

check_no_import "Repositories" \
    "REPOSITORY_NO_UIKIT" \
    "UIKit" \
    "Repositories/ must not import UIKit." \
    "Remove 'import UIKit'. Use Data or URL instead of UIImage in Repository interfaces."

# =============================================================================
# RULE 6: Navigation layer must not import Firebase
#
# Rationale: Navigation (AppState, routing) is a UI concern. It should not
# know about the data layer. Auth state should be observed via a ViewModel,
# not by reading Firebase Auth directly in navigation code.
# =============================================================================
check_no_import "Navigation" \
    "NAVIGATION_NO_FIREBASE" \
    "Firebase" \
    "Navigation/ must not import Firebase. Auth state belongs in a ViewModel." \
    "Remove the Firebase import from Navigation. \
Create an AuthViewModel in Sources/ViewModels/ that wraps Firebase Auth state. \
Observe the AuthViewModel from AppState or RootView."

# =============================================================================
# RULE 7: Naming conventions
#
# Rationale: Deterministic naming lets every developer (and AI) know exactly
# which file to look in and what layer it belongs to, without reading the code.
# =============================================================================
check_naming "ViewModels" "ViewModel" "VIEWMODEL_NAMING"
check_naming "Repositories" "Repository" "REPOSITORY_NAMING"

# =============================================================================
# RULE 8: Every ViewModel must use @Observable
#
# Rationale: This project uses Swift Observation (@Observable), not Combine's
# ObservableObject. A ViewModel file that lacks @Observable is either using
# the wrong pattern or is not actually a ViewModel.
# This rule directly verifies the MVVM contract: ViewModels ARE @Observable.
# =============================================================================
check_must_contain() {
    local layer_subdir="$1"
    local rule="$2"
    local required_pattern="$3"
    local violation_msg="$4"
    local fix_msg="$5"

    local dir="${SOURCES_DIR}/${layer_subdir}"
    [ ! -d "$dir" ] && return 0

    while IFS= read -r swift_file; do
        if ! grep -q "$required_pattern" "$swift_file" 2>/dev/null; then
            arch_error "$swift_file" "1" "$rule" \
                "$violation_msg" \
                "$fix_msg"
        fi
    done < <(find "$dir" -name "*.swift" 2>/dev/null)
}

check_must_contain "ViewModels" \
    "VIEWMODEL_MUST_USE_OBSERVABLE" \
    "@Observable" \
    "ViewModel file does not contain '@Observable'. Every ViewModel must be an @Observable class." \
    "Add '@Observable' before the class declaration:
  @Observable
  final class FooViewModel {
      var someState: String = \"\"
  }
  Do NOT use 'class Foo: ObservableObject' — that is the old Combine pattern."

# =============================================================================
# RULE 9: ViewModel files must not define SwiftUI Views
#
# Rationale: A ViewModel file containing 'var body: some View' means a View
# has been placed in the wrong layer. ViewModels are UI-independent.
# This catches the common mistake of naming a file *ViewModel.swift but
# actually putting a View struct inside it.
# =============================================================================
check_no_pattern() {
    local layer_subdir="$1"
    local rule="$2"
    local forbidden_pattern="$3"
    local violation_msg="$4"
    local fix_msg="$5"

    local dir="${SOURCES_DIR}/${layer_subdir}"
    [ ! -d "$dir" ] && return 0

    while IFS= read -r swift_file; do
        while IFS=: read -r line_num _; do
            arch_error "$swift_file" "$line_num" "$rule" \
                "$violation_msg" \
                "$fix_msg"
        done < <(grep -n "$forbidden_pattern" "$swift_file" 2>/dev/null || true)
    done < <(find "$dir" -name "*.swift" 2>/dev/null)
}

check_no_pattern "ViewModels" \
    "VIEWMODEL_NO_VIEW_BODY" \
    "var body: some View" \
    "ViewModel file contains 'var body: some View'. ViewModels must not define SwiftUI Views." \
    "Move the View struct to Sources/Views/ in a file named *View.swift.
  A ViewModel is an @Observable class with state and logic — it has NO 'var body'."

# =============================================================================
# RULE 10: SwiftUI Views must be structs, not classes
#
# Rationale: SwiftUI Views must be value types (structs) for correctness.
# A 'class ... : View' breaks SwiftUI's diffing algorithm and causes
# subtle identity and memory bugs. This enforces the fundamental SwiftUI contract.
# =============================================================================
check_no_pattern "Views" \
    "VIEW_MUST_BE_STRUCT" \
    "class[[:space:]]\+[A-Za-z][A-Za-z0-9]*[[:space:]]*:.*View[^M]" \
    "A View is defined as a class. SwiftUI Views must always be struct, not class." \
    "Change 'class FooView: View' to 'struct FooView: View'.
  Reason: SwiftUI's identity tracking and diffing depend on Views being value types.
  Class-based Views break animations, state management, and memory semantics."

# =============================================================================
# SUMMARY
# =============================================================================
echo ""
if [ "$VIOLATION_COUNT" -gt 0 ]; then
    echo "error: [Architecture] ❌ ${VIOLATION_COUNT} architecture violation(s). Fix all [ARCH:*] errors above before building."
    echo "error: [Architecture] Dependency flow: Views → ViewModels → Repositories → Firebase"
    echo "error: [Architecture] Reference: parentodo-ios/CLAUDE.md (Architecture section)"
    exit 1
fi

# test 2
echo "note: [Architecture] ✅ All architecture rules passed (0 violations)."
exit 0

import SwiftUI
@testable import Parentodo

// Each "Example:" line of a custom rule message in parentodo-ios/.swiftlint.yml, compiled by
// this target so a fix text that no longer compiles breaks the build.
// scripts/verify/swiftlint-rules.test.js fails when a message and this file disagree.
enum LintFixExamples {
    static func logging() {
        CrashLogger.debugLog("[Home] reload finished")
        CrashLogger.log("[Home] reload finished")
    }

    static func delay() async {
        try? await Task.sleep(for: .milliseconds(700))
    }

    struct Screen: View {
        let title: String
        let toastID: Int
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            VStack {
                Text(title).dsText(.titleSection, ink: .body)
                Image(systemName: "xmark")
                    .foregroundStyle(DSColor.iconPrimary)
                if dynamicTypeSize.isAccessibilitySize {
                    Text(title)
                        .foregroundStyle(DSColor.inkSecondary)
                        .padding(.horizontal, DSSpacing.space24)
                        .opacity(DSOpacity.disabled)
                }
            }
            .task(id: toastID) { try? await Task.sleep(for: .seconds(2)) }
        }
    }
}

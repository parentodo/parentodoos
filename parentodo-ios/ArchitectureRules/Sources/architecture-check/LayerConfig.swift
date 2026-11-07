// =============================================================================
// LayerConfig.swift — Parentodo Architecture Layer Definitions
// =============================================================================
//
// Entry point for the layer tables. LayerRule.swift defines the rule schema, this
// file fixes the order every file is checked in, and the layer tables themselves
// live in LayerConfig+Presentation.swift and LayerConfig+Data.swift.
//
// ARCHITECTURE:
//   Views → ViewModels → Repositories → Firebase
//                 ↑
//   Models (domain types) / Store (observable app state)
// =============================================================================

struct LayerConfig {
    let name: String
    let subdirectory: String  // Relative to Sources/
    let rules: [LayerRule]
}

// MARK: - Parentodo Layer Definitions

extension LayerConfig {
    static let all: [LayerConfig] = [appSources, views, viewModels, models, store, repositories, designSystem]

    /// Applies source-wide rules to every file below Parentodo/Sources/, including
    /// directories that do not have a layer-specific architecture configuration.
    static let appSources = LayerConfig(
        name: "Sources",
        subdirectory: "",
        rules: [
            .forbidSwiftLintSuppression(
                ruleID: "SOURCE_NO_SWIFTLINT_SUPPRESSION",
                message: "SwiftLint suppression directives are forbidden in app Sources.",
                fix: "Remove the swiftlint:disable, swiftlint:enable, swiftlint:disable:this, or swiftlint:disable:next comment. Fix the reported code or make the architecture rule more precise instead."
            )
        ]
    )
}

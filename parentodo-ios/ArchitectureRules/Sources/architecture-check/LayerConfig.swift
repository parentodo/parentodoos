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
}

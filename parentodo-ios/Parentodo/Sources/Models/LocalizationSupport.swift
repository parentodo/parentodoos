import Foundation

// MARK: - AppStrings

/// Runtime access to app-chrome strings stored in Localizable.xcstrings.
/// The key stays stable for Figma/code handoff; the default value keeps previews
/// and partially migrated builds readable if a catalog entry is missing.
enum AppStrings {
    static func localized(_ table: String, _ key: String, defaultValue: String) -> String {
        NSLocalizedString(key, tableName: table, bundle: .main, value: defaultValue, comment: "")
    }

    static func home(_ key: String, defaultValue: String) -> String {
        localized("Home", key, defaultValue: defaultValue)
    }

    static func onboarding(_ key: String, defaultValue: String) -> String {
        localized("Onboarding", key, defaultValue: defaultValue)
    }

    static func settings(_ key: String, defaultValue: String) -> String {
        localized("Settings", key, defaultValue: defaultValue)
    }

    static func guides(_ key: String, defaultValue: String) -> String {
        localized("Guides", key, defaultValue: defaultValue)
    }

    static func todos(_ key: String, defaultValue: String) -> String {
        localized("Todos", key, defaultValue: defaultValue)
    }

    static func auth(_ key: String, defaultValue: String) -> String {
        localized("Auth", key, defaultValue: defaultValue)
    }

    static func family(_ key: String, defaultValue: String) -> String {
        localized("Family", key, defaultValue: defaultValue)
    }

    static func common(_ key: String, defaultValue: String) -> String {
        localized("Common", key, defaultValue: defaultValue)
    }

    static func format(
        _ table: String,
        _ key: String,
        defaultValue: String,
        _ arguments: CVarArg...
    ) -> String {
        String(
            format: localized(table, key, defaultValue: defaultValue),
            arguments: arguments
        )
    }
}

// MARK: - LocalizedTextResolver

/// Resolves display-only localized metadata using language-script-region,
/// language-script, language-region, language, English source, then legacy
/// scalar fallback.
enum LocalizedTextResolver {
    static let englishLanguageCode = "en"

    static func resolve(
        _ localizedValues: [String: String]?,
        fallback: String,
        locale: Locale = .current
    ) -> String {
        let candidates = localeCandidates(for: locale)
        for candidate in candidates {
            if let value = localizedValues?[candidate], !value.isEmpty {
                return value
            }
        }
        return fallback
    }

    static func localeCandidates(for locale: Locale) -> [String] {
        var candidates: [String] = []
        if let languageCode = locale.language.languageCode?.identifier, !languageCode.isEmpty {
            let scriptCode = locale.language.script?.identifier
            if let region = locale.region?.identifier, !region.isEmpty {
                if let scriptCode, !scriptCode.isEmpty {
                    candidates.append("\(languageCode)-\(scriptCode)-\(region)")
                }
                candidates.append("\(languageCode)-\(region)")
            }
            if let scriptCode, !scriptCode.isEmpty {
                candidates.append("\(languageCode)-\(scriptCode)")
            }
            candidates.append(languageCode)
        }
        candidates.append(englishLanguageCode)
        return candidates.uniqued()
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

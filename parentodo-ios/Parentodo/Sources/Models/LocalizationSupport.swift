import Foundation

// MARK: - AppStrings

/// Runtime access to app-chrome strings stored in Localizable.xcstrings.
/// The key stays stable for Figma/code handoff; the default value keeps previews
/// and partially migrated builds readable if a catalog entry is missing.
enum AppStrings {
    static func localized(_ key: String, defaultValue: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .main, value: defaultValue, comment: "")
    }

    static func format(
        _ key: String,
        defaultValue: String,
        _ arguments: CVarArg...
    ) -> String {
        String(
            format: localized(key, defaultValue: defaultValue),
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

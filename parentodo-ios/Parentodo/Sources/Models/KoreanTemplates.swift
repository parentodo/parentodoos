import Foundation

// MARK: - Template Types

/// School system metadata for anchor date calculation.
struct SchoolSystem: Codable, Equatable, Sendable {
    let entryMonth: Int       // e.g., 4 for Japan/Korea, 9 for US
    let entryDay: Int         // e.g., 1
    let birthYearOffset: Int  // birth_year + offset = entry year (e.g., 7 for Korean elementary)

    static let koreanElementary = Self(entryMonth: 3, entryDay: 1, birthYearOffset: 7)
}

/// A guide definition loaded from bundled JSON.
struct Guide: Identifiable, Codable, Sendable {
    let id: String
    let anchorType: AnchorType
    let schoolSystem: SchoolSystem?  // non-nil for school_entry_date anchors
    let title: String
    let subtitle: String
    let localizedTitle: [String: String]?
    let localizedSubtitle: [String: String]?
    let icon: String
    let items: [GuideItem]

    init(
        id: String,
        anchorType: AnchorType,
        schoolSystem: SchoolSystem?,
        title: String,
        subtitle: String,
        localizedTitle: [String: String]? = nil,
        localizedSubtitle: [String: String]? = nil,
        icon: String,
        items: [GuideItem]
    ) {
        self.id = id
        self.anchorType = anchorType
        self.schoolSystem = schoolSystem
        self.title = title
        self.subtitle = subtitle
        self.localizedTitle = localizedTitle
        self.localizedSubtitle = localizedSubtitle
        self.icon = icon
        self.items = items
    }

    var displayTitle: String {
        displayTitle(locale: .current)
    }

    var displaySubtitle: String {
        displaySubtitle(locale: .current)
    }

    func displayTitle(locale: Locale) -> String {
        LocalizedTextResolver.resolve(localizedTitle, fallback: title, locale: locale)
    }

    func displaySubtitle(locale: Locale) -> String {
        LocalizedTextResolver.resolve(localizedSubtitle, fallback: subtitle, locale: locale)
    }

    func isApplicable(to child: Child) -> Bool {
        switch anchorType {
        case .dueDate:
            return !child.isBorn
        case .birthDate, .schoolEntryDate:
            return child.isBorn
        case .weddingDate:
            return false
        }
    }
}

/// A single todo template within a set.
struct GuideItem: Identifiable, Codable, Sendable {
    let id: String
    let title: String
    let localizedTitle: [String: String]?
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let taskType: TaskType?  // nil for legacy items → classified as Track 1 (safety default)

    init(
        id: String,
        title: String,
        localizedTitle: [String: String]? = nil,
        scheduleRule: ScheduleRule,
        sortOrder: Int,
        taskType: TaskType?
    ) {
        self.id = id
        self.title = title
        self.localizedTitle = localizedTitle
        self.scheduleRule = scheduleRule
        self.sortOrder = sortOrder
        self.taskType = taskType
    }

    var displayTitle: String {
        displayTitle(locale: .current)
    }

    func displayTitle(locale: Locale) -> String {
        LocalizedTextResolver.resolve(localizedTitle, fallback: title, locale: locale)
    }
}

// MARK: - Guide Loader

enum GuideLoader {

    /// Known template file names (bundled flat in app root by XcodeGen)
    private static let templateFileNames = [
        "kr_birth_preparation",
        "kr_grade3_events",
        "jp_middle_school_1",
        "jp_high_school_2",
        "us_ca_baby_first_year",
        "us_ca_childcare_hunt",
        "us_ca_kindergarten_launch",
        "us_ca_summer_coverage",
        "us_ca_back_to_school",
        "us_tx_baby_first_year",
        "us_tx_childcare_hunt",
        "us_tx_kindergarten_launch",
        "us_tx_summer_coverage",
        "us_tx_back_to_school",
        "us_ny_baby_first_year",
        "us_ny_childcare_hunt",
        "us_ny_kindergarten_launch",
        "us_ny_summer_coverage",
        "us_ny_back_to_school",
        "us_ca_grade_8"
    ]

    /// Map ID prefix → region code (ISO 3166-1 alpha-2)
    static let prefixToRegion: [String: String] = [
        "kr": "KR",
        "jp": "JP",
        "us": "US"
    ]

    /// Region code for the current device locale
    static var currentRegion: String {
        Locale.current.region?.identifier ?? "US"
    }

    /// Load all guides from bundled JSON files, filtered by device locale.
    static func loadAll(region: String = currentRegion) -> [Guide] {
        let filtered = templateFileNames.filter { name in
            guard let prefix = name.split(separator: "_").first.map(String.init) else { return false }
            return prefixToRegion[prefix] == region
        }

        let files = filtered.compactMap { name in
            Bundle.main.url(forResource: name, withExtension: "json")
        }

        if files.isEmpty {
            CrashLogger.debugLog("[GuideLoader] No guides for region \(region)")
            return []
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        return files.compactMap { url in
            do {
                let data = try Data(contentsOf: url)
                return try decoder.decode(Guide.self, from: data)
            } catch {
                CrashLogger.debugLog("[GuideLoader] Failed to decode \(url.lastPathComponent): \(error)")
                return nil
            }
        }.sorted { $0.id < $1.id }
    }

    /// Load ALL guides regardless of locale (for testing/validation).
    static func loadAllUnfiltered() -> [Guide] {
        let files = templateFileNames.compactMap { name in
            Bundle.main.url(forResource: name, withExtension: "json")
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        return files.compactMap { url in
            do {
                let data = try Data(contentsOf: url)
                return try decoder.decode(Guide.self, from: data)
            } catch {
                CrashLogger.debugLog("[GuideLoader] Failed to decode \(url.lastPathComponent): \(error)")
                return nil
            }
        }.sorted { $0.id < $1.id }
    }

    /// Load a specific template by ID (ignores locale filter)
    static func load(id: String) -> Guide? {
        guard let url = Bundle.main.url(forResource: id, withExtension: "json") else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(Guide.self, from: Data(contentsOf: url))
    }

    /// Filter guides appropriate for a child based on born/pregnant status.
    static func setsForChild(isBorn: Bool, allSets: [Guide]? = nil) -> [Guide] {
        let sets = allSets ?? loadAll()
        return sets.filter { set in
            if isBorn {
                return set.anchorType == .birthDate || set.anchorType == .schoolEntryDate
            } else {
                return set.anchorType == .dueDate
            }
        }
    }
}

import SwiftUI

// MARK: - Sort Settings

struct SortSettingsView: View {
    @State private var selectedSortKey = SortOption.byTimeCategory.key
    private let sortOptions = SortOption.allCases

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(sortOptions, id: \.self) { option in
                    Button {
                        selectedSortKey = option.key
                    } label: {
                        DSListRow(option.localizedTitle, style: .setting) {
                            if option.key == selectedSortKey {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(DSColor.iconPrimary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.key == selectedSortKey ? .isSelected : [])
                    .accessibilityIdentifier(option.accessibilityID)
                }
            }
            .padding(.horizontal, DSSpacing.space24)
        }
        .background(DSColor.surfacePage)
        .navigationTitle(AppStrings.settings("settings.sort.title", defaultValue: "Sort Order"))
    }
}

private enum SortOption: CaseIterable, Hashable {
    case byTimeCategory
    case byAssignee
    case byLabel
    case byDateCreated

    var key: String {
        switch self {
        case .byTimeCategory:
            "settings.sort.by_time_category"
        case .byAssignee:
            "settings.sort.by_assignee"
        case .byLabel:
            "settings.sort.by_label"
        case .byDateCreated:
            "settings.sort.by_date_created"
        }
    }

    var defaultTitle: String {
        switch self {
        case .byTimeCategory:
            "By Time Category"
        case .byAssignee:
            "By Assignee"
        case .byLabel:
            "By Label"
        case .byDateCreated:
            "By Date Created"
        }
    }

    var localizedTitle: String {
        AppStrings.settings(key, defaultValue: defaultTitle)
    }

    var accessibilityID: String {
        switch self {
        case .byTimeCategory: "setting-sort-by-time-category"
        case .byAssignee: "setting-sort-by-assignee"
        case .byLabel: "setting-sort-by-label"
        case .byDateCreated: "setting-sort-by-date-created"
        }
    }
}

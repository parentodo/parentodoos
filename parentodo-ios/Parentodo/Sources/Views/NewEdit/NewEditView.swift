import SwiftUI

struct NewEditView: View {
    @Environment(FamilyDataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var selectedCategory: TimeCategory = .today
    @State private var selectedChildNames: Set<String> = []
    @State private var selectedOptions: Set<OptionChip> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 24) {
                        titleSection
                        dateTimeSection
                        labelSection
                        optionSection
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .background(Color.parentodoBg)

                DualBottomButtons(
                    backTitle: "Cancel",
                    nextTitle: "Save",
                    onBack: { dismiss() },
                    onNext: { dismiss() }
                )
            }
            .navigationTitle("New Todo")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Title Section

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: "Title")

            TextField("Enter", text: $title)
                .font(.system(size: 16))
                .foregroundColor(.primary)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                )
                .padding(.horizontal, 24)
        }
    }

    // MARK: - DateTime Section (chip pills)

    private var dateTimeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: "Date & Time")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TimeCategory.allCases) { category in
                        TimeCategoryChip(
                            category: category,
                            isSelected: selectedCategory == category
                        ) {
                            selectedCategory = category
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - Label Section (child avatar cards)

    private var labelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: "Label")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(store.childMembers) { member in
                        ChildAvatarCard(
                            member: member,
                            isSelected: selectedChildNames.contains(member.id)
                        ) {
                            if selectedChildNames.contains(member.id) {
                                selectedChildNames.remove(member.id)
                            } else {
                                selectedChildNames.insert(member.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - Option Section (icon + text chips)

    private var optionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: "Options")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(OptionChip.allCases) { option in
                        OptionChipButton(
                            option: option,
                            isSelected: selectedOptions.contains(option)
                        ) {
                            if selectedOptions.contains(option) {
                                selectedOptions.remove(option)
                            } else {
                                selectedOptions.insert(option)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }
}

// MARK: - Option Chip Model

enum OptionChip: String, CaseIterable, Identifiable {
    case memo = "Memo"
    case photo = "Photo"
    case repeatOption = "Repeat"
    case reminder = "Reminder"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .memo: return "note.text"
        case .photo: return "camera.fill"
        case .repeatOption: return "repeat"
        case .reminder: return "bell.fill"
        }
    }
}

// MARK: - Section Label

private struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 24)
    }
}

// MARK: - Time Category Chip (pill button)

private struct TimeCategoryChip: View {
    let category: TimeCategory
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if category == .today || category == .tomorrow || category == .thisWeek {
                    Text("📅")
                        .font(.system(size: 12))
                }
                Text(category.displayName)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundColor(isSelected ? .white : .primary.opacity(0.7))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? Color.parentodoPinkDark : Color.white)
            )
            .overlay(
                Capsule()
                    .stroke(
                        isSelected ? Color.clear : Color.gray.opacity(0.25),
                        lineWidth: 1
                    )
            )
        }
    }
}

// MARK: - Child Avatar Card (selectable)

private struct ChildAvatarCard: View {
    let member: FamilyMemberInfo
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color.parentodoPink : Color(red: 0.96, green: 0.94, blue: 0.92))
                        .frame(width: 72, height: 72)

                    FeltDollAvatar(style: member.avatarStyle, size: 52)

                    if isSelected {
                        Circle()
                            .stroke(Color.parentodoPinkDark, lineWidth: 2.5)
                            .frame(width: 72, height: 72)
                    }
                }

                Text(member.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)

                Text(isSelected ? "Remove" : "Select")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isSelected ? .white : .parentodoPinkDark)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.parentodoPinkDark : Color.parentodoPink.opacity(0.4))
                    )
            }
        }
    }
}

// MARK: - Option Chip Button (icon + text pill)

private struct OptionChipButton: View {
    let option: OptionChip
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: option.icon)
                    .font(.system(size: 13))
                Text(option.rawValue)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundColor(isSelected ? .white : .primary.opacity(0.7))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(isSelected ? Color.parentodoPinkDark : Color.white)
            )
            .overlay(
                Capsule()
                    .stroke(
                        isSelected ? Color.clear : Color.gray.opacity(0.25),
                        lineWidth: 1
                    )
            )
        }
    }
}

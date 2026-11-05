import SwiftUI

struct GuideChildSelectionState {
    private(set) var selectedChild: FamilyMemberInfo?
    private(set) var showDatePicker: Bool
    private(set) var entryYearAdjust: Int

    mutating func select(_ child: FamilyMemberInfo) {
        selectedChild = child
        entryYearAdjust = 0
        showDatePicker = child.birthDate == nil
    }
}

struct GuideChildSelectionView: View {
    let availableChildren: [FamilyMemberInfo]
    @Binding var selectedChild: FamilyMemberInfo?
    @Binding var showDatePicker: Bool
    @Binding var pickedDate: Date
    @Binding var entryYearAdjust: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapMd) {
            Text(
                AppStrings.localized(
                    "content.assignment.child_birthdate.title",
                    defaultValue: "Tell us your child's birth date"
                )
            )
            .parentodoFont(16, weight: .semibold)
            .padding(.horizontal, 20)

            if availableChildren.isEmpty {
                Text(
                    AppStrings.localized(
                        "content.assignment.no_available_children",
                        defaultValue: "This Guide has already been assigned to every child."
                    )
                )
                .parentodoFont(14)
                .foregroundColor(.secondary)
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.gapMd) {
                        ForEach(availableChildren) { child in
                            Button {
                                select(child)
                            } label: {
                                ChildDateCard(
                                    child: child,
                                    isSelected: selectedChild?.id == child.id
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                String(
                                    format: AppStrings.localized(
                                        "content.assignment.child.accessibility.label",
                                        defaultValue: "Select %@"
                                    ),
                                    child.name
                                )
                            )
                            .accessibilityValue(
                                selectedChild?.id == child.id
                                    ? AppStrings.localized(
                                        "content.assignment.child.accessibility.selected",
                                        defaultValue: "Selected"
                                    )
                                    : AppStrings.localized(
                                        "content.assignment.child.accessibility.not_selected",
                                        defaultValue: "Not selected"
                                    )
                            )
                            .accessibilityAddTraits(
                                selectedChild?.id == child.id ? .isSelected : []
                            )
                            .accessibilityIdentifier("contents-guide-child-\(child.id)")
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            if selectedChild != nil && selectedChild?.birthDate == nil {
                GuideBirthDatePicker(
                    childName: selectedChild?.name,
                    showDatePicker: $showDatePicker,
                    pickedDate: $pickedDate
                )
            }
        }
    }

    private func select(_ child: FamilyMemberInfo) {
        var state = GuideChildSelectionState(
            selectedChild: selectedChild,
            showDatePicker: showDatePicker,
            entryYearAdjust: entryYearAdjust
        )
        state.select(child)
        selectedChild = state.selectedChild
        showDatePicker = state.showDatePicker
        entryYearAdjust = state.entryYearAdjust
    }
}

private struct GuideBirthDatePicker: View {
    let childName: String?
    @Binding var showDatePicker: Bool
    @Binding var pickedDate: Date

    var body: some View {
        VStack(spacing: DSSpacing.gapSm) {
            Text(
                String(
                    format: AppStrings.localized(
                        "content.assignment.select_birthdate",
                        defaultValue: "Select %@'s birth date"
                    ),
                    childName ?? ""
                )
            )
            .parentodoFont(14)
            .foregroundColor(.secondary)

            DatePicker(
                AppStrings.localized(
                    "content.assignment.birthdate_picker",
                    defaultValue: "Select birth date"
                ),
                selection: $pickedDate,
                in: ...Date.now,
                displayedComponents: .date
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(height: 150)
            .clipped()

            Button {
                showDatePicker = false
            } label: {
                Text(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"))
                    .parentodoFont(14, weight: .semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, DSSpacing.componentPaddingXLg)
                    .padding(.vertical, DSSpacing.componentPaddingYSm)
                    .background(Color.parentodoPink)
                    .cornerRadius(DSRadius.controlSm)
            }
        }
        .padding(.horizontal, 20)
    }
}

struct GuideItemPreviewSection: View {
    let selectedChild: FamilyMemberInfo?
    let resolvedItems: [ResolvedGuideEntry]

    var body: some View {
        if selectedChild != nil {
            GuideItemPreview(items: resolvedItems)
        } else {
            Text(
                AppStrings.localized(
                    "content.assignment.select_child",
                    defaultValue: "Select a child"
                )
            )
            .parentodoFont(15)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }
}

private struct GuideItemPreview: View {
    let items: [ResolvedGuideEntry]

    private var hasPastItems: Bool {
        items.contains(where: \.isPast)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapMd) {
            if hasPastItems {
                Text(
                    AppStrings.localized(
                        "content.assignment.past_items_skipped",
                        defaultValue: "Todos whose dates have already passed will not be added."
                    )
                )
                .parentodoFont(13)
                .foregroundColor(.secondary)
                .padding(.horizontal, 20)
            }

            VStack(spacing: 0) {
                ForEach(items, id: \.item.id) { entry in
                    HStack {
                        Text(entry.item.displayTitle)
                            .parentodoFont(15, weight: .semibold)
                        Spacer()
                        Text(WindowDisplayFormatter.format(entry.window))
                            .parentodoFont(13)
                    }
                    .foregroundColor(entry.isPast ? .secondary.opacity(0.5) : .primary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, DSSpacing.componentPaddingYMd)

                    if entry.item.id != items.last?.item.id {
                        Divider().padding(.leading, 20)
                    }
                }
            }
        }
    }
}

private struct ChildDateCard: View {
    let child: FamilyMemberInfo
    let isSelected: Bool

    var body: some View {
        VStack(spacing: DSSpacing.gapSm) {
            avatar
            Text(child.name)
                .font(.zenMaru(12, relativeTo: .caption2))
                .foregroundStyle(Color.onboardingSecondaryText)
                .lineLimit(1)
            birthdateCapsule
        }
        .frame(width: 152, height: 160)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.cardLg)
                .fill(Color.onboardingSurfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.cardLg)
                .stroke(Color.onboardingBorder, lineWidth: 1)
        )
    }

    private var avatar: some View {
        avatarContent
            .frame(width: 60, height: 60)
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    checkBadge
                }
            }
    }

    @ViewBuilder
    private var avatarContent: some View {
        if let image = child.avatarStyle.imageAsset.image {
            image
                .resizable()
                .scaledToFill()
                .clipShape(Circle())
        } else {
            Circle().fill(Color.onboardingFillMuted)
        }
    }

    private var checkBadge: some View {
        Image(systemName: "checkmark")
            .font(.zenMaru(12, relativeTo: .caption2))
            .foregroundStyle(Color.onboardingPrimaryActionForeground)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Color.onboardingPrimaryActionBackground))
            .offset(x: 4, y: -4)
    }

    private var birthdateCapsule: some View {
        Text(child.birthDate.map(Self.formatDate) ?? "")
            .font(.zenMaru(12, relativeTo: .caption2))
            .foregroundStyle(Color.onboardingSecondaryText)
            .lineLimit(1)
            .frame(width: 128, height: 40)
            .background(
                RoundedRectangle(cornerRadius: DSRadius.capsule)
                    .fill(Color.onboardingFillMuted)
            )
    }

    private static func formatDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(year).\(month).\(day)"
    }
}

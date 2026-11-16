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

    static func birthDateText(_ date: Date, deviceCalendar: Calendar = .current) -> String {
        let calendar = Calendar.gregorian(matching: deviceCalendar)
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(year).\(month).\(day)"
    }
}

struct GuideChildSelectionView: View {
    let availableChildren: [FamilyMemberInfo]
    @Binding var selectedChild: FamilyMemberInfo?
    @Binding var showDatePicker: Bool
    @Binding var pickedDate: Date
    @Binding var entryYearAdjust: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space12) {
            Text(
                AppStrings.guides(
                    "content.assignment.child_birthdate.title",
                    defaultValue: "Tell us your child's birth date"
                )
            )
            .font(.zenMaru(DSFont.body, relativeTo: .body))
            .padding(.horizontal, DSSpacing.space20)

            if availableChildren.isEmpty {
                Text(
                    AppStrings.guides(
                        "content.assignment.no_available_children",
                        defaultValue: "This Guide has already been assigned to every child."
                    )
                )
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundColor(.secondary)
                .padding(.horizontal, DSSpacing.space20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.space12) {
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
                                    format: AppStrings.guides(
                                        "content.assignment.child.accessibility.label",
                                        defaultValue: "Select %@"
                                    ),
                                    child.name
                                )
                            )
                            .accessibilityValue(
                                selectedChild?.id == child.id
                                    ? AppStrings.guides(
                                        "content.assignment.child.accessibility.selected",
                                        defaultValue: "Selected"
                                    )
                                    : AppStrings.guides(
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
                    .padding(.horizontal, DSSpacing.space20)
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
        VStack(spacing: DSSpacing.space8) {
            Text(
                String(
                    format: AppStrings.guides(
                        "content.assignment.select_birthdate",
                        defaultValue: "Select %@'s birth date"
                    ),
                    childName ?? ""
                )
            )
            .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
            .foregroundColor(.secondary)

            DatePicker(
                AppStrings.guides("content.assignment.birthdate_picker", defaultValue: "Select birth date"),
                selection: $pickedDate,
                in: ...Date.now,
                displayedComponents: .date
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(height: 150)
            .clipped()
            .accessibilityIdentifier("contents-birthdate-picker")

            Button {
                showDatePicker = false
            } label: {
                Text(AppStrings.common("app.action.confirm", defaultValue: "Confirm"))
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(.white)
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.vertical, DSSpacing.space8)
                    .background(DSColor.fillPrimary)
                    .cornerRadius(DSRadius.tagLarge)
            }
            .accessibilityIdentifier("contents-birthdate-confirm")
        }
        .padding(.horizontal, DSSpacing.space20)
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
                AppStrings.guides("content.assignment.select_child", defaultValue: "Select a child")
            )
            .font(.zenMaru(DSFont.body, relativeTo: .body))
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
        VStack(alignment: .leading, spacing: DSSpacing.space12) {
            if hasPastItems {
                Text(
                    AppStrings.guides(
                        "content.assignment.past_items_skipped",
                        defaultValue: "Todos whose dates have already passed will not be added."
                    )
                )
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundColor(.secondary)
                .padding(.horizontal, DSSpacing.space20)
            }

            VStack(spacing: 0) {
                ForEach(items, id: \.item.id) { entry in
                    HStack {
                        Text(entry.item.displayTitle)
                            .font(.zenMaru(DSFont.body, relativeTo: .body))
                        Spacer()
                        Text(WindowDisplayFormatter.format(entry.window))
                            .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    }
                    .foregroundColor(entry.isPast ? .secondary.opacity(0.5) : .primary)
                    .padding(.horizontal, DSSpacing.space20)
                    .padding(.vertical, DSSpacing.space12)

                    if entry.item.id != items.last?.item.id {
                        Divider().padding(.leading, DSSpacing.space20)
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
        VStack(spacing: DSSpacing.space8) {
            avatar
            Text(child.name)
                .font(.zenMaru(DSFont.caption, relativeTo: .caption2))
                .foregroundStyle(DSColor.inkSecondary)
                .lineLimit(1)
            birthdateCapsule
        }
        .frame(width: 152, height: 160)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.cardLarge)
                .fill(DSColor.surfacePage)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.cardLarge)
                .stroke(DSColor.strokeControl, lineWidth: 1)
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
            Circle().fill(DSColor.fillMuted)
        }
    }

    private var checkBadge: some View {
        Image(systemName: "checkmark")
            .font(.zenMaru(DSFont.caption, relativeTo: .caption2))
            .foregroundStyle(DSColor.inkOnPrimary)
            .frame(width: 24, height: 24)
            .background(Circle().fill(DSColor.fillPrimary))
            .offset(x: 4, y: -4)
            .accessibilityHidden(true)
    }

    private var birthdateCapsule: some View {
        Text(child.birthDate.map { GuideChildSelectionState.birthDateText($0) } ?? "")
            .font(.zenMaru(DSFont.caption, relativeTo: .caption2))
            .foregroundStyle(DSColor.inkSecondary)
            .lineLimit(1)
            .frame(width: 128, height: 40)
            .background(
                Capsule()
                    .fill(DSColor.fillMuted)
            )
    }
}

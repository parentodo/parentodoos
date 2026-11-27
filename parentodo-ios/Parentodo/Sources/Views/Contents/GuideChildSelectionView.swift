import SwiftUI

extension GuideChildSelectionState {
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
    @Binding var selection: GuideChildSelectionState
    /// The latest birth date the picker allows; nil hides the picker.
    let latestBirthDate: Date?
    let onSelect: (FamilyMemberInfo) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space12) {
            Text(
                AppStrings.guides(
                    "content.assignment.child_birthdate.title",
                    defaultValue: "Tell us your child's birth date"
                )
            )
            .dsText(.body, ink: .heading)
            .padding(.horizontal, DSSpacing.space24)

            if availableChildren.isEmpty {
                Text(
                    AppStrings.guides(
                        "content.assignment.no_available_children",
                        defaultValue: "This Guide has already been assigned to every child."
                    )
                )
                .dsText(.bodySmall, ink: .secondary)
                .padding(.horizontal, DSSpacing.space24)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.space12) {
                        ForEach(availableChildren) { child in
                            Button {
                                onSelect(child)
                            } label: {
                                ChildDateCard(
                                    child: child,
                                    isSelected: selection.selectedChild?.id == child.id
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
                                selection.selectedChild?.id == child.id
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
                                selection.selectedChild?.id == child.id ? .isSelected : []
                            )
                            .accessibilityIdentifier("contents-guide-child-\(child.id)")
                        }
                    }
                    .padding(.horizontal, DSSpacing.space24)
                }
            }

            if selection.showsBirthDatePicker, let latestBirthDate {
                GuideBirthDatePicker(
                    childName: selection.selectedChild?.name,
                    latestBirthDate: latestBirthDate,
                    pickedDate: $selection.pickerDate,
                    onConfirm: { selection.confirmBirthDate() }
                )
            }
        }
    }
}

private struct GuideBirthDatePicker: View {
    let childName: String?
    let latestBirthDate: Date
    @Binding var pickedDate: Date
    let onConfirm: () -> Void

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
            .dsText(.bodySmall, ink: .secondary)

            DatePicker(
                AppStrings.guides("content.assignment.birthdate_picker", defaultValue: "Select birth date"),
                selection: $pickedDate,
                in: ...latestBirthDate,
                displayedComponents: .date
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(height: 150)
            .clipped()
            .accessibilityIdentifier("contents-birthdate-picker")

            DSButton(
                AppStrings.common("app.action.confirm", defaultValue: "Confirm"),
                size: .medium,
                accessibilityIdentifier: "contents-birthdate-confirm"
            ) {
                onConfirm()
            }
        }
        .padding(.horizontal, DSSpacing.space24)
    }
}

struct GuideItemPreviewSection: View {
    let selectedChild: FamilyMemberInfo?
    let resolvedItems: [ResolvedGuideEntry]

    var body: some View {
        if let selectedChild {
            GuideItemPreview(child: selectedChild, items: resolvedItems)
        } else {
            Text(
                AppStrings.guides("content.assignment.select_child", defaultValue: "Select a child")
            )
            .dsText(.body, ink: .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DSSpacing.space36)
        }
    }
}

private struct GuideItemPreview: View {
    let child: FamilyMemberInfo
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
                .dsText(.bodySmall, ink: .secondary)
                .padding(.horizontal, DSSpacing.space24)
            }

            VStack(spacing: DSSpacing.space8) {
                ForEach(items, id: \.item.id) { entry in
                    DSListRow(entry.item.displayTitle, style: .guideDetail) {
                        DSAvatar(size: .rail) { ChildAvatarPicture(child: child) }
                    } trailing: {
                        DSChip(
                            .date(WindowDisplayFormatter.format(entry.window)),
                            accessibilityIdentifier: "contents-guide-item-date-\(entry.item.id)"
                        )
                    }
                    .opacity(entry.isPast ? DSOpacity.disabled : 1)
                }
            }
            .padding(.horizontal, DSSpacing.space24)
        }
    }
}

private struct ChildDateCard: View {
    let child: FamilyMemberInfo
    let isSelected: Bool

    var body: some View {
        DSCard(.memberSelection(isSelected: isSelected)) {
            VStack(spacing: DSSpacing.space8) {
                DSAvatar(size: .card) { ChildAvatarPicture(child: child) }
                Text(child.name)
                    .dsText(.caption, ink: .secondary)
                    .lineLimit(1)
                birthdateCapsule
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var birthdateCapsule: some View {
        Text(child.birthDate.map { GuideChildSelectionState.birthDateText($0) } ?? "")
            .dsText(.caption, ink: .secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: DSControlHeight.greyCapsule)
            .background(Capsule().fill(DSColor.fillMuted))
    }
}

private struct ChildAvatarPicture: View {
    let child: FamilyMemberInfo

    var body: some View {
        if let image = child.avatarStyle.imageAsset.image {
            image
                .resizable()
                .scaledToFill()
        }
    }
}

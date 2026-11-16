import SwiftUI

struct NewEditSubjectSection: View {
    @Bindable var viewModel: NewEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            NewEditSectionLabel(
                title: AppStrings.todos("new_edit.section.subject", defaultValue: "Subject")
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSSpacing.space16) {
                    ForEach(viewModel.subjectPickerOptions) { option in
                        subjectOption(option)
                    }
                }
                .padding(.horizontal, DSSpacing.space24)
            }

            extendedMemberEntry
        }
    }

    @ViewBuilder
    private func subjectOption(
        _ option: NewEditViewModel.SubjectPickerOption
    ) -> some View {
        switch option.category {
        case .family:
            FamilyCard(isSelected: viewModel.isSubjectOptionSelected(option)) {
                viewModel.selectSubjectOption(option)
            }
            .opacity(viewModel.isSubjectOptionEnabled(option) ? 1 : 0.4)
            .disabled(!viewModel.isSubjectOptionEnabled(option))
        case .undetermined:
            EmptyView()
        case .member, .extended:
            if let member = option.member {
                ChildAvatarCard(
                    member: member,
                    isSelected: viewModel.isSubjectOptionSelected(option)
                ) {
                    viewModel.selectSubjectOption(option)
                }
                .accessibilityIdentifier("subject-card-\(member.id)")
                .opacity(viewModel.isSubjectOptionEnabled(option) ? 1 : 0.4)
                .disabled(!viewModel.isSubjectOptionEnabled(option))
            }
        }
    }

    private var extendedMemberEntry: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space6) {
            HStack(spacing: DSSpacing.space8) {
                extendedMemberTextField
                addExtendedMemberButton
            }
            .padding(.horizontal, DSSpacing.space24)

            extendedMemberError
        }
    }

    private var extendedMemberTextField: some View {
        TextField(
            AppStrings.todos("new_edit.extended_member.placeholder", defaultValue: "Extended member label"),
            text: $viewModel.extendedMemberLabel
        )
        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
        .textInputAutocapitalization(.words)
        .padding(.horizontal, DSSpacing.space12)
        .frame(height: 40)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.tagLarge)
                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
        )
        .accessibilityIdentifier("edit-extended-member-field")
    }

    private var addExtendedMemberButton: some View {
        Button(AppStrings.common("app.action.add", defaultValue: "Add")) {
            Task { await viewModel.createAndSelectExtendedMember() }
        }
        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
        .foregroundColor(
            viewModel.canCreateExtendedMember ? DSColor.inkOnPrimary : DSColor.inkSecondary
        )
        .frame(width: 64, height: 40)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.tagLarge)
                .fill(
                    viewModel.canCreateExtendedMember
                        ? DSColor.fillPrimary
                        : DSColor.fillPrimaryDisabled
                )
        )
        .disabled(!viewModel.canCreateExtendedMember)
        .accessibilityIdentifier("edit-extended-member-add")
    }

    @ViewBuilder
    private var extendedMemberError: some View {
        if let error = viewModel.extendedMemberError {
            Text(error)
                .font(.zenMaru(DSFont.caption, relativeTo: .caption))
                .foregroundColor(.red)
                .padding(.horizontal, DSSpacing.space24)
        }
    }
}

private struct FamilyCard: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: DSSpacing.space8) {
                ZStack {
                    Circle()
                        .fill(isSelected ? DSColor.fillPrimary : DSColor.fillMutedWarm)
                        .frame(width: 72, height: 72)
                    if let photo = ImageAsset.todosetAdmin.image {
                        photo
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 26))
                            .foregroundColor(isSelected ? DSColor.inkOnPrimary : DSColor.inkAccent)
                            .accessibilityHidden(true)
                    }
                    if isSelected {
                        Circle()
                            .stroke(DSColor.strokeSelection, lineWidth: 2.5)
                            .frame(width: 72, height: 72)
                    }
                }
                Text(AppStrings.todos("newedit.subject.family", defaultValue: "Family"))
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(.primary)
                Text(subjectBadgeTitle(isSelected: isSelected))
                    .font(.zenMaru(DSFont.caption, relativeTo: .caption))
                    .foregroundColor(isSelected ? DSColor.inkOnPrimary : DSColor.inkAccent)
                    .padding(.horizontal, DSSpacing.space12)
                    .padding(.vertical, DSSpacing.space4)
                    .background(
                        Capsule().fill(isSelected ? DSColor.fillPrimary : DSColor.fillPrimary.opacity(0.25))
                    )
            }
        }
        .accessibilityIdentifier("subject-card-family")
    }
}

private struct ChildAvatarCard: View {
    let member: FamilyMemberInfo
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: DSSpacing.space8) {
                avatarCircle
                nameLabel
                selectionBadge
            }
        }
        .accessibilityIdentifier("edit-subject-\(member.id)")
    }

    private var avatarCircle: some View {
        ZStack {
            Circle()
                .fill(
                    isSelected
                        ? DSColor.fillPrimary
                        : DSColor.fillMutedWarm
                )
                .frame(width: 72, height: 72)

            FeltDollAvatar(style: member.avatarStyle, size: 52)

            if isSelected {
                Circle()
                    .stroke(DSColor.strokeSelection, lineWidth: 2.5)
                    .frame(width: 72, height: 72)
            }
        }
    }

    private var nameLabel: some View {
        Text(member.name)
            .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
            .foregroundColor(.primary)
    }

    private var selectionBadge: some View {
        Text(subjectBadgeTitle(isSelected: isSelected))
            .font(.zenMaru(DSFont.caption, relativeTo: .caption))
            .foregroundColor(isSelected ? DSColor.inkOnPrimary : DSColor.inkAccent)
            .padding(.horizontal, DSSpacing.space12)
            .padding(.vertical, DSSpacing.space4)
            .background(
                Capsule().fill(
                    isSelected
                        ? DSColor.fillPrimary
                        : DSColor.fillPrimary.opacity(0.4)
                )
            )
    }
}

private func subjectBadgeTitle(isSelected: Bool) -> String {
    isSelected
        ? AppStrings.todos("newedit.subject.remove", defaultValue: "Remove")
        : AppStrings.todos("newedit.subject.select", defaultValue: "Select")
}

import SwiftUI

struct NewEditSubjectSection: View {
    @Bindable var viewModel: NewEditViewModel
    @FocusState private var extendedMemberFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            NewEditSectionLabel(
                title: AppStrings.todos("new_edit.section.subject", defaultValue: "Subject")
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSSpacing.space12) {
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
        let placeholder = AppStrings.todos(
            "new_edit.extended_member.placeholder", defaultValue: "Extended member label"
        )
        return DSFieldChrome(
            lines: .single,
            state: DSFieldState(
                isEnabled: true,
                isFocused: extendedMemberFocused,
                validation: viewModel.extendedMemberError.map { .invalid(message: $0) } ?? .valid
            )
        ) {
            TextField(
                "", text: $viewModel.extendedMemberLabel,
                prompt: Text(placeholder).foregroundStyle(DSInk.secondary.color)
            )
            .dsText(.body, ink: .input)
            .tint(DSColor.fillPrimary)
            .textInputAutocapitalization(.words)
            .focused($extendedMemberFocused)
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier("edit-extended-member-field")
        }
        .contentShape(Rectangle())
        .onTapGesture { extendedMemberFocused = true }
    }

    private var addExtendedMemberButton: some View {
        DSButton(
            AppStrings.common("app.action.add", defaultValue: "Add"),
            accessibilityIdentifier: "edit-extended-member-add"
        ) {
            Task { await viewModel.createAndSelectExtendedMember() }
        }
        .disabled(!viewModel.canCreateExtendedMember)
    }

    @ViewBuilder
    private var extendedMemberError: some View {
        if let error = viewModel.extendedMemberError {
            Text(error)
                .dsText(.caption, ink: .accent)
                .padding(.horizontal, DSSpacing.space24)
        }
    }
}

private struct FamilyCard: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SubjectCardFace(
                name: AppStrings.todos("newedit.subject.family", defaultValue: "Family"),
                isSelected: isSelected
            ) {
                if let photo = ImageAsset.todosetAdmin.image {
                    photo
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "person.2.fill")
                        .symbolFont(DSGlyphSize.headerIcon)
                        .foregroundStyle(DSColor.inkAccent)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityIdentifier("subject-card-family")
    }
}

private struct ChildAvatarCard: View {
    let member: FamilyMemberInfo
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SubjectCardFace(name: member.name, isSelected: isSelected) {
                FeltDollAvatar(style: member.avatarStyle, size: DSComponentWidth.avatarLarge)
            }
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityIdentifier("edit-subject-\(member.id)")
    }
}

/// The 152x160 member select card of spec 6.5 with its 128x40 grey capsule of 6.2. The capsule
/// is a label, not a button: the whole card is the tap target.
private struct SubjectCardFace<Picture: View>: View {
    let name: String
    let isSelected: Bool
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        DSCard(.memberSelection(isSelected: isSelected)) {
            VStack(spacing: DSSpacing.space4) {
                DSAvatar(size: .card, picture: picture)
                Text(name).dsText(.body, ink: .heading)
                Text(subjectBadgeTitle(isSelected: isSelected))
                    .dsText(.body, ink: isSelected ? .accent : .body)
                    .frame(maxWidth: .infinity, minHeight: DSControlHeight.greyCapsule)
                    .dsSurface(.capsule(fill: DSColor.fillMuted, feltWidth: DSFeltWidth.capsule))
            }
        }
    }
}

private func subjectBadgeTitle(isSelected: Bool) -> String {
    isSelected
        ? AppStrings.todos("newedit.subject.remove", defaultValue: "Remove")
        : AppStrings.todos("newedit.subject.select", defaultValue: "Select")
}

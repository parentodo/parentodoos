import SwiftUI

struct ChildProfileView: View {
    @Bindable var state: OnboardingState
    @State private var name = ""
    @State private var birthday = ""
    @State private var selectedGender: Child.Gender = .unknown
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    Text(state.currentChildLabel)
                        .font(.system(size: 24, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 20)

                    // Large circular avatar - matching Figma felt doll photo
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.96, green: 0.94, blue: 0.92))
                            .frame(width: 180, height: 180)

                        AvatarImageView(style: avatarStyleForGender, size: 140)
                    }

                    // Form fields - matching Figma layout
                    VStack(spacing: 16) {
                        // Photo registration
                        ProfileInputRow(placeholder: "写真登録")

                        // Name
                        ProfileInputRow(placeholder: "名前（胎児ネーム）", text: $name)

                        // Birthday
                        ProfileInputRow(placeholder: "誕生日（出産予定日）", text: $birthday)

                        // Gender selector - 3 options matching Figma
                        HStack(spacing: 8) {
                            ForEach(Child.Gender.allCases, id: \.rawValue) { gender in
                                Button {
                                    selectedGender = gender
                                } label: {
                                    Text(gender.rawValue)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(selectedGender == gender ? .parentodoPinkDark : .secondary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(
                                                    selectedGender == gender
                                                        ? Color.parentodoPinkDark
                                                        : Color.gray.opacity(0.3),
                                                    lineWidth: 1.5
                                                )
                                        )
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                    }
                }
            }

            // Dual buttons
            DualBottomButtons(
                onBack: {
                    if state.currentChildIndex > 0 {
                        state.currentChildIndex -= 1
                        state.children.removeLast()
                        name = ""
                        birthday = ""
                        selectedGender = .unknown
                    } else {
                        onBack()
                    }
                },
                onNext: {
                    let child = Child(
                        name: name.isEmpty ? "子供\(state.currentChildIndex + 1)" : name,
                        birthday: birthday.isEmpty ? "2024/01/01" : birthday,
                        gender: selectedGender,
                        avatarStyle: avatarStyleFromGender(selectedGender)
                    )
                    state.children.append(child)
                    state.currentChildIndex += 1

                    if state.currentChildIndex < state.totalChildrenToRegister {
                        name = ""
                        birthday = ""
                        selectedGender = .unknown
                    } else {
                        state.step = .todoSetSelection
                    }
                }
            )
        }
        .navigationBarBackButtonHidden()
    }

    private var avatarStyleForGender: FamilyMember.FamilyAvatarStyle {
        switch selectedGender {
        case .male: return .toddlerBoy
        case .female: return .toddlerGirl
        case .unknown: return .baby
        }
    }

    private func avatarStyleFromGender(_ gender: Child.Gender) -> Child.AvatarStyle {
        switch gender {
        case .male: return .toddlerBoy
        case .female: return .toddlerGirl
        case .unknown: return .baby
        }
    }
}

// MARK: - Profile Input Row (Figma-style)

struct ProfileInputRow: View {
    let placeholder: String
    @Binding var text: String

    init(placeholder: String, text: Binding<String> = .constant("")) {
        self.placeholder = placeholder
        self._text = text
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .font(.system(size: 16))
            .foregroundColor(.primary)
            .padding(.horizontal, 16)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.gray.opacity(0.3), lineWidth: 1)
            )
            .padding(.horizontal, 24)
    }
}

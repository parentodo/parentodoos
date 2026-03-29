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
                    // Figma: H4 20px Bold, #616161, centered
                    Text(state.currentChildLabel)
                        .font(.zenMaru(20))
                        .foregroundColor(.parentodoText)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 20)

                    // Figma: 227px avatar area
                    ZStack {
                        Circle()
                            .fill(Color.parentodoLighterGrey)
                            .frame(width: 200, height: 200)

                        AvatarImageView(style: avatarStyleForGender, size: 160)
                    }

                    // Form fields — Figma: h=52 each, rounded=20, border=#F7F7F7, gap=12
                    VStack(spacing: 12) {
                        // Photo registration
                        ProfileInputRow(placeholder: "Add Photo")

                        // Name
                        ProfileInputRow(placeholder: "Name (or baby nickname)", text: $name)

                        // Birthday
                        ProfileInputRow(placeholder: "Birthday (or due date)", text: $birthday)

                        // Gender toggle — Figma: h=52, rounded edges, border=#F7F7F7
                        HStack(spacing: 0) {
                            ForEach(
                                Array(Child.Gender.allCases.enumerated()),
                                id: \.element.rawValue
                            ) { index, gender in
                                Button {
                                    selectedGender = gender
                                } label: {
                                    Text(gender.rawValue)
                                        .font(.zenMaru(16))
                                        .foregroundColor(
                                            selectedGender == gender ? .parentodoPink : .parentodoTextSecondary
                                        )
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 52)
                                        .background(Color.white)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: index == 0 ? 20 : (index == 2 ? 20 : 0))
                                                .stroke(Color.parentodoLighterGrey, lineWidth: 4)
                                        )
                                }
                                .accessibilityLabel(gender.rawValue)
                                .accessibilityAddTraits(selectedGender == gender ? .isSelected : [])
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20))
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
                        name: name.isEmpty ? "Child \(state.currentChildIndex + 1)" : name,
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
            .font(.zenMaru(16))                    // Figma: H6 16px Bold
            .foregroundColor(.parentodoTextSecondary) // Figma: #9E9E9E placeholder
            .multilineTextAlignment(.center)        // Figma: text-center
            .padding(.horizontal, 24)
            .frame(height: 52)                     // Figma: h-52
            .background(
                RoundedRectangle(cornerRadius: 20) // Figma: rounded-20
                    .stroke(Color.parentodoLighterGrey, lineWidth: 4) // Figma: border-4 #F7F7F7
            )
            .padding(.horizontal, 0)               // Already inside padded VStack
    }
}

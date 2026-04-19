import SwiftUI

struct ChildProfileView: View {
    @Bindable var state: OnboardingState
    @State private var name = ""
    @State private var birthday = ""
    @State private var selectedBirthDate: Date = {
        #if DEBUG
        if let debugDate = UserDefaults.standard.string(forKey: "debug_childBirthDate") {
            let f = DateFormatter()
            f.dateFormat = "yyyy/MM/dd"
            if let d = f.date(from: debugDate) { return d }
        }
        #endif
        return Date()
    }()
    @State private var selectedGender: Child.Gender = .unknown
    @State private var isBorn = true
    var onBack: () -> Void

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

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

                        AvatarImageView(style: selectedGender.familyAvatarStyle, size: 160)
                    }

                    // Form fields — Figma: h=52 each, rounded=20, border=#F7F7F7, gap=12
                    VStack(spacing: 12) {
                        // Photo registration
                        ProfileInputRow(placeholder: "Add Photo")

                        // Name
                        ProfileInputRow(placeholder: "Name (or baby nickname)", text: $name)
                            .accessibilityIdentifier("onboarding-child-name")

                        // Born / Pregnant toggle
                        HStack(spacing: 0) {
                            ForEach(["Born", "Pregnant"], id: \.self) { option in
                                Button {
                                    isBorn = (option == "Born")
                                } label: {
                                    Text(option)
                                        .font(.zenMaru(16))
                                        .foregroundColor(
                                            (option == "Born") == isBorn ? .parentodoPink : .parentodoTextSecondary
                                        )
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 52)
                                        .background(Color.white)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.parentodoLighterGrey, lineWidth: 4)
                        )

                        // Date picker — birthday or due date
                        DatePicker(
                            isBorn ? "Birthday" : "Due Date",
                            selection: $selectedBirthDate,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .font(.zenMaru(16))
                        .frame(height: 52)
                        .padding(.horizontal, 12)
                        .accessibilityIdentifier("onboarding-child-date")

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
                                .accessibilityIdentifier("onboarding-child-gender-\(gender.rawValue.lowercased())")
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
                        selectedBirthDate = Date()
                        selectedGender = .unknown
                        isBorn = true
                    } else {
                        onBack()
                    }
                },
                onNext: {
                    let child = Child(
                        name: name.isEmpty ? "Child \(state.currentChildIndex + 1)" : name,
                        birthday: Self.dateFormatter.string(from: selectedBirthDate),
                        gender: selectedGender,
                        avatarStyle: selectedGender.childAvatarStyle,
                        isBorn: isBorn
                    )
                    state.children.append(child)
                    state.currentChildIndex += 1

                    if state.currentChildIndex < state.totalChildrenToRegister {
                        name = ""
                        selectedBirthDate = Date()
                        selectedGender = .unknown
                        isBorn = true
                    } else {
                        state.step = .guideSelection
                    }
                }
            )
        }
        .navigationBarBackButtonHidden()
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

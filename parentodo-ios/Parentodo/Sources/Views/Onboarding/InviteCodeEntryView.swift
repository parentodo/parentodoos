import SwiftUI

struct InviteCodeEntryView: View {
    let familyRepository: FamilyRepositoryProtocol
    var onResolved: (Invite) -> Void
    var onBack: () -> Void

    @State private var viewModel: InviteCodeEntryViewModel
    @FocusState private var isFieldFocused: Bool

    init(
        familyRepository: FamilyRepositoryProtocol,
        onResolved: @escaping (Invite) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.familyRepository = familyRepository
        self.onResolved = onResolved
        self.onBack = onBack
        _viewModel = State(
            initialValue: InviteCodeEntryViewModel(
                familyRepository: familyRepository
            )
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 32) {
                    VStack(spacing: 8) {
                        Text("Enter Invite Code")
                            .font(.zenMaru(20))
                            .foregroundColor(.parentodoText)

                        Text("Enter the 6-digit code from your invite")
                            .font(.zenMaru(14))
                            .foregroundColor(.parentodoTextSecondary)
                    }
                    .padding(.top, 40)

                    // Code input with visual slots
                    codeInputArea

                    if let errorMessage = viewModel.errorMessage {
                        Text(errorMessage)
                            .font(.zenMaru(14))
                            .foregroundColor(.red)
                            .transition(.opacity)
                    }

                    if viewModel.isLoading {
                        ProgressView()
                    }
                }
            }

            DualBottomButtons(
                backTitle: "Back",
                nextTitle: "Join Family",
                onBack: onBack,
                onNext: { viewModel.submitCode(onResolved: onResolved) }
            )
            .opacity(viewModel.isReadyToSubmit ? 1 : 0.5)
            .allowsHitTesting(viewModel.isReadyToSubmit)
        }
        .navigationBarBackButtonHidden()
        .onAppear { isFieldFocused = true }
    }

    // MARK: - Code Input Area

    private var codeInputArea: some View {
        ZStack {
            // Hidden text field that captures keyboard input
            TextField("", text: Binding(
                get: { viewModel.code },
                set: { viewModel.code = $0 }
            ))
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFieldFocused)
                .onChange(of: viewModel.code) { _, newValue in
                    let shouldSubmit = viewModel.filterInput(newValue)
                    if shouldSubmit {
                        isFieldFocused = false
                        viewModel.submitCode(onResolved: onResolved)
                    }
                }
                .frame(width: 1, height: 1)
                .opacity(0.01)

            // Visual digit slots
            HStack(spacing: 0) {
                digitGroup(startIndex: 0, count: 3)

                Spacer()
                    .frame(width: 16)

                digitGroup(startIndex: 3, count: 3)
            }
            .padding(.horizontal, 40)
            .contentShape(Rectangle())
            .onTapGesture { isFieldFocused = true }
        }
    }

    private func digitGroup(startIndex: Int, count: Int) -> some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { offset in
                let index = startIndex + offset
                digitSlot(at: index)
            }
        }
    }

    private func digitSlot(at index: Int) -> some View {
        let chars = Array(viewModel.code)
        let hasDigit = index < chars.count
        let isCursor = index == chars.count

        return Text(hasDigit ? String(chars[index]) : "")
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .foregroundColor(.parentodoText)
            .frame(width: 48, height: 56)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.parentodoLighterGrey)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        isCursor ? Color.parentodoPink : Color.clear,
                        lineWidth: 2
                    )
            )
    }
}

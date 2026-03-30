import SwiftUI

struct InviteCodeEntryView: View {
    let familyRepository: FamilyRepositoryProtocol
    var onResolved: (Invite) -> Void
    var onBack: () -> Void

    @State private var code = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var isFieldFocused: Bool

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

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.zenMaru(14))
                            .foregroundColor(.red)
                            .transition(.opacity)
                    }

                    if isLoading {
                        ProgressView()
                    }
                }
            }

            DualBottomButtons(
                backTitle: "Back",
                nextTitle: "Join Family",
                onBack: onBack,
                onNext: { submitCode() }
            )
            .opacity(code.count == 6 && !isLoading ? 1 : 0.5)
            .allowsHitTesting(code.count == 6 && !isLoading)
        }
        .navigationBarBackButtonHidden()
        .onAppear { isFieldFocused = true }
    }

    // MARK: - Code Input Area

    private var codeInputArea: some View {
        ZStack {
            // Hidden text field that captures keyboard input
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFieldFocused)
                .onChange(of: code) { _, newValue in
                    // Limit to 6 numeric digits
                    let filtered = String(newValue.prefix(6).filter(\.isNumber))
                    if filtered != newValue {
                        code = filtered
                    }
                    errorMessage = nil
                    // Auto-submit on 6th digit
                    if filtered.count == 6 {
                        submitCode()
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
        let chars = Array(code)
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

    // MARK: - Submit

    private func submitCode() {
        guard code.count == 6, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        isFieldFocused = false

        Task {
            do {
                if let invite = try await familyRepository.lookupInviteByShortCode(code) {
                    isLoading = false
                    onResolved(invite)
                } else {
                    errorMessage = "Invalid or expired code"
                    isLoading = false
                }
            } catch {
                errorMessage = "Invalid or expired code"
                isLoading = false
                CrashLogger.recordError(error, context: ["action": "lookupInviteByShortCode"])
            }
        }
    }
}

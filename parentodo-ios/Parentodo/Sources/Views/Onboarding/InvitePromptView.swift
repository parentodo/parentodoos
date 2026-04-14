import SwiftUI

struct InvitePromptView: View {
    var onYes: () -> Void
    var onNo: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 24) {
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.parentodoPink)

                VStack(spacing: 8) {
                    Text("Were you invited?")
                        .font(.zenMaru(24))
                        .foregroundColor(.parentodoText)

                    Text("If someone shared an invite code with you,\ntap 'Yes' to join their family.")
                        .font(.zenMaru(14))
                        .foregroundColor(.parentodoTextSecondary)
                        .multilineTextAlignment(.center)
                }
            }

            Spacer()

            DualBottomButtons(
                backTitle: "No, start fresh",
                nextTitle: "Yes, I have a code",
                backIdentifier: "invite-no-start-fresh",
                nextIdentifier: "invite-yes-code",
                onBack: onNo,
                onNext: onYes
            )
        }
        .navigationBarBackButtonHidden()
    }
}

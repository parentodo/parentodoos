import SwiftUI
import AppTrackingTransparency

struct ATTPromptView: View {
    @Environment(AppState.self) private var appState
    let userRepository: UserRepositoryProtocol
    let uid: String

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "hand.raised.fill")
                .font(.system(size: 60))
                .foregroundStyle(Color.parentodoPink)

            Text("Privacy Settings")
                .font(.zenMaru(24))
                .foregroundStyle(Color.parentodoText)

            Text("Used to deliver personalized content\nand recommendations for your child.")
                .font(.zenMaruRegular(15))
                .foregroundStyle(Color.parentodoTextSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task { await requestATT() }
            } label: {
                Text("Continue")
                    .font(.zenMaruMedium(16))
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPink)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 32)

            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func requestATT() async {
        let status = await ATTrackingManager.requestTrackingAuthorization()
        let statusString: String = switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .notDetermined: "notDetermined"
        case .restricted: "restricted"
        @unknown default: "unknown"
        }
        try? await userRepository.updateATTStatus(uid: uid, status: statusString)
        appState.currentFlow = .main
    }
}

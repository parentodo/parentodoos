import SwiftUI
import AppTrackingTransparency

struct ATTPromptView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    let userRepository: UserRepositoryProtocol
    let uid: String

    @State private var sceneIsReady = false

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "hand.raised.fill")
                .parentodoFont(60)
                .foregroundStyle(Color.parentodoPink)

            Text(AppStrings.localized("att.title", defaultValue: "Privacy Settings"))
                .font(.zenMaru(24))
                .foregroundStyle(Color.parentodoText)

            Text(
                AppStrings.localized(
                    "att.description",
                    defaultValue: "Used to deliver personalized content\nand recommendations for your child."
                )
            )
                .font(.zenMaruRegular(15))
                .foregroundStyle(Color.parentodoTextSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task { await requestATT() }
            } label: {
                Text(AppStrings.localized("att.continue", defaultValue: "Continue"))
                    .font(.zenMaruMedium(16))
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPink)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 32)
            .disabled(!sceneIsReady)
            .opacity(sceneIsReady ? 1.0 : 0.5)
            .accessibilityIdentifier("att-continue")

            Spacer()
        }
        .padding(.horizontal, 32)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                sceneIsReady = true
            }
        }
        .onAppear {
            if scenePhase == .active {
                sceneIsReady = true
            }
        }
    }

    private func requestATT() async {
        // Calling requestTrackingAuthorization before the scene is fully active
        // causes iOS to return .denied without showing the modal.
        guard sceneIsReady else { return }

        let status = await ATTrackingManager.requestTrackingAuthorization()
        try? await userRepository.updateATTStatus(uid: uid, status: status.statusString)
        appState.currentFlow = .main
    }
}

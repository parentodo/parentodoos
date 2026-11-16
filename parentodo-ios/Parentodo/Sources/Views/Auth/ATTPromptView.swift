import SwiftUI
import AppTrackingTransparency

struct ATTPromptView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    let userRepository: UserRepositoryProtocol
    let uid: String

    @State private var sceneIsReady = false

    var body: some View {
        VStack(spacing: DSSpacing.space32) {
            Spacer()

            Image(systemName: "hand.raised.fill")
                .symbolFont(60)
                .foregroundStyle(DSColor.fillPrimary)
                .accessibilityHidden(true)

            Text(AppStrings.auth("att.title", defaultValue: "Privacy Settings"))
                .font(.zenMaru(DSFont.titleDetail))
                .foregroundStyle(DSColor.inkHeading)

            Text(
                AppStrings.auth(
                    "att.description",
                    defaultValue: "Used to deliver personalized content\nand recommendations for your child."
                )
            )
                .font(.zenMaru(DSFont.body))
                .foregroundStyle(DSColor.inkSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task { await requestATT() }
            } label: {
                Text(AppStrings.auth("att.continue", defaultValue: "Continue"))
                    .font(.zenMaru(DSFont.body))
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(DSColor.fillPrimary)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.card))
            }
            .padding(.horizontal, DSSpacing.space32)
            .disabled(!sceneIsReady)
            .opacity(sceneIsReady ? 1.0 : 0.5)
            .accessibilityIdentifier("att-continue")

            Spacer()
        }
        .padding(.horizontal, DSSpacing.space32)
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

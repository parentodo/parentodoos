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
                .dsText(.titleSection, ink: .heading)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(
                AppStrings.auth(
                    "att.description",
                    defaultValue: "Used to deliver personalized content\nand recommendations for your child."
                )
            )
                .dsText(.body, ink: .secondary)
                .multilineTextAlignment(.center)

            DSButton(
                AppStrings.auth("att.continue", defaultValue: "Continue"),
                width: .fill,
                accessibilityIdentifier: "att-continue"
            ) {
                Task { await requestATT() }
            }
            .disabled(!sceneIsReady)

            Spacer()
        }
        .padding(.horizontal, DSSpacing.space24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSColor.surfacePage)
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

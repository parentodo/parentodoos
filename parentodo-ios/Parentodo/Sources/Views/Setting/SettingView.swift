import SwiftUI

enum SettingViewLayout {
    // Figma 1:4416 adds a period order editor. Home still renders its sections
    // in TimeCategory.allCases order, so this key has no consumer yet.
    static let periodOrderKey = FamilyDataStore.homeCategoryOrderKey
}

struct SettingView: View {
    @Environment(AppState.self) var appState
    @Environment(FamilyDataStore.self) var store
    let authRepository: AuthRepositoryProtocol
    let session: SessionSigningOut
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol

    @State var viewModel: SettingViewModel?
    @State var accountDeletionViewModel: AccountDeletionViewModel?
    @State var showAccountDeletion = false
    @State var showBackupAlert = false
    @State var lifecycleError: String?
    @State var isEditingPeriodOrder = false
    @State var periodOrder: [TimeCategory] = []

    init(
        authRepository: AuthRepositoryProtocol,
        session: SessionSigningOut,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol
    ) {
        self.init(
            authRepository: authRepository,
            session: session,
            familyRepository: familyRepository,
            userRepository: userRepository,
            previewViewModel: nil
        )
    }

    init(
        authRepository: AuthRepositoryProtocol,
        session: SessionSigningOut,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        previewViewModel: SettingViewModel?
    ) {
        self.authRepository = authRepository
        self.session = session
        self.familyRepository = familyRepository
        self.userRepository = userRepository
        self._viewModel = State(initialValue: previewViewModel)
    }

    var body: some View {
        NavigationStack {
            settingsContent
                .verticalBarSafeArea()
        }
    }

}

private extension SettingView {

}

// MARK: - Share Sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

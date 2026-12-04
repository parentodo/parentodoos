import SwiftUI

enum SettingViewLayout {
    // Figma 1:4416 adds a period order editor. Home still renders its sections
    // in TimeCategory.allCases order, so this key has no consumer yet.
    static let periodOrderKey = FamilyDataStore.homeCategoryOrderKey
}

struct SettingView: View {
    @Environment(AppState.self) var appState
    @Environment(FamilyDataStore.self) var store
    let session: SessionSigningOut
    let accountDeletionServiceFactory: AccountDeletionServiceFactory

    @State var viewModel: SettingViewModel?
    @State var accountDeletionViewModel: AccountDeletionViewModel?
    @State var showAccountDeletion = false
    @State var showBackupAlert = false
    @State var lifecycleError: String?
    @State var isEditingPeriodOrder = false
    @State var periodOrder: [TimeCategory] = []

    init(
        session: SessionSigningOut,
        accountDeletionServiceFactory: AccountDeletionServiceFactory
    ) {
        self.init(
            session: session,
            accountDeletionServiceFactory: accountDeletionServiceFactory,
            previewViewModel: nil
        )
    }

    init(
        session: SessionSigningOut,
        accountDeletionServiceFactory: AccountDeletionServiceFactory,
        previewViewModel: SettingViewModel?
    ) {
        self.session = session
        self.accountDeletionServiceFactory = accountDeletionServiceFactory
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

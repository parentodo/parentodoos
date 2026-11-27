import SwiftUI

struct MainTabView: View {
    let authRepository: AuthRepositoryProtocol
    let session: SessionSigningOut
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol
    @Environment(FamilyDataStore.self) private var store
    @Environment(AppState.self) private var appState
    @Environment(NotificationResponseInbox.self) private var notificationInbox
    @Environment(RescheduleCoordinator.self) private var rescheduleCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: MainTab = .home
    @State private var showNewTodo = false
    @State private var showFilter = false
    @State private var externalModalActive = false
    @State private var dialogHost = RootDialogHost()

    init(
        authRepository: AuthRepositoryProtocol,
        session: SessionSigningOut,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol
    ) {
        self.authRepository = authRepository
        self.session = session
        self.familyRepository = familyRepository
        self.userRepository = userRepository
    }

    var body: some View {
        // The system tab bar: Liquid Glass on iOS 26 and later, a side bar on iPhone Duo, and it
        // insets each page's scroll content so the last row scrolls clear of it. Settings applies
        // `verticalBarSafeArea()` inside its own NavigationStack, which restores the window insets.
        TabView(selection: $selectedTab) {
            HomeView(
                showNewTodo: $showNewTodo, showFilter: $showFilter,
                isActive: selectedTab == .home && !externalModalActive
            )
                .verticalBarSafeArea()
                .tabItem { MainTabItem(tab: .home).label }
                .toolbar(tabBarVisibility, for: .tabBar)
                .tag(MainTab.home)

            ContentsView()
                .verticalBarSafeArea()
                .tabItem { MainTabItem(tab: .contents).label }
                .toolbar(tabBarVisibility, for: .tabBar)
                .tag(MainTab.contents)

            StatusView()
                .verticalBarSafeArea()
                .tabItem { MainTabItem(tab: .status).label }
                .toolbar(tabBarVisibility, for: .tabBar)
                .tag(MainTab.status)

            SettingView(
                authRepository: authRepository,
                session: session,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .tabItem { MainTabItem(tab: .setting).label }
                .toolbar(tabBarVisibility, for: .tabBar)
                .tag(MainTab.setting)
        }
        .tint(DSColor.inkAccent)
        .rootDialogHost(dialogHost)
        .onChange(of: appState.accountDeletionReauthLink) { _, link in
            if link != nil { selectedTab = .setting }
        }
        .analyticsScreen(selectedTab) { AnalyticsScreen(tab: $0) }
        .onChange(of: notificationInbox.readyIntent, initial: true) { _, intent in
            guard intent != nil else { return }
            selectedTab = .home
        }
        .sheet(isPresented: $showNewTodo, onDismiss: { externalModalActive = false }, content: {
            NewEditView(store: store).onAppear { externalModalActive = true }
                .analyticsScreen(.sheetNewTodo)
        })
        .sheet(isPresented: $showFilter, onDismiss: { externalModalActive = false }, content: {
            FilterView().onAppear { externalModalActive = true }
                .analyticsScreen(.sheetFilter)
        })
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                rescheduleCoordinator.rescheduleOnForeground()
            }
        }
    }

    /// A root dialog is modal, but the system tab bar draws above its scrim and stays tappable,
    /// so the bar hides while a dialog is up.
    private var tabBarVisibility: Visibility {
        dialogHost.modal == nil ? .automatic : .hidden
    }
}

/// `MainTab.icon` is already a String used elsewhere, so the tab's symbol lives on a wrapper.
private struct MainTabItem {
    let tab: MainTab

    var label: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .accessibilityLabel(title)
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var symbol: String {
        switch tab {
        case .home: "list.bullet.rectangle.portrait"
        case .contents: "list.bullet"
        case .status: "checkmark.circle"
        case .setting: "slider.horizontal.3"
        }
    }

    private var title: String {
        switch tab {
        case .home: AppStrings.common("tab.home", defaultValue: "Home")
        case .contents: AppStrings.common("tab.guides", defaultValue: "Guides")
        case .status: AppStrings.common("tab.status", defaultValue: "Status")
        case .setting: AppStrings.common("tab.settings", defaultValue: "Settings")
        }
    }

    private var accessibilityIdentifier: String {
        switch tab {
        case .home: "tab-home"
        case .contents: "tab-guides"
        case .status: "tab-status"
        case .setting: "tab-settings"
        }
    }
}

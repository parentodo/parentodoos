import SwiftUI

struct MainTabView: View {
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol
    @Environment(FamilyDataStore.self) private var store
    @Environment(NotificationResponseInbox.self) private var notificationInbox
    @Environment(RescheduleCoordinator.self) private var rescheduleCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: MainTab = .home
    @State private var showNewTodo = false
    @State private var showFilter = false
    @State private var externalModalActive = false

    init(
        authRepository: AuthRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol
    ) {
        self.authRepository = authRepository
        self.familyRepository = familyRepository
        self.userRepository = userRepository
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(
                showNewTodo: $showNewTodo, showFilter: $showFilter,
                isActive: selectedTab == .home && !externalModalActive
            )
                .toolbar(.hidden, for: .tabBar)
                .tag(MainTab.home)

            ContentsView()
                .toolbar(.hidden, for: .tabBar)
                .tag(MainTab.contents)

            StatusView()
                .toolbar(.hidden, for: .tabBar)
                .tag(MainTab.status)

            SettingView(
                authRepository: authRepository,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .toolbar(.hidden, for: .tabBar)
                .tag(MainTab.setting)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DSTabBar(
                selection: Binding(get: { MainTabItem(tab: selectedTab) }, set: { selectedTab = $0.tab }),
                tabs: MainTab.allCases.map(MainTabItem.init)
            )
                .ignoresSafeArea(.keyboard)
        }
        .tint(DSColor.inkAccent)
        .rootDialogHost()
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
}

/// `MainTab.icon` is already a String used elsewhere, so the bar's `Image` icon lives on a wrapper.
private struct MainTabItem: DSTabItem {
    let tab: MainTab

    var icon: Image {
        switch tab {
        case .home: Image(systemName: "list.bullet.rectangle.portrait")
        case .contents: Image(systemName: "list.bullet")
        case .status: Image(systemName: "checkmark.circle")
        case .setting: Image(systemName: "slider.horizontal.3")
        }
    }

    var accessibilityLabel: String {
        switch tab {
        case .home: AppStrings.common("tab.home", defaultValue: "Home")
        case .contents: AppStrings.common("tab.guides", defaultValue: "Guides")
        case .status: AppStrings.common("tab.status", defaultValue: "Status")
        case .setting: AppStrings.common("tab.settings", defaultValue: "Settings")
        }
    }

    var accessibilityIdentifier: String {
        switch tab {
        case .home: "tab-home"
        case .contents: "tab-guides"
        case .status: "tab-status"
        case .setting: "tab-settings"
        }
    }
}

import SwiftUI

struct MainTabView: View {
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol
    @Environment(FamilyDataStore.self) private var store
    @Environment(RescheduleCoordinator.self) private var rescheduleCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: MainTab = .home
    @State private var showNewTodo = false
    @State private var showFilter = false

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(showNewTodo: $showNewTodo, showFilter: $showFilter)
                .tabItem {
                    Image(systemName: "list.bullet.rectangle.portrait")
                    Text(AppStrings.localized("tab.home", defaultValue: "Home"))
                }
                .tag(MainTab.home)
                .accessibilityIdentifier("tab-home")

            ContentsView()
                .tabItem {
                    Image(systemName: "list.bullet")
                    Text(AppStrings.localized("tab.guides", defaultValue: "Guides"))
                }
                .tag(MainTab.contents)
                .accessibilityIdentifier("tab-guides")

            ActivityFeedView()
                .tabItem {
                    Image(systemName: "clock.arrow.circlepath")
                    Text(AppStrings.localized("tab.activity", defaultValue: "Activity"))
                }
                .tag(MainTab.activity)
                .accessibilityIdentifier("tab-activity")

            StatusView()
                .tabItem {
                    Image(systemName: "checkmark.circle")
                    Text(AppStrings.localized("tab.status", defaultValue: "Status"))
                }
                .tag(MainTab.status)
                .accessibilityIdentifier("tab-status")

            SettingView(
                authRepository: authRepository,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .tabItem {
                    Image(systemName: "slider.horizontal.3")
                    Text(AppStrings.localized("tab.settings", defaultValue: "Settings"))
                }
                .tag(MainTab.setting)
                .accessibilityIdentifier("tab-settings")
        }
        .tint(.parentodoPinkDark)
        .sheet(isPresented: $showNewTodo) {
            NewEditView(store: store)
        }
        .sheet(isPresented: $showFilter) {
            FilterView()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                rescheduleCoordinator.rescheduleOnForeground()
            }
        }
    }
}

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
                    Label {
                        Text(AppStrings.localized("tab.home", defaultValue: "Home"))
                    } icon: {
                        Image(systemName: "list.bullet.rectangle.portrait")
                    }
                    .accessibilityIdentifier("tab-home")
                }
                .tag(MainTab.home)
                .accessibilityIdentifier("tab-home")

            ContentsView()
                .tabItem {
                    Label {
                        Text(AppStrings.localized("tab.guides", defaultValue: "Guides"))
                    } icon: {
                        Image(systemName: "list.bullet")
                    }
                    .accessibilityIdentifier("tab-guides")
                }
                .tag(MainTab.contents)
                .accessibilityIdentifier("tab-guides")

            ActivityFeedView()
                .tabItem {
                    Label {
                        Text(AppStrings.localized("tab.activity", defaultValue: "Activity"))
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("tab-activity")
                }
                .tag(MainTab.activity)
                .accessibilityIdentifier("tab-activity")

            StatusView()
                .tabItem {
                    Label {
                        Text(AppStrings.localized("tab.status", defaultValue: "Status"))
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .accessibilityIdentifier("tab-status")
                }
                .tag(MainTab.status)
                .accessibilityIdentifier("tab-status")

            SettingView(
                authRepository: authRepository,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .tabItem {
                    Label {
                        Text(AppStrings.localized("tab.settings", defaultValue: "Settings"))
                    } icon: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("tab-settings")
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

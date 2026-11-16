import SwiftUI
import UIKit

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
        Self.configureTabBarAppearance()
    }

    private static func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(DSColor.surfacePage)
        appearance.shadowColor = .clear

        let idle = UIColor(DSColor.inkBody)
        let active = UIColor(DSColor.fillPrimary)

        let item = appearance.stackedLayoutAppearance
        item.normal.iconColor = idle
        item.normal.titleTextAttributes = [
            .foregroundColor: idle,
            .font: UIFont.systemFont(ofSize: 10, weight: .bold)
        ]
        item.selected.iconColor = active
        item.selected.titleTextAttributes = [
            .foregroundColor: active,
            .font: UIFont.systemFont(ofSize: 10, weight: .bold)
        ]

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(
                showNewTodo: $showNewTodo, showFilter: $showFilter,
                isActive: selectedTab == .home && !externalModalActive
            )
                .tabItem {
                    Label {
                        Text(AppStrings.common("tab.home", defaultValue: "Home"))
                    } icon: {
                        Image(systemName: "list.bullet.rectangle.portrait")
                            .accessibilityLabel(AppStrings.common("tab.home", defaultValue: "Home"))
                    }
                    .accessibilityIdentifier("tab-home")
                }
                .tag(MainTab.home)

            ContentsView()
                .tabItem {
                    Label {
                        Text(AppStrings.common("tab.guides", defaultValue: "Guides"))
                    } icon: {
                        Image(systemName: "list.bullet")
                            .accessibilityLabel(AppStrings.common("tab.guides", defaultValue: "Guides"))
                    }
                    .accessibilityIdentifier("tab-guides")
                }
                .tag(MainTab.contents)

            StatusView()
                .tabItem {
                    Label {
                        Text(AppStrings.common("tab.status", defaultValue: "Status"))
                    } icon: {
                        Image(systemName: "checkmark.circle")
                            .accessibilityLabel(AppStrings.common("tab.status", defaultValue: "Status"))
                    }
                    .accessibilityIdentifier("tab-status")
                }
                .tag(MainTab.status)

            SettingView(
                authRepository: authRepository,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .tabItem {
                    Label {
                        Text(AppStrings.common("tab.settings", defaultValue: "Settings"))
                    } icon: {
                        Image(systemName: "slider.horizontal.3")
                            .accessibilityLabel(AppStrings.common("tab.settings", defaultValue: "Settings"))
                    }
                    .accessibilityIdentifier("tab-settings")
                }
                .tag(MainTab.setting)
        }
        .tint(DSColor.fillPrimary)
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

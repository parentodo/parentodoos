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
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: 0x1E1A18) : UIColor(hex: 0xFFF7F6)
        }
        appearance.shadowColor = .clear

        let idle = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: 0xC9BEB8) : UIColor(hex: 0x7D6E6A)
        }
        let active = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: 0xFF9A9A) : UIColor(hex: 0xE64042)
        }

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
        .tint(Color(hex: 0xE64042))
        .onChange(of: notificationInbox.readyIntent, initial: true) { _, intent in
            guard intent != nil else { return }
            selectedTab = .home
        }
        .sheet(isPresented: $showNewTodo, onDismiss: { externalModalActive = false }, content: {
            NewEditView(store: store).onAppear { externalModalActive = true }
        })
        .sheet(isPresented: $showFilter, onDismiss: { externalModalActive = false }, content: {
            FilterView().onAppear { externalModalActive = true }
        })
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                rescheduleCoordinator.rescheduleOnForeground()
            }
        }
    }
}

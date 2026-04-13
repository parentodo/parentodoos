import SwiftUI

struct MainTabView: View {
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol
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
                    Text("Home")
                }
                .tag(MainTab.home)

            ContentsView()
                .tabItem {
                    Image(systemName: "list.bullet")
                    Text("Guides")
                }
                .tag(MainTab.contents)

            StatusView()
                .tabItem {
                    Image(systemName: "checkmark.circle")
                    Text("Status")
                }
                .tag(MainTab.status)

            SettingView(
                authRepository: authRepository,
                familyRepository: familyRepository,
                userRepository: userRepository
            )
                .tabItem {
                    Image(systemName: "slider.horizontal.3")
                    Text("Settings")
                }
                .tag(MainTab.setting)
        }
        .tint(.parentodoPinkDark)
        .sheet(isPresented: $showNewTodo) {
            NewEditView()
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

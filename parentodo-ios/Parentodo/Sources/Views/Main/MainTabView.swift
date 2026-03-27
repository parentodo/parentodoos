import SwiftUI

struct MainTabView: View {
    let authRepository: AuthRepositoryProtocol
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
                    Text("Contents")
                }
                .tag(MainTab.contents)

            StatusView()
                .tabItem {
                    Image(systemName: "checkmark.circle")
                    Text("Status")
                }
                .tag(MainTab.status)

            SettingView(authRepository: authRepository)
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
    }
}

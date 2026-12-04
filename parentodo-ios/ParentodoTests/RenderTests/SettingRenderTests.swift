import Foundation
import Testing
import SwiftUI
@testable import Parentodo

@Suite("SettingView Render")
struct SettingViewRenderTests {
    @Test("renders without viewModel")
    @MainActor func nilViewModelRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let store = FamilyDataStore()
        let view = SettingView(
            session: MockSession(),
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: auth, userRepository: user, session: MockSession()
            )
        )
        let appState = RenderTestHelpers.makeAppState(flow: .main)
        let hosted = view.environment(appState).environment(store).frame(width: 393, height: 852)
        let image = RenderTestHelpers.snapshot(hosted).cgImage
        #expect(image != nil)
    }

    @Test("renders with pre-injected viewModel")
    @MainActor func injectedViewModelRender() {
        let auth = MockAuthRepository()
        let appState = RenderTestHelpers.makeAppState(flow: .main)
        let user = MockUserRepository()
        let store = FamilyDataStore()
        let vm = SettingViewModel(session: MockSession(auth: auth), store: store, appState: appState)
        let view = SettingView(
            session: MockSession(),
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: auth, userRepository: user, session: MockSession()
            ),
            previewViewModel: vm
        )
        let hosted = view.environment(appState).environment(store).frame(width: 393, height: 852)
        let image = RenderTestHelpers.snapshot(hosted).cgImage
        #expect(image != nil)
    }

}

@Suite("SortSettingsView Render")
struct SortSettingsViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let view = SortSettingsView()
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

import SwiftUI
@testable import Parentodo

@MainActor
enum RenderTestHelpers {
    static func makeAppState(flow: AppState.AppFlow = .main) -> AppState {
        let state = AppState()
        state.currentFlow = flow
        return state
    }

    static func render<V: View>(_ view: V) -> CGImage? {
        let store = FamilyDataStore()
        let hosted = view.environment(store).frame(width: 393, height: 852)
        return ImageRenderer(content: hosted).cgImage
    }

    static func renderWithAppState<V: View>(
        _ view: V,
        flow: AppState.AppFlow = .main
    ) -> CGImage? {
        let appState = makeAppState(flow: flow)
        let store = FamilyDataStore()
        let hosted = view.environment(appState).environment(store).frame(width: 393, height: 852)
        return ImageRenderer(content: hosted).cgImage
    }
}

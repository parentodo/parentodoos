import Testing
import SwiftUI
@testable import Parentodo

@Suite("ContentsView Extended Render")
struct ContentsViewExtendedRenderTests {

    @Test("renders ContentsView with default guides")
    @MainActor func renderDefault() {
        let view = ContentsView()
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

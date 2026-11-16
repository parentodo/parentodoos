import Testing
import SwiftUI
@testable import Parentodo

@Suite("Render Test Probe")
struct RenderTestProbe {
    @Test("ContentsView body registers coverage via ImageRenderer")
    @MainActor func contentsViewRenders() {
        let store = FamilyDataStore()
        let view = ContentsView().environment(store)
        let renderer = ImageRenderer(content: view.frame(width: 393, height: 852).feltRasterization(.inline))
        #expect(renderer.cgImage != nil)
    }
}

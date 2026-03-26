import Testing
import SwiftUI
@testable import Parentodo

@Suite("Render Test Probe")
struct RenderTestProbe {
    @Test("ContentsView body registers coverage via ImageRenderer")
    @MainActor func contentsViewRenders() {
        let view = ContentsView()
        let renderer = ImageRenderer(content: view.frame(width: 393, height: 852))
        #expect(renderer.cgImage != nil)
    }
}

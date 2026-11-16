import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Felt surface layout (D-28)")
@MainActor
struct FeltSurfaceLayoutTests {
    private let surface = FeltSurface(color: .white, shape: .rounded(16), brushWidth: 19, shadow: FeltScenes.cardShadow)

    private func fittingSize<V: View>(_ view: V) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 375, height: 800))
    }

    @Test("the modifier does not change the layout size")
    func sizeIsUnchanged() {
        let plain = Text("リスケ 9").padding(12)
        #expect(fittingSize(plain.feltSurface(surface)) == fittingSize(plain))
        let fixed = Color.clear.frame(width: 341, height: 50)
        #expect(fittingSize(fixed.feltSurface(surface)) == CGSize(width: 341, height: 50))
    }
}

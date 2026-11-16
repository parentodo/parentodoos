import Testing
import SwiftUI
@testable import Parentodo

@Suite("SharedComponents")
struct SharedComponentsTests {

    @Test("zenMaru role adapter returns Font values")
    func fontHelpers() {
        let body = Font.zenMaru(DSFont.body)
        let scaled = Font.zenMaru(DSFont.titleCard, relativeTo: .title3)
        #expect(type(of: body) == Font.self)
        #expect(type(of: scaled) == Font.self)
    }

    @Test("AppFlow Equatable conformance works")
    func appFlowEquatable() {
        #expect(AppState.AppFlow.splash == AppState.AppFlow.splash)
        #expect(AppState.AppFlow.splash != AppState.AppFlow.main)
    }

    @Test("StatusPeriod has 4 cases")
    func statusPeriodCases() {
        #expect(StatusPeriod.allCases.count == 4)
    }

}

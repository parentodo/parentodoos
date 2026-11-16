import Testing
import SwiftUI
@testable import Parentodo

@Suite("SharedComponents")
struct SharedComponentsTests {

    @Test("zenMaru font helpers return Font values")
    func fontHelpers() {
        let bold = Font.zenMaru(16)
        let regular = Font.zenMaruRegular(16)
        let medium = Font.zenMaruMedium(16)
        #expect(type(of: bold) == Font.self)
        #expect(type(of: regular) == Font.self)
        #expect(type(of: medium) == Font.self)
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

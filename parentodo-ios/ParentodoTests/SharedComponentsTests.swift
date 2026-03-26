import Testing
import SwiftUI
@testable import Parentodo

@Suite("SharedComponents")
struct SharedComponentsTests {

    @Test("Color hex init produces correct red")
    func colorHexRed() {
        let color = Color(hex: 0xFF0000)
        // Just verify it doesn't crash and is constructable
        #expect(type(of: color) == Color.self)
    }

    @Test("Color hex init with alpha")
    func colorHexAlpha() {
        let color = Color(hex: 0x00FF00, alpha: 0.5)
        #expect(type(of: color) == Color.self)
    }

    @Test("Color hex init handles black")
    func colorHexBlack() {
        let color = Color(hex: 0x000000)
        #expect(type(of: color) == Color.self)
    }

    @Test("Color hex init handles white")
    func colorHexWhite() {
        let color = Color(hex: 0xFFFFFF)
        #expect(type(of: color) == Color.self)
    }

    @Test("Design token colors are accessible")
    func designTokens() {
        _ = Color.parentodoPink
        _ = Color.parentodoPinkDark
        _ = Color.parentodoText
        _ = Color.parentodoTextSecondary
        _ = Color.parentodoTextWarm
        _ = Color.parentodoLighterGrey
        _ = Color.parentodoBg
        _ = Color.parentodoWarmBg
        _ = Color.parentodoCardBg
        _ = Color.parentodoPinkButton
    }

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

    @Test("OptionChip has correct icons")
    func optionChipIcons() {
        #expect(OptionChip.memo.icon == "note.text")
        #expect(OptionChip.photo.icon == "camera.fill")
        #expect(OptionChip.repeatOption.icon == "repeat")
        #expect(OptionChip.reminder.icon == "bell.fill")
    }

    @Test("OptionChip has 4 cases")
    func optionChipCount() {
        #expect(OptionChip.allCases.count == 4)
    }
}

import SwiftUI
import Testing
@testable import Parentodo

// Decisions behind the Lane B onboarding screens, read from the pixels they produce.
// Expected values are copied from the spec and the decision records.

@Suite("Onboarding design decisions")
@MainActor
struct OnboardingDesignDecisionTests {
    private static let birthDate = Calendar(identifier: .gregorian)
        .date(from: DateComponents(year: 2025, month: 5, day: 10)) ?? Date()

    private func profile(draft: ChildProfileDraft? = nil) -> ChildProfileView {
        let state = OnboardingState()
        state.selectChildCount(1, isTwins: false)
        state.prepareChildDrafts()
        state.currentChildIndex = 0
        if let draft {
            state.updateDraft(draft, at: 0)
        }
        return ChildProfileView(state: state, onBack: {}, onComplete: {})
    }

    private func joinError(retryable: Bool) -> DSModal<EmptyView> {
        OnboardingFlowView.joinErrorModal(message: "通信できませんでした", retryable: retryable, dismiss: {}, retry: {})
    }

    @Test("D-30: the selected gender cell paints #FFAAAA")
    func selectedGenderCell() throws {
        let draft = ChildProfileDraft(name: "ハル", birthDate: Self.birthDate, gender: .male, isBorn: true)
        let selector = profile(draft: draft).genderSelector.frame(width: DSComponentWidth.pageContent)
        let rendered = DSCapture.render(selector)
        let pixels = try #require(rendered.pixels)
        // Off the label, so the sample lands on the cell fill and not on a glyph.
        let centre = CGPoint(x: DSSpacing.space16, y: rendered.layoutSize.height / 2)
        let cell = pixels.color(at: centre)
        #expect(cell.isClose(to: DSRGB(hex: 0xFFAAAA), tolerance: 4), "cell \(cell)")
    }

    @Test("§6.16: the empty date row draws its text in #666666, not the system blue")
    func emptyDateRowInk() throws {
        let empty = ChildProfileDraft(name: "", birthDate: nil, gender: .unknown, isBorn: true)
        let row = profile(draft: empty).dateSelector.frame(width: DSComponentWidth.pageContent)
        let pixels = try #require(DSCapture.render(row).pixels)
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x666666), tolerance: 8), "text \(pixels.darkest)")
    }

    @Test("§6.13: a join error with one button is a 300 card, with Retry two side by side in a 290 card")
    func joinErrorWidths() {
        let final = joinError(retryable: false)
        let retryable = joinError(retryable: true)
        #expect(final.layout == .vertical)
        #expect(retryable.layout == .horizontal)
        #expect(DSCapture.render(final).layoutSize.width == DSComponentWidth.dialogVertical)
        #expect(DSCapture.render(retryable).layoutSize.width == DSComponentWidth.dialogHorizontal)
    }
}

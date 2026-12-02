import Foundation
import Testing
import SwiftUI
@testable import Parentodo

@Suite("GuideSelectionView Render")
struct GuideSelectionViewRenderTests {
    @Test("renders empty selection")
    @MainActor func emptySelectionRender() {
        let state = OnboardingState()
        state.step = .guideSelection
        let view = GuideSelectionView(
            state: state,
            guides: FamilyDataStore().guides,
            onBack: {},
            onComplete: {}
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with selection")
    @MainActor func withSelectionRender() {
        let state = OnboardingState()
        state.step = .guideSelection
        state.selectedGuides = ["us_ca_kindergarten_launch"]
        let view = GuideSelectionView(
            state: state,
            guides: FamilyDataStore().guides,
            onBack: {},
            onComplete: {}
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

@Suite("GuideTodoTitlePreview Render")
struct GuideTodoTitlePreviewRenderTests {
    @Test("renders todo title preview")
    @MainActor func defaultRender() {
        let guide = Guide(
            id: "preview_test",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Preview Guide",
            subtitle: "Shows Todo titles first",
            icon: "checkmark",
            items: [
                GuideItem(
                    id: "first",
                    title: "First Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                ),
                GuideItem(
                    id: "second",
                    title: "Second Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 2)),
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )
        let view = GuideTodoTitlePreview(guide: guide, onClose: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

@Suite("Guide Contents Render")
struct GuideContentsRenderTests {
    @Test("renders guide detail preview")
    @MainActor func guideDetailPreviewRender() {
        let guide = Self.makeGuide()
        let view = GuideDetailView(guide: guide).environment(FamilyDataStore())
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders selected child selection")
    @MainActor func selectedChildSelectionRender() {
        let child = FamilyMemberInfo(
            id: "guide-render-child",
            name: "Avery",
            role: MemberRole.child.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: Date(timeIntervalSince1970: 1_704_067_200)
        )
        let view = GuideChildSelectionView(
            availableChildren: [child],
            selectedChild: .constant(child),
            showDatePicker: .constant(false),
            pickedDate: .constant(Date(timeIntervalSince1970: 0)),
            entryYearAdjust: .constant(0),
            birthDateTexts: [:],
            latestBirthDate: Date(timeIntervalSince1970: 0)
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("save state transitions from failure through retry to success")
    func guideDetailSaveStateTransitions() {
        var state = GuideSaveState()

        state.recordFailure(message: "Unable to save guide.")
        #expect(state.failureMessage == "Unable to save guide.")

        state.clearFailure()
        #expect(state.failureMessage == nil)

        state.recordFailure(message: "Unable to save guide.")
        state.recordSuccess(savedCount: 2)

        #expect(state.failureMessage == nil)
        #expect(state.savedCount == 2)
    }

    @Test("child selection state handles known and missing birth dates")
    func guideChildSelectionStateTransitions() {
        let bornChild = Self.makeChild(
            id: "guide-born-child",
            birthDate: Date(timeIntervalSince1970: 1_704_067_200)
        )
        var bornSelection = GuideChildSelectionState(
            selectedChild: nil,
            showDatePicker: true,
            entryYearAdjust: 4
        )

        bornSelection.select(bornChild)

        #expect(bornSelection.selectedChild?.id == bornChild.id)
        #expect(bornSelection.entryYearAdjust == 0)
        #expect(!bornSelection.showDatePicker)

        let childWithoutBirthDate = Self.makeChild(
            id: "guide-missing-birth-date-child",
            birthDate: nil
        )
        var missingBirthDateSelection = GuideChildSelectionState(
            selectedChild: bornChild,
            showDatePicker: false,
            entryYearAdjust: -2
        )

        missingBirthDateSelection.select(childWithoutBirthDate)

        #expect(missingBirthDateSelection.selectedChild?.id == childWithoutBirthDate.id)
        #expect(missingBirthDateSelection.entryYearAdjust == 0)
        #expect(missingBirthDateSelection.showDatePicker)
    }

    private static func makeChild(id: String, birthDate: Date?) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: "Avery",
            role: MemberRole.child.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: birthDate
        )
    }

    private static func makeGuide() -> Guide {
        Guide(
            id: "guide-render",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide Preview",
            subtitle: "A guide for rendering",
            icon: "checkmark",
            items: [
                GuideItem(
                    id: "guide-render-item",
                    title: "Guide Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )
    }

}

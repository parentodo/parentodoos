import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Captures the Guide surfaces (baseline section 6, Lane C) at 390pt wide with the bundled JP
// Guides and writes PNGs to $DS_CAPTURE_OUT (pass it as TEST_RUNNER_DS_CAPTURE_OUT). For ja copy,
// set `language: ja` and `region: JP` in the test plan's defaultOptions for the run: the scheme's
// test plan overrides -testLanguage. Without the variable the screens still render.

@Suite("Guide design capture", .serialized)
@MainActor
struct GuideDesignCaptureRenderTests {
    private static let screen = CGSize(width: 390, height: 844)

    private static let child = FamilyMemberInfo(
        id: "capture-child", name: "ハル", role: MemberRole.child.rawValue, gender: "Boy",
        isBorn: true, birthDate: DateComponents(calendar: .init(identifier: .gregorian), year: 2013, month: 5, day: 4).date,
        archivedAt: nil
    )

    private static let childWithoutBirthDate = FamilyMemberInfo(
        id: "capture-child-undated", name: "ミナ", role: MemberRole.child.rawValue, gender: "Girl",
        isBorn: true, birthDate: nil, archivedAt: nil
    )

    private func guide() throws -> Guide {
        try #require(GuideLoader.loadAll(region: "JP").first { $0.id == "jp_middle_school_1" })
    }

    private func store() -> FamilyDataStore {
        let store = FamilyDataStore()
        store.members = [Self.child, Self.childWithoutBirthDate]
        store.isLoaded = true
        return store
    }

    private func capture<V: View>(
        _ view: V, name: String, height: CGFloat = screen.height, bottomInset: CGFloat = 0
    ) throws {
        let size = CGSize(width: Self.screen.width, height: height)
        let hosted = view
            .environment(store())
            .environment(AppState())
            .frame(width: size.width, height: bottomInset > 0 ? nil : size.height)
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.additionalSafeAreaInsets.bottom = bottomInset
        controller.view.bounds = CGRect(origin: .zero, size: size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let data = try #require(image.pngData(), "\(name) rendered")
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func assignment(
        _ guide: Guide, selected: FamilyMemberInfo?, showDatePicker: Bool = false
    ) -> some View {
        let items = selected == nil ? [] : resolvedItems(guide)
        let preview = GuidePreview(
            isSchoolGuide: guide.anchorType == .schoolEntryDate,
            anchorIsReady: true,
            anchorDate: nil,
            entryYearDisplay: selected == nil ? nil : "2026年4月",
            entryYearAdjustmentDisplay: "",
            items: items,
            futureItemCount: items.count { !$0.isPast }
        )
        return GuideAssignmentView(
            guide: guide,
            availableChildren: [Self.child, Self.childWithoutBirthDate],
            preview: selected == nil ? nil : preview,
            birthDateTexts: [:],
            latestBirthDate: Self.child.birthDate ?? Date(timeIntervalSince1970: 0),
            isSaving: false,
            selectedChild: .constant(selected),
            showDatePicker: .constant(showDatePicker),
            pickedDate: .constant(Self.child.birthDate ?? Date(timeIntervalSince1970: 0)),
            entryYearAdjust: .constant(0),
            onClose: {},
            onSave: {}
        )
        .background(DSColor.surfacePage)
    }

    private func resolvedItems(_ guide: Guide) -> [ResolvedGuideEntry] {
        let anchor = DateComponents(calendar: .init(identifier: .gregorian), year: 2026, month: 4, day: 1).date ?? .now
        return guide.items.sorted { $0.sortOrder < $1.sortOrder }.map { item in
            let window = ScheduleResolver.resolve(anchor: anchor, rule: item.scheduleRule)
            return ResolvedGuideEntry(item: item, window: window, isPast: item.sortOrder <= 1)
        }
    }

    @Test("10 onboarding Guide selection")
    func onboardingSelection() throws {
        let state = OnboardingState()
        state.step = .guideSelection
        let guides = FamilyDataStore().guides
        try capture(GuideSelectionView(state: state, guides: guides, onBack: {}, onComplete: {}), name: "10_onboarding03")
        state.selectedGuides = [try guide().id]
        try capture(GuideSelectionView(state: state, guides: guides, onBack: {}, onComplete: {}), name: "10_onboarding03_selected")
    }

    @Test("10 Guide card without a photo")
    func cardWithoutPhoto() throws {
        let guide = try #require(
            GuideLoader.loadAll(region: "US").first { $0.id == "us_ca_kindergarten_launch" }
        )
        let card = GuideSelectionCard(
            guide: guide, isSelected: false, targetText: "", onPreview: {}, onToggle: {}
        )
        try capture(card.padding(DSSpacing.space24), name: "10_card_no_photo", height: 260)
    }

    @Test("11 and 12 Guide preview")
    func preview() throws {
        let guide = try guide()
        let onboarding = GuideTodoTitlePreview(
            guide: guide, primaryTitle: AppStrings.common("app.action.add", defaultValue: "Add"),
            primaryIdentifier: "onboarding-guide-preview-confirm",
            closeTitle: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
            closeIdentifier: "onboarding-guide-preview-close", onPrimary: {}, onClose: {}
        )
        try capture(onboarding, name: "11_onboarding03_detail_a")
        try capture(GuideDetailView(guide: guide), name: "11_onboarding03_detail_a_contents")
        try capture(onboarding, name: "12_onboarding03_detail_b_full", height: 1600)
        let unmapped = try #require(
            GuideLoader.loadAll(region: "US").first { $0.id == "us_ca_kindergarten_launch" }
        )
        try capture(GuideDetailView(guide: unmapped), name: "11_preview_no_photo")
    }

    @Test("13 and 14 Guide assignment")
    func assignmentSteps() throws {
        let guide = try guide()
        try capture(assignment(guide, selected: Self.child), name: "13_onboarding03_detail_c")
        try capture(assignment(guide, selected: Self.child), name: "13_onboarding03_detail_c_full", height: 1600)
        try capture(assignment(guide, selected: nil), name: "14_x_guide_assignment")
        try capture(
            assignment(guide, selected: Self.childWithoutBirthDate, showDatePicker: true),
            name: "14_x_guide_assignment_birthdate"
        )
        try capture(
            assignment(guide, selected: Self.childWithoutBirthDate, showDatePicker: true),
            name: "14_x_guide_assignment_birthdate_full", height: 1600
        )
    }

    @Test("Guide action bar over a 34pt home indicator")
    func actionBarOverHomeIndicator() throws {
        let guide = try guide()
        try capture(
            GuideTodoTitlePreview(guide: guide, primaryTitle: "Add", onPrimary: {}, onClose: {}),
            name: "inset34_preview", bottomInset: 34
        )
        try capture(assignment(guide, selected: Self.child), name: "inset34_assignment", bottomInset: 34)
    }

    @Test("15 Guides tab")
    func contents() throws {
        try capture(ContentsView(), name: "15_contents")
    }
}

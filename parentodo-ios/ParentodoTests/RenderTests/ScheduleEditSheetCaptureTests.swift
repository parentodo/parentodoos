import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Captures the Edit Schedule sheet at 390x844 and 430x932 @3x in three states and writes PNGs to
// $DS_CAPTURE_OUT (pass it as TEST_RUNNER_DS_CAPTURE_OUT). Without the variable the sheet still renders.
// The sheet sits on a dimmed screen at the height its detent gives it.

@Suite("Schedule edit sheet capture", .serialized)
@MainActor
struct ScheduleEditSheetCaptureTests {
    private static let screens: [CGSize] = [CGSize(width: 390, height: 844), CGSize(width: 430, height: 932)]
    private static let largeDetentTopGap: CGFloat = 57

    private static func isoDate(dayOffset: Int) -> String {
        (Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()).isoDateString
    }

    private static func store(window: (start: Int, end: Int)) -> (FamilyDataStore, Todo) {
        let todo = Todo(
            id: "capture-schedule", guideId: nil, title: "健診の予約", sortOrder: 1,
            windowStart: isoDate(dayOffset: window.start), windowEnd: isoDate(dayOffset: window.end),
            precision: .week, dueAt: nil, memo: nil, status: .pending, completedAt: nil, taskType: nil,
            createdAt: nil
        )
        let store = FamilyDataStore()
        store.familyId = "capture-family"
        store.todos = [todo]
        store.isLoaded = true
        return (store, todo)
    }

    @Test("schedule-edit-unchanged, -preview and -past-disabled at both widths")
    func captureStates() throws {
        for screen in Self.screens {
            let unchanged = Self.store(window: (start: 3, end: 9))
            try capture(ScheduleEditViewModel(todo: unchanged.1, store: unchanged.0), "unchanged", screen)

            let moved = Self.store(window: (start: 3, end: 9))
            let preview = ScheduleEditViewModel(todo: moved.1, store: moved.0)
            preview.adjustWeeks(1)
            try capture(preview, "preview", screen)

            let current = Self.store(window: (start: -2, end: 4))
            try capture(ScheduleEditViewModel(todo: current.1, store: current.0), "past-disabled", screen)
        }
    }

    private final class FittedHeight {
        var value: CGFloat = 0
    }

    private func sheet(
        _ viewModel: ScheduleEditViewModel, height: CGFloat, screen: CGSize, fitted: FittedHeight
    ) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.2)
            ScheduleEditSheet(viewModel: viewModel)
                .onPreferenceChange(ScheduleEditFittedHeightKey.self) { fitted.value = $0 }
                .frame(height: height)
                .background(DSColor.surfacePage)
                .clipShape(UnevenRoundedRectangle(
                    topLeadingRadius: DSRadius.surface, topTrailingRadius: DSRadius.surface
                ))
        }
        .environment(\.locale, Locale(identifier: "en_US"))
        .frame(width: screen.width, height: screen.height)
    }

    /// Renders once at the large detent to read the height the sheet asks for, then again at it.
    private func capture(_ viewModel: ScheduleEditViewModel, _ state: String, _ screen: CGSize) throws {
        let large = screen.height - Self.largeDetentTopGap
        let fitted = FittedHeight()
        _ = render(sheet(viewModel, height: large, screen: screen, fitted: fitted), size: screen)
        #expect(fitted.value > 0 && fitted.value < large, "\(state) did not fit its content: \(fitted.value)")
        let bottomInset = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.safeAreaInsets.bottom ?? 0
        let height = fitted.value > 0 ? min(fitted.value + bottomInset, large) : large
        let image = render(sheet(viewModel, height: height, screen: screen, fitted: FittedHeight()), size: screen)
        #expect(image.size == screen)

        guard let outDir = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !outDir.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let name = "schedule-edit-\(state)-\(Int(screen.width)).png"
        try #require(image.pngData()).write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }

    private func render<V: View>(_ view: V, size: CGSize) -> UIImage {
        let controller = UIHostingController(rootView: view.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        return image
    }
}

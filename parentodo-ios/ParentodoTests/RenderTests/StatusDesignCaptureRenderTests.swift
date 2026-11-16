import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Status tab capture for the design-system restyle: one fixture with Members, one active Guide,
// one unsubscribed Guide and Todos in every status, rendered at 390x844 @3x.
// PNGs go to $DS_CAPTURE_OUT (pass it as TEST_RUNNER_DS_CAPTURE_OUT); without it nothing is written.

@Suite("Status design capture")
@MainActor
struct StatusDesignCaptureRenderTests {
    private static let size = CGSize(width: 390, height: 844)

    private func render(_ store: FamilyDataStore, name: String) throws {
        let hosted = StatusView()
            .environment(store)
            .frame(width: Self.size.width, height: Self.size.height)
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: Self.size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let data = try #require(image.pngData(), "\(name) rendered")
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private static func member(_ id: String, _ name: String, gender: String) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: name, role: MemberRole.child.rawValue, gender: gender,
            isBorn: true, birthDate: Calendar.current.date(byAdding: .year, value: -3, to: Date()), archivedAt: nil
        )
    }

    private static func todo(_ id: String, guideId: String? = nil, memberId: String?, status: TodoStatus) -> Todo {
        let today = Date().isoDateString
        return Todo(
            id: id, guideId: guideId, sourceGuideId: guideId, title: "Todo \(id)",
            subjectKindOverride: memberId == nil ? .family : nil, subjectMemberIdOverride: memberId,
            sortOrder: 1, windowStart: today, windowEnd: today, precision: .day,
            dueAt: nil, memo: nil, status: status,
            completedAt: status == .done ? Date() : nil, occurredOn: status == .done ? today : nil,
            taskType: nil, createdAt: nil
        )
    }

    private func fixture() throws -> FamilyDataStore {
        let guides = GuideLoader.loadAll(region: "JP")
        let active = try #require(guides.first, "a bundled JP Guide")
        let unsubscribed = try #require(guides.dropFirst().first, "a second bundled JP Guide")
        let store = FamilyDataStore()
        store.members = [Self.member("m1", "ハル", gender: "Boy"), Self.member("m2", "ミオ", gender: "Girl")]
        store.availableGuides = guides
        store.activeGuides = [
            GuideRecord(id: active.id, sourceGuideId: active.id, anchorType: .birthDate),
            GuideRecord(
                id: unsubscribed.id, sourceGuideId: unsubscribed.id, anchorType: .birthDate, unsubscribedAt: Date()
            )
        ]
        store.todos = [
            Self.todo("g1", guideId: active.id, memberId: "m1", status: .done),
            Self.todo("g2", guideId: active.id, memberId: "m1", status: .done),
            Self.todo("g3", guideId: active.id, memberId: "m1", status: .pending),
            Self.todo("g4", guideId: active.id, memberId: "m1", status: .pending),
            Self.todo("c1", memberId: "m2", status: .done),
            Self.todo("c2", memberId: "m2", status: .pending),
            Self.todo("f1", memberId: nil, status: .done),
            Self.todo("f2", memberId: nil, status: .archived)
        ]
        store.isLoaded = true
        return store
    }

    @Test("Status with Members and Guides")
    func status() throws {
        try render(try fixture(), name: "status")
    }

    @Test("Status with no data")
    func statusEmpty() throws {
        try render(FamilyDataStore(), name: "status-empty")
    }
}

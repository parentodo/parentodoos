import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Status tab capture for the design-system restyle. The TestFlight build 105 fixture reproduces the
// iPhone 16 Plus report (This Month 13/15, 11 archived, Family 3/5, one child 10/10; the Guide
// rows were removed in S5) and renders every period at 390x844 and 430x932 @3x. PNGs go to $DS_CAPTURE_OUT
// (pass it as TEST_RUNNER_DS_CAPTURE_OUT); without it nothing is written.

@Suite("Status design capture")
@MainActor
struct StatusDesignCaptureRenderTests {
    private static let phone = CGSize(width: 390, height: 844)
    private static let plus = CGSize(width: 430, height: 932)

    /// Renders the tab as it opens, or on `period` when given, and returns the PNG.
    @discardableResult
    private func render(
        _ store: FamilyDataStore, period: StatusPeriod? = nil, size: CGSize, name: String
    ) throws -> Data {
        let hosted = (period.map { StatusView(period: $0) } ?? StatusView())
            .environment(store)
            .frame(width: size.width, height: size.height)
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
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
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return data }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name).png"))
        return data
    }

    private static func member(_ id: String, _ name: String, gender: String) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: name, role: MemberRole.child.rawValue, gender: gender,
            isBorn: true, birthDate: Calendar.current.date(byAdding: .year, value: -3, to: Date()), archivedAt: nil
        )
    }

    private static func day(_ days: Int) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (calendar.date(byAdding: .day, value: days, to: today) ?? today).isoDateString
    }

    private static func todo(
        _ id: String, guideId: String? = nil, memberId: String?, status: TodoStatus, on date: String = day(0)
    ) -> Todo {
        Todo(
            id: id, guideId: guideId, sourceGuideId: guideId, title: "Todo \(id)",
            subjectKindOverride: memberId == nil ? .family : nil, subjectMemberIdOverride: memberId,
            sortOrder: 1, windowStart: date, windowEnd: date, precision: .day,
            dueAt: nil, memo: nil, status: status,
            completedAt: status == .done ? Date() : nil, occurredOn: status == .done ? date : nil,
            taskType: nil, createdAt: nil
        )
    }

    private func fixture() throws -> FamilyDataStore {
        let guides = GuideLoader.loadAllUnfiltered()
        let backToSchool = try #require(guides.first { $0.id == "us_ca_back_to_school" }, "bundled Back-to-School")
        let grade8 = try #require(guides.first { $0.id == "us_ca_grade_8" }, "bundled 8th Grade")
        let store = FamilyDataStore()
        store.members = [Self.member("m1", "박세연", gender: "Boy")]
        store.availableGuides = guides
        store.activeGuides = [backToSchool, grade8].map {
            GuideRecord(id: $0.id, sourceGuideId: $0.id, anchorType: .birthDate)
        }
        let school = (1...6).map { Self.todo("s\($0)", guideId: backToSchool.id, memberId: "m1", status: .done) }
        let grade = (1...3).map { Self.todo("g\($0)", guideId: grade8.id, memberId: "m1", status: .done) }
        let custom = [Self.todo("c1", memberId: "m1", status: .done)]
        let family = [
            Self.todo("f1", memberId: nil, status: .done),
            Self.todo("f2", memberId: nil, status: .done),
            Self.todo("f3", memberId: nil, status: .done),
            Self.todo("f4", memberId: nil, status: .pending),
            Self.todo("f5", memberId: nil, status: .pending)
        ]
        let archived = (1...11).map { Self.todo("a\($0)", memberId: "m1", status: .archived) }
        let earlier = [
            Self.todo("w1", memberId: "m1", status: .pending, on: Self.day(-40)),
            Self.todo("w2", memberId: nil, status: .done, on: Self.day(-40)),
            Self.todo("y1", memberId: "m1", status: .pending, on: Self.day(-800))
        ]
        store.todos = school + grade + custom + family + archived + earlier
        store.isLoaded = true
        return store
    }

    @Test("Status for the build 105 report in every period at 390 and 430 pt")
    func status() throws {
        let store = try fixture()
        for size in [Self.phone, Self.plus] {
            for period in StatusPeriod.allCases {
                let slug = period.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
                try render(store, period: period, size: size, name: "status-\(Int(size.width))-\(slug)")
            }
        }
    }

    @Test("Status opens on All Time")
    func opensOnAllTime() throws {
        let store = try fixture()
        let opened = try render(store, size: Self.plus, name: "status-430-default")
        let allTime = try render(store, period: .all, size: Self.plus, name: "status-430-all-time")
        let thisMonth = try render(store, period: .thisMonth, size: Self.plus, name: "status-430-this-month")
        // Bools, not the PNG Data: a failing #expect describes each operand byte by byte.
        let fixtureSeparatesPeriods = allTime != thisMonth
        let opensOnAllTime = opened == allTime
        #expect(fixtureSeparatesPeriods, "the fixture tells All Time and This Month apart")
        #expect(opensOnAllTime, "a freshly opened Status tab shows All Time")
    }

    @Test("Status with no data")
    func statusEmpty() throws {
        try render(FamilyDataStore(), size: Self.phone, name: "status-empty")
    }
}

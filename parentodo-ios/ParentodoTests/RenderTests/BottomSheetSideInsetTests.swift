import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// A bottom sheet spans the display, but its content follows each side's own safe area ("offset,
/// don't center"). When a side system bar insets one side only (iPhone Duo), the content moves away
/// from the bar on that side and keeps the standard margin on the other. Without a side bar nothing
/// changes: the 390 and 430 pt cases pin the same edges the sheet had before.
@Suite("Bottom sheet side inset")
@MainActor
struct BottomSheetSideInsetTests {
    private static let marker = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    struct Case: Sendable, CustomStringConvertible {
        let name: String
        let width: CGFloat
        let safeArea: UIEdgeInsets
        var description: String { name }
    }

    nonisolated static let cases: [Case] = [
        Case(name: "390pt", width: 390, safeArea: .zero),
        Case(name: "430pt", width: 430, safeArea: .zero),
        Case(name: "Duo right column", width: 466, safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)),
        Case(name: "Duo left column", width: 466, safeArea: UIEdgeInsets(top: 0, left: 60, bottom: 0, right: 0))
    ]

    @Test("sheet content starts at each side's own safe-area edge", arguments: cases)
    func contentFollowsEachSidesSafeArea(testCase: Case) throws {
        let sheet = DSBottomSheet {
            Color(Self.marker).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dsFelt(.off)
        let span = try #require(MarkerSpan.measure(render(sheet, testCase, height: 300).image, color: Self.marker))
        let left = span.minX
        let right = testCase.width - span.maxX
        #expect(abs(left - testCase.safeArea.left) <= 1, "\(testCase): content starts \(left) from the leading edge")
        #expect(abs(right - testCase.safeArea.right) <= 1, "\(testCase): content ends \(right) from the trailing edge")
    }

    @Test("Edit Schedule content keeps the DS margin from each side's own safe area", arguments: cases)
    func scheduleEditContentMargins(testCase: Case) throws {
        let scaffold = ScheduleEditStepScaffold(title: "Edit Schedule", actions: Self.actions()) {
            Color(Self.marker).frame(height: 400)
        }
        .dsFelt(.off)
        let span = try #require(MarkerSpan.measure(render(scaffold, testCase, height: 600).image, color: Self.marker))
        let margin = DSSpacing.space24
        let left = span.minX
        let right = testCase.width - span.maxX
        #expect(abs(left - (testCase.safeArea.left + margin)) <= 1, "\(testCase): leading margin \(left)")
        #expect(abs(right - (testCase.safeArea.right + margin)) <= 1, "\(testCase): trailing margin \(right)")
    }

    struct Sheet {
        let name: String
        let height: CGFloat
        let make: @MainActor () -> AnyView
    }

    static var sheets: [Sheet] {
        [
            Sheet(name: "birth date", height: 600) { AnyView(birthDateSheet()) },
            Sheet(name: "Guide preview", height: 852) {
                let guide = GuideLoader.loadAll()[0]
                return AnyView(DSBottomSheet {
                    GuideTodoTitlePreview(
                        guide: guide, primaryTitle: "Add", primaryIdentifier: "measure-add",
                        closeTitle: "Cancel", closeIdentifier: "measure-close", onPrimary: {}, onClose: {}
                    )
                })
            },
            Sheet(name: "completion date", height: 852) {
                AnyView(TodoCompletionDateSheet(
                    todoTitle: "Book a checkup", store: FamilyDataStore(), onCancel: {}, onSave: { _ in }
                ))
            },
            Sheet(name: "Edit Schedule", height: 600) { AnyView(ScheduleEditSheet(viewModel: makeVM())) },
            Sheet(name: "Calendar & Time", height: 852) {
                let viewModel = makeVM()
                viewModel.openDatePicker()
                return AnyView(ScheduleEditSheet(viewModel: viewModel))
            },
            Sheet(name: "shift mode", height: 852) {
                let viewModel = makeVM()
                viewModel.adjustWeeks(2)
                viewModel.confirmDateSelection()
                return AnyView(ScheduleEditSheet(viewModel: viewModel))
            }
        ]
    }

    /// The action bar is the one element every sheet shares, so it stands in for the content column:
    /// the button pair is centred in the usable width, at least the DS margin from each usable edge.
    @Test("every DS sheet's action bar sits in its own usable width")
    func sheetsCentreTheActionBarInTheUsableWidth() throws {
        for sheet in Self.sheets {
            for testCase in Self.cases {
                let context = "\(sheet.name) @ \(testCase)"
                let result = render(sheet.make().dsFelt(.off), testCase, height: sheet.height)
                let pair = try #require(ActionPairSpan.measure(result.image), "\(context): no action buttons found")
                let usableLeft = pair.minX - testCase.safeArea.left
                let usableRight = testCase.width - pair.maxX - testCase.safeArea.right
                let detail = "\(context): usable margins \(usableLeft) / \(usableRight)"
                #expect(abs(usableLeft - usableRight) <= 1, "off-centre in the usable width, \(detail)")
                #expect(min(usableLeft, usableRight) >= DSSpacing.space24 - 1, "under the DS margin, \(detail)")
            }
        }
    }

    /// Backgrounds may extend under the side column; only content stays inside the safe area. The
    /// sheet sits on black so a ground that stops short of either edge shows.
    @Test("the birth-date sheet paints its ground edge to edge", arguments: cases.dropFirst(2))
    func birthDateGroundReachesTheEdges(testCase: Case) throws {
        let sheet = ZStack {
            Color.black.ignoresSafeArea()
            Self.birthDateSheet()
        }
        .dsFelt(.off)
        let image = try #require(render(sheet, testCase, height: 600).image.cgImage)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(DSColor.surfacePage).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let page = (Int(red * 255), Int(green * 255), Int(blue * 255))
        for column in [1, image.width - 2] {
            let edge = LayoutRender.pixel(image, x: column, y: image.height / 3)
            #expect(SurfaceScanner.isColor(edge, page), "\(testCase): column \(column) is \(edge), not the page ground")
        }
    }

    private static func birthDateSheet() -> SettingBirthDateEditSheet {
        let member = FamilyMemberInfo(
            id: "child-1", name: "Avery", role: "child", gender: "female",
            isBorn: true, birthDate: Date(timeIntervalSince1970: 1_735_689_600)
        )
        return SettingBirthDateEditSheet(member: member, onSave: { _ in })
    }

    private func render<V: View>(_ view: V, _ testCase: Case, height: CGFloat) -> LayoutRender.Result {
        LayoutRender.make(view, size: CGSize(width: testCase.width, height: height), safeArea: testCase.safeArea)
    }

    private static func actions() -> [DSRoleAction] {
        [
            DSRoleAction(.secondary, DSAction("Cancel", accessibilityIdentifier: "measure-cancel") {}),
            DSRoleAction(.primary, DSAction("Confirm", accessibilityIdentifier: "measure-confirm") {})
        ]
    }
}

/// The horizontal extent of a sheet's action buttons: the row of the bottom band with the most
/// button-fill pixels (`fill.primary`, its disabled paint, and the grey `fill.muted` of the
/// secondary role). The band covers the 52 pt buttons and the 36 pt below them, and nothing above.
enum ActionPairSpan {
    static let band: CGFloat = 96

    private struct RowSpan {
        let count: Int
        let minX: Int
        let maxX: Int
    }

    private struct RGB {
        let red: Int
        let green: Int
        let blue: Int

        init(_ color: Color) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            self.red = Int(red * 255)
            self.green = Int(green * 255)
            self.blue = Int(blue * 255)
        }

        func matches(_ pixels: [UInt8], at offset: Int) -> Bool {
            abs(Int(pixels[offset]) - red) <= 6
                && abs(Int(pixels[offset + 1]) - green) <= 6
                && abs(Int(pixels[offset + 2]) - blue) <= 6
        }
    }

    @MainActor
    static func measure(_ image: UIImage) -> (minX: CGFloat, maxX: CGFloat)? {
        guard let cgImage = image.cgImage, let pixels = rgba(cgImage) else { return nil }
        let targets = [DSColor.fillPrimary, DSColor.fillPrimaryDisabled, DSColor.fillMuted].map(RGB.init)
        let firstRow = max(cgImage.height - Int(band * image.scale), 0)
        let best = (firstRow..<cgImage.height)
            .map { span(ofRow: $0, in: pixels, width: cgImage.width, targets: targets) }
            .max { $0.count < $1.count }
        guard let best, best.count > 40 else { return nil }
        return (CGFloat(best.minX) / image.scale, CGFloat(best.maxX + 1) / image.scale)
    }

    private static func span(ofRow row: Int, in pixels: [UInt8], width: Int, targets: [RGB]) -> RowSpan {
        let hits = (0..<width).filter { column in
            let offset = (row * width + column) * 4
            return targets.contains { $0.matches(pixels, at: offset) }
        }
        return RowSpan(count: hits.count, minX: hits.first ?? 0, maxX: hits.last ?? 0)
    }

    private static func rgba(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }
}

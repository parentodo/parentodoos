import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The decisions behind the surface and chrome components of spec §6.5 to §6.14 and §6.17,
// §6.18 (D-10, D-31, D-32), read from the pixels they produce.
// Expected values are copied from the spec and the decision records.

private enum SpecimenTab: DSTabItem, CaseIterable {
    case home, guides, status, settings

    var icon: Image { Image(systemName: "square.fill") }
    var accessibilityLabel: String { "label-\(self)" }
    var accessibilityIdentifier: String { "tab-\(self)" }
}

@Suite("DS chrome decisions")
@MainActor
struct DSChromeDecisionTests {
    private static let white = DSRGB(hex: 0xFFFFFF)
    private static let pink = DSRGB(hex: 0xFFAAAA)

    private func action(_ id: String) -> DSAction {
        DSAction(id, accessibilityIdentifier: id) {}
    }

    // MARK: D-31

    @Test("D-31: header icon glyphs draw #666666, not Figma's #9E9E9E")
    func headerIconInk() throws {
        let header = DSNavigationHeader(title: "", trailing: .icons([
            DSIconAction(icon: Image(systemName: "circle.fill"), action: action("header-icon"))
        ]))
        let pixels = try #require(DSCapture.render(header.frame(width: DSComponentWidth.designFrame)).pixels)
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x666666), tolerance: 3), "glyph \(pixels.darkest)")
    }

    // MARK: D-32

    @Test("§6.10: tabs spread evenly between 28pt paddings, active #FFAAAA, inactive 40% (#FFDDDD)")
    func tabInk() throws {
        let bar = DSTabBar(selection: .constant(SpecimenTab.home), tabs: SpecimenTab.allCases)
            .frame(width: DSComponentWidth.designFrame)
        let pixels = try #require(DSCapture.render(bar).pixels)
        // Figma 25_main_a: icon centers 46.5, ~140, 234, 328.5 on the 375 frame, 30pt down.
        let centers: [CGFloat] = [46, 140.3, 234.7, 329]
        #expect(pixels.color(at: CGPoint(x: centers[0], y: 30)).isClose(to: Self.pink), "active")
        for x in centers.dropFirst() {
            #expect(pixels.color(at: CGPoint(x: x, y: 30)).isClose(to: DSRGB(hex: 0xFFDDDD), tolerance: 4), "inactive at \(x)")
        }
    }

    // MARK: §6.13

    private func modal(_ roles: [DSActionRole], hasList: Bool = false) -> some View {
        let actions = roles.enumerated().map { DSRoleAction($0.element, action("dialog-\($0.offset)")) }
        return Group {
            if hasList {
                DSModal(title: "確認", actions: actions) { Text("行") }
            } else {
                DSModal(title: "確認", message: "本文", actions: actions)
            }
        }
    }

    @Test("§6.13: two plain buttons sit side by side in a 290 card, anything else stacks in a 300 card")
    func dialogWidths() {
        #expect(DSCapture.render(modal([.cancel, .primary])).layoutSize.width == DSComponentWidth.dialogHorizontal)
        #expect(DSCapture.render(modal([.destructive, .cancel])).layoutSize.width == DSComponentWidth.dialogVertical)
        #expect(DSCapture.render(modal([.primary, .secondary, .cancel])).layoutSize.width == DSComponentWidth.dialogVertical)
        #expect(DSCapture.render(modal([.cancel, .primary], hasList: true)).layoutSize.width == DSComponentWidth.dialogVertical)
        #expect(DSComponentWidth.dialogHorizontal == 290 && DSComponentWidth.dialogVertical == 300)
    }

    @Test("§6.13: the dialog buttons are 109 wide side by side and 252 wide stacked")
    func dialogButtonWidths() {
        let sidePadding = DSSpacing.space24 * 2
        #expect((DSComponentWidth.dialogHorizontal - sidePadding - DSSpacing.space24) / 2 == 109)
        #expect(DSComponentWidth.dialogVertical - sidePadding == 252)
    }

    @Test("§6.13: the scrim is black at 32% over the page and absent when the dialog is nil")
    func scrim() throws {
        let host = Rectangle().fill(.clear).frame(width: DSComponentWidth.designFrame, height: DSComponentWidth.designFrame)
        let shown = try #require(DSCapture.render(host.dsModal(DSModal(title: "確認", actions: []))).pixels)
        #expect(shown.color(at: CGPoint(x: 4, y: 4)).isClose(to: DSRGB(hex: 0xADADAD)), "scrim over white")
        let hidden = try #require(DSCapture.render(host.dsModal(nil as DSModal<EmptyView>?)).pixels)
        #expect(hidden.color(at: CGPoint(x: 4, y: 4)).isClose(to: Self.white), "no scrim")
    }

    // MARK: §6.12

    @Test("§6.12: sheets round the top to 36 and take the page or cream ground")
    func sheetChrome() {
        #expect(DSBottomSheet<EmptyView>.topRadius == 36)
        #expect(DSRGB(DSSheetBackground.page.color) == DSRGB(hex: 0xFFFFFF))
        #expect(DSRGB(DSSheetBackground.cream.color) == DSRGB(hex: 0xF8F6EC))
    }

    @Test("§6.12: the bar is 108 tall, pairs a grey back button with a pink one, and raises a shadow only when asked")
    func actionBar() throws {
        let roles = [DSRoleAction(.secondary, action("bar-back")), DSRoleAction(.primary, action("bar-next"))]
        func bar(raised: Bool) -> some View {
            DSActionBar(roles, raised: raised).frame(width: DSComponentWidth.designFrame)
        }
        let plain = DSCapture.render(bar(raised: false))
        #expect(plain.layoutSize.height == DSControlHeight.actionBar)
        let pixels = try #require(plain.pixels)
        let middle = DSControlHeight.actionBar / 2
        #expect(pixels.color(at: CGPoint(x: 60, y: middle)).isClose(to: DSRGB(hex: 0xF7F7F7)), "back is grey")
        #expect(pixels.color(at: CGPoint(x: 320, y: middle)).isClose(to: Self.pink), "next is pink")
        // The white felt edge covers the first points above the bar, so the shadow shows past it.
        let above = stride(from: -1.0, through: -30, by: -1).map { CGPoint(x: DSComponentWidth.designFrame / 2, y: $0) }
        #expect(above.allSatisfy { pixels.color(at: $0).isClose(to: Self.white, tolerance: 0) }, "no shadow")
        let raised = try #require(DSCapture.render(bar(raised: true)).pixels)
        #expect(
            above.contains { !raised.color(at: $0).isClose(to: Self.white, tolerance: 0) },
            "shadow.tabBar above the bar"
        )
    }

    @Test("§6.12, D-25: a disabled bar action draws #E3E3E3 and the enabled one stays pink")
    func actionBarDisabledAction() throws {
        let roles = [
            DSRoleAction(.primary, action("bar-back")),
            DSRoleAction(.primary, action("bar-next"), availability: .disabled(reason: "why"))
        ]
        let pixels = try #require(
            DSCapture.render(DSActionBar(roles).frame(width: DSComponentWidth.designFrame)).pixels
        )
        let middle = DSControlHeight.actionBar / 2
        #expect(pixels.color(at: CGPoint(x: 60, y: middle)).isClose(to: Self.pink), "enabled back is pink")
        #expect(pixels.color(at: CGPoint(x: 320, y: middle)).isClose(to: DSRGB(hex: 0xE3E3E3)), "disabled next is D-25")
    }

    @Test("§6.12: on a wide window the buttons stay inside the centred 327 content column")
    func actionBarColumnCap() throws {
        let width: CGFloat = 744
        let roles = [DSRoleAction(.primary, action("bar-back")), DSRoleAction(.primary, action("bar-next"))]
        // D-28 paints the felt edge outside the node, so the column is measured on the plain buttons.
        let pixels = try #require(DSCapture.render(DSActionBar(roles).frame(width: width).dsFelt(.off)).pixels)
        let middle = DSControlHeight.actionBar / 2
        let pinkColumns = stride(from: CGFloat(0), to: width, by: 1).filter {
            pixels.color(at: CGPoint(x: $0, y: middle)).isClose(to: Self.pink)
        }
        let left = try #require(pinkColumns.first)
        let right = try #require(pinkColumns.last)
        #expect(right - left <= DSComponentWidth.pageContent, "buttons span \(left)...\(right)")
        #expect(abs(left - (width - right - 1)) <= 1, "buttons centred: \(left) left, \(width - right - 1) right")
    }

    /// Points between the lowest pink button pixel and the screen bottom, and the colour of the
    /// bottom-left corner, for one bar pinned with `safeAreaInset` over `homeIndicator`.
    private func pinnedBar(homeIndicator: CGFloat) throws -> (gap: CGFloat, corner: DSRGB) {
        let size = CGSize(width: DSComponentWidth.designFrame, height: 812)
        let screen = Color.black
            .safeAreaInset(edge: .bottom, spacing: 0) {
                DSActionBar([DSRoleAction(.primary, action("bar-next"))])
            }
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: homeIndicator, right: 0)
        // D-28 paints the felt edge outside the node, so the gap is measured to the plain button.
        let render = LayoutRender.make(screen.dsFelt(.off), size: size, safeArea: insets)
        let image = try #require(render.image.cgImage)
        let scale = render.image.scale
        let column = Int(size.width / 2 * scale)
        let isPink: (Int) -> Bool = { row in
            let (red, green, blue) = LayoutRender.pixel(image, x: column, y: row)
            return DSRGB(red: red, green: green, blue: blue).isClose(to: Self.pink)
        }
        let lowestPink = try #require((0..<image.height).reversed().first(where: isPink))
        let (red, green, blue) = LayoutRender.pixel(image, x: 2, y: image.height - 2)
        return (CGFloat(image.height - 1 - lowestPink) / scale, DSRGB(red: red, green: green, blue: blue))
    }

    @Test("§6.12: without a home indicator the buttons end 36 above the screen edge")
    func actionBarWithoutHomeIndicator() throws {
        let bar = try pinnedBar(homeIndicator: 0)
        #expect(abs(bar.gap - DSSpacing.space36) <= 1, "gap below the buttons \(bar.gap)")
    }

    @Test("§6.12: over a 34 home indicator the buttons end 8 above it, and the bar paints the strip")
    func actionBarOverHomeIndicator() throws {
        let bar = try pinnedBar(homeIndicator: 34)
        #expect(abs(bar.gap - (34 + DSSpacing.space8)) <= 1, "gap below the buttons \(bar.gap)")
        #expect(bar.corner.isClose(to: Self.white), "bar paints the home indicator strip, got \(bar.corner)")
    }

    private func twoButtonModal(_ secondary: String, _ primary: String) -> DSModal<EmptyView> {
        DSModal(title: "エラー", actions: [
            DSRoleAction(.secondary, DSAction(secondary, accessibilityIdentifier: "modal-secondary") {}),
            DSRoleAction(.primary, DSAction(primary, accessibilityIdentifier: "modal-primary") {})
        ])
    }

    @Test("§6.13: short labels stay side by side; 「もう一度試す」 would wrap at 109, so the buttons stack")
    func dialogStacksWhenALabelWraps() {
        let short = DSCapture.render(twoButtonModal("いいえ", "はい")).layoutSize
        let long = DSCapture.render(twoButtonModal("OK", "もう一度試す")).layoutSize
        #expect(short.width == DSComponentWidth.dialogHorizontal)
        #expect(long.width == DSComponentWidth.dialogHorizontal)
        let oneButtonRow = DSControlHeight.field
        #expect(
            long.height - short.height >= oneButtonRow + DSSpacing.space20 - 1,
            "stacked adds a second 52 row and its 20 gap: short \(short.height), long \(long.height)"
        )
    }

    // MARK: D-10, §6.5

    private func card(_ kind: DSCardKind, enabled: Bool = true) -> some View {
        DSCard(kind) { Rectangle().fill(.clear).frame(width: DSComponentWidth.memberCard.width, height: 1) }
            .disabled(!enabled)
    }

    @Test("D-10: a selected child-count card draws a 2pt #FF8484 ring, an unselected one none")
    func selectionRing() throws {
        let selected = try #require(DSCapture.render(
            DSCard(.childCount(isSelected: true)) { Rectangle().fill(.clear) }.frame(width: DSComponentWidth.pageContent)
        ).pixels)
        let middle = DSComponentWidth.pageContent / 2
        #expect(selected.color(at: CGPoint(x: middle, y: 1)).isClose(to: DSRGB(hex: 0xFF8484)), "ring")
        #expect(selected.color(at: CGPoint(x: middle, y: 3)).isClose(to: Self.white, tolerance: 0), "2pt, no more")
        let plain = try #require(DSCapture.render(
            DSCard(.childCount(isSelected: false)) { Rectangle().fill(.clear) }.frame(width: DSComponentWidth.pageContent)
        ).pixels)
        #expect(plain.color(at: CGPoint(x: middle, y: 1)).isClose(to: Self.white, tolerance: 0), "no ring")
    }

    @Test("§6.5: a selected member card carries a #FFAAAA check badge, dimmed to 30% when disabled")
    func memberBadge() throws {
        let badge = CGPoint(x: DSComponentWidth.memberCard.width - DSSpacing.space8 - DSControlHeight.check / 2, y: 14)
        let selected = try #require(DSCapture.render(card(.memberSelection(isSelected: true))).pixels)
        #expect(selected.color(at: badge).isClose(to: Self.pink), "badge")
        let off = try #require(DSCapture.render(card(.memberSelection(isSelected: false))).pixels)
        #expect(off.color(at: badge).isClose(to: Self.white), "no badge")
        let disabled = try #require(DSCapture.render(card(.memberSelection(isSelected: true), enabled: false)).pixels)
        #expect(disabled.color(at: badge).isClose(to: DSRGB(red: 255, green: 230, blue: 230), tolerance: 4), "30%")
    }

    // MARK: §6.6

    @Test("§6.6: a row is 60 plus a 1pt #F5F4ED divider, and a Guide detail row is 44 with none")
    func rowDivider() throws {
        let row = DSCapture.render(DSListRow("予防接種", style: .todo).frame(width: DSComponentWidth.pageContent))
        #expect(row.layoutSize.height == DSControlHeight.row + DSLineWidth.divider)
        let pixels = try #require(row.pixels)
        #expect(pixels.color(at: CGPoint(x: 200, y: 60.5)).isClose(to: DSRGB(hex: 0xF5F4ED)), "divider")
        #expect(pixels.color(at: CGPoint(x: 2, y: 60.5)).isClose(to: DSRGB(hex: 0xF5F4ED)), "full width")
        let detail = DSCapture.render(DSListRow("予防接種", style: .guideDetail).frame(width: DSComponentWidth.pageContent))
        #expect(detail.layoutSize.height == DSControlHeight.rowCompact)
    }

    @Test("§6.6: todo rows read in ink.body #7D6E6A and settings rows in ink.heading #616161")
    func rowInk() throws {
        func ink(_ style: DSListRowStyle) throws -> DSRGB {
            try #require(DSCapture.render(DSListRow("予防接種", style: style).frame(width: DSComponentWidth.pageContent)).pixels).darkest
        }
        #expect(try ink(.todo).isClose(to: DSRGB(hex: 0x7D6E6A), tolerance: 10))
        #expect(try ink(.setting).isClose(to: DSRGB(hex: 0x616161), tolerance: 10))
    }

    // MARK: §6.17

    @Test("§6.17: the empty state's title is ink.body")
    func emptyState() throws {
        let titleOnly = DSEmptyState(title: "やることはありません")
        let pixels = try #require(DSCapture.render(titleOnly.frame(width: DSComponentWidth.pageContent)).pixels)
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x7D6E6A), tolerance: 10))
    }
}

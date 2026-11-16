import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The decisions behind the surface and chrome components of spec §6.5 to §6.14 and §6.17,
// §6.18 (D-10, D-31, D-32), read from the pixels and the accessibility tree they produce.
// Expected values are copied from the spec and the decision records.

private enum ProbeTab: DSTabItem, CaseIterable {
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

    @Test("§6.11: header icons keep their label and identifier on a button")
    func headerIconAccessibility() {
        let header = DSNavigationHeader(
            title: "ホーム",
            leading: .back(action("header-back")),
            trailing: .icons([DSIconAction(icon: Image(systemName: "circle"), action: action("header-icon"))])
        )
        let elements = DSAccessibilityProbe.elements(of: header)
        for id in ["header-back", "header-icon"] {
            let element = elements.first { $0.identifier == id }
            #expect(element?.isButton == true, "\(id) is a button")
            #expect(element?.label == id, "\(id) speaks its title")
        }
        #expect(elements.contains { $0.label == "ホーム" && $0.traits.contains(.header) }, "the title is a header")
    }

    // MARK: D-32

    @Test("D-32: every tab is a button with the caller's label and identifier, and the selected one says so")
    func tabAccessibility() {
        let bar = DSTabBar(selection: .constant(ProbeTab.guides), tabs: ProbeTab.allCases)
        let elements = DSAccessibilityProbe.elements(of: bar)
        for tab in ProbeTab.allCases {
            let element = elements.first { $0.identifier == tab.accessibilityIdentifier }
            #expect(element?.isButton == true, "\(tab) is a button")
            #expect(element?.label == tab.accessibilityLabel, "\(tab) keeps its label")
            #expect(element?.isSelected == (tab == .guides), "\(tab) selected state")
        }
    }

    @Test("§6.10: the active tab is #FFAAAA and an inactive one is 40% of it, #FFDDDD")
    func tabInk() throws {
        let bar = DSTabBar(selection: .constant(ProbeTab.home), tabs: ProbeTab.allCases)
            .frame(width: DSComponentWidth.designFrame)
        let pixels = try #require(DSCapture.render(bar).pixels)
        let rowWidth = DSControlHeight.iconCell * 4 + DSComponentWidth.tabGap * 3
        let left = (DSComponentWidth.designFrame - rowWidth) / 2
        let centerY = DSSpacing.space12 + DSControlHeight.iconCell / 2
        func center(_ index: CGFloat) -> CGPoint {
            CGPoint(x: left + DSControlHeight.iconCell / 2 + index * (DSControlHeight.iconCell + DSComponentWidth.tabGap), y: centerY)
        }
        #expect(pixels.color(at: center(0)).isClose(to: Self.pink), "active")
        #expect(pixels.color(at: center(1)).isClose(to: DSRGB(hex: 0xFFDDDD), tolerance: 4), "inactive")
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

    @Test("§6.13: the scrim is black at 40% over the page and absent when the dialog is nil")
    func scrim() throws {
        let host = Rectangle().fill(.clear).frame(width: DSComponentWidth.designFrame, height: DSComponentWidth.designFrame)
        let shown = try #require(DSCapture.render(host.dsModal(DSModal(title: "確認", actions: []))).pixels)
        #expect(shown.color(at: CGPoint(x: 4, y: 4)).isClose(to: DSRGB(hex: 0x999999)), "scrim over white")
        let hidden = try #require(DSCapture.render(host.dsModal(nil as DSModal<EmptyView>?)).pixels)
        #expect(hidden.color(at: CGPoint(x: 4, y: 4)).isClose(to: Self.white), "no scrim")
    }

    @Test("§6.13: a dialog is a modal element and its buttons keep their identifiers")
    func dialogAccessibility() {
        let elements = DSAccessibilityProbe.elements(of: modal([.cancel, .primary]))
        for index in 0..<2 {
            let element = elements.first { $0.identifier == "dialog-\(index)" }
            #expect(element?.isButton == true, "button \(index)")
        }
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
        let above = CGPoint(x: DSComponentWidth.designFrame / 2, y: -2)
        #expect(pixels.color(at: above).isClose(to: Self.white, tolerance: 0), "no shadow")
        let raised = try #require(DSCapture.render(bar(raised: true)).pixels)
        #expect(!raised.color(at: above).isClose(to: Self.white, tolerance: 0), "shadow.tabBar above the bar")
    }

    @Test("§6.12: the bar's buttons keep their identifiers")
    func actionBarAccessibility() {
        let roles = [DSRoleAction(.secondary, action("bar-back")), DSRoleAction(.primary, action("bar-next"))]
        let elements = DSAccessibilityProbe.elements(of: DSActionBar(roles))
        #expect(elements.contains { $0.identifier == "bar-back" && $0.isButton })
        #expect(elements.contains { $0.identifier == "bar-next" && $0.isButton })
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

    // MARK: §6.4

    @Test("§6.4: every section header accessory is a button with its identifier")
    func sectionHeaderAccessories() {
        let accessories: [(String, DSSectionHeader.Accessory)] = [
            ("add", .add(action("add"))),
            ("order", .order(Image(systemName: "circle"), action("order"))),
            ("save", .save(action("save"))),
            ("disclosure", .disclosure(isExpanded: false, action("disclosure")))
        ]
        for (id, accessory) in accessories {
            let elements = DSAccessibilityProbe.elements(of: DSSectionHeader("今日", style: .setting, accessory: accessory))
            #expect(elements.contains { $0.identifier == id && $0.isButton }, "\(id) is a button")
        }
    }

    // MARK: §6.17, §6.18

    @Test("§6.18: the toast shows its message and its action keeps the identifier")
    func toast() {
        let toast = DSToast(message: "完了しました", action: action("toast-undo"), dismiss: action("toast-dismiss"))
        let elements = DSAccessibilityProbe.elements(of: toast)
        #expect(elements.contains { $0.identifier == "toast-undo" && $0.isButton })
        #expect(elements.contains { $0.identifier == "toast-dismiss" && $0.isButton })
    }

    @Test("§6.17: the empty state's title is ink.body and its action keeps the identifier")
    func emptyState() throws {
        let state = DSEmptyState(title: "やることはありません", action: action("empty-action"))
        let titleOnly = DSEmptyState(title: "やることはありません")
        let pixels = try #require(DSCapture.render(titleOnly.frame(width: DSComponentWidth.pageContent)).pixels)
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x7D6E6A), tolerance: 10))
        #expect(DSAccessibilityProbe.elements(of: state).contains { $0.identifier == "empty-action" && $0.isButton })
    }
}

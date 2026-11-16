import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Sizes and surface recipes of the surface and chrome components, against spec §6.4 to §6.14.

private enum LayoutTab: DSTabItem {
    case first, second

    var icon: Image { Image(systemName: "circle") }
    var accessibilityLabel: String { "\(self)" }
    var accessibilityIdentifier: String { "layout-tab-\(self)" }
}

@Suite("DS chrome layout")
@MainActor
struct DSChromeLayoutTests {
    private struct Member: Identifiable {
        let id: Int
    }

    private func layout(_ view: some View) -> CGSize { DSCapture.render(view).layoutSize }

    private var photo: some View { Rectangle().fill(DSColor.fillMutedWarm) }

    // MARK: §6.7

    @Test("§6.7: circular avatars are 31, 32, 40, 44, 52, 60 and 227", arguments: DSAvatarSize.allCases)
    func avatarSize(_ size: DSAvatarSize) {
        let expected: [DSAvatarSize: CGFloat] = [
            .stack: 31, .row: 32, .rail: 40, .medium: 44, .large: 52, .card: 60, .profile: 227
        ]
        #expect(size.diameter == expected[size])
        #expect(layout(DSAvatar(size: size) { photo }) == CGSize(width: size.diameter, height: size.diameter))
    }

    @Test("§6.7: square thumbnails are 48, 40, 28 and 33 with radius 12, 8, 6 and 8", arguments: DSThumbnailSize.allCases)
    func thumbnailSize(_ size: DSThumbnailSize) {
        let expected: [DSThumbnailSize: (side: CGFloat, radius: CGFloat)] = [
            .large: (48, 12), .medium: (40, 8), .small: (28, 6), .guide: (33, 8)
        ]
        #expect(size.side == expected[size]?.side)
        #expect(size.radius == expected[size]?.radius)
        #expect(layout(DSThumbnail(size: size) { photo }) == CGSize(width: size.side, height: size.side))
    }

    @Test("§6.7: the check badge is 24 or 15", arguments: DSCheckBadge.Size.allCases)
    func badgeSize(_ size: DSCheckBadge.Size) {
        #expect(size.diameter == (size == .regular ? 24 : 15))
        #expect(layout(DSCheckBadge(size)) == CGSize(width: size.diameter, height: size.diameter))
    }

    @Test("§6.7: three 31pt avatars overlap by 7 and are 79 wide")
    func avatarStack() {
        let stack = DSAvatarStack((0..<3).map(Member.init), accessibilityLabel: "メンバー") { _ in photo }
        #expect(layout(stack) == CGSize(width: 79, height: 31))
    }

    @Test("§6.7: without a photo the avatar draws the #FFDEDB placeholder ground inside a white ring")
    func placeholder() throws {
        let pixels = try #require(DSCapture.render(DSAvatar(size: .profile)).pixels)
        #expect(pixels.color(at: CGPoint(x: 113, y: 113)).isClose(to: DSRGB(hex: 0xFFDEDB)))
        #expect(pixels.color(at: CGPoint(x: 113, y: 2)).isClose(to: DSRGB(hex: 0xFFFFFF)), "ring")
    }

    // MARK: §6.4, §6.5, §6.11 to §6.14 sizes

    @Test("§6.11: the header is 92 tall and the tab bar 80")
    func barHeights() {
        let width = DSComponentWidth.designFrame
        #expect(layout(DSNavigationHeader(title: "ホーム").frame(width: width)).height == 92)
        let tabs = DSTabBar(selection: .constant(LayoutTab.first), tabs: [LayoutTab.first, LayoutTab.second])
        #expect(layout(tabs.frame(width: width)).height == 80)
    }

    @Test("§6.4: section headers are 26 tall, 48 in settings")
    func sectionHeaderHeights() {
        for style in DSSectionHeader.Style.allCases {
            let height = layout(DSSectionHeader("今日", style: style).frame(width: DSComponentWidth.pageContent)).height
            #expect(height == (style == .setting ? 48 : 26), "\(style)")
        }
    }

    @Test("§6.5: cards take their node sizes")
    func cardSizes() {
        let content = Rectangle().fill(.clear).frame(height: 1)
        #expect(layout(DSCard(.content) { content }.frame(width: 327)) == CGSize(width: 327, height: 140))
        #expect(layout(DSCard(.memberSelection(isSelected: false)) { content }) == CGSize(width: 152, height: 160))
        #expect(layout(DSCard(.childCount(isSelected: false)) { content }.frame(width: 327)) == CGSize(width: 327, height: 169))
        #expect(layout(DSCard(.filterPanel) { content }).width == 291)
        #expect(layout(DSCard(.section) { content }.frame(width: 341)).width == 341)
    }

    // MARK: Recipes

    @Test("§6.5, §6.6, §6.7, §6.13, §6.14: the new surface recipes")
    func recipes() {
        let page = DSRGB(hex: 0xFFFFFF)
        #expect(DSSurface.filterPanel.shape == .rounded(24))
        #expect(DSSurface.filterPanel.fill.map { DSRGB($0) } == page)
        #expect(DSSurface.filterPanel.edge == .felt(width: 34))
        #expect(DSSurface.filterPanel.shadow == .dialog)
        #expect(DSSurface.divider.fill.map { DSRGB($0) } == DSRGB(hex: 0xF5F4ED))
        #expect(DSSurface.scrim.fill.map { DSRGB($0) } == DSRGB(hex: 0x000000))
        #expect(DSSurface.childCount(isSelected: false).shape == .rounded(36))
        #expect(DSSurface.childCount(isSelected: false).edge == nil)
        #expect(DSSurface.childCount(isSelected: true).edge == .line(color: DSColor.strokeSelection, width: 2))
        #expect(DSSurface.thumbnail(radius: 12).shape == .rounded(12))
        #expect(DSSurface.thumbnail(radius: 12).edge == .line(color: DSColor.strokePhoto, width: 1))
    }

    @Test("§6.7: the 15pt badge scales its ring and mark with the diameter")
    func smallBadgeRing() throws {
        let small = try #require(DSCapture.render(DSCheckGlyph(isOn: true, isEnabled: true, diameter: 15)).pixels)
        #expect(small.color(at: CGPoint(x: 7.5, y: 3)).isClose(to: DSRGB(hex: 0xFFAAAA)), "disc, not ring")
        #expect(small.color(at: CGPoint(x: 7.5, y: 0.5)).isClose(to: DSRGB(hex: 0xFFFFFF)), "ring")
    }
}

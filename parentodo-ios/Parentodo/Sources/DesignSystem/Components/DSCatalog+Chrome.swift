#if DEBUG
import SwiftUI

// Specimens of the chrome components: header, tab bar, sheet, action bar, dialog, empty state,
// toast. Bars and headers are hosted at the 375pt spec frame, dialogs at their own width.

private enum CatalogTab: DSTabItem, CaseIterable {
    case home, guides, status, settings

    var icon: Image {
        switch self {
        case .home: Image(systemName: "house.fill")
        case .guides: Image(systemName: "book.fill")
        case .status: Image(systemName: "chart.bar.fill")
        case .settings: Image(systemName: "gearshape.fill")
        }
    }

    var accessibilityLabel: String { "\(self)" }
    var accessibilityIdentifier: String { "specimen-tab-\(self)" }
}

private extension DSCatalog {
    static var frameWidth: CGFloat { DSComponentWidth.designFrame }

    static func act(_ name: String) -> DSAction {
        DSAction(name, accessibilityIdentifier: "specimen-\(name)") {}
    }

    static func iconAction(_ symbol: String) -> DSIconAction {
        DSIconAction(icon: Image(systemName: symbol), action: act(symbol))
    }

    static func roles(_ roles: [DSActionRole]) -> [DSRoleAction] {
        roles.enumerated().map {
            let id = "specimen-\($0.element)-\($0.offset)"
            return DSRoleAction($0.element, DSAction(title($0.element), accessibilityIdentifier: id) {})
        }
    }

    static func title(_ role: DSActionRole) -> String {
        switch role {
        case .primary: "はい"
        case .secondary: "戻る"
        case .cancel: "いいえ"
        case .destructive: "削除"
        }
    }
}

// MARK: - Header

extension DSCatalog {
    private static func header(
        _ name: String, _ header: @escaping @MainActor @Sendable () -> DSNavigationHeader
    ) -> DSSpecimen {
        specimen(.navigationHeader, name, node: .size(width: frameWidth, height: DSControlHeight.header)) {
            header().frame(width: frameWidth)
        }
    }

    static var navigationHeaderSpecimens: [DSSpecimen] {
        [
            header("title") { DSNavigationHeader(title: "ホーム") },
            header("icons") {
                DSNavigationHeader(
                    title: "ホーム", trailing: .icons([iconAction("checklist"), iconAction("line.3.horizontal.decrease")])
                )
            },
            header("selection") {
                DSNavigationHeader(title: "3個選択", trailing: .chips([act("全選択"), act("キャンセル")]))
            },
            header("back") { DSNavigationHeader(title: "ガイド", leading: .back(act("戻る"))) },
            header("backOnPhoto") { DSNavigationHeader(title: "ガイド", leading: .backOnPhoto(act("戻る"))) },
            header("person") {
                DSNavigationHeader(
                    .person(name: "ママ", avatar: AnyView(DSAvatar(size: .row))), leading: .back(act("戻る"))
                )
            }
        ]
    }
}

// MARK: - Tab bar

extension DSCatalog {
    static var tabBarSpecimens: [DSSpecimen] {
        [CatalogTab.home, CatalogTab.status].map { selected in
            specimen(.tabBar, "selected.\(selected)", node: .size(width: frameWidth, height: DSControlHeight.tabBar)) {
                DSTabBar(selection: .constant(selected), tabs: CatalogTab.allCases).frame(width: frameWidth)
            }
        }
    }
}

// MARK: - Sheet and action bar

extension DSCatalog {
    private static var sheetBody: some View {
        VStack(spacing: DSSpacing.space12) {
            ForEach(0..<3) { index in
                DSListRow("項目\(index)", style: .filter)
            }
        }
    }

    /// A sheet fills the height its presentation offers, so the specimen offers one.
    private static let sheetHeight: CGFloat = 360

    static var bottomSheetSpecimens: [DSSpecimen] {
        let node = DSNodeSize.size(width: frameWidth, height: sheetHeight)
        return [
            specimen(.bottomSheet, "actions", node: node) {
                DSBottomSheet(actions: roles([.secondary, .primary])) { sheetBody }
                    .frame(width: frameWidth, height: sheetHeight)
            },
            specimen(.bottomSheet, "plain", node: node) {
                DSBottomSheet { sheetBody }.frame(width: frameWidth, height: sheetHeight)
            },
            specimen(.bottomSheet, "cream", node: node) {
                DSBottomSheet(background: .cream) { sheetBody }.frame(width: frameWidth, height: sheetHeight)
            }
        ]
    }

    static var actionBarSpecimens: [DSSpecimen] {
        let node = DSNodeSize.size(width: frameWidth, height: DSControlHeight.actionBar)
        return [
            specimen(.actionBar, "two", node: node) {
                DSActionBar(roles([.secondary, .primary])).frame(width: frameWidth)
            },
            specimen(.actionBar, "one", node: node) {
                DSActionBar(roles([.primary])).frame(width: frameWidth)
            },
            specimen(.actionBar, "raised", node: node) {
                DSActionBar(roles([.secondary, .primary]), raised: true).frame(width: frameWidth)
            }
        ]
    }
}

// MARK: - Dialog

extension DSCatalog {
    private static func dialog<L: View>(
        _ name: String, width: CGFloat, modal: @escaping @MainActor @Sendable () -> DSModal<L>
    ) -> DSSpecimen {
        specimen(.modal, name, node: DSNodeSize(width: width, height: nil)) { modal() }
    }

    static var modalSpecimens: [DSSpecimen] {
        let pair = DSComponentWidth.dialogHorizontal
        let stacked = DSComponentWidth.dialogVertical
        return [
            dialog("pair", width: pair) {
                DSModal(title: "変更を保存しますか", message: "保存しないと破棄されます", actions: roles([.cancel, .primary]))
            },
            dialog("pair.titleOnly", width: pair) {
                DSModal(title: "終了しますか", actions: roles([.cancel, .primary]))
            },
            dialog("stacked.destructive", width: stacked) {
                DSModal(title: "削除しますか", message: "元に戻せません", actions: roles([.destructive, .cancel]))
            },
            dialog("stacked.three", width: stacked) {
                DSModal(title: "どうしますか", actions: roles([.primary, .secondary, .cancel]))
            },
            dialog("list", width: stacked) {
                DSModal(title: "メンバーを選択", actions: roles([.cancel])) {
                    VStack(spacing: 0) {
                        DSListRow("ママ", style: .filter)
                        DSListRow("パパ", style: .filter)
                    }
                }
            },
            specimen(.modal, "overlay", node: .square(frameWidth)) {
                Rectangle().fill(.clear)
                    .frame(width: frameWidth, height: frameWidth)
                    .dsModal(DSModal(title: "削除しますか", actions: roles([.destructive, .cancel])))
            }
        ]
    }
}

// MARK: - Empty state and toast

extension DSCatalog {
    static var emptyStateSpecimens: [DSSpecimen] {
        let node = DSNodeSize(width: DSComponentWidth.pageContent, height: nil)
        return [
            specimen(.emptyState, "action", node: node) {
                DSEmptyState(title: "やることはありません", message: "ガイドから追加できます", action: act("ガイドを見る"))
                    .frame(width: DSComponentWidth.pageContent)
            },
            specimen(.emptyState, "titleOnly", node: node) {
                DSEmptyState(title: "やることはありません").frame(width: DSComponentWidth.pageContent)
            }
        ]
    }

    private static func toast(dismissable: Bool) -> DSToast {
        DSToast(
            message: "「予防接種」を完了しました", action: act("元に戻す"), dismiss: dismissable ? act("閉じる") : nil
        )
    }

    static var toastSpecimens: [DSSpecimen] {
        let node = DSNodeSize(width: frameWidth - DSSpacing.space24 * 2, height: nil)
        return [
            specimen(.toast, "action", node: node) {
                toast(dismissable: false).frame(width: frameWidth - DSSpacing.space24 * 2)
            },
            specimen(.toast, "dismissable", node: node) {
                toast(dismissable: true).frame(width: frameWidth - DSSpacing.space24 * 2)
            },
            specimen(.toast, "overlay", node: .square(frameWidth)) {
                Rectangle().fill(.clear).frame(width: frameWidth, height: frameWidth).dsToast(toast(dismissable: true))
            }
        ]
    }
}
#endif

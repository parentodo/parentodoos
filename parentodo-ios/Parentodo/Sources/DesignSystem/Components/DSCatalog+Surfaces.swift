#if DEBUG
import SwiftUI

// Specimens of the surface components: card, list row, section header, avatar family, glyphs.
// A specimen that fills its parent is hosted at the spec's parent width, and its node asserts
// that width. Pressed and focus cannot be forced offscreen, and none of these has either.

private struct CatalogMember: Identifiable {
    let id: Int
}

private extension DSCatalog {
    /// A stand-in for a member photo.
    static var photo: some View { Rectangle().fill(DSColor.fillMutedWarm) }

    static var pageWidth: CGFloat { DSComponentWidth.pageContent }

    static func action(_ name: String) -> DSAction {
        DSAction(name, accessibilityIdentifier: "specimen-\(name)") {}
    }
}

// MARK: - Card

extension DSCatalog {
    private static func memberCard(_ name: String, isSelected: Bool, enabled: Bool = true) -> DSSpecimen {
        let node = DSNodeSize.size(width: DSComponentWidth.memberCard.width, height: DSComponentWidth.memberCard.height)
        return specimen(.card, name, node: node) {
            DSCard(.memberSelection(isSelected: isSelected)) {
                VStack(spacing: DSSpacing.space12) {
                    DSAvatar(size: .card) { photo }
                    Text("ママ").dsText(.body, ink: .heading)
                }
            }
            .disabled(!enabled)
        }
    }

    private static func childCountCard(_ name: String, isSelected: Bool) -> DSSpecimen {
        specimen(.card, name, node: .size(width: pageWidth, height: DSControlHeight.childCountCard)) {
            DSCard(.childCount(isSelected: isSelected)) {
                ZStack(alignment: .leading) {
                    photo
                    Text("2人").dsText(.titleSection, ink: .onPhoto).padding(DSSpacing.space24)
                }
            }
            .frame(width: pageWidth)
        }
    }

    static var cardSpecimens: [DSSpecimen] {
        [
            specimen(.card, "section", node: DSNodeSize(width: DSComponentWidth.sectionCard, height: nil)) {
                DSCard(.section) {
                    DSSectionHeader("今日", detail: "11/15", style: .card, accessory: .add(action("追加")))
                    DSListRow("予防接種", style: .todo, leading: { DSAvatar(size: .row) }, trailing: {
                        DSChip(.time(time: "9:00"), accessibilityIdentifier: "specimen-card-chip")
                    })
                    DSListRow("健診", style: .todo, leading: { DSAvatar(size: .row) }, trailing: { EmptyView() })
                }
                .frame(width: DSComponentWidth.sectionCard)
            },
            specimen(.card, "content", node: .size(width: pageWidth, height: DSControlHeight.contentCard)) {
                DSCard(.content) {
                    HStack(spacing: DSSpacing.space12) {
                        DSThumbnail(size: .large) { photo }
                        Text("生後2か月").dsText(.titleCard)
                    }
                }
                .frame(width: pageWidth)
            },
            memberCard("member.unselected", isSelected: false),
            memberCard("member.selected", isSelected: true),
            memberCard("member.disabled", isSelected: false, enabled: false),
            childCountCard("childCount.unselected", isSelected: false),
            childCountCard("childCount.selected", isSelected: true),
            specimen(.card, "group", node: DSNodeSize(width: pageWidth, height: nil)) {
                DSCard(.group) {
                    DSListRow("期間表示", style: .setting) {
                        Toggle("期間表示", isOn: .constant(true)).toggleStyle(.dsSwitch).labelsHidden()
                            .accessibilityIdentifier("specimen-group-toggle")
                    }
                }
                .frame(width: pageWidth)
            },
            specimen(.card, "filterPanel", node: DSNodeSize(width: DSComponentWidth.filterPanel, height: nil)) {
                DSCard(.filterPanel) {
                    DSListRow("すべて", style: .filter) { DSCheckGlyph(isOn: true, isEnabled: true) }
                    DSListRow("予防接種", style: .filter)
                }
            }
        ]
    }
}

// MARK: - List row

extension DSCatalog {
    private static func row<L: View, T: View>(
        _ name: String, style: DSListRowStyle, height: CGFloat? = nil,
        @ViewBuilder leading: @escaping @MainActor @Sendable () -> L,
        @ViewBuilder trailing: @escaping @MainActor @Sendable () -> T
    ) -> DSSpecimen {
        let node = DSNodeSize(width: pageWidth, height: height ?? DSControlHeight.row + DSLineWidth.divider)
        return specimen(.listRow, name, node: node) {
            DSListRow("予防接種", style: style, leading: leading, trailing: trailing).frame(width: pageWidth)
        }
    }

    static var listRowSpecimens: [DSSpecimen] {
        let id = "specimen-row"
        return [
            row("todo.time", style: .todo, leading: { DSAvatar(size: .row) { photo } }, trailing: {
                DSChip(.time(time: "9:00"), accessibilityIdentifier: id)
            }),
            row("todo.selection", style: .todo, leading: {
                HStack(spacing: DSSpacing.space8) {
                    DSCheckGlyph(isOn: true, isEnabled: true)
                    DSAvatar(size: .row) { photo }
                }
            }, trailing: { EmptyView() }),
            row("guideDetail", style: .guideDetail, height: DSControlHeight.rowCompact, leading: {
                DSAvatar(size: .rail) { photo }
            }, trailing: { DSChip(.date("2026/11/15 (日)"), accessibilityIdentifier: id) }),
            row("setting.button", style: .setting, leading: { DSAvatar(size: .row) { photo } }, trailing: {
                DSButton("編集", variant: .grey, size: .row, accessibilityIdentifier: id) {}
            }),
            row("setting.guide", style: .setting, leading: { DSThumbnail(size: .guide) { photo } }, trailing: {
                Toggle("t", isOn: .constant(false)).toggleStyle(.dsSwitch).labelsHidden()
                    .accessibilityIdentifier("specimen-row-toggle")
            }),
            row("status", style: .status, leading: { EmptyView() }, trailing: {
                HStack(spacing: DSSpacing.space12) {
                    Text("12").dsText(.titleCard, ink: .heading)
                    DSChevronGlyph(direction: .trailing)
                }
            }),
            row("filter.checked", style: .filter, leading: { DSThumbnail(size: .guide) { photo } }, trailing: {
                DSCheckGlyph(isOn: true, isEnabled: true)
            }),
            row("filter.unchecked", style: .filter, leading: { EmptyView() }, trailing: {
                DSCheckGlyph(isOn: false, isEnabled: true)
            })
        ]
    }
}

// MARK: - Section header

extension DSCatalog {
    private static func header(
        _ name: String, style: DSSectionHeader.Style, detail: String? = nil, accessory: DSSectionHeader.Accessory?
    ) -> DSSpecimen {
        specimen(.sectionHeader, name, node: .size(width: pageWidth, height: style.height)) {
            DSSectionHeader("今日", detail: detail, style: style, accessory: accessory).frame(width: pageWidth)
        }
    }

    static var sectionHeaderSpecimens: [DSSpecimen] {
        [
            header("card.add", style: .card, detail: "11/15", accessory: .add(action("追加"))),
            header("card.plain", style: .card, detail: "11/15", accessory: nil),
            header(
                "reschedule.collapsed", style: .reschedule, detail: "3",
                accessory: .disclosure(isExpanded: false, action("リスケ"))
            ),
            header(
                "reschedule.expanded", style: .reschedule, detail: "3",
                accessory: .disclosure(isExpanded: true, action("リスケ"))
            ),
            header("setting.add", style: .setting, accessory: .add(action("追加"))),
            header(
                "setting.order", style: .setting,
                accessory: .order(Image(systemName: "arrow.up.arrow.down"), action("並べ替え"))
            ),
            header("setting.save", style: .setting, accessory: .save(action("保存")))
        ]
    }
}

// MARK: - Avatar family

extension DSCatalog {
    static var avatarSpecimens: [DSSpecimen] {
        let circles = DSAvatarSize.allCases.map { size in
            specimen(.avatar, "circle.\(size)", node: .square(size.diameter)) {
                DSAvatar(size: size) { photo }
            }
        }
        let placeholder = specimen(.avatar, "circle.placeholder", node: .square(DSComponentWidth.avatarLarge)) {
            DSAvatar(size: .large)
        }
        let squares = DSThumbnailSize.allCases.map { size in
            specimen(.avatar, "thumbnail.\(size)", node: .square(size.side)) {
                DSThumbnail(size: size) { photo }
            }
        }
        let badges = DSCheckBadge.Size.allCases.map { size in
            specimen(.avatar, "badge.\(size)", node: .square(size.diameter)) { DSCheckBadge(size) }
        }
        let badged = specimen(.avatar, "circle.badged", node: .square(DSComponentWidth.avatarCard)) {
            DSAvatar(size: .card, badge: .regular) { photo }
        }
        let count = 3
        let gaps = CGFloat(count - 1)
        let width = DSComponentWidth.avatarStack * CGFloat(count) + DSComponentWidth.avatarOverlap * gaps
        let stack = specimen(.avatar, "stack", node: .size(width: width, height: DSComponentWidth.avatarStack)) {
            DSAvatarStack((0..<count).map(CatalogMember.init), accessibilityLabel: "メンバー") { _ in photo }
        }
        return circles + [placeholder, badged] + squares + badges + [stack]
    }
}

// MARK: - Glyphs

extension DSCatalog {
    static var glyphSpecimens: [DSSpecimen] {
        let chevron = DSGlyphSize.chevron
        let chevrons = DSChevronGlyph.Direction.allCases.map { direction in
            specimen(.glyph, "chevron.\(direction)", node: .size(width: chevron.width, height: chevron.height)) {
                DSChevronGlyph(direction: direction)
            }
        }
        let disclosures = [false, true].map { isExpanded in
            let name = isExpanded ? "expanded" : "collapsed"
            return specimen(.glyph, "disclosure.\(name)", node: .square(DSGlyphSize.disclosure)) {
                DSDisclosureGlyph(isExpanded: isExpanded)
            }
        }
        return chevrons + disclosures
    }
}
#endif

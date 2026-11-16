import SwiftUI

struct ContentsView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedGuide: Guide?

    var body: some View {
        ScrollView {
            VStack(spacing: DSSpacing.gapSm) {
                Text(AppStrings.guides("content.guides.title", defaultValue: "Guides"))
                    .font(.zenMaru(DSFont.titlePage, relativeTo: .title2))
                    .padding(.top, DSSpacing.componentPaddingXMd)

                Text(AppStrings.guides("content.guides.subtitle", defaultValue: "Save many todos at once"))
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(.secondary)
                    .padding(.bottom, DSSpacing.gapSm)

                LazyVStack(spacing: DSSpacing.gapLg) {
                    ForEach(store.browsableGuides) { guide in
                        Button {
                            selectedGuide = guide
                        } label: {
                            GuideCard(guide: guide)
                        }
                        .accessibilityIdentifier("contents-guide-card-\(guide.id)")
                    }
                }
                .padding(.horizontal, DSSpacing.screenMarginMd)
                .padding(.bottom, DSSpacing.componentPaddingXMd)
            }
        }
        .background(DSColor.surfacePage)
        .sheet(item: $selectedGuide) { guide in
            GuideDetailView(guide: guide).blocksNotificationDelivery()
                .analyticsScreen(.sheetGuideDetail)
        }
    }
}

private struct GuideCard: View {
    let guide: Guide

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.gapMd) {
            GuideGlyphIcon(guideId: guide.id)
                .frame(width: 128, height: 128)
                .background(DSColor.fillMuted)
                .clipShape(RoundedRectangle(cornerRadius: 32))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                Text(guide.displayTitle)
                    .font(.zenMaru(DSFont.titleCard, relativeTo: .headline))
                    .foregroundStyle(DSColor.inkBody)
                    .fixedSize(horizontal: false, vertical: true)

                Text(guide.displaySubtitle)
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                    .foregroundStyle(DSColor.inkBody)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(
                    String(
                        format: AppStrings.guides("content.guide.item_count", defaultValue: "%d items"),
                        guide.items.count
                    )
                )
                .font(.zenMaru(DSFont.caption, relativeTo: .callout))
                .foregroundStyle(DSColor.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DSSpacing.cardInset)
        .frame(minHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.cardLg)
                .fill(DSColor.surfacePage)
        )
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}

private enum ContentsLayout {
    static let guideCardCornerRadius: CGFloat = 16
}

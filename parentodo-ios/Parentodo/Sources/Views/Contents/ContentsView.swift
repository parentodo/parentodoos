import SwiftUI

struct ContentsView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedGuide: Guide?

    var body: some View {
        ScrollView {
            VStack(spacing: DSSpacing.gapSm) {
                Text(AppStrings.guides("content.guides.title", defaultValue: "Guides"))
                    .parentodoFont(22, weight: .bold)
                    .padding(.top, DSSpacing.componentPaddingXMd)

                Text(AppStrings.guides("content.guides.subtitle", defaultValue: "Save many todos at once"))
                    .parentodoFont(14)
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
        .background(Color.parentodoBg)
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
                .background(Color.onboardingFillMuted)
                .clipShape(RoundedRectangle(cornerRadius: 32))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                Text(guide.displayTitle)
                    .font(.zenMaru(18, relativeTo: .headline))
                    .foregroundStyle(Color.onboardingBodyText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(guide.displaySubtitle)
                    .font(.zenMaru(14, relativeTo: .body))
                    .foregroundStyle(Color.onboardingBodyText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(
                    String(
                        format: AppStrings.guides("content.guide.item_count", defaultValue: "%d items"),
                        guide.items.count
                    )
                )
                .font(.zenMaru(12, relativeTo: .callout))
                .foregroundStyle(Color.onboardingSecondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DSSpacing.cardInset)
        .frame(minHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.cardLg)
                .fill(Color.onboardingSurfaceElevated)
        )
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}

private enum ContentsLayout {
    static let guideCardCornerRadius: CGFloat = 16
}

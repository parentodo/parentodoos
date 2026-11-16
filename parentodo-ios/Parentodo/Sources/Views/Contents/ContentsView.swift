import SwiftUI

struct ContentsView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedGuide: Guide?

    var body: some View {
        VStack(spacing: 0) {
            DSNavigationHeader(title: AppStrings.guides("content.guides.title", defaultValue: "Guides"))

            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.space20) {
                    Text(AppStrings.guides("content.guides.subtitle", defaultValue: "Save many todos at once"))
                        .dsText(.bodySmall, ink: .secondary)

                    LazyVStack(spacing: DSSpacing.space24) {
                        ForEach(store.browsableGuides) { guide in
                            Button {
                                selectedGuide = guide
                            } label: {
                                GuideCard(guide: guide)
                            }
                            .accessibilityIdentifier("contents-guide-card-\(guide.id)")
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.space24)
                .padding(.bottom, DSSpacing.space24)
            }
        }
        .background(DSColor.surfacePage)
        .sheet(item: $selectedGuide) { guide in
            DSBottomSheet {
                GuideDetailView(guide: guide).blocksNotificationDelivery()
                    .analyticsScreen(.sheetGuideDetail)
            }
        }
    }
}

private struct GuideCard: View {
    let guide: Guide

    var body: some View {
        DSCard(.content) {
            HStack(alignment: .top, spacing: DSSpacing.space12) {
                GuidePhotoTile(guideId: guide.id)

                VStack(alignment: .leading, spacing: DSSpacing.space8) {
                    Text(guide.displayTitle)
                        .dsText(.titleCard)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(guide.displaySubtitle)
                        .dsText(.bodySmall)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(
                        String(
                            format: AppStrings.guides("content.guide.item_count", defaultValue: "%d items"),
                            guide.items.count
                        )
                    )
                    .dsText(.caption, ink: .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
            }
        }
    }
}

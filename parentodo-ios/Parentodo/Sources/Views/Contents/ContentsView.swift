import SwiftUI

struct ContentsView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedGuide: Guide?

    var body: some View {
        ScrollView {
            VStack(spacing: DSSpacing.gapSm) {
                Text(AppStrings.localized("content.guides.title", defaultValue: "Guides"))
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, DSSpacing.componentPaddingXMd)

                Text(AppStrings.localized("content.guides.subtitle", defaultValue: "Save many todos at once"))
                    .font(.system(size: 14))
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
        }
    }
}

private struct GuideCard: View {
    let guide: Guide

    var body: some View {
        HStack(spacing: DSSpacing.gapLg) {
            Text(guide.icon)
                .font(.system(size: 32))
                .frame(width: 60, height: 60)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlMd)
                        .fill(Color.parentodoPink.opacity(0.2))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(guide.displayTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)

                Text(guide.displaySubtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)

                Text(
                    String(
                        format: AppStrings.localized("content.guide.item_count", defaultValue: "%d items"),
                        guide.items.count
                    )
                )
                .font(.system(size: 12))
                .foregroundColor(.parentodoPinkDark)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
        }
        .padding(DSSpacing.componentPaddingXMd)
        .background(
            RoundedRectangle(cornerRadius: ContentsLayout.guideCardCornerRadius)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ContentsLayout.guideCardCornerRadius)
                .stroke(Color.gray.opacity(0.15), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 6, y: 3)
    }
}

private enum ContentsLayout {
    static let guideCardCornerRadius: CGFloat = 16
}

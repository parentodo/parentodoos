import SwiftUI

struct GuideTodoTitlePreview: View {
    let guide: Guide
    var primaryTitle: String?
    var primaryIdentifier: String?
    var closeTitle: String = AppStrings.common("app.action.close", defaultValue: "Close")
    var closeIdentifier: String?
    var onPrimary: (() -> Void)?
    var onClose: () -> Void

    private var sortedItems: [GuideItem] {
        guide.items.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    GuideHeroImage(guideId: guide.id, onBack: onClose)

                    VStack(spacing: DSSpacing.space16) {
                        header
                        titleList
                    }
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.top, DSSpacing.space16)
                    .padding(.bottom, DSSpacing.space24)
                }
            }

            bottomActions
        }
        .background(DSColor.surfacePage)
    }

    private var header: some View {
        VStack(spacing: DSSpacing.space8) {
            Text(guide.displayTitle)
                .font(.zenMaru(DSFont.titleDetail, relativeTo: .title2))
                .foregroundStyle(DSColor.inkBody)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(guide.displaySubtitle)
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundStyle(DSColor.inkBody)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(
                AppStrings.format(
                    "Guides", "content.guide.item_count",
                    defaultValue: "%d items",
                    guide.items.count
                )
            )
            .font(.zenMaru(DSFont.bodySmall, relativeTo: .callout))
            .foregroundStyle(DSColor.inkSecondary)
        }
    }

    private var titleList: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space12) {
            Text(
                AppStrings.guides("content.guide.todo_preview.title", defaultValue: "Todos in this Guide")
            )
            .font(.zenMaru(DSFont.body, relativeTo: .headline))
            .foregroundStyle(.primary)

            VStack(spacing: 0) {
                ForEach(sortedItems, id: \.id) { item in
                    HStack(alignment: .top, spacing: DSSpacing.space12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(DSColor.fillPrimary)
                            .padding(.top, 1)
                            .accessibilityHidden(true)

                        Text(item.displayTitle)
                            .font(.zenMaru(DSFont.body, relativeTo: .body))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, DSSpacing.space12)

                    if item.id != sortedItems.last?.id {
                        Divider().padding(.leading, DSSpacing.space16)
                    }
                }
            }
            .padding(.horizontal, DSSpacing.space16)
            .background(
                RoundedRectangle(cornerRadius: DSRadius.thumbL)
                    .fill(DSColor.surfacePage)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.thumbL)
                    .stroke(DSColor.strokeControl, lineWidth: 1)
            )
        }
    }

    private var bottomActions: some View {
        HStack(spacing: DSSpacing.space20) {
            Button {
                onClose()
            } label: {
                Text(closeTitle)
                    .font(.zenMaru(DSFont.body, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DSControlHeight.field)
                    .background(DSColor.fillMuted)
                    .foregroundStyle(DSColor.inkBody)
                    .clipShape(Capsule())
            }
            .accessibilityIdentifier(closeIdentifier ?? "guide-todo-preview-close")

            if let primaryTitle, let onPrimary {
                Button {
                    onPrimary()
                } label: {
                    Text(primaryTitle)
                        .font(.zenMaru(DSFont.body, relativeTo: .headline))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: DSControlHeight.field)
                        .background(DSColor.fillPrimary)
                        .foregroundStyle(DSColor.inkOnPrimary)
                        .clipShape(Capsule())
                }
                .accessibilityIdentifier(primaryIdentifier ?? "guide-todo-preview-primary")
            }
        }
        .padding(.horizontal, DSSpacing.space24)
        .padding(.vertical, DSSpacing.space8)
        .background(DSColor.surfacePage)
    }
}

struct GuideHeroImage: View {
    let guideId: String
    let onBack: () -> Void

    private static let keywordAssets: [(keyword: String, asset: ImageAsset)] = [
        ("prenatal", .todosetPrenatal),
        ("birth", .todosetBirthPrep),
        ("postpartum", .todosetPostpartum),
        ("admin", .todosetAdmin),
        ("diet", .todosetDiet),
        ("milestones", .todosetMilestones),
        ("vaccination", .todosetVaccination),
        ("baby_first_year", .todosetGrowth),
        ("baby_food", .todosetBabyFood),
        ("baby_items", .todosetBabyItems),
        ("elementary", .todosetElementary),
        ("school", .todosetSchoolEvents),
        ("events", .todosetSchoolEvents)
    ]

    var body: some View {
        if let asset = Self.asset(for: guideId), let image = asset.image {
            ZStack(alignment: .topLeading) {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(height: 255)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            colors: [
                                DSColor.fillCream.opacity(0.35),
                                DSColor.surfacePage.opacity(0.9)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .foregroundStyle(DSColor.inkBody)
                        .frame(width: DSControlHeight.iconButton, height: DSControlHeight.iconButton)
                        .background(Circle().fill(DSColor.surfacePage))
                        .accessibilityHidden(true)
                }
                .accessibilityLabel(
                    AppStrings.common("app.action.close", defaultValue: "Close")
                )
                .accessibilityIdentifier("guide-preview-back")
                .padding(.leading, DSSpacing.space24)
                .padding(.top, DSSpacing.space24)
            }
        }
    }

    private static func asset(for guideId: String) -> ImageAsset? {
        let id = guideId.lowercased()
        return keywordAssets.first { id.contains($0.keyword) }?.asset
    }
}

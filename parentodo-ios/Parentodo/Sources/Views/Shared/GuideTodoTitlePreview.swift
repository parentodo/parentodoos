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

                    VStack(spacing: DSSpacing.gapLg) {
                        header
                        titleList
                    }
                    .padding(.horizontal, OnboardingLayout.screenMargin)
                    .padding(.top, DSSpacing.gapLg)
                    .padding(.bottom, DSSpacing.gapXl)
                }
            }

            bottomActions
        }
        .background(Color.onboardingSurface)
    }

    private var header: some View {
        VStack(spacing: DSSpacing.gapSm) {
            Text(guide.displayTitle)
                .font(.zenMaru(24, relativeTo: .title2))
                .foregroundStyle(Color.onboardingBodyText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(guide.displaySubtitle)
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundStyle(Color.onboardingBodyText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(
                AppStrings.format(
                    "Guides", "content.guide.item_count",
                    defaultValue: "%d items",
                    guide.items.count
                )
            )
            .font(.zenMaru(14, relativeTo: .callout))
            .foregroundStyle(Color.onboardingSecondaryText)
        }
    }

    private var titleList: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapMd) {
            Text(
                AppStrings.guides("content.guide.todo_preview.title", defaultValue: "Todos in this Guide")
            )
            .font(.zenMaruMedium(16, relativeTo: .headline))
            .foregroundStyle(.primary)

            VStack(spacing: 0) {
                ForEach(sortedItems, id: \.id) { item in
                    HStack(alignment: .top, spacing: DSSpacing.gapMd) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(Color.onboardingPrimaryActionBackground)
                            .padding(.top, 1)

                        Text(item.displayTitle)
                            .font(.zenMaruMedium(15, relativeTo: .body))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, DSSpacing.gapMd)

                    if item.id != sortedItems.last?.id {
                        Divider().padding(.leading, DSSpacing.componentPaddingXMd)
                    }
                }
            }
            .padding(.horizontal, DSSpacing.componentPaddingXMd)
            .background(
                RoundedRectangle(cornerRadius: DSRadius.surfaceMd)
                    .fill(Color.onboardingSurfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.surfaceMd)
                    .stroke(Color.onboardingBorder, lineWidth: 1)
            )
        }
    }

    private var bottomActions: some View {
        HStack(spacing: DSSpacing.sectionGap) {
            Button {
                onClose()
            } label: {
                Text(closeTitle)
                    .font(.zenMaru(16, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DSControlHeight.field)
                    .background(Color.onboardingFillMuted)
                    .foregroundStyle(Color.onboardingBodyText)
                    .clipShape(Capsule())
            }
            .accessibilityIdentifier(closeIdentifier ?? "guide-todo-preview-close")

            if let primaryTitle, let onPrimary {
                Button {
                    onPrimary()
                } label: {
                    Text(primaryTitle)
                        .font(.zenMaru(16, relativeTo: .headline))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: DSControlHeight.field)
                        .background(Color.onboardingPrimaryActionBackground)
                        .foregroundStyle(Color.onboardingPrimaryActionForeground)
                        .clipShape(Capsule())
                }
                .accessibilityIdentifier(primaryIdentifier ?? "guide-todo-preview-primary")
            }
        }
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .padding(.vertical, DSSpacing.gapSm)
        .background(Color.onboardingSurface)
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
                                Color.onboardingCream.opacity(0.35),
                                Color.onboardingSurface.opacity(0.9)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.zenMaru(16, relativeTo: .body))
                        .foregroundStyle(Color.onboardingBodyText)
                        .frame(width: DSControlHeight.iconButton, height: DSControlHeight.iconButton)
                        .background(Circle().fill(Color.onboardingSurface))
                }
                .accessibilityLabel(
                    AppStrings.common("app.action.close", defaultValue: "Close")
                )
                .accessibilityIdentifier("guide-preview-back")
                .padding(.leading, DSSpacing.screenMarginFrame)
                .padding(.top, DSSpacing.screenMarginFrame)
            }
        }
    }

    private static func asset(for guideId: String) -> ImageAsset? {
        let id = guideId.lowercased()
        return keywordAssets.first { id.contains($0.keyword) }?.asset
    }
}

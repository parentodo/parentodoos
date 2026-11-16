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

                    VStack(spacing: DSSpacing.space24) {
                        header
                        titleList
                    }
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.top, DSSpacing.space12)
                    .padding(.bottom, DSSpacing.space24)
                }
            }

            GuideActionBar(
                close: DSAction(closeTitle, accessibilityIdentifier: closeIdentifier ?? "guide-todo-preview-close") {
                    onClose()
                },
                primary: primaryTitle.flatMap { title in
                    onPrimary.map { action in
                        DSAction(title, accessibilityIdentifier: primaryIdentifier ?? "guide-todo-preview-primary") {
                            action()
                        }
                    }
                }
            )
        }
        .background(DSColor.surfacePage)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var header: some View {
        VStack(spacing: DSSpacing.space8) {
            GuideTitleBlock(guide: guide)

            Text(
                AppStrings.format(
                    "Guides", "content.guide.item_count",
                    defaultValue: "%d items",
                    guide.items.count
                )
            )
            .dsText(.bodySmall, ink: .secondary)
        }
    }

    private var titleList: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            Text(
                AppStrings.guides("content.guide.todo_preview.title", defaultValue: "Todos in this Guide")
            )
            .dsText(.body, ink: .heading)
            .accessibilityAddTraits(.isHeader)

            ForEach(sortedItems, id: \.id) { item in
                DSListRow(item.displayTitle, style: .guideDetail) {
                    DSCheckBadge(.small)
                } trailing: {
                    EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GuideTitleBlock: View {
    let guide: Guide

    var body: some View {
        VStack(spacing: DSSpacing.space8) {
            Text(guide.displayTitle)
                .dsText(.titleDetail)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(guide.displaySubtitle)
                .dsText(.body)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// The spec 6.12 bottom bar of the Guide preview and assignment steps. Not `DSActionBar`, which
/// cannot disable one action: assignment's Save stays disabled until a child and an anchor date
/// are ready.
struct GuideActionBar: View {
    let close: DSAction
    let primary: DSAction?
    var isPrimaryEnabled = true

    var body: some View {
        HStack(spacing: DSSpacing.space20) {
            DSButton(
                close.title, variant: DSActionRole.secondary.variant, width: .fill,
                accessibilityIdentifier: close.accessibilityIdentifier
            ) { close.perform() }

            if let primary {
                DSButton(
                    primary.title, variant: DSActionRole.primary.variant, width: .fill,
                    accessibilityIdentifier: primary.accessibilityIdentifier
                ) { primary.perform() }
                .disabled(!isPrimaryEnabled)
            }
        }
        .padding(.top, DSSpacing.space20)
        .padding(.horizontal, DSSpacing.space24)
        .padding(.bottom, DSSpacing.space36)
        .frame(maxWidth: .infinity)
        .dsSurface(.actionBar(raised: false))
    }
}

/// The 128pt square of a Guide card: the Guide's photo, or its glyph on `fill.muted` when no
/// photo maps to the Guide.
struct GuidePhotoTile: View {
    private static let side: CGFloat = 128

    let guideId: String

    var body: some View {
        Group {
            if let image = GuideHeroImage.asset(for: guideId)?.image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                GuideGlyphIcon(guideId: guideId)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DSColor.fillMuted)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.tile))
        .accessibilityHidden(true)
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
                    DSChevronGlyph(direction: .leading)
                        .frame(width: DSControlHeight.iconButton, height: DSControlHeight.iconButton)
                        .dsSurface(.backCircle(onPhoto: true))
                        .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                        .dsMinimumHitArea()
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

    static func asset(for guideId: String) -> ImageAsset? {
        let id = guideId.lowercased()
        return keywordAssets.first { id.contains($0.keyword) }?.asset
    }
}

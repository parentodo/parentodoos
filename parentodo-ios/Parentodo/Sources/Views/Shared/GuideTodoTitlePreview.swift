import SwiftUI

struct GuideTodoTitlePreview: View {
    let guide: Guide
    var primaryTitle: String?
    var primaryIdentifier: String?
    var closeTitle: String = AppStrings.localized("app.action.close", defaultValue: "Close")
    var closeIdentifier: String?
    var onPrimary: (() -> Void)?
    var onClose: () -> Void

    private var sortedItems: [GuideItem] {
        guide.items.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    titleList
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }

            bottomActions
        }
        .background(Color.parentodoBg)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(guide.displayTitle)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.primary)

            Text(guide.displaySubtitle)
                .font(.system(size: 14))
                .foregroundColor(.secondary)

            Text(
                String(
                    format: AppStrings.localized("content.guide.item_count", defaultValue: "%d items"),
                    guide.items.count
                )
            )
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.parentodoPinkDark)
        }
    }

    private var titleList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(
                AppStrings.localized(
                    "content.guide.todo_preview.title",
                    defaultValue: "Todos in this Guide"
                )
            )
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(.primary)

            VStack(spacing: 0) {
                ForEach(sortedItems, id: \.id) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.parentodoPinkDark)
                            .padding(.top, 1)

                        Text(item.displayTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 12)

                    if item.id != sortedItems.last?.id {
                        Divider().padding(.leading, 28)
                    }
                }
            }
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.gray.opacity(0.15), lineWidth: 1)
            )
        }
    }

    private var bottomActions: some View {
        HStack(spacing: 12) {
            Button {
                onClose()
            } label: {
                Text(closeTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.gray.opacity(0.12))
                    .foregroundColor(.primary)
                    .cornerRadius(12)
            }
            .accessibilityIdentifier(closeIdentifier ?? "guide-todo-preview-close")

            if let primaryTitle, let onPrimary {
                Button {
                    onPrimary()
                } label: {
                    Text(primaryTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.parentodoPink)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .accessibilityIdentifier(primaryIdentifier ?? "guide-todo-preview-primary")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.white)
    }
}

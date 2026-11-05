import SwiftUI

struct ActivityFeedErrorView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(
                AppStrings.localized("activity.error.title", defaultValue: "Could not load activity"),
                systemImage: "exclamationmark.triangle"
            )
        } description: {
            Text(message)
        } actions: {
            Button(AppStrings.localized("activity.action.reload", defaultValue: "Reload"), action: onRetry)
                .buttonStyle(.bordered)
        }
        .accessibilityIdentifier("activity-error")
    }
}

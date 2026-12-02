import Foundation

/// SR-097: the revert confirmation names the previous Todo, the reverted Todo and the interval,
/// as docs/data-model-decisions.md ("Done → Pending revert") asks, and the badge the Todo gets.
struct RevertIntervalPrompt: Equatable {
    let todoId: String
    let todoTitle: String
    let previousTitle: String
    let interval: String

    var message: String {
        String(
            format: AppStrings.home(
                "home.alert.revert_interval.message",
                defaultValue: "“%2$@” must be at least %3$@ after “%1$@”, so undoing breaks the interval. "
                    + "Continue? “%2$@” will show the “Interval conflict” badge."
            ),
            previousTitle, todoTitle, interval
        )
    }
}

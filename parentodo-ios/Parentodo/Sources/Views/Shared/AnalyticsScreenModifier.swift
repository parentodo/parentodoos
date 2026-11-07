import SwiftUI

private struct AnalyticsScreenAppear: ViewModifier {
    @Environment(\.analytics) private var analytics
    let screen: AnalyticsScreen

    func body(content: Content) -> some View {
        content.onAppear { analytics.track(screen: screen) }
    }
}

private struct AnalyticsScreenValue<Value: Equatable>: ViewModifier {
    @Environment(\.analytics) private var analytics
    let value: Value
    let resolve: (Value) -> AnalyticsScreen?

    func body(content: Content) -> some View {
        content.onChange(of: value, initial: true) { _, newValue in
            guard let screen = resolve(newValue) else { return }
            analytics.track(screen: screen)
        }
    }
}

extension View {

    func analyticsScreen(_ screen: AnalyticsScreen) -> some View {
        modifier(AnalyticsScreenAppear(screen: screen))
    }

    func analyticsScreen<Value: Equatable>(
        _ value: Value,
        as resolve: @escaping (Value) -> AnalyticsScreen?
    ) -> some View {
        modifier(AnalyticsScreenValue(value: value, resolve: resolve))
    }
}

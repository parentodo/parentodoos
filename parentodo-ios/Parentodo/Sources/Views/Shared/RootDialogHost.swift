import SwiftUI

/// Shows one `DSModal` over the whole tab interface and any toast. The system tab bar draws above
/// the scrim, so the root also hides the bar while `modal` is set. The root installs
/// it with `.rootDialogHost(_:)`. A screen publishes its dialog with
/// `.rootDialog(_:owner:isActive:modal:)`. Dialogs from different owners queue: the first one
/// published shows until its owner clears it.
@MainActor @Observable
final class RootDialogHost {
    private var queue: [(owner: String, modal: DSModal<EmptyView>)] = []

    var modal: DSModal<EmptyView>? { queue.first?.modal }

    func publish(_ modal: DSModal<EmptyView>?, owner: String) {
        let index = queue.firstIndex { $0.owner == owner }
        switch (index, modal) {
        case let (index?, modal?): queue[index].modal = modal
        case let (index?, nil): queue.remove(at: index)
        case let (nil, modal?): queue.append((owner, modal))
        case (nil, nil): break
        }
    }
}

private struct RootDialogHostModifier: ViewModifier {
    let host: RootDialogHost

    func body(content: Content) -> some View {
        content
            .environment(host)
            .dsModal(host.modal)
    }
}

private struct RootDialogPublisher<Dialog: Equatable>: ViewModifier {
    @Environment(RootDialogHost.self) private var host: RootDialogHost?
    let dialog: Dialog?
    let owner: String
    let isActive: Bool
    let modal: (Dialog) -> DSModal<EmptyView>

    func body(content: Content) -> some View {
        if let host {
            // An inactive screen (another tab, or a sheet over it) keeps its dialog pending
            // instead of showing it over a screen the user is not looking at.
            let shown = isActive ? dialog : nil
            content
                .onChange(of: shown, initial: true) { _, shown in
                    host.publish(shown.map(modal), owner: owner)
                }
                .onDisappear { host.publish(nil, owner: owner) }
        } else {
            content.dsModal(dialog.map(modal))
        }
    }
}

extension View {
    func rootDialogHost(_ host: RootDialogHost) -> some View {
        modifier(RootDialogHostModifier(host: host))
    }

    /// Without a host above it (previews, render tests) the dialog covers this view instead.
    func rootDialog<Dialog: Equatable>(
        _ dialog: Dialog?,
        owner: String,
        isActive: Bool,
        modal: @escaping (Dialog) -> DSModal<EmptyView>
    ) -> some View {
        modifier(RootDialogPublisher(dialog: dialog, owner: owner, isActive: isActive, modal: modal))
    }
}

import SwiftUI

private struct NotificationPresentationModifier: ViewModifier {
    @Environment(NotificationResponseInbox.self) private var inbox: NotificationResponseInbox?
    @State private var presentationID = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { inbox?.beginPresentation(presentationID) }
            .onDisappear { inbox?.endPresentation(presentationID) }
    }
}

extension View {
    func blocksNotificationDelivery() -> some View {
        modifier(NotificationPresentationModifier())
    }
}

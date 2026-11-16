import Foundation

/// Bundle that notification text is read from. Tests bind an `.lproj` bundle to assert one language.
enum NotificationText {
    @TaskLocal static var bundle: Bundle = .main
}

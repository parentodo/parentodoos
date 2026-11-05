import Foundation
import FirebaseFirestore

/// Matches Admin SDK Timestamp.toDate() without changing the durable revision.
enum TodoMutationTimestampRepository {
    static func timestamp(_ date: Date) -> Timestamp { Timestamp(date: date) }

    /// Normalize OCC revisions before Date discards sub-microsecond boundary information.
    static func revisionDate(_ timestamp: Timestamp) -> Date {
        let milliseconds = timestamp.seconds * 1_000 + (Int64(timestamp.nanoseconds) + 500_000) / 1_000_000
        return Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: revisionDate(timestamp(date)))
    }
}

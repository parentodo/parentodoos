import Foundation
import Testing
@testable import Parentodo

/// Puts the process in a device time zone the way a device in that zone is: the system zone moves, so
/// TimeZone.current, Calendar(identifier:) and NSTimeZone.default all agree. Setting NSTimeZone.default alone
/// moves Calendar(identifier:) but not TimeZone.current, a split no device has (the app reads both).
/// Callers hold ProcessWideStateSerialized.
@MainActor
enum FormalTraceDeviceZone {
    static func with<T>(_ identifier: String, _ body: () throws -> T) throws -> T {
        let original = try enter(identifier)
        defer { leave(original) }
        return try body()
    }

    static func with<T>(_ identifier: String, _ body: @MainActor () async throws -> T) async throws -> T {
        let original = try enter(identifier)
        defer { leave(original) }
        return try await body()
    }

    /// Fixed instants whose civil date differs between the zones under test (2031-01-01T02:13Z,
    /// 2031-03-01T11:00Z, 2031-06-23T16:53Z), read through the app's own device-zone formatter.
    private static let probes = [1_925_000_000, 1_930_129_200, 1_940_000_000]
        .map { Date(timeIntervalSince1970: TimeInterval($0)) }

    private static func enter(_ identifier: String) throws -> String? {
        let zone = try #require(TimeZone(identifier: identifier), "unknown zone \(identifier)")
        let original = getenv("TZ").map { String(cString: $0) }
        setenv("TZ", identifier, 1)
        reset()
        let seen = probes.map(\.isoDateString)
        let wanted = probes.map { $0.isoDateString(in: zone) }
        #expect(seen == wanted, "device zone did not move to \(identifier): app reads \(seen), zone has \(wanted)")
        return original
    }

    private static func leave(_ original: String?) {
        if let original { setenv("TZ", original, 1) } else { unsetenv("TZ") }
        reset()
    }

    private static func reset() {
        tzset()
        NSTimeZone.resetSystemTimeZone()
    }
}

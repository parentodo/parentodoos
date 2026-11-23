import Foundation

// The iOS ledger of the calendar oracle (design-calendar-v2 section 9): every case where iOS differs from the oracle
// today, with today's exact value (a golden's or a row group's output, or a chunk's digest), the rule id it breaks
// and the fix step that removes it. The pins are in Fixtures/CalendarOracle/ios-known.json, grouped by cause; this
// file loads them. A ledgered case fails when it changes in either direction (fixed: remove the entry in the fix
// commit; changed another way: a second defect). The ledger only shrinks through a reviewed edit.

enum CalendarOracleKnownDifferences {
    struct Pin: Sendable {
        let today: String
        let cr: String
        let fix: String
        let why: String
        let group: String
    }

    struct Group: Decodable, Sendable {
        let id: String
        let family: String
        let cr: String
        let fix: String
        let why: String
        let today: [String: String]
    }

    struct Ledger: Decodable, Sendable {
        let groups: [Group]
    }

    /// The ledger as [family: [key: pin]]. A key listed twice is an error, so one value pins one case.
    static func load() throws -> [String: [String: Pin]] {
        try index(CalendarOracle.decode(Ledger.self, "ios-known.json"))
    }

    static func index(_ ledger: Ledger) throws -> [String: [String: Pin]] {
        var out: [String: [String: Pin]] = [:]
        for group in ledger.groups {
            for (key, today) in group.today {
                if out[group.family]?[key] != nil {
                    throw CalendarOracle.Failure.ledger("ledger key \(group.family) \(key) is listed twice")
                }
                out[group.family, default: [:]][key] = Pin(today: today, cr: group.cr, fix: group.fix, why: group.why, group: group.id)
            }
        }
        return out
    }
}

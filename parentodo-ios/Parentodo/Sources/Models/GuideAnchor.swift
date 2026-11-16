import Foundation

/// ADR 0002: the civil anchor a Guide subscription's Todos resolve from, stored on
/// `guideSubscriptions/{guide_id}__{member_id}` as `anchor`.
struct GuideAnchor: Codable, Equatable, Sendable {
    let kind: AnchorKind
    let date: String
    let schoolSystem: SchoolSystem?
    let entryYear: Int?

    init(kind: AnchorKind, date: String, schoolSystem: SchoolSystem? = nil, entryYear: Int? = nil) {
        self.kind = kind
        self.date = date
        self.schoolSystem = schoolSystem
        self.entryYear = entryYear
    }

    /// `anchorDate` is the Date the Guide was created from, in the device time zone.
    init(guide: Guide, anchorDate: Date) {
        let kind = AnchorKind(anchorType: guide.anchorType)
        guard kind == .schoolEntryDate else {
            self.init(kind: kind, date: anchorDate.isoDateString)
            return
        }
        self.init(
            kind: kind,
            date: anchorDate.isoDateString,
            schoolSystem: guide.schoolSystem ?? .koreanElementary,
            entryYear: ScheduleResolver.gregorianCalendar.component(.year, from: anchorDate)
        )
    }

    init?(firestoreData value: Any?) {
        guard let data = value as? [String: Any],
              let kind = (data["kind"] as? String).flatMap(AnchorKind.init(rawValue:)),
              let date = data["date"] as? String,
              CivilDatePolicy.parse(date) != nil else { return nil }
        guard kind == .schoolEntryDate else {
            self.init(kind: kind, date: date)
            return
        }
        guard let system = data["school_system"] as? [String: Any],
              let entryMonth = system["entry_month"] as? Int,
              let entryDay = system["entry_day"] as? Int,
              let birthYearOffset = system["birth_year_offset"] as? Int,
              let entryYear = data["entry_year"] as? Int,
              date.hasPrefix(String(format: "%04d-", entryYear)) else { return nil }
        self.init(
            kind: kind,
            date: date,
            schoolSystem: SchoolSystem(entryMonth: entryMonth, entryDay: entryDay, birthYearOffset: birthYearOffset),
            entryYear: entryYear
        )
    }

    var firestoreData: [String: Any] {
        var data: [String: Any] = ["kind": kind.rawValue, "date": date]
        if let schoolSystem {
            data["school_system"] = [
                "entry_month": schoolSystem.entryMonth,
                "entry_day": schoolSystem.entryDay,
                "birth_year_offset": schoolSystem.birthYearOffset
            ]
        }
        if let entryYear { data["entry_year"] = entryYear }
        return data
    }
}

enum GuideAnchorResolution {
    /// The civil anchor at UTC noon, as ScheduleShiftReplay expects, or nil when it is unknown.
    /// A birth or due date anchor is the Member's civil birth date; every other kind is the subscription's anchor.
    static func anchorDate(kind: AnchorKind, birthCivilDate: String?, subscription: GuideSubscription?) -> Date? {
        switch kind {
        case .birthDate, .dueDate:
            return birthCivilDate.flatMap(CivilDatePolicy.parse)
        case .schoolEntryDate, .weddingDate:
            guard let anchor = subscription?.anchor, anchor.kind == kind else { return nil }
            return CivilDatePolicy.parse(anchor.date)
        }
    }
}

/// ADR 0002 option A: a Member keeps the civil birth day as `birth_civil_date` and the
/// `birth_date` Timestamp at that day's UTC noon.
enum MemberBirthDate {
    static func fields(pickedDate: Date) -> (civilDate: String, timestamp: Date) {
        let civilDate = pickedDate.isoDateString
        return (civilDate, CivilDatePolicy.parse(civilDate) ?? pickedDate)
    }

    /// The device-local Date the app shows and resolves from: the civil day when stored, else the Timestamp.
    static func localDate(civilDate: String?, timestamp: Date?) -> Date? {
        civilDate.flatMap(Date.fromISODateString) ?? timestamp
    }
}

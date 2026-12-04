import Foundation

/// ADR 0002: the anchor backfill marks a subscription whose stored Todos it could not reconcile with an anchor.
enum GuideAnchorBackfill: String, Codable, Sendable {
    case conflict
}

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

    init(guide: Guide, deviceLocalAnchor: Date) {
        let kind = AnchorKind(anchorType: guide.anchorType)
        guard kind == .schoolEntryDate else {
            self.init(kind: kind, date: deviceLocalAnchor.isoDateString)
            return
        }
        self.init(
            kind: kind,
            date: deviceLocalAnchor.isoDateString,
            schoolSystem: guide.schoolSystem ?? .koreanElementary,
            entryYear: ScheduleResolver.gregorianCalendar.component(.year, from: deviceLocalAnchor)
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

extension GuideAnchor {
    /// A school-entry Guide's target year from the child's birth year in the injected calendar.
    static func schoolEntryYear(
        birthDate: Date,
        guide: Guide,
        adjustment: Int,
        calendar: Calendar
    ) -> Int? {
        guard guide.anchorType == .schoolEntryDate else { return nil }
        let birthYear = Calendar.gregorian(matching: calendar).component(.year, from: birthDate)
        return birthYear + (guide.schoolSystem?.birthYearOffset ?? 6) + adjustment
    }
}

enum GuideAnchorResolution {
    static func civilNoonAnchor(kind: AnchorKind, birthCivilDate: String?, subscription: GuideSubscription?) -> Date? {
        switch kind {
        case .birthDate, .dueDate:
            return birthCivilDate.flatMap(CivilDatePolicy.parse)
        case .schoolEntryDate, .weddingDate:
            guard let anchor = subscription?.anchor, anchor.kind == kind else { return nil }
            return CivilDatePolicy.parse(anchor.date)
        }
    }

    /// The anchor a restore recomputes from (SR-095), as functions/src/lifecycle-dates.js guideAnchorCivilDate reads
    /// it: a school-entry or wedding anchor on a subscription whose anchor backfill conflicted is unknown.
    static func restoreAnchor(kind: AnchorKind, birthCivilDate: String?, subscription: GuideSubscription?) -> Date? {
        if kind == .schoolEntryDate || kind == .weddingDate, subscription?.anchorBackfill == .conflict { return nil }
        return civilNoonAnchor(kind: kind, birthCivilDate: birthCivilDate, subscription: subscription)
    }
}

enum MemberBirthDate {
    static func fields(pickedDate: Date) -> (civilDate: String, timestamp: Date) {
        let civilDate = pickedDate.isoDateString
        return (civilDate, CivilDatePolicy.parse(civilDate) ?? pickedDate)
    }

    static func localDate(civilDate: String?, timestamp: Date?) -> Date? {
        civilDate.flatMap(Date.fromISODateString) ?? timestamp
    }
}

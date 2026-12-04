import FirebaseFirestore
import Foundation
import os
@testable import Parentodo

@MainActor
final class FormalSyncReplayDevice {
    let name: String
    let uid: String
    let memberId: String
    let host: String
    let holds: FormalSyncHolds
    let storage: FakeTodoSyncStorage
    let gated: FormalSyncGatedStorage
    let repo: TodoRepository
    let store: FamilyDataStore
    /// This device's LocallyEndedOperationLog (LC5e), on its own UserDefaults suite so no edge sees another's.
    let ledger: LocallyEndedOperationLog
    let ledgerSuite: String
    var launches = 0
    var directTask: Task<Void, Never>?
    private(set) var tokens: [UUID: Int] = [:]

    init(name: String, uid: String, host: String, members: [FamilyMemberInfo], driver: FormalSyncGraphDriver) {
        let holds = FormalSyncHolds()
        let storage = FakeTodoSyncStorage(server: driver.server)
        storage.commitsReachCache = false
        let gated = FormalSyncGatedStorage(base: storage, holds: holds)
        let api = TodoLifecycleAPIClientRepository(
            session: FormalSyncURLProtocol.session,
            bearerTokenProvider: { "formal-sync" },
            baseURL: URL(string: "https://\(host)") ?? URL(fileURLWithPath: "/"),
            databaseID: UserRepository.databaseName,
            clock: AppClock(now: { [day = driver.day] in FormalSyncClock.noon(day.withLock { $0 }) }, calendar: { FormalSyncClock.calendar })
        )
        let repo = TodoRepository(lifecycleAPI: api)
        repo.syncStorage = gated
        repo.operationActorUIDProvider = { uid }
        repo.clock = { [weak driver] in driver?.repoNow ?? Date(timeIntervalSince1970: 0) }
        repo.operationDrainRetryWait = { _ in try await holds.waitRetry() }
        gated.onWriteOperation = { [weak driver] operation in driver?.name(operation) }
        let ledgerSuite = "formal-sync.\(host)"
        guard let defaults = UserDefaults(suiteName: ledgerSuite) else { preconditionFailure("no suite \(ledgerSuite)") }
        defaults.removePersistentDomain(forName: ledgerSuite)
        let ledger = LocallyEndedOperationLog(defaults: defaults)
        repo.locallyEndedOperations = ledger
        self.ledger = ledger
        self.ledgerSuite = ledgerSuite
        self.name = name
        self.uid = uid
        self.memberId = FormalSyncClock.memberId(uid)
        self.host = host
        self.holds = holds
        self.storage = storage
        self.gated = gated
        self.repo = repo
        self.store = FamilyDataStore(
            todoRepo: FormalSyncStoreRepository(base: repo, holds: holds, members: members),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository(),
            clock: { [weak driver] in driver?.storeNow ?? Date(timeIntervalSince1970: 0) },
            calendar: { FormalSyncClock.calendar }
        )
        repo.drainLauncher = { [weak self] _ in self?.launches += 1 }
        store.locallyEndedOperations = ledger
        // firestore.rules, operations: only an active parent creates (validOperationCreate) or updates
        // (validOperationUpdate) an op doc, so an inactive actor's create is refused and its ack and failure writes
        // are denied. A parent who left gets only an op doc that exists and that it wrote (isOwnOperation, LC5g). The
        // replayed graphs hold no re-join, so a parent who is not active has left.
        let left = { [weak driver] in driver?.activeParents.contains(uid) == false }
        let operations = FormalSyncClock.operationPath("")
        storage.deniesWrite = { _, path in path.hasPrefix(operations) && left() }
        storage.deniesRead = { path, document in
            path.hasPrefix(operations) && left() && document?["actor_uid"] as? String != uid
        }
        storage.deniesCreate = { path in path.hasPrefix(operations) && left() }
        FormalSyncURLProtocol.register(host: host) { wire, body in
            holds.add(request: wire, body: body)
        }
    }

    func nameTokens(as op: Int) {
        for steps in store.todoMutationOwners.values {
            for step in steps where tokens[step.token.revision] == nil { tokens[step.token.revision] = op }
        }
        for revision in store.todoMutationResultOwners.values where tokens[revision] == nil { tokens[revision] = op }
    }

    func op(of revision: UUID?) -> Int { revision.flatMap { tokens[$0] } ?? 0 }
}

/// The replay's fixed dates. Model day k is 2031-01-10 + k (UTC); a revision label k is a whole second, so the
/// server's millisecond precision and the ISO wire keep it exact.
enum FormalSyncClock {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    static let dayZero = Date(timeIntervalSince1970: 1_925_769_600)

    static func label(_ rev: Int) -> Date { Date(timeIntervalSince1970: 1_924_000_000 + Double(rev)) }

    static func rev(of date: Date?) -> Int {
        guard let date else { return -1 }
        let seconds = date.timeIntervalSince1970 - 1_924_000_000
        return seconds == seconds.rounded() && seconds >= 0 && seconds < 10_000 ? Int(seconds) : -1
    }

    static func createdAt(_ op: Int) -> Date { Date(timeIntervalSince1970: 1_924_500_000 + Double(op)) }

    static func noon(_ day: Int) -> Date { dayZero.addingTimeInterval(Double(day) * 86_400 + 43_200) }

    static func dayText(_ day: Int) -> String {
        noon(day).isoDateString(in: TimeZone(identifier: "UTC") ?? .current)
    }

    static func day(of text: String) -> Int {
        guard let date = CivilDatePolicy.parse(text) else { return Int.min }
        let start = calendar.startOfDay(for: dayZero)
        let components = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date))
        return components.day ?? Int.min
    }

    static func memberId(_ uid: String) -> String { "member-\(uid)" }

    static func parent(_ uid: String) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: memberId(uid), name: uid, role: MemberRole.parent.rawValue, gender: "female", isBorn: true,
            birthDate: nil, birthCivilDate: "1990-01-01", userId: uid
        )
    }

    static let child = FamilyMemberInfo(
        id: "child-1", name: "child", role: MemberRole.child.rawValue, gender: "Girl", isBorn: true,
        birthDate: nil, birthCivilDate: "2030-06-01"
    )

    static func todoPath(_ todo: String) -> String { "family/\(FormalSyncGraphDriver.familyId)/todos/\(todo)" }

    static let familyPath = "family/\(FormalSyncGraphDriver.familyId)"

    static func operationPath(_ id: String) -> String {
        "family/\(FormalSyncGraphDriver.familyId)/operations/\(id)"
    }

    /// A guide Todo of one subscription and subject, as the Node replay seeds it (window = start day).
    static func todoDocument(_ todo: String, rank: Int, row: FormalSyncRow) -> [String: Any] {
        [
            "title": todo, "guide_id": "guide-1", "subscription_id": "sub-1", "subject_member_id": child.id,
            "sort_order": rank, "window_start": dayText(row.start), "window_end": dayText(row.start),
            "precision": "day", "status": row.status, "updated_at": Timestamp(date: label(row.rev))
        ]
    }

    static func row(of document: [String: Any]?) -> FormalSyncRow? {
        guard let document, let start = document["window_start"] as? String,
              let status = document["status"] as? String else { return nil }
        return FormalSyncRow(
            start: day(of: start), status: status,
            rev: rev(of: (document["updated_at"] as? Timestamp).map(TodoMutationTimestampRepository.revisionDate))
        )
    }

    static func row(of todo: Todo) -> FormalSyncRow {
        FormalSyncRow(start: day(of: todo.windowStart), status: todo.status.rawValue, rev: rev(of: todo.updatedAt))
    }
}

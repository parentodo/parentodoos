import Foundation
import XCTest

struct OverdueTodoSeed {
    let overdueId: String
    let todayEndId: String
    let doneId: String
    let archivedId: String
}

enum UITestEmulator {
    private static let projectId = "parentodo-4e4c6"
    private static let documentsPath = "projects/parentodo-4e4c6/databases/(default)/documents"
    /// The emulator grants rule bypass to this fixed admin token. Every fixture
    /// document goes through it: the emulators enforce firestore.rules, which deny
    /// client writes to the Guide catalog and to a custom Todo without its receipt.
    private static let fixtureToken = "owner"
    static let portOffset = Int(ProcessInfo.processInfo.environment["PARENTODO_EMULATOR_PORT_OFFSET"] ?? "") ?? 0
    private static var authBaseURL: String { "http://127.0.0.1:\(9099 + portOffset)" }
    private static var firestoreBaseURL: String { "http://127.0.0.1:\(8080 + portOffset)" }
    private static let email = "test@test.com"
    private static let password = "test1234"

    static func resetAndSeed() throws {
        try request(
            method: "DELETE",
            urlString: "\(authBaseURL)/emulator/v1/projects/\(projectId)/accounts"
        )
        try request(
            method: "DELETE",
            urlString: "\(firestoreBaseURL)/emulator/v1/projects/\(projectId)/databases/(default)/documents"
        )
        try request(
            method: "POST",
            urlString: "\(authBaseURL)/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key",
            jsonBody: [
                "email": email,
                "password": password,
                "returnSecureToken": true
            ]
        )
        try patchDocument(
            "guides/us_ca_kindergarten_launch",
            fields: [
                "active_version": ["integerValue": "1"],
                "active_hash": ["stringValue": "ui-kindergarten-v1"],
                "generation_complete": ["booleanValue": true],
                "items": [
                    "arrayValue": [
                        "values": [
                            [
                                "mapValue": [
                                    "fields": [
                                        "id": ["stringValue": "ui-kindergarten-start"],
                                        "title": ["stringValue": "Prepare kindergarten enrollment"],
                                        "task_type": ["stringValue": "pre_event_countdown"],
                                        "schedule_rule": [
                                            "mapValue": [
                                                "fields": [
                                                    "calendar": ["stringValue": "gregorian"],
                                                    "distance": [
                                                        "mapValue": [
                                                            "fields": [
                                                                "year": ["integerValue": "7"]
                                                            ]
                                                        ]
                                                    ],
                                                    "windowDuration": [
                                                        "mapValue": [
                                                            "fields": [
                                                                "day": ["integerValue": "7"]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        )
    }

    /// Seeds the Reschedule fixture against the family the app just onboarded:
    /// one overdue pending Todo, one Todo ending today, and past done/archived
    /// Todos. The first existing Todo supplies the Guide provenance this family
    /// already uses, so the fixture cannot drift from the app's decode contract.
    static func seedOverdueTodos() throws -> OverdueTodoSeed {
        guard let family = try listDocuments("family").first,
              let familyId = family["name"] as? String else {
            throw FixtureError.missingDocument("family")
        }
        let familyPath = "family/\(lastSegment(of: familyId))"
        let todos = try listDocuments("\(familyPath)/todos")
        let template = todos.first { doc in
            ((doc["fields"] as? [String: Any])?["subscription_id"] as? [String: Any])?["stringValue"] != nil
        }
        guard let templateFields = template?["fields"] as? [String: Any],
              let subscriptionId = (templateFields["subscription_id"] as? [String: Any])?["stringValue"]
                as? String else {
            throw FixtureError.missingDocument("a Todo with Guide provenance")
        }

        let today = civilDay(offset: 0)
        let tomorrow = civilDay(offset: 1)
        let yesterday = civilDay(offset: -1)
        let seed = OverdueTodoSeed(
            overdueId: "\(subscriptionId)__r1-overdue",
            todayEndId: "\(subscriptionId)__r1-today",
            doneId: "\(subscriptionId)__r1-done",
            archivedId: "\(subscriptionId)__r1-archived"
        )
        let now = Date()
        let rows: [(String, String, String, String, String)] = [
            (seed.overdueId, "Reschedule fixture overdue", yesterday, yesterday, "pending"),
            (seed.todayEndId, "Reschedule fixture ends today", today, today, "pending"),
            (seed.doneId, "Reschedule fixture done", yesterday, yesterday, "done"),
            (seed.archivedId, "Reschedule fixture archived", yesterday, yesterday, "archived")
        ]
        for (todoId, title, start, end, status) in rows {
            try patchDocument(
                "\(familyPath)/todos/\(todoId)",
                fields: todoFields(
                    template: templateFields,
                    itemId: String(todoId.dropFirst(subscriptionId.count + 2)),
                    title: title,
                    start: start,
                    end: end,
                    status: status,
                    now: now
                )
            )
        }
        return seed
    }

    private static func todoFields(
        template: [String: Any],
        itemId: String,
        title: String,
        start: String,
        end: String,
        status: String,
        now: Date
    ) -> [String: Any] {
        var fields: [String: Any] = [:]
        for key in [
            "guide_id", "source_guide_id", "subscription_id", "guide_version",
            "subject_kind", "subject_member_id", "anchor_ref", "anchor_offset",
            "schedule_rule", "task_type", "updated_by"
        ] {
            fields[key] = template[key] ?? ["nullValue": NSNull()]
        }
        fields["source_guide_item_id"] = ["stringValue": itemId]
        fields["title"] = ["stringValue": title]
        fields["shift_intent"] = ["mapValue": ["fields": [
            "kind": ["stringValue": "pinned"],
            "start": ["stringValue": start],
            "end": ["stringValue": end],
            "precision": ["stringValue": "week"]
        ]]]
        fields["sort_order"] = template["sort_order"] ?? ["integerValue": "1"]
        fields["window_start"] = ["stringValue": start]
        fields["window_end"] = ["stringValue": end]
        fields["precision"] = ["stringValue": "week"]
        fields["status"] = ["stringValue": status]
        fields["memo"] = ["nullValue": NSNull()]
        fields["completed_at"] = status == "done" ? timestamp(now) : ["nullValue": NSNull()]
        fields["completed_by"] = status == "done"
            ? (template["subject_member_id"] ?? ["nullValue": NSNull()])
            : ["nullValue": NSNull()]
        fields["occurred_on"] = status == "done" ? ["stringValue": start] : ["nullValue": NSNull()]
        fields["archived_at"] = ["nullValue": NSNull()]
        fields["archived_by"] = ["nullValue": NSNull()]
        fields["deleted_at"] = ["nullValue": NSNull()]
        fields["pending_purge_at"] = ["nullValue": NSNull()]
        fields["previous_status"] = status == "archived"
            ? ["stringValue": "pending"]
            : ["nullValue": NSNull()]
        fields["created_at"] = timestamp(now)
        fields["updated_at"] = timestamp(now)
        return fields
    }

    private static func civilDay(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func timestamp(_ date: Date) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return ["timestampValue": formatter.string(from: date)]
    }

    /// Server truth for one Guide item: how many pending Todo documents carry it.
    static func pendingGuideTodoCount(subscriptionId: String, itemId: String) throws -> Int {
        guard let family = try listDocuments("family").first,
              let familyId = family["name"] as? String else {
            throw FixtureError.missingDocument("family")
        }
        let todos = try listDocuments("family/\(lastSegment(of: familyId))/todos?pageSize=500")
        return todos.filter { doc in
            let fields = doc["fields"] as? [String: Any] ?? [:]
            func string(_ key: String) -> String? {
                (fields[key] as? [String: Any])?["stringValue"] as? String
            }
            return string("subscription_id") == subscriptionId
                && string("source_guide_item_id") == itemId
                && string("status") == "pending"
        }.count
    }

    /// Server truth for the operation queue: the state of every operation of `type`.
    static func operationStates(type: String) throws -> [String] {
        guard let family = try listDocuments("family").first,
              let familyId = family["name"] as? String else {
            throw FixtureError.missingDocument("family")
        }
        let operations = try listDocuments("family/\(lastSegment(of: familyId))/operations?pageSize=500")
        return operations.compactMap { doc in
            let fields = doc["fields"] as? [String: Any] ?? [:]
            func string(_ key: String) -> String? {
                (fields[key] as? [String: Any])?["stringValue"] as? String
            }
            return string("type") == type ? string("state") : nil
        }
    }

    private static func lastSegment(of path: String) -> String {
        path.components(separatedBy: "/").last ?? path
    }

    private static func listDocuments(_ path: String) throws -> [[String: Any]] {
        let body = try documentRequest(method: "GET", path: path, body: nil)
        return body["documents"] as? [[String: Any]] ?? []
    }

    private static func patchDocument(_ path: String, fields: [String: Any]) throws {
        _ = try documentRequest(method: "PATCH", path: path, body: ["fields": fields])
    }

    private static func documentRequest(
        method: String,
        path: String,
        body: [String: Any]?
    ) throws -> [String: Any] {
        var request = URLRequest(
            url: URL(string: "\(firestoreBaseURL)/v1/\(documentsPath)/\(path)")!
        )
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(fixtureToken)", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try synchronousData(request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw FixtureError.httpFailure(
                method: method,
                url: request.url?.absoluteString ?? path,
                statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func synchronousData(_ request: URLRequest) throws -> (Data, URLResponse?) {
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var data = Data()
            var response: URLResponse?
            var error: Error?
        }
        let box = Box()
        URLSession.shared.dataTask(with: request) { data, response, error in
            box.data = data ?? Data()
            box.response = response
            box.error = error
            semaphore.signal()
        }.resume()
        guard semaphore.wait(timeout: .now() + 60) == .success else {
            throw FixtureError.timeout(method: request.httpMethod ?? "GET", url: request.url?.absoluteString ?? "")
        }
        if let error = box.error { throw error }
        return (box.data, box.response)
    }

    private static func request(
        method: String,
        urlString: String,
        jsonBody: [String: Any]? = nil
    ) throws {
        guard let url = URL(string: urlString) else {
            throw FixtureError.invalidURL(urlString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }

        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var statusCode: Int?
            var body: String?
            var error: Error?
        }
        let box = Box()

        URLSession.shared.dataTask(with: request) { data, response, error in
            box.error = error
            box.statusCode = (response as? HTTPURLResponse)?.statusCode
            if let data, !data.isEmpty {
                box.body = String(data: data, encoding: .utf8)
            }
            semaphore.signal()
        }.resume()

        guard semaphore.wait(timeout: .now() + 60) == .success else {
            throw FixtureError.timeout(method: method, url: urlString)
        }
        if let error = box.error {
            throw error
        }
        guard let statusCode = box.statusCode, (200..<300).contains(statusCode) else {
            throw FixtureError.httpFailure(
                method: method,
                url: urlString,
                statusCode: box.statusCode ?? -1,
                body: box.body ?? ""
            )
        }
    }

    enum FixtureError: LocalizedError {
        case invalidURL(String)
        case timeout(method: String, url: String)
        case httpFailure(method: String, url: String, statusCode: Int, body: String)
        case missingDocument(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url):
                "Invalid emulator fixture URL: \(url)"
            case .timeout(let method, let url):
                "Timed out calling emulator fixture endpoint: \(method) \(url)"
            case .httpFailure(let method, let url, let statusCode, let body):
                "Emulator fixture endpoint failed: \(method) \(url) status=\(statusCode) body=\(body)"
            case .missingDocument(let what):
                "Emulator fixture data is missing: \(what)"
            }
        }
    }
}

// MARK: - XCUIElement convenience

extension XCUIElement {
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        return result == .completed
    }
}

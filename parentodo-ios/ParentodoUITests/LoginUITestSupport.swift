import Foundation
import XCTest

enum UITestEmulator {
    private static let projectId = "parentodo-4e4c6"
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
        try request(
            method: "PATCH",
            urlString: "\(firestoreBaseURL)/v1/projects/\(projectId)/databases/(default)/documents/guides/us_ca_kindergarten_launch",
            jsonBody: [
                "fields": [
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
            ]
        )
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

        guard semaphore.wait(timeout: .now() + 10) == .success else {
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

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url):
                "Invalid emulator fixture URL: \(url)"
            case .timeout(let method, let url):
                "Timed out calling emulator fixture endpoint: \(method) \(url)"
            case .httpFailure(let method, let url, let statusCode, let body):
                "Emulator fixture endpoint failed: \(method) \(url) status=\(statusCode) body=\(body)"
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

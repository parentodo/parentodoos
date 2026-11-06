import Foundation

/// Ports of the local Firebase emulator suite. The offset lets a second worktree
/// run its own suite beside the primary one; the default is 0 so every existing
/// launch keeps dialing 9099/8080/5001.
enum EmulatorEndpoints {
    static let host = "127.0.0.1"
    static let projectID = "parentodo-4e4c6"
    static let defaultAuthPort = 9099
    static let defaultFirestorePort = 8080
    static let defaultFunctionsPort = 5001

    static var portOffset: Int {
        if let raw = ProcessInfo.processInfo.environment["PARENTODO_EMULATOR_PORT_OFFSET"],
           let value = Int(raw), value >= 0 {
            return value
        }
        for argument in CommandLine.arguments where argument.hasPrefix("--emulatorPortOffset=") {
            if let value = Int(argument.dropFirst("--emulatorPortOffset=".count)), value >= 0 {
                return value
            }
        }
        if let raw = Bundle.main.object(forInfoDictionaryKey: "ParentodoEmulatorPortOffset") as? String,
           let value = Int(raw), value >= 0 {
            return value
        }
        return 0
    }

    static var authPort: Int { defaultAuthPort + portOffset }
    static var firestorePort: Int { defaultFirestorePort + portOffset }
    static var functionsPort: Int { defaultFunctionsPort + portOffset }

    static var authBaseURL: String { "http://\(host):\(authPort)" }
    static var firestoreBaseURL: String { "http://\(host):\(firestorePort)" }
    static var firestoreHost: String { "\(host):\(firestorePort)" }

    static func functionsBaseURL(projectID: String) -> String {
        "http://\(host):\(functionsPort)/\(projectID)/us-central1"
    }
}

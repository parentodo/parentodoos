import Foundation

enum ScheduleEditStrings {
    static func text(_ key: String, defaultValue: String) -> String {
        NSLocalizedString(key, tableName: "ScheduleEdit", bundle: .main, value: defaultValue, comment: "")
    }

    static func format(_ key: String, defaultValue: String, _ arguments: CVarArg...) -> String {
        String(format: text(key, defaultValue: defaultValue), arguments: arguments)
    }
}

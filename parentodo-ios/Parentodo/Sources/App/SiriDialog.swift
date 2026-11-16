import AppIntents
import Foundation
import Intents

enum SiriDialog {
    static let addPrompt = IntentDialog(
        LocalizedStringResource("What should I add, and for which period?", table: "Siri")
    )
    static let yearPrompt = IntentDialog(LocalizedStringResource("Which year is this for?", table: "Siri"))
    static let taskPrompt = IntentDialog(LocalizedStringResource("What is the task?", table: "Siri"))
    static let dayPrompt = IntentDialog(LocalizedStringResource("Which day?", table: "Siri"))

    static func prompt(_ key: String) -> IntentDialog {
        IntentDialog(stringLiteral: text(key, spoken: ""))
    }

    @inline(__always)
    static func record(_ line: String) {
        #if DEBUG
        let url = URL.documentsDirectory.appending(path: "siri-dialect.log")
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
        #endif
    }

    static var siriLanguageCode: String? {
        let code = INPreferences.siriLanguageCode()
        guard let primary = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first,
              !primary.isEmpty else { return nil }
        return String(primary).lowercased()
    }

    static func text(_ key: String, spoken: String) -> String {
        record(
            "lang siri=\(siriLanguageCode ?? "-") device=\(Locale.current.identifier) "
                + "spoken=\(spokenLanguage(spoken) ?? "-")"
        )
        let code = siriLanguageCode ?? spokenLanguage(spoken)
        if let code,
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let voiceBundle = Bundle(path: path) {
            return voiceBundle.localizedString(forKey: key, value: key, table: "Siri")
        }
        return NSLocalizedString(key, tableName: "Siri", bundle: .main, value: key, comment: "")
    }

    static func dialog(_ key: String, spoken: String) -> IntentDialog {
        IntentDialog(stringLiteral: text(key, spoken: spoken))
    }

    static func spokenDate(_ date: Date, spoken: String, deviceCalendar: Calendar = .current) -> String {
        let code = siriLanguageCode ?? spokenLanguage(spoken)
        let locale = code.map { Locale(identifier: $0) } ?? Locale.current
        let calendar = Calendar.gregorian(matching: deviceCalendar)
        return date.formatted(
            Date.FormatStyle(date: .long, locale: locale, calendar: calendar, timeZone: .current)
        )
    }

    static func hasTimeResidue(_ title: String) -> Bool {
        title.contains("쯤") || title.contains("무렵")
    }

    static func spokenLanguage(_ text: String) -> String? {
        for scalar in text.unicodeScalars {
            if (0xAC00...0xD7A3).contains(scalar.value) { return "ko" }
            if (0x3040...0x30FF).contains(scalar.value) { return "ja" }
        }
        return nil
    }
}

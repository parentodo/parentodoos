import Foundation
import Testing
@testable import Parentodo

func unsupportedFieldsMessage(_ fields: String...) -> String {
    "Schedule shifts only support year, month, week, and day components. "
        + "Unsupported fields: \(fields.joined(separator: ", "))."
}

func invalidDatePayloadMessage(field: String, value: String) -> String {
    "Schedule shifts require date-only Gregorian YYYY-MM-DD values. \(field) was '\(value)'."
}

func invalidWindowOrderMessage() -> String {
    "Todo schedule start must be on or before the end date."
}

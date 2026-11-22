import Foundation

// JSONDecoder keeps the first of two equal keys and JSON.parse (scripts/verify/
// check-arch-ratchet-raise.js) keeps the last one. A file listed twice would let the build
// read one count and the raise check another, so both refuse a duplicate key.
extension RatchetBaseline {
    struct DuplicateKey: Error, CustomStringConvertible {
        /// Where the object sits, as in `rules.NO_RAW_NOW`; empty for the top level.
        let path: String
        let key: String
        let line: Int

        var description: String {
            "\(path.isEmpty ? "The top level" : path) lists \"\(key)\" twice (line \(line)), "
                + "so the build and the raise check would read different counts."
        }

        var fix: String {
            "Delete one of the two \"\(key)\" entries and keep the one whose count matches the code."
        }
    }

    private struct Frame {
        let path: String
        /// nil for an array.
        var keys: Set<String>?
        var lastKey: String?
    }

    /// The first key that one object lists twice. `bytes` must already decode as JSON.
    static func firstDuplicateKey(in bytes: [UInt8]) -> DuplicateKey? {
        var stack: [Frame] = []
        var line = 1
        var expectKey = false
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\n"):
                line += 1
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                let isObject = bytes[index] == UInt8(ascii: "{")
                stack.append(Frame(path: childPath(of: stack.last), keys: isObject ? [] : nil))
                expectKey = isObject
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                _ = stack.popLast()
                expectKey = false
            case UInt8(ascii: ","):
                expectKey = stack.last?.keys != nil
            case UInt8(ascii: "\""):
                var end = index + 1
                while end < bytes.count, bytes[end] != UInt8(ascii: "\"") {
                    end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1
                }
                if expectKey, !stack.isEmpty, end < bytes.count, let key = decodedString(bytes[index...end]) {
                    if stack[stack.count - 1].keys?.contains(key) == true {
                        return DuplicateKey(path: stack[stack.count - 1].path, key: key, line: line)
                    }
                    stack[stack.count - 1].keys?.insert(key)
                    stack[stack.count - 1].lastKey = key
                    expectKey = false
                }
                index = end
            default:
                break
            }
            index += 1
        }
        return nil
    }

    private static func childPath(of parent: Frame?) -> String {
        guard let parent else { return "" }
        guard parent.keys != nil else { return "\(parent.path)[]" }
        let key = parent.lastKey ?? ""
        if parent.path.isEmpty { return key }
        let plain = key.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
        return plain ? "\(parent.path).\(key)" : "\(parent.path)[\"\(key)\"]"
    }

    /// A JSON string token, quotes included, with its escapes decoded.
    private static func decodedString(_ token: ArraySlice<UInt8>) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(token), options: .fragmentsAllowed)) as? String
    }
}

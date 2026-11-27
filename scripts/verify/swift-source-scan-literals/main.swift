import Foundation

struct Report: Encodable {
    let path: String
    let diagnostics: Int
    let literals: [String]
}

let encoder = JSONEncoder()
while let path = readLine() {
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
        print(String(decoding: try encoder.encode(["path": path, "error": "not UTF-8"]), as: UTF8.self))
        continue
    }
    let scalars = Array(source.unicodeScalars)
    let scan = SwiftSourceScan(source)
    let literals = scan.literals.map { span in
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[span])
        return String(text)
    }
    let report = Report(path: path, diagnostics: scan.diagnostics.count, literals: literals)
    print(String(decoding: try encoder.encode(report), as: UTF8.self))
}


import Foundation
func strip(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false)
        .map { line -> String in let t = line.drop(while: \.isWhitespace); return t.hasPrefix("//") ? "" : String(line) }
        .joined(separator: "\n")
        .replacingOccurrences(of: "\"(?:[^\"\\\\]|\\\\.)*\"", with: "\"\"", options: .regularExpression)
}
let view = ".sheet(isPresented: $show) { EditView() } // TODO .analyticsScreen(.edit)\n"
let code = strip(view)
print("trailing // : declared=\(code.components(separatedBy: ".analyticsScreen(").count - 1) (want 0)")
let view2 = ".sheet(isPresented: $show) { EditView() }\n/* .analyticsScreen(.edit) */\n"
print("block comment: declared=\(strip(view2).components(separatedBy: ".analyticsScreen(").count - 1) (want 0)")

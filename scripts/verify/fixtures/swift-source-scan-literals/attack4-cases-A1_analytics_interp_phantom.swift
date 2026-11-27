import SwiftUI
struct EditView: View { var body: some View { Text("e") } }
struct V: View {
    @State var show = false
    let n = 1
    var body: some View {
        Text(verbatim: "\(n)\(/.analyticsScreen(edit)/)").sheet(isPresented: $show) { EditView() }
    }
}

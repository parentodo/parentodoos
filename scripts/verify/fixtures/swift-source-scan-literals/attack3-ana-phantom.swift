import SwiftUI
struct EditView: View { var body: some View { Text("e") } }
struct V: View {
    @State var show = false
    static let r = /.analyticsScreen(edit)/
    var body: some View { Text("a").sheet(isPresented: $show) { EditView() } }
}

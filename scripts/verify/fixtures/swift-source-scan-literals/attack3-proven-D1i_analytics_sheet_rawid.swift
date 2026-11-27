import SwiftUI
struct EditView: View { var body: some View { Text("e") } }
struct V: View {
    @State var show = false
    var body: some View { `present // edit`(Text("a")) }
    func `present // edit`(_ v: some View) -> some View { v.sheet(isPresented: $show) { EditView() } }
}

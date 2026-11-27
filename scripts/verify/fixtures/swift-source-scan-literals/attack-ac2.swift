import Foundation
let code = "NavigationLink(\n    destination: EditView()\n) { Text(\"x\") }\n"
let markers = [".sheet(", ".fullScreenCover(", ".popover(", "navigationDestination(", "NavigationLink {", "NavigationLink(destination:"]
print("split NavigationLink presentations=\(markers.reduce(0) { $0 + code.components(separatedBy: $1).count - 1 }) (want 1)")

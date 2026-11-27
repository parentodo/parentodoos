struct Q { @available(*, deprecated) subscript(_ s: String) -> Int { 0 } }
struct App { var buttons = Q() }
let app = App()

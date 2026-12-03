import XCTest

extension UserFlowUITests {
    func relaunchOnSameFamily() {
        app.terminate()
        app.launchArguments.removeAll { $0 == "--resetAuth" }
        app.launch()
        XCTAssertTrue(
            app.buttons["tab-home"].waitForExistence(timeout: 300),
            "The relaunched app must restore the signed-in family"
        )
    }
}

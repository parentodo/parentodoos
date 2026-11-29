import XCTest
@testable import architecture_check

// The code each UI_NO_STORE_EXTENSION item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_STORE_EXTENSION; the same text in Store/ must not.
final class UIBoundaryItemStoreExtensionTests: XCTestCase {
    // App/CaptureFuzzyTodoIntent.swift:24-33 at 8756773e
    func testN12() throws {
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "App/CaptureFuzzyTodoIntent.swift", #"""
        extension FamilyDataStore: FuzzyTodoCapturing {
            func prepareForSiriCapture() async {
                guard familyId == nil, let uid = Auth.auth().currentUser?.uid else { return }
                await loadIfNeeded(uid: uid)
            }

            func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
                try await createCustomTodos(request: request)
            }
        }
        """#)
    }
}

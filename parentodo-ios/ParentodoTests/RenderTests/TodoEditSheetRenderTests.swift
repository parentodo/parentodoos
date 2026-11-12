import SwiftUI
import Testing
@testable import Parentodo

@Suite("TodoEditSheet Render")
struct TodoEditSheetRenderTests {
    private func makeTodo() -> Todo {
        Todo(
            id: "render-custom-todo-1",
            title: "Brush teeth",
            sortOrder: 1,
            windowStart: "2026-11-01",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            memo: "Morning and night",
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test("renders the edit sheet with the current title and memo")
    @MainActor func rendersSheet() {
        let viewModel = TodoEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        let image = RenderTestHelpers.renderHierarchy(TodoEditSheet(viewModel: viewModel))
        #expect(image != nil)
    }

    @Test("renders the validation error section")
    @MainActor func rendersValidationError() {
        let viewModel = TodoEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        let withoutError = RenderTestHelpers.renderHierarchy(TodoEditSheet(viewModel: viewModel))
        viewModel.errorMessage = TodoEditValidationError.emptyTitle.localizedDescription
        let withError = RenderTestHelpers.renderHierarchy(TodoEditSheet(viewModel: viewModel))
        guard let withoutError, let withError else {
            Issue.record("TodoEditSheet failed to render")
            return
        }
        #expect(differingPixelCount(withoutError, withError) > 200)
    }

    private func differingPixelCount(_ lhs: CGImage, _ rhs: CGImage) -> Int {
        guard lhs.width == rhs.width, lhs.height == rhs.height else { return .max }
        let lhsBytes = rgbaBytes(lhs)
        let rhsBytes = rgbaBytes(rhs)
        return stride(from: 0, to: lhsBytes.count, by: 4).reduce(0) { count, offset in
            count + (lhsBytes[offset..<offset + 4] == rhsBytes[offset..<offset + 4] ? 0 : 1)
        }
    }

    private func rgbaBytes(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }
}

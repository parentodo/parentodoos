import Foundation
func `signs out when https://x fails`() async throws { try await session.signOut(reason: .x) }

import Foundation
@testable import Parentodo

@MainActor
final class MockGeoRepository: GeoRepositoryProtocol {
    var stubbedResult: (city: String, country: String)?

    func fetchLoginCity() async -> (city: String, country: String)? {
        stubbedResult
    }
}

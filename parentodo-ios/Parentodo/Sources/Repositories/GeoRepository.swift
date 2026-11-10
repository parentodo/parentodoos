import Foundation

// MARK: - Protocol

@MainActor
protocol GeoRepositoryProtocol: Sendable {
    func fetchLoginCity() async -> (city: String, country: String)?
}

// MARK: - Implementation

/// Coarse login market signal.
///
/// The IP geolocation call was removed on 2026-11-10: it sent every user's IP to a
/// third-party service while no client code read the result.
@MainActor
final class GeoRepository: GeoRepositoryProtocol {
    func fetchLoginCity() async -> (city: String, country: String)? { nil }
}

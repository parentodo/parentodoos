import Foundation

// MARK: - Protocol

@MainActor
protocol GeoRepositoryProtocol: Sendable {
    func fetchLoginCity() async -> (city: String, country: String)?
}

// MARK: - Implementation

@MainActor
final class GeoRepository: GeoRepositoryProtocol {

    private var cachedResult: (city: String, country: String)?

    func fetchLoginCity() async -> (city: String, country: String)? {
        if let cached = cachedResult {
            return cached
        }

        guard let url = URL(string: "https://freeipapi.com/api/json") else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(GeoIPResponse.self, from: data)

            guard let city = response.cityName, !city.isEmpty,
                  let country = response.countryName, !country.isEmpty else {
                return nil
            }

            let result = (city: city, country: country)
            cachedResult = result
            return result
        } catch {
            CrashLogger.log("Geo: IP geolocation failed — \(error.localizedDescription)")
            return nil
        }
    }
}

// MARK: - Response

private struct GeoIPResponse: Decodable, Sendable {
    let cityName: String?
    let countryName: String?
}

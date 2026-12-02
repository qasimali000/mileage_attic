import CoreLocation
import Foundation

/// One-shot "where am I?" -> nearest postcode via postcodes.io reverse geocoding.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case denied, noFix, noPostcode
        var errorDescription: String? {
            switch self {
            case .denied: "Location access is off. Turn it on in Settings › Mileage Attic."
            case .noFix: "Couldn't get your location. Try again outdoors."
            case .noPostcode: "No postcode found near you."
            }
        }
    }

    private let manager = CLLocationManager()
    private var authContinuation: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func currentPostcode() async throws -> String {
        var status = manager.authorizationStatus
        if status == .notDetermined {
            status = await withCheckedContinuation { cont in
                authContinuation = cont
                manager.requestWhenInUseAuthorization()
            }
        }
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { throw Failure.denied }

        let location = try await withCheckedThrowingContinuation { cont in
            locationContinuation = cont
            manager.requestLocation()
        }
        return try await Self.postcode(near: location.coordinate)
    }

    private struct Lookup: Decodable {
        struct Result: Decodable { let postcode: String }
        let result: [Result]?
    }

    static func postcode(near c: CLLocationCoordinate2D) async throws -> String {
        var comps = URLComponents(string: "https://api.postcodes.io/postcodes")!
        comps.queryItems = [
            URLQueryItem(name: "lon", value: String(c.longitude)),
            URLQueryItem(name: "lat", value: String(c.latitude)),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "radius", value: "500"),
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        guard let pc = try JSONDecoder().decode(Lookup.self, from: data).result?.first?.postcode else {
            throw Failure.noPostcode
        }
        return pc
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        guard status != .notDetermined else { return }
        Task { @MainActor in
            authContinuation?.resume(returning: status)
            authContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            locationContinuation?.resume(returning: loc)
            locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            locationContinuation?.resume(throwing: Failure.noFix)
            locationContinuation = nil
        }
    }
}

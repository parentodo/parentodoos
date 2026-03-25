import AppTrackingTransparency

extension ATTrackingManager.AuthorizationStatus {
    var statusString: String {
        switch self {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
    }
}

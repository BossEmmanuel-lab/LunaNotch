import CoreLocation
import Foundation

/// Lazy, battery-conscious CoreLocation + reverse-geocoding bridge for desktop widgets.
/// Only starts location updates when a widget calls `geolocation.getCurrentPosition(...)`
/// and immediately stops hardware location tracking once a fix is delivered (0% idle battery).
final class WidgetLocationBridge: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pendingCallbacks: [([String: Any]?, String?) -> Void] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer // Low-power accuracy (sufficient for weather/city)
    }

    func requestCurrentPosition(completion: @escaping ([String: Any]?, String?) -> Void) {
        DispatchQueue.main.async {
            self.pendingCallbacks.append(completion)
            let status = self.manager.authorizationStatus
            if status == .notDetermined {
                self.manager.requestWhenInUseAuthorization()
            } else if status == .denied || status == .restricted {
                self.flushCallbacks(payload: nil, error: "Location permission denied")
                return
            }
            self.manager.startUpdatingLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !pendingCallbacks.isEmpty else { return }
        let status = manager.authorizationStatus
        if status == .authorizedAlways || status == .authorized {
            manager.startUpdatingLocation()
        } else if status == .denied || status == .restricted {
            flushCallbacks(payload: nil, error: "Location permission denied")
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Immediately stop hardware location updates to save battery
        manager.stopUpdatingLocation()
        guard let loc = locations.last else {
            flushCallbacks(payload: nil, error: "No location fix")
            return
        }

        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(loc) { [weak self] placemarks, _ in
            let pm = placemarks?.first
            let payload: [String: Any] = [
                "position": [
                    "timestamp": loc.timestamp.timeIntervalSince1970 * 1000.0,
                    "coords": [
                        "latitude": loc.coordinate.latitude,
                        "longitude": loc.coordinate.longitude,
                        "altitude": loc.altitude,
                        "accuracy": loc.horizontalAccuracy,
                        "altitudeAccuracy": loc.verticalAccuracy,
                        "heading": loc.course,
                        "speed": loc.speed
                    ]
                ],
                "address": [
                    "street": pm?.thoroughfare ?? "",
                    "city": pm?.locality ?? "",
                    "zip": pm?.postalCode ?? "",
                    "country": pm?.country ?? "",
                    "state": pm?.administrativeArea ?? "",
                    "CountryCode": pm?.isoCountryCode ?? ""
                ]
            ]
            self?.flushCallbacks(payload: payload, error: nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        manager.stopUpdatingLocation()
        flushCallbacks(payload: nil, error: error.localizedDescription)
    }

    private func flushCallbacks(payload: [String: Any]?, error: String?) {
        DispatchQueue.main.async {
            let cbs = self.pendingCallbacks
            self.pendingCallbacks.removeAll()
            for cb in cbs {
                cb(payload, error)
            }
        }
    }
}
